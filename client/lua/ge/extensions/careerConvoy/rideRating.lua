-- Career-Convoy :: rideRating: how smooth a ride with passengers is (for the job types that carry people)
--
-- taxiJobs.lua and every other job type with passengers start a rating when they get in (begin) and
-- pass every check of the ride on (watch), or that nobody is on board just now (pause: nobody complains
-- and nothing costs). What the ride has cost so far is a share of the pay (penalty, 0..PENALTY_MAX):
--   jolts     the vehicle's speed on the ground or up/down changes faster than JOLT_ACCEL m/s^2,
--             measured over JOLT_WINDOW s so bumps and curbs don't count; turning doesn't count
--             either: hard braking, a crash, a hard landing; at most one per JOLT_GAP s. Each costs
--             JOLT_COST
--   speeding  on a road, faster than its speed limit x speedLimit.TOLERANCE (speedLimit.lua): after
--             COMPLAIN_AFTER s the passengers complain (free); still too fast
--             after SPEEDING_FOR s it costs SPEEDING_COST; staying too fast,
--             they complain and it costs again every SPEEDING_AGAIN s. A road without a limit: never
--   damage    new damage to the vehicle; DAMAGE_FOR_MAX damage points cost all of PENALTY_MAX
--   a reset   (markRough) costs all of PENALTY_MAX
-- Options of begin:
--   strictness     jolts and speeding cost this many times as much (default 1; a taxi's VIP: 2)
--   brakingIsFree  only a hard landing is a jolt (a bus); a crash still costs through the damage
-- The passengers' stars (starsFor) follow from the penalty. What they think of it one of them says (WORDS,
-- seats.complain) in a speech bubble.

local rideRating = {}

local util, seats

