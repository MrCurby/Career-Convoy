-- Career-Convoy :: the other players' vehicles
--
-- The career keeps hiding and showing your own cars (garage, dealer, missions, the hidden
-- traffic reserve). BeamMP doesn't sync that. Therefore every client reports its own cars to
-- the server (convoy_vehicleReport {"<playerId>-<vehicleId>": {active, traffic}}), and all others call
-- setActive() and hide the name tag of traffic (otherwise your name would hover above every
-- traffic car).
-- The report is state based, not event based: a car that is hidden before BeamMP has given it
-- a server id (the traffic reserve is hidden right after it spawns) would otherwise stay
-- visible for everyone else, without anyone driving it. So once per second the changes since
-- the last report are sent, every REPORT_ALL seconds all own cars, and right after a hide/show
-- at once.
-- Remote cars also get "ignoreTraffic", so our own police/traffic doesn't take them over,
-- and a larger view distance – but only once BeamMP firmly assigns them to another player
-- (otherwise freshly spawned OWN traffic would be blocked and stand still; bug in 0.1.0).
-- Collisions (ghost) according to the server settings
-- (client.remoteVehicleGhost / remoteUnicycleGhost).
-- Other players (not their traffic) get the game's own "trafficClearRadius": our traffic and
-- parked cars then don't appear on top of them or vanish right next to them (see
-- keepTrafficClear).
--
-- Messages: the server's vehicles.lua.

local vehicles = {}

local util

local EVERY = 1
local since = 0

-- server vehicle id -> {active, traffic}
local states = {}
-- every REPORT_ALL seconds all own cars are reported, even unchanged ones (the server may have
-- reset a state, e.g. after a rebuild)
local REPORT_ALL = 10
local sinceAll = 0
-- server vehicle id -> {gameId, active, traffic} as reported last
local reported = {}
-- an own car was hidden/shown: report on the next frame instead of waiting a second
local reportNow = false
-- game id -> last ghost value that was set
local ghosts = {}
-- Radius (m) around another player in which our traffic doesn't spawn or vanish and our parked
-- cars don't take a spot. The game checks a point half the radius ahead of the vehicle.
local PLAYER_CLEAR_RADIUS = 40
-- game id -> trafficClearRadius value that was set ("" = none)
local clearRadii = {}
-- game id -> true once the remote car is set up (prepareRemoteVehicles)
local prepared = {}
local wantList = false

local function getMultiplayerVehicles()
	local multiplayerVehicles = rawget(_G, "MPVehicleGE")
	if type(multiplayerVehicles) == "table" and type(multiplayerVehicles.getVehicles) == "function" then
		return multiplayerVehicles
	end
	return nil
end

-- props/trailers that should never have a name tag above them.
local PROPS = {
	barrels = true,
	barrier = true,
	barrier_plastic = true,
	blockwall = true,
	bollard = true,
	boxutility = true,
	boxutility_large = true,
	cannon = true,
	cargotrailer = true,
	cones = true,
	containerTrailer = true,
	dolly = true,
	dryvan = true,
	flatbed = true,
	gate = true,
	haybale = true,
	logs = true,
	log_trailer = true,
	metal_box = true,
	metal_ramp = true,
	rocks = true,
	roadsigns = true,
	sawhorse = true,
	shipping_container = true,
	spikestrip = true,
	tanker = true,
	tirestacks = true,
	tirewall = true,
	trafficbarrel = true,
	tsfb = true,
	woodcrate = true,
	woodplanks = true,
	caravan = true,
	frameless_dump = true,
	tiltdeck = true,
}

local function applyState(serverId)
	local multiplayerVehicles = getMultiplayerVehicles()
	local state = states[serverId]
	if not multiplayerVehicles or not state then
		return
	end
	local entry = multiplayerVehicles.getVehicles()[serverId]
	local gameId = entry and entry.gameVehicleID
	if not gameId or gameId == -1 or multiplayerVehicles.isOwn(gameId) then
		return
	end
	local vehicle = be:getObjectByID(gameId)
	if not vehicle then
		return
	end
	local active = state.active ~= false
	if vehicle:getActive() ~= active then
		vehicle:setActive(active and 1 or 0)
	end
	entry.hideNametag = (state.active == false) or (state.traffic == true) or PROPS[entry.jbeam] == true
end

local function receiveStates(data)
	local list = util.decode(data)
	if not list then
		return
	end
	for serverId, state in pairs(list) do
		if type(state) == "table" then
			states[serverId] = state
			applyState(serverId)
		end
	end
end

