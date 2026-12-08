-- Career-Convoy :: traffic amount from the server
--
-- Every player spawns their own career traffic, and BeamMP shows it to everyone.
-- With 4 players with 10 cars each, 40 cars drive around. So the server splits a
-- total limit and sends every player their share.
--
-- The career (career/modules/playerDriving.lua) passes its amounts in one place:
--   gameplay_traffic.setupTrafficHelper(trafficAmount, trafficOptions, parkingAmount, ...)
-- That function is replaced for exactly one call, so the server amounts get through.
-- Everything else (police, fines, parking) stays game code.
--
-- Also:
--   * simple vehicles (client.trafficSimpleVehicles): traffic spawns as the simple model
--     "simple_traffic" – less load for everyone, because BeamMP sends exactly this model
--   * more careful AI (client.trafficAggression): see "More careful AI" below
--   * missions hide the traffic instead of deleting it: see "Missions" below
--
-- Live changes (menu, players joining/leaving): setActiveAmount shows or hides cars from the
-- pool spawned at the start. Pool = share + reserve (client.trafficReserve, which the server
-- makes smaller where the pool would not fit under BeamMP's car limit). Less always works live,
-- more up to the pool size; anything above that applies on the next join.
--
-- Traffic lights: the same cycle for everyone (convoy_signals, every 10 s).
--
-- Messages: the server's traffic.lua (convoy_traffic, convoy_signals).

local traffic = {}

local util

local MAX_CARS = 50 -- driving or parked cars per player at most
local armed = nil -- {original, share}

-- Pool that was spawned at the career start: {road, parked}. Live, the amount can only be
-- raised up to this (setActiveAmount shows/hides cars from the pool); more would need new
-- vehicles that BeamMP would have to build on every PC at once (stutter).
-- See client.trafficReserve.
traffic.pool = nil
-- The amounts to set one frame after the career start, {road, parked}; the career may set its own
-- in between. nil when nothing waits.
traffic.pending = nil

local function clamp(value)
	value = tonumber(value)
	if not value or value ~= value then
		return 0
	end
	return math.floor(math.max(0, math.min(MAX_CARS, value)))
end

--- Driving, parked and reserve cars of this player's share, or nil without a share.
function traffic.amounts(config)
	local share = type(config) == "table" and config.trafficShare
	if type(share) ~= "table" then
		return nil
	end
	return clamp(share.road), clamp(share.parked), clamp(share.reserve)
end

local function disarm()
	if armed and gameplay_traffic and gameplay_traffic.setupTrafficHelper == armed.wrapper then
		gameplay_traffic.setupTrafficHelper = armed.original
	end
	armed = nil
end

--- Call before the career start.
function traffic.arm(config)
	disarm()
	local road, parked, reserve = traffic.amounts(config)
	if not road then
		return
	end
	if not gameplay_traffic or type(gameplay_traffic.setupTrafficHelper) ~= "function" then
		util.log("W", "traffic", "gameplay_traffic.setupTrafficHelper missing – server traffic not applied")
		return
	end
	local original = gameplay_traffic.setupTrafficHelper
	local entry = { original = original, since = os.clockhp() }
	entry.wrapper = function(trafficAmount, trafficOptions, parkingAmount, ...)
		disarm()
		local options = {}
		if type(trafficOptions) == "table" then
			for key, value in pairs(trafficOptions) do
				options[key] = value
			end
		end
		if road > 0 then
			options.police = options.police ~= false
		end
		-- Spawn traffic as "simple_traffic": less physics, smaller config, and because BeamMP
		-- sends the owner's config to everyone, simple on every player's PC.
		if type(config.trafficSimpleVehicles) == "boolean" then
			options.simpleVehs = config.trafficSimpleVehicles
		end
		-- Pool = share + reserve; the reserve stays hidden until someone sets more traffic
		-- in the menu.
		local poolRoad, poolParked = clamp(road + reserve), clamp(parked + reserve)
		util.log(
			"I",
			"traffic",
			string.format("server traffic: %d driving, %d parked (pool %d / %d)", road, parked, poolRoad, poolParked)
		)
		local ok, result = pcall(original, poolRoad, options, poolParked, ...)
		if ok then
			traffic.pool = { road = poolRoad, parked = poolParked }
			traffic.pending = { road = road, parked = parked }
			return result
		end
		util.log("E", "traffic", "setupTrafficHelper with server amounts failed: " .. tostring(result))
		return original(trafficAmount, trafficOptions, parkingAmount, ...)
	end
	gameplay_traffic.setupTrafficHelper = entry.wrapper
	armed = entry
end

-- Sets the active amount; never more than the spawned pool.
function traffic.applyLive(road, parked)
	road, parked = clamp(road), clamp(parked)
	if traffic.pool then
		road, parked = math.min(road, traffic.pool.road), math.min(parked, traffic.pool.parked)
	end
	traffic.active = { road = road, parked = parked }
	if gameplay_traffic and type(gameplay_traffic.setActiveAmount) == "function" then
		pcall(gameplay_traffic.setActiveAmount, road)
	end
	if gameplay_parking and type(gameplay_parking.setActiveAmount) == "function" then
		pcall(gameplay_parking.setActiveAmount, parked)
	end
end

-- The game builds the parked cars' pool only once they have spawned (gameplay/parking.lua,
-- activate), which is after applyLive at the career start, and the new pool shows every car: the
-- parked amount set before is ignored. So it is set again as soon as the pool exists.
function traffic.onParkingVehiclesActivated()
	local amounts = traffic.pending or traffic.active
	if amounts and gameplay_parking and type(gameplay_parking.setActiveAmount) == "function" then
		pcall(gameplay_parking.setActiveAmount, amounts.parked)
	end
