-- Career-Convoy :: trailers and dollies stay coupled on every PC
--
-- BeamMP sends a coupling only in the moment it happens, and the other PCs try once to couple
-- their copies (couplerVE.toggleCouplerState, which locks only within a few centimeters). If the
-- copies are a bit apart in that moment, during the first moment after a spawn or reset, or for
-- a player who joins later, the trailer stays uncoupled there: its coupler hangs on the ground
-- while it follows the truck's position.
--
-- So couplings are synced by state, like the vehicle visibility:
--   * every client tracks the couplings it sees (the game's onCouplerAttached / onCouplerDetached
--     hooks) and reports those of its own vehicles to the server every few seconds and right after
--     a change (convoy_couplings: server vehicle ids and coupler node ids)
--   * a coupling of other players' vehicles that is missing here is tried again every RETRY
--     seconds with BeamMP's own coupling (couplerVE.toggleCouplerState), from one side and then
--     the other, until it holds; one that the owners no longer report is undone after GRACE
--     seconds (time for their report to arrive)
-- Couplings that involve one of our own vehicles are left to our own physics.
--
-- Messages: the server's couplings.lua.

local couplings = {}

local util

local EVERY = 1 -- seconds between two checks
local REPORT_ALL = 10 -- own couplings are reported at least this often
local RETRY = 2 -- seconds between two tries to couple a missing coupling
local GRACE = 4 -- a coupling here that no owner reports is undone after this long
local NEAR = 30 -- m: both vehicles must be this close for a try

local since, sinceReport = 0, 0
-- couplings seen here: key -> {firstVehicle, firstNode, secondVehicle, secondNode, at}
-- (server ids, node ids, when it was seen)
local here = {}
-- couplings the other players report:
-- playerId -> {key -> {firstVehicle, firstNode, secondVehicle, secondNode}}
local reported = {}
-- key -> {at, side} of the last try to couple it
local tries = {}
local sentKey = nil -- the own list sent last, as one string
local changed = false -- a coupling of an own vehicle changed: report on the next check

local function getMultiplayerVehicles()
	local multiplayerVehicles = rawget(_G, "MPVehicleGE")
	if type(multiplayerVehicles) == "table" and type(multiplayerVehicles.getVehicles) == "function" then
		return multiplayerVehicles
	end
	return nil
end

local function serverIdOf(multiplayerVehicles, gameId)
	for serverId, entry in pairs(multiplayerVehicles.getVehicles()) do
		if entry.gameVehicleID == gameId then
			return serverId
		end
	end
	return nil
end

local function gameIdOf(multiplayerVehicles, serverId)
	local entry = multiplayerVehicles.getVehicles()[serverId]
	local gameId = entry and entry.gameVehicleID
	return gameId and gameId ~= -1 and gameId or nil
end

-- the same coupling seen from either side gets the same key
local function normalize(firstId, firstNode, secondId, secondNode)
	if secondId < firstId or (secondId == firstId and secondNode < firstNode) then
		firstId, firstNode, secondId, secondNode = secondId, secondNode, firstId, firstNode
	end
	return firstId .. ":" .. firstNode .. "-" .. secondId .. ":" .. secondNode,
		{ firstVehicle = firstId, firstNode = firstNode, secondVehicle = secondId, secondNode = secondNode }
end

local function isOwnServerId(multiplayerVehicles, serverId)
	local gameId = gameIdOf(multiplayerVehicles, serverId)
	return gameId ~= nil and multiplayerVehicles.isOwn(gameId)
end

--- Whether the vehicle (server id) is coupled to another one here.
function couplings.isCoupled(serverId)
	for _, pair in pairs(here) do
		if pair.firstVehicle == serverId or pair.secondVehicle == serverId then
			return true
		end
	end
	return false
end

--== What we see here ==========================================================

function couplings.onCouplerAttached(objId1, objId2, nodeId, obj2nodeId)
	local multiplayerVehicles = getMultiplayerVehicles()
	if not multiplayerVehicles or not util.isMP() then
		return
	end
	local firstId, secondId = serverIdOf(multiplayerVehicles, objId1), serverIdOf(multiplayerVehicles, objId2)
	if not firstId or not secondId or not nodeId or not obj2nodeId then
		return
	end
	local key, pair = normalize(firstId, nodeId, secondId, obj2nodeId)
	pair.at = os.clockhp()
	here[key] = pair
	if multiplayerVehicles.isOwn(objId1) or multiplayerVehicles.isOwn(objId2) then
		changed = true
	end
end

function couplings.onCouplerDetached(objId1, objId2, nodeId, obj2nodeId)
	local multiplayerVehicles = getMultiplayerVehicles()
	if not multiplayerVehicles or not util.isMP() then
		return
	end
	local firstId, secondId = serverIdOf(multiplayerVehicles, objId1), serverIdOf(multiplayerVehicles, objId2)
	if not firstId or not secondId or not nodeId or not obj2nodeId then
		return
	end
	local key = normalize(firstId, nodeId, secondId, obj2nodeId)
	here[key] = nil
	if multiplayerVehicles.isOwn(objId1) or multiplayerVehicles.isOwn(objId2) then
		changed = true
	end
end

--== Reporting our own couplings ===============================================

local function reportOwn(multiplayerVehicles, all)
	local list, keys = {}, {}
	for key, pair in pairs(here) do
		if
			isOwnServerId(multiplayerVehicles, pair.firstVehicle)
			or isOwnServerId(multiplayerVehicles, pair.secondVehicle)
		then
			table.insert(list, {
				firstVehicle = pair.firstVehicle,
				firstNode = pair.firstNode,
				secondVehicle = pair.secondVehicle,
				secondNode = pair.secondNode,
			})
			table.insert(keys, key)
		end
	end
	table.sort(keys)
	local now = table.concat(keys, ",")
	if all or now ~= sentKey then
		sentKey = now
		util.send("convoy_couplings", { list = list })
	end