--- What one of your vehicles is: "parked" (a parked car), "traffic" (driving AI traffic) or nil
--- (a car someone drives, also the one you sit in).
function vehicles.trafficKind(gameId, vehicle)
	if gameId == be:getPlayerVehicleID(0) then
		return nil
	end
	if vehicle.isParked == "true" then
		return "parked"
	end
	if gameplay_parking and type(gameplay_parking.getParkedCarsList) == "function" then
		for _, id in ipairs(gameplay_parking.getParkedCarsList(true) or {}) do
			if id == gameId then
				return "parked"
			end
		end
	end
	if vehicle.isTraffic == "true" then
		return "traffic"
	end
	if gameplay_traffic and type(gameplay_traffic.getTrafficData) == "function" then
		local data = (gameplay_traffic.getTrafficData() or {})[gameId]
		if type(data) == "table" and data.isAi == true then
			return "traffic"
		end
	end
	return nil
end

local function isTrafficCar(gameId, vehicle)
	return vehicles.trafficKind(gameId, vehicle) ~= nil
end

local function reportOwn(all)
	local multiplayerVehicles = getMultiplayerVehicles()
	if not multiplayerVehicles then
		return
	end
	local changed, seen = nil, {}
	for serverId, entry in pairs(multiplayerVehicles.getVehicles()) do
		local gameId = entry.gameVehicleID
		if gameId and gameId ~= -1 and multiplayerVehicles.isOwn(gameId) then
			local vehicle = be:getObjectByID(gameId)
			if vehicle then
				seen[serverId] = true
				local state =
					{ active = vehicle:getActive() and true or false, traffic = isTrafficCar(gameId, vehicle) }
				local last = reported[serverId]
				if
					all
					or not last
					or last.gameId ~= gameId
					or last.active ~= state.active
					or last.traffic ~= state.traffic
				then
					changed = changed or {}
					changed[serverId] = state
					reported[serverId] = { gameId = gameId, active = state.active, traffic = state.traffic }
				end
			end
		end
	end
	for serverId in pairs(reported) do
		if not seen[serverId] then
			reported[serverId] = nil
		end
	end
	if changed then
		util.send("convoy_vehicleReport", changed)
	end
end
vehicles.reportOwn = reportOwn

-- true for a vehicle someone drives (own or another player's), false for traffic/parked cars
-- and for vehicles whose kind isn't known yet (the owner reports it within a second)
function vehicles.isPlayerVehicle(serverId)
	local state = reported[serverId] or states[serverId]
	return type(state) == "table" and state.traffic == false
end

-- Collision (ghost) only for player vehicles:
--   own vehicles                          always collide
--   other players on foot (unicycle)      client.remoteUnicycleGhost
--   other players' cars                   client.remoteVehicleGhost
--   other players' traffic/parked cars    ALWAYS collide – like our own traffic, so that
--                                         AI cars behave the same no matter who owns them
local function applyGhosts()
	local multiplayerVehicles, config = getMultiplayerVehicles(), util.config()
	if not multiplayerVehicles or not config then
		return
	end
	for serverId, entry in pairs(multiplayerVehicles.getVehicles()) do
		local gameId = entry.gameVehicleID
		local vehicle = gameId and gameId ~= -1 and be:getObjectByID(gameId)
		if vehicle then
			local ghost
			local state = states[serverId]
			if multiplayerVehicles.isOwn(gameId) then
				ghost = false
			elseif vehicle.JBeam == "unicycle" then
				ghost = config.remoteUnicycleGhost == true
			elseif type(state) == "table" and state.traffic == true then
				ghost = false
			else
				ghost = config.remoteVehicleGhost == true
			end
			if ghosts[gameId] ~= ghost then
				ghosts[gameId] = ghost
				vehicle:queueLuaCommand(
					"if careerConvoyVehicle then careerConvoyVehicle.setGhost(" .. tostring(ghost) .. ") end"
				)
			end
		end
	end
end

-- The game's traffic (trafficUtils.checkVehicles, trafficVehicle:tryRespawn) and parking
-- (checkParkingSpot) read the dynamic field "trafficClearRadius" of every vehicle. It is set on
-- other players' own vehicles, never on their traffic/parked cars (those only block their own
-- spot, as the game does by default) and never on our own vehicles.
local function keepTrafficClear()
	local multiplayerVehicles = getMultiplayerVehicles()
	if not multiplayerVehicles then
		return
	end
	for serverId, entry in pairs(multiplayerVehicles.getVehicles()) do
		local gameId = entry.gameVehicleID
		if gameId and gameId ~= -1 and prepared[gameId] then
			local vehicle = be:getObjectByID(gameId)
			local state = states[serverId]
			local isTraffic = type(state) == "table" and state.traffic == true
			local radius = isTraffic and "" or tostring(PLAYER_CLEAR_RADIUS)
			if vehicle and clearRadii[gameId] ~= radius then
				clearRadii[gameId] = radius
				vehicle:setDynDataFieldbyName("trafficClearRadius", 0, radius)
			end
		end
	end