end

local function receiveTraffic(data)
	local share = util.decode(data)
	if not share then
		return
	end
	local config = util.config()
	if config then
		config.trafficShare = share
	end
	traffic.applyLive(share.road, share.parked)
	util.log("I", "traffic", string.format("new traffic share: %d / %d", clamp(share.road), clamp(share.parked)))
end

--== More careful AI ===========================================================
-- The driving AI brakes later and follows closer the higher its aggression is
-- (0 = very careful, 1 = very aggressive). Traffic resets it itself on spawn and
-- respawn, so for our own traffic it is set to the server value regularly.
-- The police stay unchanged, otherwise chases don't work.
-- client.trafficAggression = 0 leaves the aggression alone.
--
-- Second lever (client.trafficGrip): the AI's estimate of its own tire grip
-- (ai.lua parameter staticFrictionCoefMult, game default 0.95). A lower estimate makes it
-- brake earlier and more gently at intersections and traffic lights (brake distance
-- = speed^2 / (2 g grip ...)) and drive through corners more slowly. Following distance to
-- cars ahead is still set by the aggression (ai.lua uses min(aggression, grip) there).
-- The game resets the parameters when the AI gets a new route, so it is re-sent
-- regularly together with the aggression. client.trafficGrip = 0 leaves it alone.
--
-- Third lever: reacting earlier to obstacles without driving slower (careerConvoyVehicle.setAiTuning,
-- see lua/vehicle/extensions/auto/careerConvoyVehicle.lua):
--   client.trafficReactionGap  safety gap in seconds to a vehicle on the AI's path (game 0.3)
--   client.trafficSightRange   how far ahead it checks for vehicles: (speed + 10) * factor
--                              meters (game factor 3)
-- 0 restores the game's value. Like everything here, police are excluded.

local AI_EVERY = 3
local sinceAi = AI_EVERY
local aiApplied = {} -- game id -> {value, at}
local AI_REFRESH = 10

local function isPolice(data)
	local role = type(data) == "table" and data.role
	local name = type(role) == "table" and role.name or data.roleName
	return name == "police"
end

