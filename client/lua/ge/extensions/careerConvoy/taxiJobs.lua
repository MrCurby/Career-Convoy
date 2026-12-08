-- Career-Convoy :: taxi jobs: passengers at the roadside, driven to a place on the map
--
-- A job type of the Jobs app (jobs.lua: the shared list, taking, giving up, the pay). This file
-- brings what a taxi job is about:
--   making one up (generate), by tier (TIERS: the higher, the longer the ride and the better paid;
--   flatter than towing: a ride is easier than a tow, and a smooth one earns a tip)
--     a pickup    beside a normal road (jobs.randomRoadside), far from every vehicle
--     a place     by STREET_SHARE a street: another place beside a road (jobs.randomRoadside) as
--                 far away as the tier says in a straight line, named after a facility within
--                 NEAR_PLACE m ("Near Belasco Auto"), else "Street in town" / "Country road"; else
--                 (or no such street found) a facility of the map (garage, dealership, gas
--                 station, ...: jobs.facilityPlaces, the middle of its doors), as far away as the
--                 tier says (jobs.pickDestination: the nearest fit if none is)
--     the town    the pickup is in town (jobs.inTown) by TOWN_START, the place by TOWN_END, each on
--                 its own: most rides touch the town, every mix stays possible (in town, out of
--                 town, into it, past it). None that fits there (a map without a town, a long ride
--                 from a small one): anywhere
--     a VIP       by the tier's VIP share: pays PAY_VIP times more, jolts and speeding cost twice as much
--     passengers  1..5, at random by the tier's chances (PASSENGERS): a higher tier (unlocked by a
--                 higher level) makes a group more likely, but a ride for one stays common
--     the pay     (PAY_BASE + PAY_PER_KM per km of the ride (jobs.roadLength)) x the tier's pay,
--                 x PAY_VIP for a VIP, + PAY_PER_PASSENGER for every passenger after the first
--                 (a group needs a bigger car), x client.jobPay
--     job.data = {vip, passengers, face (x, y: the way the passengers look, towards the road)};
--     job.title = "Passenger" or "VIP"; a group has a tag ("3 people")
--   doing it
--     1. the route leads to the passengers: the game's figure (PASSENGER_SHAPE, a static mesh only
--        this client sees) for each, side by side at the roadside, facing the road, with a yellow
--        marker above; stopping in a vehicle of your own (not on foot) within PICKUP_RADIUS m of them for
--        BOARD_STILL s: they get in, if it has a seat for each (seatsIn; else "Too few seats").
--        That vehicle is the taxi. The figures go; dummies sit in the taxi instead: the game's
--        seat occupants (gameplay_seatOccupants.setDummyOccupant, PASSENGER_WEIGHT kg each),
--        spread evenly over the rear seats (spreadSeats), the front passenger seat only when the
--        rear is full. A vehicle without such seats (older or mod vehicles) can't be counted: they
--        get in unseen; the ride is the same. Every SEAT_CHECK s the dummies are seated again if
--        the game took one out (the taxi rebuilt in the garage)
--     2. the route leads to the place. A smooth ride pays all: every jolt (the taxi's speed on
--        the ground or up/down changes faster than JOLT_ACCEL m/s^2, measured over JOLT_WINDOW s
--        so bumps and curbs don't count; turning doesn't count either: hard braking, a crash, a
--        hard landing; at most one per JOLT_GAP s) costs JOLT_COST of the pay. Speeding (on a road,
--        faster than its speed limit x speedLimit.TOLERANCE): after COMPLAIN_AFTER s the passengers
--        complain ("Slow down, please!", free); still too fast after SPEEDING_FOR s it costs
--        SPEEDING_COST ("Too fast! Less pay."); staying too fast, they complain and it costs again
--        every SPEEDING_AGAIN s. New damage to the taxi up to PENALTY_MAX (DAMAGE_FOR_MAX damage points cost
--        all of it), a reset (R) PENALTY_MAX; all together at most PENALTY_MAX. The speed limit
--        comes from speedLimit.lua (the sign shows it); a road without one has no limit. The taxi
--        gone (deleted): the passenger waits at the pickup again
--        The passenger rates the ride: 1..5 stars by what it has cost so far (STARS), shown live in
--        the Jobs app with the pay as it is now
--     3. you in the taxi, standing still in the drop-off zone (DROP_RADIUS m around the place's
--        doors) for DROP_STILL s: the dummies get out, handed over (jobs.handOver), with a tip for
--        4 or 5 stars (TIPS)
--   No vehicle is spawned. When the job ends (stop), the figures and the dummies go.
--   Calls: with "On duty" on (the switch on the taxi page of the Jobs app; off on every join and
--   when the Jobs app is removed), the nearest open ride within CALL_RANGE m rings the phone
--   (phone.ring) while you sit in a vehicle of your own (not on foot, not in another player's you
--   watch) with a seat for each of its passengers (a vehicle that can't be counted: rides for one
--   only), own the Taxi License and have no job; the call says how many they are ("3 people to
--   …"). The Jobs app lists every ride, whatever you drive. "Accept" takes it. Not nagging: after a
--   call that wasn't taken the next one waits CALL_PAUSE s (and that ride doesn't call again), after
--   a ride CALL_AFTER_RIDE s; MISSED_MAX calls missed in a row put you off duty. A call whose ride
--   someone else took hangs up.