end

--== Other players' couplings ==================================================

local function couple(vehicle, nodeId, state)
	vehicle:queueLuaCommand(
		string.format(
			"if couplerVE then couplerVE.toggleCouplerState(%q) end",
			jsonEncode({ { state = state, _nodetag = nodeId } })
		)
	)
end

local function wanted()
	local all = {}
	for _, list in pairs(reported) do
		for key, pair in pairs(list) do
			all[key] = pair
		end
	end
	return all
end

local function distance(firstVehicle, secondVehicle)
	local firstPosition, secondPosition = firstVehicle:getPosition(), secondVehicle:getPosition()
	local offsetX, offsetY, offsetZ =
		firstPosition.x - secondPosition.x, firstPosition.y - secondPosition.y, firstPosition.z - secondPosition.z
	return math.sqrt(offsetX * offsetX + offsetY * offsetY + offsetZ * offsetZ)
end

local function vehicles(multiplayerVehicles, pair)
	local firstGameId, secondGameId =
		gameIdOf(multiplayerVehicles, pair.firstVehicle), gameIdOf(multiplayerVehicles, pair.secondVehicle)
	local firstVehicle, secondVehicle =
		firstGameId and be:getObjectByID(firstGameId), secondGameId and be:getObjectByID(secondGameId)
	if
		not firstVehicle
		or not secondVehicle
		or multiplayerVehicles.isOwn(firstGameId)
		or multiplayerVehicles.isOwn(secondGameId)
	then
		return nil
	end
	return firstVehicle, secondVehicle
end

local function syncOthers(multiplayerVehicles, now)
	local want = wanted()
	-- missing here: try again, from one side, then the other
	for key, pair in pairs(want) do
		if not here[key] then
			local firstVehicle, secondVehicle = vehicles(multiplayerVehicles, pair)
			local try = tries[key]
			if
				firstVehicle
				and firstVehicle:getActive()
				and secondVehicle:getActive()
				and (not try or now - try.at >= RETRY)
				and distance(firstVehicle, secondVehicle) < NEAR
			then
				local side = try and try.side == "first" and "second" or "first"
				tries[key] = { at = now, side = side }
				if side == "first" then
					couple(firstVehicle, pair.firstNode, true)
				else
					couple(secondVehicle, pair.secondNode, true)
				end
			end
		end
	end
	-- coupled here, but no owner reports it any more: undo it
	for key, pair in pairs(here) do
		if not want[key] and now - pair.at >= GRACE then
			local firstVehicle, secondVehicle = vehicles(multiplayerVehicles, pair)
			if firstVehicle then
				couple(firstVehicle, pair.firstNode, false)
				couple(secondVehicle, pair.secondNode, false)
				pair.at = now -- the detach hook removes it; otherwise try again later
			end
		end
	end
	for key in pairs(tries) do
		if here[key] or not want[key] then
			tries[key] = nil
		end
	end
end

local function receiveCouplings(data)
	local message = util.decode(data)
	if not message or message.playerId == nil or type(message.list) ~= "table" then
		return
	end
	local list = {}
	for _, entry in ipairs(message.list) do
		if
			type(entry) == "table"
			and type(entry.firstVehicle) == "string"
			and type(entry.secondVehicle) == "string"
			and tonumber(entry.firstNode)
			and tonumber(entry.secondNode)
		then
			local key, pair = normalize(
				entry.firstVehicle,
				tonumber(entry.firstNode),
				entry.secondVehicle,
				tonumber(entry.secondNode)
			)
			list[key] = pair
		end
	end
	reported[tostring(message.playerId)] = list
end

--== Hooks =====================================================================

function couplings.onUpdate(dtReal)
	if not util.isMP() or not util.config() then
		return
	end
	dtReal = tonumber(dtReal) or 0
	since, sinceReport = since + dtReal, sinceReport + dtReal
	if since < EVERY then
		return
	end
	since = 0
	local multiplayerVehicles = getMultiplayerVehicles()
	if not multiplayerVehicles then
		return
	end
	local all = sinceReport >= REPORT_ALL
	if all then
		sinceReport = 0
	end
	local ok, errorMessage = pcall(function()
		if changed or all then
			changed = false
			reportOwn(multiplayerVehicles, all)
		end
		syncOthers(multiplayerVehicles, os.clockhp())
	end)
	if not ok then
		util.log("E", "couplings", "coupling sync failed: " .. tostring(errorMessage))
	end
end

-- a vehicle that is gone, rebuilt or reset has no couplings any more (a reset doesn't always
-- report the detach)
local function forgetVehicle(gameId)
	local multiplayerVehicles = getMultiplayerVehicles()
	local serverId = multiplayerVehicles and serverIdOf(multiplayerVehicles, gameId)
	if not serverId then
		return
	end
	for key, pair in pairs(here) do
		if pair.firstVehicle == serverId or pair.secondVehicle == serverId then
			here[key] = nil
		end
	end
	if multiplayerVehicles.isOwn(gameId) then
		changed = true
	end
end

couplings.onVehicleDestroyed = forgetVehicle
couplings.onVehicleResetted = forgetVehicle

function couplings.onBeamMPServerLeave()
	here, reported, tries, sentKey, changed, since, sinceReport = {}, {}, {}, nil, false, 0, 0
end

function couplings.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_couplings", receiveCouplings)
end

couplings.onInit = function()
	setExtensionUnloadMode(couplings, "manual")
end

return couplings
