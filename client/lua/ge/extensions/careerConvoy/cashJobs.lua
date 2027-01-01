-- Career-Convoy :: cash transport jobs: cash picked up at several stops and driven to the vault
--
-- A job type of the Jobs app (jobs.lua: the shared list, taking, giving up, the pay). This file
-- brings what a cash transport is about:
--   making one up (generate), by tier (TIERS: the higher, the more stops and the better paid; each
--   level of this job type opens one tier, see the server's levels.lua)
--     the stops   the tier's stopsMin..stopsMax, picked at random from the map's fixed places
--                 (PLACES: the casino, the jewelry store) and its gas stations and dealerships
--                 (jobs.facilityPlaces: the middle of their doors), each at least STOP_GAP m from
--                 the others and from the vault, in the order that makes each next one the nearest
--     the vault   the map's vault (PLACES): every run ends there. A map without one has no cash jobs
--     the pay     at random between the tier's payMin and payMax, x client.jobPay; no level bonus
--     job.data = {stops = {{name, nameKey, position}, ...}}; job.position: the first stop,
--     job.destination: the vault; a tag says how many stops
--   doing it
--     1. the route leads to each stop in turn. There: park the van within PARK_RADIUS m of the
--        field (a ring on the ground, FIELD_RADIUS m), get out, walk into the field and press the
--        cash key (KEY, default F): the cash bag opens (a dialog of the menu window, welcome.lua).
--        Each bundle dragged into the bag puts BUNDLE $ into the van; CASH_PER_STOP $ finish the
--        stop. Every stop fills a bag of its own. The bag may be closed and opened again: what is
--        in it stays. The van: the vehicle of yours you sit in when you take the job (on foot: the
--        next one of yours you get into); a toast says to keep it. Walking into the field shows
--        one hint (press the key, or park the van closer)
--     2. after the last stop the route leads to the vault: there the bags (each with what is left
--        in it) are dragged into the vault, every one is delivered
--     3. handed over (jobs.handOver): nothing robbed – all of the pay and XP; some robbed – the pay
--        less a fine of FINE_SHARE of the robbed cash (at most FINE_MAX), the XP by the share
--        delivered; nothing delivered – no pay, a fine of FINE_MAX, no XP
--   Robbers: with ROBBERY_FROM $ or more on board, every ROBBERY_CHECK s a chance (ROBBERY_CHANCE_LOW
--   at ROBBERY_FROM .. ROBBERY_CHANCE_HIGH from ROBBERY_FULL $) that 1..ROBBERS_MAX robbers come, at
--   most ATTACKS_MAX times a run: ROBBER_MODEL cars spawned on a road ROBBER_SPAWN_MIN..ROBBER_SPAWN_MAX
--   m from the van, out of its sight where there is such a road, chasing it (the game's AI, mode
--   "chase"). The van standing still (slower than STILL_SPEED) for ROB_AFTER s with a robber within
--   ROB_RANGE m: ROB_AMOUNT $ are gone (out of the bag loaded last, the rest from the one before),
--   then again after the next ROB_AFTER s. They give up once the
--   van is more than GIVE_UP_DISTANCE m from all of them for GIVE_UP_AFTER s, or at the vault; then
--   each one drives off and goes as soon as you can't see it (or it is HIDE_DISTANCE m away). Every
--   robber goes when the job ends.
--   The run fails at once (handed over as in 3.) when all the cash on board is robbed, or when the
--   van is gone (deleted, stored) with cash on board: that cash is lost. The van gone before any
--   cash is on board: the job is given up (jobs.giveUp), no cost.
--   The robbers are cars of yours: BeamMP shows them to everyone, and they count towards the
--   server's car limit (MaxCars).

local cashJobs = {}

local util, jobs

cashJobs.KEY_ACTION = "careerConvoyCashBag"
cashJobs.KEY = "f"

-- the vault and the fixed stops per map (the other stops: its gas stations and dealerships)
local PLACES = {
	west_coast_usa = {
		vault = { name = "Vault", position = { x = -608.604, y = 445.239, z = 113.549 } },
		stops = {
			{ name = "Casino", position = { x = -501.367, y = 246.374, z = 102.440 } },
			{ name = "Jewelry Store", position = { x = -425.574, y = 353.856, z = 102.550 } },
		},
	},
}
local STOP_KINDS = { "gasStations", "dealerships" }
-- the tiers: how many stops, the pay at random between payMin and payMax
local TIERS = {
	{ stopsMin = 2, stopsMax = 3, payMin = 1500, payMax = 2000 },
	{ stopsMin = 3, stopsMax = 4, payMin = 2000, payMax = 3000 },
	{ stopsMin = 4, stopsMax = 6, payMin = 3000, payMax = 5000 },
}
local STOP_GAP = 100 -- m: stops at least this far from each other and from the vault
local CASH_PER_STOP = 20000 -- $ loaded at a stop
local BUNDLE = 1000 -- $ in one bundle of the cash bag
local FIELD_RADIUS = 2 -- m: the field you walk into
local PARK_RADIUS = 25 -- m: the van must stand this close to the field
local STILL_SPEED = 1 / 3.6 -- m/s (1 km/h): slower counts as standing still
local FINE_SHARE = 0.1 -- share of the robbed cash that is held back from the pay
local FINE_MAX = 5000 -- $: the most a run can cost (the server's levels.lua allows as much)
local ROBBERY_FROM = 40000 -- $ on board: from here robbers may come
local ROBBERY_FULL = 100000 -- $ on board: from here the chance is the highest
local ROBBERY_CHECK = 20 -- s between two rolls for robbers
local ROBBERY_CHANCE_LOW, ROBBERY_CHANCE_HIGH = 0.1, 0.3
local ATTACKS_MAX = 2 -- robbers come at most this often in one run
local ROBBERS_MAX = 2 -- cars in one attack
local ROBBER_MODEL = "roamer" -- the Gavril Roamer, an SUV
local ROBBER_AGGRESSION = 0.9 -- the game's AI aggression (0..1) of a robber
local CHASE_AGAIN = 2 -- s after the spawn the robber is told to chase once more
local ROBBER_SPAWN_MIN, ROBBER_SPAWN_MAX = 150, 300 -- m from the van
local ROBBER_SPAWN_TRIES = 30 -- road points tried for one out of the van's sight
local EYE_HEIGHT = 1.5 -- m above the ground the sight lines start and end
local ROB_RANGE = 5 -- m between a robber and the standing van
local ROB_AFTER = 10 -- s the van stands next to a robber before cash is taken
local ROB_AMOUNT = 10000 -- $ taken each time
local GIVE_UP_DISTANCE = 300 -- m between the van and every robber
local GIVE_UP_AFTER = 20 -- s that far away: they give up
local HIDE_DISTANCE = 500 -- m: a robber that gave up goes at this distance even in sight
local BAG = "cashBag" -- the bag's dialog kind
local FIELD_COLOR = { 0.2, 0.85, 0.4 } -- money green

cashJobs.id = "cash"
cashJobs.name = "Cash transport"
cashJobs.icon = "cash"
cashJobs.branch = "commercial"
cashJobs.deduction = "Robbed"
cashJobs.steps = { "Pick up", "Vault", "Paid" }

local keyRegistered = false

--== Making up a job =============================================================

local function mapPlaces()
	local level = type(getCurrentLevelIdentifier) == "function" and getCurrentLevelIdentifier() or nil
	return level and PLACES[level]
end

local function roundedPosition(position)
	return {
		x = jobs.roundTo(position.x, 0.01),
		y = jobs.roundTo(position.y, 0.01),
		z = jobs.roundTo(position.z, 0.01),
	}
end

-- Every place a stop may be at: the map's fixed stops and its gas stations and dealerships.
local function stopPlaces(places)
	local all = {}
	for _, place in ipairs(places.stops) do
		table.insert(all, place)
	end
	for _, kind in ipairs(STOP_KINDS) do
		for _, place in ipairs(jobs.facilityPlaces({ kind })) do
			table.insert(all, place)
		end
	end
	return all
end

-- Whether `position` is at least STOP_GAP m from each of `positions`.
local function apart(position, positions)
	for _, other in ipairs(positions) do
		if jobs.distance2D(position, other) < STOP_GAP then
			return false
		end
	end
	return true
end

-- `count` stops, picked at random (apart from each other and from the vault), each next one the
-- nearest of those left. Fewer when the map has too few.
local function pickStops(candidates, vault, count)
	local pool = {}
	for _, place in ipairs(candidates) do
		table.insert(pool, place)
	end
	local picked, taken = {}, { vault.position }
	while #picked < count and #pool > 0 do
		local place = table.remove(pool, math.random(#pool))
		if apart(place.position, taken) then
			table.insert(picked, place)
			table.insert(taken, place.position)
		end
	end
	local ordered = { table.remove(picked, 1) }
	while #picked > 0 do
		local last, nearest, nearestDistance = ordered[#ordered].position, 1, math.huge
		for index, place in ipairs(picked) do
			local distance = jobs.distance2D(last, place.position)
			if distance < nearestDistance then
				nearest, nearestDistance = index, distance
			end
		end
		table.insert(ordered, table.remove(picked, nearest))
	end
	return ordered
end

--- Makes up a cash transport of a tier on this map, or returns nil and why not.
function cashJobs.generate(tier)
	local places = mapPlaces()
	if not places then
		return nil, "no vault on this map"
	end
	local tierSettings = jobs.tierSettings(TIERS, tier)
	local stops = pickStops(
		stopPlaces(places),
		places.vault,
		math.random(tierSettings.stopsMin, tierSettings.stopsMax)
	)
	if #stops < tierSettings.stopsMin then
		return nil, "too few places for the stops"
	end
	local stopList, length = {}, 0
	for index, place in ipairs(stops) do
		table.insert(stopList, { name = place.name, nameKey = place.nameKey, position = roundedPosition(place.position) })
		local nextPosition = stops[index + 1] and stops[index + 1].position or places.vault.position
		length = length + jobs.roadLength(place.position, nextPosition)
	end
	local pay = tierSettings.payMin + math.random() * (tierSettings.payMax - tierSettings.payMin)
	return {
		title = "Cash run",
		position = stopList[1].position,
		destination = jobs.destinationAt(places.vault),
		length = length,
		pay = jobs.roundTo(pay * jobs.payFactor(), 10),
		data = { stops = stopList },
	}
end

local function stopsOf(job)
	return type(job.data) == "table" and type(job.data.stops) == "table" and job.data.stops or {}
end

--- The labels of a cash job in the Jobs app.
function cashJobs.tags(job)
	return { { text = #stopsOf(job) .. " stops", kind = "group" } }
end

--== Doing it ======================================================================

-- Where the run goes now: {name, position} of the stop or the vault.
local function currentPlace(activeJob)
	if activeJob.phase == "vault" then
		return { name = activeJob.job.destination.name, position = activeJob.job.destination.position }
	end
	-- made once per stop: jobs.lua sets the route again whenever the target is another table
	activeJob.stopPlaces = activeJob.stopPlaces or {}
	local place = activeJob.stopPlaces[activeJob.stop]
	if not place then
		local stop = stopsOf(activeJob.job)[activeJob.stop]
		place = { name = jobs.destinationName(stop), position = util.plainVector(stop.position) }
		activeJob.stopPlaces[activeJob.stop] = place
	end
	return place
end

local function vehiclePosition(id)
	local vehicle = id and be:getObjectByID(id)
	return vehicle and util.plainVector(vehicle:getPosition()), vehicle
end

-- Whether nothing blocks the sight from `from` to `to` (both {x, y, z}, on the ground).
local function inSight(from, to)
	local start = vec3(from.x, from.y, from.z + EYE_HEIGHT)
	local offset = vec3(to.x, to.y, to.z + EYE_HEIGHT) - start
	local length = offset:length()
	if length < 1 then
		return true
	end
	return util.castRay(start, offset / length, length) == nil
end

-- The cash on board is in bags, one per stop (activeJob.bags[stop], $); activeJob.cargo is their sum.
-- Cash goes into the bag of the stop where it is loaded.
local function putInBag(activeJob, stop, amount)
	activeJob.bags[stop] = (activeJob.bags[stop] or 0) + amount
	activeJob.cargo = activeJob.cargo + amount
end

-- Takes up to `amount` $ out of the bags, the last loaded first; returns what was taken.
local function takeFromBags(activeJob, amount)
	local taken = 0
	for stop = #activeJob.bags, 1, -1 do
		local fromThis = math.min(amount - taken, activeJob.bags[stop])
		activeJob.bags[stop], taken = activeJob.bags[stop] - fromThis, taken + fromThis
	end
	activeJob.cargo = activeJob.cargo - taken
	return taken
end

-- The bags with cash in them, the last loaded first: {{stop, amount}, ...}.
local function fullBags(activeJob)
	local list = {}
	for stop = #activeJob.bags, 1, -1 do
		if activeJob.bags[stop] > 0 then
			table.insert(list, { stop = stop, amount = activeJob.bags[stop] })
		end
	end
	return list
end

-- The cash lost so far (robbed), and the pay's share as it is now (with the fine).
local function lostAndShare(activeJob)
	local robbed = activeJob.loaded - activeJob.cargo - activeJob.delivered
	local pay = math.max(1, tonumber(activeJob.job.pay) or 1)
	return robbed, math.max(0, 1 - math.min(FINE_MAX, robbed * FINE_SHARE) / pay)
end

--== Robbers =====================================================================

local function robberCommand(robber, command)
	local vehicle = be:getObjectByID(robber.id)
	if vehicle and type(vehicle.queueLuaCommand) == "function" then
		vehicle:queueLuaCommand(command)
	end
end

-- The robber chases the van (the game's AI ignores a mode until the new car's wheels are there, so
-- it is told once more after CHASE_AGAIN s).
local function chase(robber, vanId)
	robberCommand(
		robber,
		string.format('ai.setTargetObjectID(%d) ai.setMode("chase") ai.setAggression(%.2f)', vanId, ROBBER_AGGRESSION)
	)
end

local function removeRobber(robber)
	local vehicle = be:getObjectByID(robber.id)
	if vehicle then
		pcall(function()
			vehicle:delete()
		end)
	end
end

local function removeRobbers(activeJob)
	for _, robber in ipairs(activeJob.robbers or {}) do
		removeRobber(robber)
	end
	activeJob.robbers = {}
end

-- A road point ROBBER_SPAWN_MIN..ROBBER_SPAWN_MAX m from the van, out of its sight if one is found.
local function robberSpawnPoint(vanPosition)
	local points = jobs.roadPointsBetween(vanPosition, ROBBER_SPAWN_MIN, ROBBER_SPAWN_MAX)
	if #points == 0 then
		return nil
	end
	for _ = 1, ROBBER_SPAWN_TRIES do
		local point = points[math.random(#points)]
		if not inSight(vanPosition, point) then
			return point
		end
	end
	return points[math.random(#points)]
end

local function spawnRobbers(activeJob, vanPosition)
	if not (core_vehicles and type(core_vehicles.spawnNewVehicle) == "function") then
		return
	end
	for _ = 1, math.random(1, ROBBERS_MAX) do
		local point = robberSpawnPoint(vanPosition)
		if point then
			local options = { pos = vec3(point.x, point.y, point.z + 0.5), autoEnterVehicle = false }
			if type(quatFromDir) == "function" then
				options.rot = quatFromDir(vec3(vanPosition.x - point.x, vanPosition.y - point.y, 0), vec3(0, 0, 1))
			end
			local ok, vehicle = pcall(core_vehicles.spawnNewVehicle, ROBBER_MODEL, options)
			if ok and vehicle then
				local robber = { id = vehicle:getID(), age = 0 }
				table.insert(activeJob.robbers, robber)
				chase(robber, activeJob.vanId)
			else
				util.log("E", "jobs", "could not spawn a robber: " .. tostring(vehicle))
			end
		end
	end
	if #activeJob.robbers > 0 then
		activeJob.attacks, activeJob.farFor, activeJob.robFor = activeJob.attacks + 1, 0, 0
		util.log("I", "jobs", string.format("job %s: %d robbers", tostring(activeJob.id), #activeJob.robbers))
		util.toast("warning", "Robbers! Keep moving.", 5)
	end
end

-- The robbers drive off; each one goes once you can't see it (watchRobbers).
local function robbersGiveUp(activeJob)
	local any = false
	for _, robber in ipairs(activeJob.robbers) do
		if not robber.gaveUp then
			robber.gaveUp, any = true, true
			robberCommand(robber, 'ai.setMode("flee")')
		end
	end
	if any then
		util.toast("info", "The robbers gave up", 4)
	end
end

-- The chance of robbers in the next roll, by the cash on board.
local function robberyChance(cargo)
	if cargo < ROBBERY_FROM then
		return 0
	end
	local share = math.min(1, (cargo - ROBBERY_FROM) / (ROBBERY_FULL - ROBBERY_FROM))
	return ROBBERY_CHANCE_LOW + (ROBBERY_CHANCE_HIGH - ROBBERY_CHANCE_LOW) * share
end

-- Every check: robbers that are gone are dropped, those that gave up go once out of sight; the
-- standing van loses cash to a robber next to it; the robbers give up far behind or at the vault;
-- new robbers may come.
local function watchRobbers(activeJob, seconds, vanPosition, van)
	local camera = util.myPosition()
	local chasing, nearest = {}, math.huge
	for index = #activeJob.robbers, 1, -1 do
		local robber = activeJob.robbers[index]
		local position = vehiclePosition(robber.id)
		if not position then
			table.remove(activeJob.robbers, index)
		elseif robber.gaveUp then
			local distance = camera and jobs.distance2D(camera, position) or math.huge
			if distance > HIDE_DISTANCE or not (camera and inSight(camera, position)) then
				removeRobber(robber)
				table.remove(activeJob.robbers, index)
			end
		elseif vanPosition then
			robber.age = robber.age + seconds
			if robber.age >= CHASE_AGAIN and not robber.toldAgain then
				robber.toldAgain = true
				chase(robber, activeJob.vanId)
			end
			table.insert(chasing, robber)
			nearest = math.min(nearest, util.distance(position, vanPosition))
		end
	end
	if #chasing == 0 then
		activeJob.robFor = 0
	else
		local robbing = util.speedOf(van) < STILL_SPEED and nearest <= ROB_RANGE and activeJob.cargo > 0
		activeJob.robFor = robbing and activeJob.robFor + seconds or 0
		if activeJob.robFor >= ROB_AFTER then
			local taken = takeFromBags(activeJob, ROB_AMOUNT)
			activeJob.robFor = 0
			util.toast("error", "Robbed! " .. util.dollars(-taken), 5)
		end
		activeJob.farFor = nearest > GIVE_UP_DISTANCE and activeJob.farFor + seconds or 0
		local atVault = activeJob.phase == "vault"
			and jobs.distance2D(vanPosition, activeJob.job.destination.position) <= PARK_RADIUS
		if activeJob.farFor >= GIVE_UP_AFTER or atVault or activeJob.cargo == 0 then
			robbersGiveUp(activeJob)
		end
		return
	end
	activeJob.sinceRoll = activeJob.sinceRoll + seconds
	if activeJob.sinceRoll < ROBBERY_CHECK or not vanPosition or activeJob.attacks >= ATTACKS_MAX then
		return
	end
	activeJob.sinceRoll = 0
	if math.random() < robberyChance(activeJob.cargo) then
		spawnRobbers(activeJob, vanPosition)
	end
end

--== The cash bag ===================================================================

-- The bag as a dialog of the menu window: at a stop the bundles to drag into the bag, at the
-- vault the bags (each with its amount) to drag into the vault.
local function bagDialog(activeJob)
	local bag
	if activeJob.phase == "vault" then
		local amounts = {}
		for _, fullBag in ipairs(fullBags(activeJob)) do
			table.insert(amounts, util.dollars(fullBag.amount))
		end
		bag = { from = "moneybag", to = "vault", left = #amounts, amounts = amounts }
		bag.moved = util.dollars(activeJob.delivered)
	else
		bag = { from = "bundle", to = "moneybag", left = math.floor((CASH_PER_STOP - activeJob.loadedHere) / BUNDLE) }
		bag.moved = util.dollars(activeJob.loadedHere)
	end
	bag.hint = "Drag the cash across."
	return {
		kind = BAG,
		title = activeJob.phase == "vault" and "Fill the vault" or "Fill the bag",
		bag = bag,
		buttons = { { label = "Later", action = "close" } },
	}
end

local function closeBag(activeJob)
	activeJob.bagOpen = false
	local welcome = util.extension("careerConvoy_welcome")
	if welcome then
		welcome.close(BAG)
	end
end

local function showBag(activeJob)
	local welcome = util.extension("careerConvoy_welcome")
	if not welcome then
		return
	end
	activeJob.bagOpen = true
	welcome.open(bagDialog(activeJob), function()
		activeJob.bagOpen = false
	end)
end

-- The run is over: robbers gone, the pay worked out (see the top of the file).
local function finish(activeJob)
	closeBag(activeJob)
	removeRobbers(activeJob)
	local robbed = activeJob.loaded - activeJob.delivered
	util.log(
		"I",
		"jobs",
		string.format(
			"job %s done: %s loaded, %s delivered",
			tostring(activeJob.id),
			util.dollars(activeJob.loaded),
			util.dollars(activeJob.delivered)
		)
	)
	if activeJob.delivered <= 0 then
		jobs.handOver(activeJob, 0, 0, FINE_MAX, 0)
	else
		jobs.handOver(activeJob, 1, 0, math.min(FINE_MAX, robbed * FINE_SHARE), activeJob.delivered / activeJob.loaded)
	end
end

-- A stop is loaded: on to the next one or the vault.
local function nextPlace(activeJob)
	closeBag(activeJob)
	activeJob.loadedHere = 0
	if activeJob.stop < #stopsOf(activeJob.job) then
		activeJob.stop = activeJob.stop + 1
		util.toast("success", "Loaded! Drive to the next stop", 5)
	else
		activeJob.phase = "vault"
		util.toast("success", "Loaded! Drive to the vault", 5)
	end
end

local function myCashJob()
	local activeJob = jobs and jobs.getActive()
	if activeJob and activeJob.type == cashJobs and not activeJob.doneSent then
		return activeJob
	end
	return nil
end

--- From the bag's window: one bundle (at a stop) or one bag (at the vault) dragged across.
function cashJobs.uiBagDragged()
	local activeJob = myCashJob()
	if not activeJob or not activeJob.bagOpen or not activeJob.ready then
		return
	end
	if activeJob.phase == "vault" then
		local fullBag = fullBags(activeJob)[1]
		if fullBag then
			activeJob.bags[fullBag.stop] = 0
			activeJob.cargo, activeJob.delivered = activeJob.cargo - fullBag.amount, activeJob.delivered + fullBag.amount
		end
		if activeJob.cargo <= 0 then
			finish(activeJob)
			return
		end
	else
		putInBag(activeJob, activeJob.stop, BUNDLE)
		activeJob.loadedHere, activeJob.loaded = activeJob.loadedHere + BUNDLE, activeJob.loaded + BUNDLE
		if activeJob.loadedHere >= CASH_PER_STOP then
			nextPlace(activeJob)
			return
		end
	end
	showBag(activeJob)
end

-- The cash key: opens the bag when you stand in the field and the van is close.
local function openBag()
	local activeJob = myCashJob()
	if activeJob and activeJob.ready and not activeJob.bagOpen then
		showBag(activeJob)
	end
end

local function registerKey()
	if keyRegistered then
		return
	end
	keyRegistered = true
	util.addKey("cashJobs", cashJobs.KEY_ACTION, {
		title = "Career-Convoy: cash bag",
		desc = "Opens the cash bag at a stop of a cash run",
		default = cashJobs.KEY,
		onDown = openBag,
	})
end

--== The job's steps ===============================================================

function cashJobs.start(activeJob)
	activeJob.phase, activeJob.stop, activeJob.loadedHere = "stops", 1, 0
	activeJob.bags, activeJob.cargo, activeJob.loaded, activeJob.delivered = {}, 0, 0, 0
	activeJob.robbers, activeJob.attacks, activeJob.sinceRoll, activeJob.robFor, activeJob.farFor = {}, 0, 0, 0, 0
	activeJob.ready, activeJob.bagOpen, activeJob.inField = false, false, false
	-- the van: the vehicle you sit in now (on foot: the next one of yours you get into)
	local _, ownId = util.ownVehicle()
	activeJob.vanId = ownId
	util.toast("warning", "Keep this vehicle – don't store it!", 8)
end

function cashJobs.isOnTheWay(activeJob)
	return activeJob.loaded == 0
end

function cashJobs.step(activeJob, seconds)
	if not activeJob.vanId then
		local _, ownId = util.ownVehicle()
		activeJob.vanId = ownId
	end
	local vanPosition, van = vehiclePosition(activeJob.vanId)
	-- the van gone (deleted, stored): no cash on board – the job is given up; else the run fails
	if activeJob.vanId and not vanPosition then
		util.log("W", "jobs", "the van of job " .. tostring(activeJob.id) .. " is gone")
		if activeJob.cargo == 0 then
			jobs.giveUp(activeJob, "Van lost – job given up")
			return
		end
		activeJob.bags, activeJob.cargo = {}, 0
		util.toast("error", "Van lost – run failed", 6)
		finish(activeJob)
		return
	end
	watchRobbers(activeJob, seconds, vanPosition, van)
	if activeJob.loaded > 0 and activeJob.cargo == 0 then
		util.toast("error", "All cash robbed – run failed", 6)
		finish(activeJob)
		return
	end
	-- the field: you on foot in it, the van parked close by; one hint as you walk in
	local place, walking = currentPlace(activeJob), util.walkingPosition()
	local wasInField = activeJob.inField
	activeJob.inField = walking ~= nil and jobs.distance2D(walking, place.position) <= FIELD_RADIUS
	activeJob.vanClose = vanPosition ~= nil and jobs.distance2D(vanPosition, place.position) <= PARK_RADIUS
	activeJob.ready = activeJob.inField and activeJob.vanClose
	if activeJob.inField and not wasInField then
		util.toast("info", activeJob.ready and "Press F to open the bag." or "Park your van closer.", 4)
	end
	if activeJob.bagOpen and not activeJob.ready then
		closeBag(activeJob)
	end
end

function cashJobs.status(activeJob)
	local place = currentPlace(activeJob)
	local robbed, share = lostAndShare(activeJob)
	local stops = #stopsOf(activeJob.job)
	local where = activeJob.phase == "vault" and "the vault"
		or string.format("stop %d of %d: %s", activeJob.stop, stops, place.name)
	local hint = nil
	if activeJob.robFor > 0 then
		hint = "Drive away! Robbers!"
	elseif #activeJob.robbers > 0 then
		hint = "Robbers! Keep moving."
	elseif activeJob.inField and not activeJob.ready then
		hint = "Park your van closer."
	elseif activeJob.ready then
		hint = "Press F to open the bag."
	elseif util.ownVehicle() and activeJob.vanClose then
		hint = "Get out, walk into the ring."
	end
	return {
		step = activeJob.phase == "vault" and 1 or 0,
		target = place.position,
		inZone = activeJob.inField,
		share = share,
		text = string.format("to %s · %s on board", where, util.dollars(activeJob.cargo))
			.. (robbed > 0 and (" · " .. util.dollars(robbed) .. " robbed") or ""),
		short = activeJob.phase == "vault" and "Drive to the vault" or ("Drive to " .. place.name),
		hint = hint,
	}
end

function cashJobs.stop(activeJob)
	closeBag(activeJob)
	removeRobbers(activeJob)
end

function cashJobs.draw(activeJob)
	local place = currentPlace(activeJob)
	local title = activeJob.phase == "vault" and "Vault" or "Cash"
	jobs.drawDropOff(place.position, FIELD_RADIUS, activeJob.ready and "Press F" or place.name, activeJob.ready, title)
	if not activeJob.ready then
		jobs.drawMarker(place.position, FIELD_COLOR)
	end
	local vanPosition = activeJob.robFor > 0 and vehiclePosition(activeJob.vanId)
	if vanPosition and debugDrawer then
		local label = string.format("Robbed in %d s", math.max(1, math.ceil(ROB_AFTER - activeJob.robFor)))
		debugDrawer:drawTextAdvanced(
			vec3(vanPosition.x, vanPosition.y, vanPosition.z + 3),
			String and String(label) or label,
			ColorF(1, 1, 1, 1),
			true,
			false,
			ColorI(160, 20, 20, 220)
		)
	end
end

--== Hooks =====================================================================

function cashJobs.onCareerActive(active)
	if active and util.isMP() then
		registerKey()
	end
end

function cashJobs.onBeamMPServerLeave()
	keyRegistered = false
end

function cashJobs.onExtensionLoaded()
	util = extensions.careerConvoy_util
	jobs = extensions.careerConvoy_jobs
	jobs.registerType(cashJobs)
end

cashJobs.onInit = function()
	setExtensionUnloadMode(cashJobs, "manual")
end

return cashJobs