-- Lua command for one traffic car, or nil if all levers are off.
-- tuning = {gap, sight} or nil (both nil when the server doesn't send the settings).
local function aiCommand(aggression, grip, tuning)
	local parts = {}
	if aggression then
		table.insert(parts, string.format("if ai.setAggression then ai.setAggression(%.3f) end", aggression))
	end
	if grip then
		table.insert(
			parts,
			string.format("if ai.setParameters then ai.setParameters({staticFrictionCoefMult = %.3f}) end", grip)
		)
	end
	local command = #parts > 0 and ("if ai then " .. table.concat(parts, " ") .. " end") or nil
	if tuning then
		local tuningCommand = string.format(
			"if careerConvoyVehicle and careerConvoyVehicle.setAiTuning then careerConvoyVehicle.setAiTuning(%.3f, %.3f) end",
			tuning.gap,
			tuning.sight
		)
		command = command and (command .. " " .. tuningCommand) or tuningCommand
	end
	return command
end

-- value from the server: 0 (or missing/invalid) = game value, otherwise clamped to [low, high]
local function tuningValue(raw, low, high)
	local value = tonumber(raw)
	if not value or value <= 0 then
		return 0
	end
	return math.max(low, math.min(high, value))
end
traffic.aiCommand = aiCommand

function traffic.applyAiCaution(now)
	local config = util.config()
	if not config then
		return
	end
	local aggression = tonumber(config.trafficAggression)
	aggression = (aggression and aggression > 0) and math.max(0.05, math.min(1, aggression)) or nil
	local grip = tonumber(config.trafficGrip)
	grip = (grip and grip > 0) and math.max(0.5, math.min(0.95, grip)) or nil
	local tuning = nil
	if config.trafficReactionGap ~= nil or config.trafficSightRange ~= nil then
		tuning = {
			gap = tuningValue(config.trafficReactionGap, 0.3, 3),
			sight = tuningValue(config.trafficSightRange, 3, 8),
		}
	end
	local value = aiCommand(aggression, grip, tuning)
	if not value then
		return
	end
	if not gameplay_traffic or type(gameplay_traffic.getTrafficData) ~= "function" then
		return
	end
	local seen = {}
	for gameId, data in pairs(gameplay_traffic.getTrafficData() or {}) do
		if
			type(data) == "table"
			and data.isAi == true
			and not isPolice(data)
			and gameId ~= be:getPlayerVehicleID(0)
		then
			seen[gameId] = true
			local vehicle = be:getObjectByID(gameId)
			local last = aiApplied[gameId]
			if vehicle and (not last or last.value ~= value or now - last.at >= AI_REFRESH) then
				vehicle:queueLuaCommand(value)
				aiApplied[gameId] = { value = value, at = now }
			end
		end
	end
	for gameId in pairs(aiApplied) do
		if not seen[gameId] then
			aiApplied[gameId] = nil
		end
	end
end

--== Missions: traffic hidden, not deleted =====================================
-- A mission start (gameplay/missions/missionManager.lua) stashes the traffic with
--   gameplay_traffic.freezeState({despawnVehicles = true, exceptVehicleId = <player's car>})
-- which deletes every traffic, police and parked car but the player's, and spawns them all
-- again at the end with unfreezeState(..., {respawnVehicles = true}). On a server each of them
-- is a new vehicle for everyone else, and BeamMP builds other players' new vehicles only once
-- you slow down (its spawn queue): while you drive, that traffic isn't there on your PC, but
-- on its owner's PC you crash into it. So on a server the cars are hidden for the mission
-- instead (vehicles.lua hides them for everyone) and shown again at its end. Cars the game's
-- pool keeps hidden already stay as they are; the pool shows them itself.

-- game ids of the cars a mission start hid, nil while no mission hid any
local hiddenForMission = nil

local function copyWith(options, key, value)
	local copy = {}
	for key, value in pairs(type(options) == "table" and options or {}) do
		copy[key] = value
	end
	copy[key] = value
	return copy
end

-- the cars the game's freeze would delete that are shown now (sorted, so the log is stable)
local function missionCars(exceptId)
	local ids, seen = {}, {}
	local function add(id)
		local vehicle = id ~= exceptId and not seen[id] and be:getObjectByID(id)
		if vehicle and vehicle:getActive() then
			seen[id] = true
			table.insert(ids, id)
		end
	end
	local trafficIds = {}
	local data = type(gameplay_traffic.getTrafficData) == "function" and gameplay_traffic.getTrafficData() or {}
	for id, entry in pairs(data) do
		local vehicle = be:getObjectByID(id)
		if type(entry) == "table" and (entry.isAi == true or (vehicle and vehicle.isTraffic == "true")) then
			table.insert(trafficIds, id)
		end
	end
	table.sort(trafficIds)
	for _, id in ipairs(trafficIds) do
		add(id)
	end
	if gameplay_parking and type(gameplay_parking.getParkedCarsList) == "function" then
		for _, id in ipairs(gameplay_parking.getParkedCarsList(true) or {}) do
			add(id)
		end
	end
	return ids
end

-- shows the cars a mission start hid; returns how many of how many, or nil if none were hidden
local function showMissionCars()
	local ids = hiddenForMission
	hiddenForMission = nil
	if not ids then
		return nil
	end
	local shown = 0
	for _, id in ipairs(ids) do
		local vehicle = be:getObjectByID(id)
		if vehicle then
			vehicle:setActive(1)
			shown = shown + 1
		end
	end
	return shown, #ids
end
traffic.showMissionCars = showMissionCars

local function makeFreezeState(original)
	return function(options, ...)
		if not util.isMP() or type(options) ~= "table" or options.despawnVehicles ~= true then
			return original(options, ...)
		end
		local ok, ids = pcall(missionCars, options.exceptVehicleId)
		if not ok then
			util.log("E", "traffic", "hiding traffic for the mission failed, the game deletes it: " .. tostring(ids))
			return original(options, ...)
		end
		local results = util.pack(original(copyWith(options, "despawnVehicles", false), ...))
		hiddenForMission = hiddenForMission or {}
		for _, id in ipairs(ids) do
			local vehicle = be:getObjectByID(id)
			if vehicle then
				vehicle:setActive(0)
				table.insert(hiddenForMission, id)
			end
		end
		util.log("I", "traffic", string.format("mission start: %d traffic and parked cars hidden, not deleted", #ids))
		return util.unpack(results, 1, results.n)
	end
end

local function makeUnfreezeState(original)
	return function(trafficData, policeData, parkingData, options, ...)
		local shown, total = showMissionCars()
		if not shown then
			return original(trafficData, policeData, parkingData, options, ...)
		end
		util.log("I", "traffic", string.format("mission end: %d of %d hidden cars shown again", shown, total))
		return original(trafficData, policeData, parkingData, copyWith(options, "respawnVehicles", false), ...)
	end
end

local function ensureMissionPatches()
	util.replace(gameplay_traffic, "freezeState", makeFreezeState)
	util.replace(gameplay_traffic, "unfreezeState", makeUnfreezeState)
end

--== Hooks =====================================================================

function traffic.onVehicleSpawned(gameId)
	aiApplied[gameId] = nil
end

function traffic.onVehicleResetted(gameId)
	aiApplied[gameId] = nil
end

function traffic.onUpdate(dtReal)
	sinceAi = sinceAi + (tonumber(dtReal) or 0)
	if sinceAi >= AI_EVERY then
		sinceAi = 0
		if util.isMP() then
			local ok, errorMessage = pcall(traffic.applyAiCaution, os.clockhp())
			if not ok then
				util.log("E", "traffic", "AI setting failed: " .. tostring(errorMessage))
			end
		end
	end
	if util.isMP() then
		ensureMissionPatches()
	end
	if traffic.pending then
		local pending = traffic.pending
		traffic.pending = nil
		traffic.applyLive(pending.road, pending.parked)
	end
	-- If the career never called the helper, don't leave it hooked forever.
	if armed and os.clockhp() - armed.since > 120 then
		disarm()
	end
end

-- The server's traffic light cycle (seconds).
local function receiveSignals(data)
	local seconds = tonumber(data)
	if seconds and core_trafficSignals and type(core_trafficSignals.setTimer) == "function" then
		pcall(core_trafficSignals.setTimer, seconds)
	end
end

function traffic.onBeamMPServerLeave()
	disarm()
	showMissionCars()
	traffic.pool, traffic.active = nil, nil
	aiApplied = {}
end

function traffic.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_traffic", receiveTraffic)
	util.on("convoy_signals", receiveSignals)
end

traffic.onInit = function()
	setExtensionUnloadMode(traffic, "manual")
end

return traffic