rideRating.PENALTY_MAX = 0.5 -- share of the pay a bumpy ride can cost at most
local JOLT_ACCEL = 9 -- m/s^2: the speed changing faster than this is a jolt (about a full stop)
local JOLT_WINDOW = 0.5 -- s: the change is measured over this long (not every frame: bumps don't count)
local JOLT_GAP = 2 -- s: at most one jolt in this time (one hard stop counts once)
local JOLT_COST = 0.05 -- share of the pay a jolt costs
local COMPLAIN_AFTER = 2 -- s of speeding before the passengers complain (free)
local SPEEDING_FOR = 7 -- s of speeding before it costs (5 s after they complained)
local SPEEDING_AGAIN = 10 -- s more of speeding until they complain and it costs again
local SPEEDING_COST = 0.05 -- share of the pay speeding costs each time
local DAMAGE_FOR_MAX = 40000 -- damage points (beamstate.damage) that cost PENALTY_MAX
-- the stars: the most a ride may have cost (share of the pay) for each rating, the best first
local STARS = { { 5, 0.01 }, { 4, 0.1 }, { 3, 0.2 }, { 2, 0.35 } } -- else 1 star

local WORDS = {
	speeding = { "Slow down!", "Not so fast!", "Easy, please!" },
	speedingCosts = { "Too fast! Less pay!", "Still too fast! Less pay!" },
	jolt = { "Ouch!", "Hey, careful!", "Drive smoother!" },
	rough = { "What a ride! Half pay!" },
}

-- One of the passengers says something of `words` (a list of WORDS).
local function complain(rating, words)
	seats.complain(rating.vehicleId, words[math.random(#words)])
end

-- The damage of a vehicle so far (the game's map of objects: beamstate.damage), or nil.
local function damageOf(id)
	local ok, damage = pcall(function()
		return map.objects[id].damage
	end)
	return ok and tonumber(damage) or nil
end

--- A new rating: the passengers got into vehicle `vehicleId` just now.
function rideRating.begin(vehicleId, options)
	return {
		vehicleId = vehicleId,
		strictness = options.strictness or 1,
		brakingIsFree = options.brakingIsFree == true,
		damage = 0, -- new damage while passengers were on board
		lastDamage = damageOf(vehicleId),
		jolts = 0,
		sinceJolt = math.huge,
		lastVelocity = nil,
		velocityFor = 0,
		speeding = 0, -- how often speeding has cost
		speedingFor = 0,
		rough = false,
	}
end

-- Speeding: the passengers complain after COMPLAIN_AFTER s; after SPEEDING_FOR s it costs. Staying
-- too fast: both again every SPEEDING_AGAIN s (speedingFor goes back by that much, so it passes
-- COMPLAIN_AFTER again).
local function watchSpeed(rating, vehicle, seconds)
	local position = util.plainVector(vehicle:getPosition())
	local roads = util.extension("careerConvoy_speedLimit")
	local limit = position and roads and roads.limitAt(position)
	if not limit or util.speedOf(vehicle) <= limit * roads.TOLERANCE then
		rating.speedingFor = 0
		return
	end
	local lastTime = rating.speedingFor
	rating.speedingFor = lastTime + seconds
	if lastTime < COMPLAIN_AFTER and rating.speedingFor >= COMPLAIN_AFTER and rating.speedingFor < SPEEDING_FOR then
		complain(rating, WORDS.speeding)
	end
	if rating.speedingFor >= SPEEDING_FOR then
		local costBefore = rideRating.penalty(rating)
		rating.speeding, rating.speedingFor = rating.speeding + 1, rating.speedingFor - SPEEDING_AGAIN
		complain(rating, rideRating.penalty(rating) > costBefore and WORDS.speedingCosts or WORDS.speeding)
	end
end

-- A jolt: the speed on the ground (not its direction: a tight turn is fine) or up/down changed
-- faster than JOLT_ACCEL over the last JOLT_WINDOW s.
local function watchJolts(rating, vehicle, seconds)
	rating.sinceJolt = rating.sinceJolt + seconds
	local velocity = type(vehicle.getVelocity) == "function" and util.plainVector(vehicle:getVelocity())
	if not velocity then
		return
	end
	local last = rating.lastVelocity
	if not last then
		rating.lastVelocity, rating.velocityFor = velocity, 0
		return
	end
	rating.velocityFor = rating.velocityFor + seconds
	if rating.velocityFor < JOLT_WINDOW then
		return
	end
	local span = rating.velocityFor
	rating.lastVelocity, rating.velocityFor = velocity, 0
	local ground = math.abs(
		math.sqrt(velocity.x * velocity.x + velocity.y * velocity.y) - math.sqrt(last.x * last.x + last.y * last.y)
	)
	local change = math.max(rating.brakingIsFree and 0 or ground, math.abs(velocity.z - last.z))
	if change / span > JOLT_ACCEL and rating.sinceJolt >= JOLT_GAP then
		rating.jolts, rating.sinceJolt = rating.jolts + 1, 0
		complain(rating, WORDS.jolt)
	end
end

-- The vehicle's new damage since the last check (a repair makes it less: none).
local function newDamage(rating)
	local damage, last = damageOf(rating.vehicleId), rating.lastDamage
	rating.lastDamage = damage or last
	return damage and last and math.max(0, damage - last) or 0
end

--- One check of the ride, `seconds` s after the last one; vehicle: the game object.
function rideRating.watch(rating, vehicle, seconds)
	rating.damage = rating.damage + newDamage(rating)
	watchJolts(rating, vehicle, seconds)
	watchSpeed(rating, vehicle, seconds)
end

--- Instead of watch while nobody is on board: what happens now is not part of the ride.
function rideRating.pause(rating)
	newDamage(rating)
	rating.lastVelocity, rating.speedingFor = nil, 0
end

--- The vehicle was reset (R): a rough ride.
function rideRating.markRough(rating)
	if not rating.rough then
		rating.rough = true
		complain(rating, WORDS.rough)
	end
end

--- The share of the pay the ride has cost so far (0..PENALTY_MAX).
function rideRating.penalty(rating)
	if rating.rough then
		return rideRating.PENALTY_MAX
	end
	local share = (rating.jolts * JOLT_COST + rating.speeding * SPEEDING_COST) * rating.strictness
	return math.min(rideRating.PENALTY_MAX, share + rating.damage / DAMAGE_FOR_MAX * rideRating.PENALTY_MAX)
end

--- The passengers' rating (1..5 stars) of a ride that has cost this share of the pay.
function rideRating.starsFor(penalty)
	for _, rating in ipairs(STARS) do
		if penalty <= rating[2] then
			return rating[1]
		end
	end
	return 1
end

--- The ride in words, for the log.
function rideRating.describe(rating)
	local penalty = rideRating.penalty(rating)
	return string.format(
		"%d jolts, %d times speeding, %d damage, %d %% of the pay, %d stars",
		rating.jolts,
		rating.speeding,
		rating.damage,
		math.floor((1 - penalty) * 100 + 0.5),
		rideRating.starsFor(penalty)
	)
end

--== Hooks =====================================================================

function rideRating.onExtensionLoaded()
	util = extensions.careerConvoy_util
	seats = extensions.careerConvoy_seats
end

rideRating.onInit = function()
	setExtensionUnloadMode(rideRating, "manual")
end

return rideRating