end

--== Hooks =====================================================================

-- When it spawns, a car is not registered with BeamMP yet, even our own one (e.g.
-- freshly spawned traffic): isOwn returns false until the server confirms the spawn.
-- So a car only counts as remote once BeamMP assigns it to another player in its list.
-- The setup runs once per second (prepareRemoteVehicles).
-- We search the list itself instead of using getServerVehicleID: that logs an error with
-- a stack trace for every car it doesn't know yet.
local function serverIdOf(multiplayerVehicles, gameId)
	for serverId, entry in pairs(multiplayerVehicles.getVehicles()) do
		if entry.gameVehicleID == gameId then
			return serverId, entry
		end
	end
	return nil
end

local function prepareRemoteVehicles()
	local multiplayerVehicles = getMultiplayerVehicles()
	if not multiplayerVehicles then
		return
	end
	for serverId, entry in pairs(multiplayerVehicles.getVehicles()) do
		local gameId = entry.gameVehicleID
		if
			gameId
			and gameId ~= -1
			and not prepared[gameId]
			and entry.isLocal ~= true
			and not multiplayerVehicles.isOwn(gameId)
		then
			local vehicle = be:getObjectByID(gameId)
			if vehicle then
				prepared[gameId] = true
				-- The game's own flag: our own traffic and the police don't take over
				-- this car. NEVER set it on our own cars, or the traffic stands still.
				vehicle:setDynDataFieldbyName("ignoreTraffic", 0, "true")
				vehicle:setField("renderDistance", "", 1610)
				if states[serverId] then
					applyState(serverId)
				else
					wantList = true
				end
			end
		end
	end
end
vehicles.prepareRemoteVehicles = prepareRemoteVehicles

function vehicles.onVehicleSpawned(gameId)
	ghosts[gameId] = nil
	clearRadii[gameId] = nil
	prepared[gameId] = nil
end

function vehicles.onVehicleResetted(gameId)
	ghosts[gameId] = nil
end

function vehicles.onVehicleDestroyed(gameId)
	ghosts[gameId] = nil
	clearRadii[gameId] = nil
	prepared[gameId] = nil
end

function vehicles.onVehicleActiveChanged(gameId, active)
	local multiplayerVehicles = getMultiplayerVehicles()
	if not multiplayerVehicles or not util.isMP() or not gameId then
		return
	end
	if multiplayerVehicles.isOwn(gameId) then
		reportNow = true
		return
	end
	-- A remote car changed here without the server wanting it
	-- (e.g. our own career hid it): restore the server state.
	local serverId = serverIdOf(multiplayerVehicles, gameId)
	local state = serverId and states[serverId]
	if state and (state.active ~= false) ~= (active and true or false) then
		applyState(serverId)
	end
end

-- Never "get into" a remote prop/trailer.
function vehicles.onVehicleSwitched(oldId, newId)
	local multiplayerVehicles = getMultiplayerVehicles()
	if not multiplayerVehicles or not util.isMP() then
		return
	end
	local vehicle = newId and be:getObjectByID(newId)
	if vehicle and PROPS[vehicle.JBeam] and not multiplayerVehicles.isOwn(newId) then
		be:enterNextVehicle(0, 1)
	end
end

function vehicles.onUpdate(dtReal)
	if not util.isMP() or not util.config() then
		return
	end
	dtReal = tonumber(dtReal) or 0
	since, sinceAll = since + dtReal, sinceAll + dtReal
	if reportNow then
		reportNow = false
		reportOwn(false)
	end
	if since < EVERY then
		return
	end
	since = 0
	if wantList then
		wantList = false
		util.send("convoy_vehicleStatesRequest", "")
	end
	prepareRemoteVehicles()
	local all = sinceAll >= REPORT_ALL
	if all then
		sinceAll = 0
	end
	reportOwn(all)
	applyGhosts()
	keepTrafficClear()
end

function vehicles.onBeamMPServerLeave()
	states, reported, ghosts, clearRadii, prepared = {}, {}, {}, {}, {}
	wantList, reportNow, since, sinceAll = false, false, 0, 0
end

function vehicles.onConfigChanged()
	ghosts = {}
end

function vehicles.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_vehicleStates", receiveStates)
end

vehicles.onInit = function()
	setExtensionUnloadMode(vehicles, "manual")
end

return vehicles