local taxiJobs = {}

local util, jobs

local FAR_FROM_VEHICLES = 300 -- m: a new job is never made up closer to any vehicle
local PLACE_TRIES = 40
local PICKUP_RADIUS = 10 -- m around the passenger
local BOARD_STILL = 2 -- s standing still next to them: they get in
local DROP_RADIUS = 12 -- m around the middle of the place's doors
local DROP_STILL = 2 -- s standing still in the drop-off zone
local STOP_SPEED = 0.5 -- m/s: slower counts as standing still
local JOLT_ACCEL = 9 -- m/s^2: the taxi's speed changing faster than this is a jolt (about a full stop)
local JOLT_WINDOW = 0.5 -- s: the change is measured over this long (not every frame: bumps don't count)
local JOLT_GAP = 2 -- s: at most one jolt in this time (one hard stop counts once)
local JOLT_COST = 0.05 -- share of the pay a jolt costs (twice that for a VIP)
local COMPLAIN_AFTER = 2 -- s of speeding before the passengers complain (free)
local SPEEDING_FOR = 7 -- s of speeding before it costs (5 s after they complained)
local SPEEDING_AGAIN = 10 -- s more of speeding until they complain and it costs again
local SPEEDING_COST = 0.05 -- share of the pay speeding costs each time (twice that for a VIP)
local PENALTY_MAX = 0.5 -- share of the pay a bumpy ride can cost at most
local DAMAGE_FOR_MAX = 40000 -- damage points (beamstate.damage) that cost PENALTY_MAX
local PAY_BASE, PAY_PER_KM = 60, 80
local PAY_VIP = 1.5
local PAY_PER_PASSENGER = 0.15 -- share of the pay on top for every passenger after the first
-- the stars: the most a ride may have cost (share of the pay) for each rating, the best first
local STARS = { { 5, 0.01 }, { 4, 0.1 }, { 3, 0.2 }, { 2, 0.35 } } -- else 1 star
-- the tip by stars, as a share of the pay; a VIP tips more
local TIPS = { [5] = 0.15, [4] = 0.05 }
local TIPS_VIP = { [5] = 0.25, [4] = 0.1 }
local MARKER_COLOR = { 1, 0.82, 0.1 } -- taxi yellow
local PASSENGER_SHAPE = "/vehicles/simple_traffic/traffic_character.dae" -- the game's figure: body and head
local PASSENGER_WEIGHT = 89 -- kg: a dummy in the taxi (the game's own default for a seat occupant)
local SEAT_CHECK = 2 -- s between two looks whether the dummies still sit in the taxi
local FIGURE_GAP = 0.8 -- m between two passengers waiting side by side
local MAX_PASSENGERS = 5
local TOWN_START = 0.6 -- share of rides that start in town
local TOWN_END = 0.75 -- share of rides that end in town (on its own: 90 % touch the town)
local STREET_SHARE = 0.75 -- share of rides to a street instead of a facility
local STREET_TRIES = 20 -- places beside a road tried for a street at the right distance
local NEAR_PLACE = 400 -- m: a street this close to a facility is named after it
-- the chances of 1, 2, 3, 4, 5 passengers by tier
local PASSENGERS = {
	{ 0.8, 0.2 },
	{ 0.55, 0.3, 0.15 },
	{ 0.4, 0.3, 0.15, 0.1, 0.05 },
	{ 0.3, 0.25, 0.2, 0.15, 0.1 },
}
local CALL_CHECK = 2 -- s between two looks for a ride to call about
local CALL_RANGE = 2000 -- m (straight line): rides closer than this call
local CALL_FIRST = 3 -- s after going on duty before the first call
local CALL_PAUSE = 45 -- s after a call that wasn't taken before the next one
local CALL_AFTER_RIDE = 20 -- s after a ride before the next call
local MISSED_MAX = 2 -- calls missed in a row: off duty
-- the tiers: how far to the place (m), how often a VIP, the pay
local TIERS = {
	{ destMin = 600, destMax = 2000, vip = 0, pay = 1 },
	{ destMin = 1200, destMax = 3500, vip = 0.15, pay = 1.15 },
	{ destMin = 2000, destMax = 5000, vip = 0.3, pay = 1.3 },
	{ destMin = 3000, destMax = 7000, vip = 0.5, pay = 1.5 },
}

taxiJobs.id = "taxi"
taxiJobs.name = "Taxi"
taxiJobs.icon = "taxi"
taxiJobs.branch = "commercial"
taxiJobs.deduction = "Rough ride"
taxiJobs.bonus = "Smooth ride bonus"
taxiJobs.steps = { "Pick up", "Drive", "Paid" }

local clock = 0
local onDuty = false
local calling = nil -- the ride that rings the phone: its job id
local nextCallAt, sinceCallCheck = 0, 0
local missed = 0 -- calls missed in a row
local declined = {} -- job ids that called and weren't taken: they don't call again

--== Making up a job =============================================================

local function tierOf(tier)
	return TIERS[math.max(1, math.min(#TIERS, tonumber(tier) or 1))]
end

--- The pay for a ride of `length` m at level 1 (a VIP, a group and a higher tier pay more).
function taxiJobs.payFor(length, vip, tier, passengers)
	local group = 1 + PAY_PER_PASSENGER * (math.max(1, tonumber(passengers) or 1) - 1)
	local pay = (PAY_BASE + PAY_PER_KM * length / 1000)
		* tierOf(tier).pay
		* (vip and PAY_VIP or 1)
		* group
		* jobs.payFactor()
	return jobs.roundTo(pay, 10)
end

--- How many passengers a ride of this tier has: 1..MAX_PASSENGERS, at random by PASSENGERS.
function taxiJobs.rollPassengers(tier)
	local chances = PASSENGERS[math.max(1, math.min(#PASSENGERS, tonumber(tier) or 1))]
	local roll = math.random()
	for passengers, chance in ipairs(chances) do
		roll = roll - chance
		if roll < 0 then
			return passengers
		end
	end
	return #chances
end

--- How many passengers a job has (1..MAX_PASSENGERS).
function taxiJobs.passengersOf(job)
	local passengers = type(job) == "table" and type(job.data) == "table" and tonumber(job.data.passengers)
	return math.max(1, math.min(MAX_PASSENGERS, math.floor(passengers or 1)))
end

-- A street as the place to go: beside a road, in town or not (inTown), between `minimum` and `maximum` m from
-- `from` in a straight line: {name, position} or nil (none found).
local function streetEnd(from, inTown, minimum, maximum, places)
	for _ = 1, STREET_TRIES do
		local spot = jobs.randomRoadside(inTown)
		local distance = spot and jobs.distance2D(spot.position, from)
		if distance and distance >= minimum and distance <= maximum then
			local near, nearDistance = nil, NEAR_PLACE
			for _, place in ipairs(places) do
				local placeDistance = jobs.distance2D(place.position, spot.position)
				if placeDistance <= nearDistance then
					near, nearDistance = place, placeDistance
				end
			end
			local name = near and ("Near " .. near.name)
				or (jobs.inTown(spot.position) and "Street in town" or "Country road")
			return { name = name, position = spot.position }
		end
	end
	return nil
end

-- A taxi job from this roadside spot to `destination`.
local function rideOf(spot, destination, tier)
	local tierSettings = tierOf(tier)
	local length = jobs.roadLength(spot.position, destination.position)
	local vip = math.random() < tierSettings.vip
	local passengers = taxiJobs.rollPassengers(tier)
	-- spot.direction runs along the road; the road is to the left of it
	local face = spot.direction
		and { x = jobs.roundTo(-spot.direction.y, 0.01), y = jobs.roundTo(spot.direction.x, 0.01) }
	return {
		title = vip and "VIP" or "Passenger",
		position = spot.position,
		destination = destination,
		length = length,
		pay = taxiJobs.payFor(length, vip, tier, passengers),
		data = { vip = vip, passengers = passengers, face = face },
	}
end

--- Makes up a taxi job of a tier on this map, or returns nil and why not. The ride's length comes
--- first: a place to go as far away as the tier says, if there is one; then a street rather than a
--- facility (STREET_SHARE) and in town or not (TOWN_END), as rolled. A spot with no place to go at
--- the right distance: another spot; none at all (a small map): the nearest place from the first.
function taxiJobs.generate(tier)
	local tierSettings = tierOf(tier)
	local places = jobs.facilityPlaces()
	-- in town or not: only on a map with a town (else nil: anywhere)
	local startInTown, endInTown = nil, nil
	if jobs.hasTown() then
		startInTown, endInTown = math.random() < TOWN_START, math.random() < TOWN_END
	end
	local toStreet = #places == 0 or math.random() < STREET_SHARE
	local ends = {}
	for _, place in ipairs(places) do
		if endInTown == nil or jobs.inTown(place.position) == endInTown then
			table.insert(ends, place)
		end
	end
	local function facility(from, list)
		local pick = jobs.pickDestination(list, from, tierSettings.destMin, tierSettings.destMax)
		return pick
			and pick.distance >= tierSettings.destMin
			and pick.distance <= tierSettings.destMax
			and { name = pick.place.name, position = pick.place.position }
	end
	local function street(from, inTown)
		return streetEnd(from, inTown, tierSettings.destMin, tierSettings.destMax, places)
	end
	local fallback = nil
	for _ = 1, PLACE_TRIES do
		local spot, why = jobs.randomRoadside(startInTown)
		if why then
			return nil, why
		end
		if spot and jobs.farFromVehicles(spot.position, FAR_FROM_VEHICLES) then
			local from = spot.position
			local destination
			if toStreet then
				destination = street(from, endInTown)
					or facility(from, ends)
					or street(from, nil)
					or facility(from, places)
			else
				destination = facility(from, ends)
					or street(from, endInTown)
					or facility(from, places)
					or street(from, nil)
			end
			if destination then
				return rideOf(spot, destination, tier)
			end
			local nearest = not fallback
				and jobs.pickDestination(places, from, tierSettings.destMin, tierSettings.destMax)
			if nearest then
				fallback = rideOf(spot, { name = nearest.place.name, position = nearest.place.position }, tier)
			end
		end
	end
	if fallback then
		return fallback
	end
	return nil, #places == 0 and "no places to go on this map" or "no free place found"
end

--- The labels of a taxi job in the Jobs app.
function taxiJobs.tags(job)
	local tags = {}
	if type(job.data) == "table" and job.data.vip == true then
		table.insert(tags, { text = "VIP", kind = "vip" })
	end
	local passengers = taxiJobs.passengersOf(job)
	if passengers > 1 then
		table.insert(tags, { text = passengers .. " people", kind = "group" })
	end
	return tags
end

--== Doing it ======================================================================

local function isVip(activeJob)
	return type(activeJob.job.data) == "table" and activeJob.job.data.vip == true
end

-- The vehicle you sit in and its id, if it is yours; else nil (on foot, none, or another player's
-- vehicle you watch).
local function myVehicle()
	local id = be:getPlayerVehicleID(0)
	local vehicle = id and id >= 0 and be:getObjectByID(id)
	if not vehicle or util.modelOf(vehicle) == "unicycle" or not util.isOwnVehicle(id) then
		return nil
	end
	return vehicle, id
end

-- The damage of a vehicle so far (the game's map of objects: beamstate.damage), or nil.
local function damageOf(id)
	local ok, damage = pcall(function()
		return map.objects[id].damage
	end)
	return ok and tonumber(damage) or nil
end

-- The share of the pay the ride has cost so far (0..PENALTY_MAX).
function taxiJobs.penalty(activeJob)
	if activeJob.rough then
		return PENALTY_MAX
	end
	local share = ((activeJob.jolts or 0) * JOLT_COST + (activeJob.speeding or 0) * SPEEDING_COST)
		* (isVip(activeJob) and 2 or 1)
	local damage = damageOf(activeJob.taxiId)
	if damage and activeJob.damageStart then
		share = share + math.max(0, damage - activeJob.damageStart) / DAMAGE_FOR_MAX * PENALTY_MAX
	end
	return math.min(PENALTY_MAX, share)
end

--- The passenger's rating (1..5 stars) of a ride that has cost this share of the pay.
function taxiJobs.starsFor(penalty)
	for _, rating in ipairs(STARS) do
		if penalty <= rating[2] then
			return rating[1]
		end
	end
	return 1
end

--- The tip (a share of the pay) for this many stars.
function taxiJobs.tipFor(stars, vip)
	return (vip and TIPS_VIP or TIPS)[stars] or 0
end

-- The passengers at the roadside: the game's figure for each, side by side along the road,
-- facing it (job.data.face).
local function showFigures(activeJob)
	if activeJob.figures or type(createObject) ~= "function" then
		return
	end
	local position = util.plainVector(activeJob.job.position)
	if not position then
		return
	end
	activeJob.figures = {}
	local face = type(activeJob.job.data) == "table" and util.plainVector(activeJob.job.data.face)
	local rotation = { x = 0, y = 0, z = 0, w = 1 }
	if face and type(quatFromDir) == "function" then
		rotation = quatFromDir(vec3(face.x, face.y, 0), vec3(0, 0, 1))
	end
	local along = face and { x = face.y, y = -face.x } or { x = 1, y = 0 }
	local passengers = taxiJobs.passengersOf(activeJob.job)
	for index = 1, passengers do
		local offset = (index - (passengers + 1) / 2) * FIGURE_GAP
		local ok, errorMessage = pcall(function()
			local figure = createObject("TSStatic")
			figure.shapeName = PASSENGER_SHAPE
			figure:setPosRot(
				position.x + along.x * offset,
				position.y + along.y * offset,
				position.z,
				rotation.x,
				rotation.y,
				rotation.z,
				rotation.w
			)
			figure:registerObject("")
			table.insert(activeJob.figures, figure)
		end)
		if not ok then
			util.log("W", "jobs", "could not place a passenger: " .. tostring(errorMessage))
		end
	end
end

local function hideFigures(activeJob)
	for _, figure in ipairs(activeJob.figures or {}) do
		pcall(function()
			figure:delete()
		end)
	end
	activeJob.figures = nil
end

-- The game's seat occupants (newer game versions), or nil.
local function seatSystem()
	local seatOccupants = util.extension("gameplay_seatOccupants")
	return seatOccupants
			and type(seatOccupants.getSeats) == "function"
			and type(seatOccupants.setDummyOccupant) == "function"
			and seatOccupants
		or nil
end

-- The seats of a vehicle (gameplay_seatOccupants.getSeats), {} without them.
local function seatsOf(seatOccupants, id)
	local ok, seats = pcall(seatOccupants.getSeats, id)
	return ok and type(seats) == "table" and seats or {}
end

-- The seats of a vehicle passengers can take: not the driver's, not taken. The rear ones and the
-- front ones, each in the game's order (by name).
local function freeSeats(seatOccupants, id)
	local rear, front = {}, {}
	for _, seat in ipairs(seatsOf(seatOccupants, id)) do
		local seatId = seat.seatId
		if type(seatId) == "string" and not seat.isDriver and not seat.occupied then
			table.insert(seatId:sub(1, 1) == "F" and front or rear, seatId)
		end
	end
	return rear, front
end

--- How many passengers vehicle `id` has seats for, or nil when the game can't tell (no seat
--- occupants in this game version, or none in this vehicle).
function taxiJobs.seatsIn(id)
	local seatOccupants = seatSystem()
	if not seatOccupants or not id or #seatsOf(seatOccupants, id) == 0 then
		return nil
	end
	local rear, front = freeSeats(seatOccupants, id)
	return #rear + #front
end

--- Where `passengers` passengers sit: spread evenly over the rear seats (two of three: the outer ones; one of
--- two: the second), the front seats only for those the rear has no room for.
function taxiJobs.spreadSeats(rear, front, passengers)
	local out = {}
	if passengers >= #rear then
		for _, seatId in ipairs(rear) do
			table.insert(out, seatId)
		end
		for index = 1, math.min(passengers - #rear, #front) do
			table.insert(out, front[index])
		end
		return out
	end
	for index = 1, passengers do
		table.insert(out, rear[math.floor((index - 0.5) * #rear / passengers) + 1])
	end
	return out
end

-- The dummies get out of the taxi.
local function unseatPassengers(activeJob)
	local seatOccupants = seatSystem()
	for _, seatId in ipairs(activeJob.seats or {}) do
		if seatOccupants and activeJob.taxiId then
			pcall(seatOccupants.clearDummyOccupant, activeJob.taxiId, seatId)
		end
	end
	activeJob.seats = nil
end

-- The dummies sit in the taxi: nothing to do while all of them are still on their seats; else
-- they all sit down again (spreadSeats). Seats there's no room for: those passengers ride unseen.
local function seatPassengers(activeJob)
	local seatOccupants = seatSystem()
	if not seatOccupants or not activeJob.taxiId then
		return
	end
	if activeJob.seats then
		local dummies = {}
		for _, seat in ipairs(seatsOf(seatOccupants, activeJob.taxiId)) do
			if seat.seatId ~= nil then
				dummies[seat.seatId] = seat.occupantType == "dummy"
			end
		end
		local all = true
		for _, seatId in ipairs(activeJob.seats) do
			all = all and dummies[seatId] == true
		end
		if all then
			return
		end
	end
	unseatPassengers(activeJob)
	activeJob.seats = {}
	local rear, front = freeSeats(seatOccupants, activeJob.taxiId)
	for _, seatId in ipairs(taxiJobs.spreadSeats(rear, front, taxiJobs.passengersOf(activeJob.job))) do
		local ok, seated = pcall(seatOccupants.setDummyOccupant, activeJob.taxiId, seatId, PASSENGER_WEIGHT)
		if ok and seated == true then
			table.insert(activeJob.seats, seatId)
		end
	end
end

-- The passenger gets into this vehicle: it is the taxi now.
local function board(activeJob, id)
	activeJob.phase, activeJob.stillFor = "toDestination", 0
	activeJob.taxiId, activeJob.damageStart = id, damageOf(id)
	activeJob.jolts, activeJob.joltAt, activeJob.lastVel, activeJob.velFor, activeJob.rough =
		0, -math.huge, nil, 0, false
	activeJob.speeding, activeJob.speedingFor = 0, 0
	hideFigures(activeJob)
	activeJob.seats, activeJob.seatCheck = nil, 0
	seatPassengers(activeJob)
	local who = taxiJobs.passengersOf(activeJob.job) > 1 and "Passengers" or "Passenger"
	util.toast("info", who .. " in: drive to " .. activeJob.job.destination.name, 6)
end

-- Speeding: faster than the road's speed limit x speedLimit.TOLERANCE. The passengers complain
-- after COMPLAIN_AFTER s; after SPEEDING_FOR s it costs. Staying too fast: both again every
-- SPEEDING_AGAIN s (speedingFor goes back by that much, so it passes COMPLAIN_AFTER again).
local function watchSpeed(activeJob, taxi, seconds)
	local position = util.plainVector(taxi:getPosition())
	local roads = util.extension("careerConvoy_speedLimit")
	local limit = position and roads and roads.limitAt(position)
	if not limit or jobs.speedOf(taxi) <= limit * roads.TOLERANCE then
		activeJob.speedingFor = 0
		return
	end
	local before = activeJob.speedingFor
	activeJob.speedingFor = before + seconds
	if before < COMPLAIN_AFTER and activeJob.speedingFor >= COMPLAIN_AFTER and activeJob.speedingFor < SPEEDING_FOR then
		util.toast("warning", "Slow down, please!", 3)
	end
	if activeJob.speedingFor >= SPEEDING_FOR then
		activeJob.speeding, activeJob.speedingFor = activeJob.speeding + 1, activeJob.speedingFor - SPEEDING_AGAIN
		util.toast("warning", "Too fast! Less pay.", 3)
	end
end

-- A jolt: the taxi's speed on the ground (not its direction: a tight turn is fine) or up/down
-- changed faster than JOLT_ACCEL over the last JOLT_WINDOW s.
local function watchJolts(activeJob, taxi, seconds)
	local velocity = type(taxi.getVelocity) == "function" and util.plainVector(taxi:getVelocity())
	if not velocity then
		return
	end
	local last = activeJob.lastVel
	if not last then
		activeJob.lastVel, activeJob.velFor = velocity, 0
		return
	end
	activeJob.velFor = (activeJob.velFor or 0) + seconds
	if activeJob.velFor < JOLT_WINDOW then
		return
	end
	local span = activeJob.velFor
	activeJob.lastVel, activeJob.velFor = velocity, 0
	local ground = math.abs(
		math.sqrt(velocity.x * velocity.x + velocity.y * velocity.y) - math.sqrt(last.x * last.x + last.y * last.y)
	)
	local change = math.max(ground, math.abs(velocity.z - last.z))
	if change / span > JOLT_ACCEL and clock - activeJob.joltAt >= JOLT_GAP then
		activeJob.jolts, activeJob.joltAt = activeJob.jolts + 1, clock
		util.toast("warning", "Drive smoother!", 3)
	end
end

function taxiJobs.start(activeJob)
	activeJob.phase, activeJob.stillFor = "toPassenger", 0
	showFigures(activeJob)
	util.toast("info", "Route set: pick up the passenger", 6)
end

function taxiJobs.step(activeJob, seconds)
	local job = activeJob.job
	local vehicle, id = myVehicle()
	if activeJob.phase == "toPassenger" then
		showFigures(activeJob)
		local position = vehicle and util.plainVector(vehicle:getPosition())
		local near = position
			and jobs.distance2D(position, job.position) <= PICKUP_RADIUS
			and jobs.speedOf(vehicle) <= STOP_SPEED
		local seats = near and taxiJobs.seatsIn(id)
		activeJob.tooFewSeats = near and seats and seats < taxiJobs.passengersOf(job) or false
		activeJob.stillFor = near and not activeJob.tooFewSeats and activeJob.stillFor + seconds or 0
		if activeJob.stillFor >= BOARD_STILL then
			board(activeJob, id)
		end
		return
	end
	local taxi = activeJob.taxiId and be:getObjectByID(activeJob.taxiId)
	if not taxi then
		util.log("W", "jobs", "the taxi of job " .. tostring(job.id) .. " is gone")
		util.toast("warning", "Taxi gone – pick them up again", 6)
		activeJob.phase, activeJob.taxiId, activeJob.seats, activeJob.stillFor = "toPassenger", nil, nil, 0
		showFigures(activeJob)
		return
	end
	activeJob.seatCheck = (activeJob.seatCheck or 0) + seconds
	if activeJob.seatCheck >= SEAT_CHECK then
		activeJob.seatCheck = 0
		seatPassengers(activeJob)
	end
	watchJolts(activeJob, taxi, seconds)
	watchSpeed(activeJob, taxi, seconds)
	local position = util.plainVector(taxi:getPosition())
	local inZone = id == activeJob.taxiId
		and position
		and jobs.distance2D(position, job.destination.position) <= DROP_RADIUS
		and jobs.speedOf(taxi) <= STOP_SPEED
	activeJob.stillFor = inZone and activeJob.stillFor + seconds or 0
	if activeJob.stillFor >= DROP_STILL then
		local penalty = taxiJobs.penalty(activeJob)
		util.log(
			"I",
			"jobs",
			string.format(
				"job %s done: %d jolts, %d times speeding, damage %s -> %s, %d %% of the pay, %d stars",
				tostring(job.id),
				activeJob.jolts,
				activeJob.speeding,
				tostring(activeJob.damageStart),
				tostring(damageOf(activeJob.taxiId)),
				math.floor((1 - penalty) * 100 + 0.5),
				taxiJobs.starsFor(penalty)
			)
		)
		local stars = taxiJobs.starsFor(penalty)
		unseatPassengers(activeJob)
		jobs.handOver(activeJob, 1 - penalty, taxiJobs.tipFor(stars, isVip(activeJob)))
	end
end

function taxiJobs.status(activeJob)
	local inZone = (activeJob.stillFor or 0) > 0
	if activeJob.phase == "toDestination" then
		local taxi = activeJob.taxiId and be:getObjectByID(activeJob.taxiId)
		local taxiPos = taxi and util.plainVector(taxi:getPosition()) or nil
		local _, id = myVehicle()
		local penalty = taxiJobs.penalty(activeJob)
		if taxiPos and id ~= activeJob.taxiId then
			return {
				step = 1,
				target = taxiPos,
				text = "back to your taxi",
				short = "Back to your taxi",
				share = 1 - penalty,
				stars = taxiJobs.starsFor(penalty),
			}
		end
		return {
			step = 1,
			target = activeJob.job.destination.position,
			from = taxiPos,
			inZone = inZone,
			share = 1 - penalty,
			stars = taxiJobs.starsFor(penalty),
			text = inZone and "In the ring – wait" or ("to " .. activeJob.job.destination.name),
			short = inZone and "In the ring – wait" or ("Drive to " .. activeJob.job.destination.name),
			hint = "No bumps, no speeding.",
		}
	end
	local whom = taxiJobs.passengersOf(activeJob.job) > 1 and "passengers" or "passenger"
	local hint = "Pick them up in a car."
	if activeJob.tooFewSeats then
		hint = "Too few seats. Take a bigger car."
	elseif myVehicle() then
		hint = "Stop next to them."
	end
	return {
		step = 0,
		target = activeJob.job.position,
		inZone = inZone,
		text = inZone and "Wait – they get in" or ("to the " .. whom),
		short = inZone and "Wait – they get in" or ("Pick up the " .. whom),
		hint = hint,
	}
end

function taxiJobs.stop(activeJob)
	hideFigures(activeJob)
	unseatPassengers(activeJob)
	nextCallAt = math.max(nextCallAt, clock + CALL_AFTER_RIDE)
end

-- a reset (R) of the taxi during the ride: a rough ride
function taxiJobs.vehicleReset(activeJob, id)
	if activeJob.phase == "toDestination" and id == activeJob.taxiId and not activeJob.rough then
		activeJob.rough = true
		util.toast("warning", "Rough ride – less pay", 4)
	end
end

function taxiJobs.draw(activeJob)
	if activeJob.phase == "toPassenger" then
		jobs.drawMarker(activeJob.job.position, MARKER_COLOR)
	else
		local waitLeft = (activeJob.stillFor or 0) > 0 and DROP_STILL - activeJob.stillFor or nil
		jobs.drawDropOff(activeJob.job.destination.position, DROP_RADIUS, activeJob.job.destination.name, waitLeft)
	end
end

--== Calls (on duty) ================================================================

local function callId(jobId)
	return "taxi-" .. tostring(jobId)
end

function taxiJobs.isOnDuty()
	return onDuty
end

--- The "On duty" switch: while on, rides nearby call you.
function taxiJobs.setOnDuty(on)
	if on == onDuty then
		return
	end
	onDuty, missed = on, 0
	if on then
		nextCallAt = clock + CALL_FIRST
		util.toast("info", "On duty: rides will call you", 4)
	else
		local phone = util.extension("careerConvoy_phone")
		if calling and phone then
			phone.hangUp(callId(calling))
		end
		calling = nil
		util.toast("info", "Off duty", 3)
	end
end

local function distanceText(meters)
	return meters < 1000 and string.format("%d m", math.floor(meters / 10 + 0.5) * 10)
		or string.format("%.1f km", meters / 1000)
end

-- The nearest ride you could take now that hasn't called before, within CALL_RANGE m, with no
-- more passengers than `seats` (nil: the vehicle can't be counted – rides for one only), or nil.
local function rideToCall(me, seats)
	local best, bestDistance = nil, CALL_RANGE
	for _, job in ipairs(jobs.openJobsOf(taxiJobs.id)) do
		local jobPosition = type(job.position) == "table" and util.plainVector(job.position)
		local distance = jobPosition and jobs.distance2D(me, jobPosition)
		if
			distance
			and distance <= bestDistance
			and not declined[job.id]
			and taxiJobs.passengersOf(job) <= (seats or 1)
		then
			best, bestDistance = job, distance
		end
	end
	return best, bestDistance
end

-- How a call ended: taken, declined or missed.
local function answered(job, accepted, wasMissed)
	calling = nil
	if accepted then
		missed = 0
		jobs.uiTake(job.id)
		return
	end
	declined[job.id] = true
	nextCallAt = clock + CALL_PAUSE
	missed = wasMissed and missed + 1 or 0
	if missed >= MISSED_MAX then
		onDuty, missed = false, 0
		util.toast("warning", "Off duty: calls missed", 5)
		jobs.refreshApp()
	end
end

-- A look for a ride to call about (every CALL_CHECK s while on duty).
local function checkCalls()
	local phone = util.extension("careerConvoy_phone")
	if calling then
		-- the ride is gone (someone else took it), or you took a job yourself: hang up
		local stillOpen = false
		for _, job in ipairs(jobs.openJobsOf(taxiJobs.id)) do
			stillOpen = stillOpen or job.id == calling
		end
		if not stillOpen or jobs.getActive() then
			phone.hangUp(callId(calling))
			calling = nil
			nextCallAt = clock + CALL_CHECK
		end
		return
	end
	local licenses = util.extension("careerConvoy_licenses")
	if clock < nextCallAt or jobs.getActive() or not util.careerActive() or not (licenses and licenses.has("taxi")) then
		return
	end
	local vehicle, id = myVehicle()
	local me = vehicle and util.plainVector(vehicle:getPosition())
	if not me then
		return
	end
	local job, distance = rideToCall(me, taxiJobs.seatsIn(id))
	if not job then
		return
	end
	local passengers = taxiJobs.passengersOf(job)
	local destination = tostring(job.destination and job.destination.name or "?")
	local rang = phone
		and phone.ring({
			id = callId(job.id),
			title = "Ride request",
			text = (passengers > 1 and passengers .. " people" or "1 person") .. " to " .. destination,
			detail = distanceText(distance) .. " away · $" .. math.floor(tonumber(job.pay) or 0),
			icon = taxiJobs.icon,
			open = { app = "jobs", page = taxiJobs.id },
			onAnswer = function(accepted, wasMissed)
				answered(job, accepted, wasMissed)
			end,
		})
	if rang then
		calling = job.id
	end
end

--== Hooks =====================================================================

function taxiJobs.onUpdate(dtReal)
	local seconds = tonumber(dtReal) or 0
	clock = clock + seconds
	if not onDuty then
		return
	end
	sinceCallCheck = sinceCallCheck + seconds
	if sinceCallCheck >= CALL_CHECK then
		sinceCallCheck = 0
		local ok, errorMessage = pcall(checkCalls)
		if not ok then
			util.log("E", "jobs", "taxi call failed: " .. tostring(errorMessage))
		end
	end
end

function taxiJobs.onBeamMPServerLeave()
	onDuty, calling, missed, declined = false, nil, 0, {}
end

function taxiJobs.onExtensionLoaded()
	util = extensions.careerConvoy_util
	jobs = extensions.careerConvoy_jobs
	jobs.registerType(taxiJobs)
end

taxiJobs.onInit = function()
	setExtensionUnloadMode(taxiJobs, "manual")
end

return taxiJobs
