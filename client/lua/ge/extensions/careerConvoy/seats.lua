-- Career-Convoy :: seats: people on the seats of a vehicle (taxi passengers, people in a bus)
--
-- They are the game's seat occupants (gameplay_seatOccupants: a figure of PERSON_WEIGHT kg that shows
-- and hides on a seat made for one). A vehicle without such seats (older or mod vehicles) has none to
-- take: whoever rides in it is not seen. They wear one of CLOTHES_COLORS: see setDown.
--   usableIn(id)        the seats of vehicle `id` passengers can take: two lists of seat ids, the rear and
--                       the front ones, each in the game's order (by name). Not the driver's, none that
--                       someone else sits on. nil: the game can't tell
--   take(id, seatIds)   people sit on these seats of vehicle `id`, and the others put there before are gone
--                       ({}: all of them). Again with the same seats: who the game took out sits down again
--   fill(id, count)     `count` people sit in it, on seats picked at random; who sits stays. More than it
--                       has seats: the rest is not seen
--   complain(id, text)  one of them says so, in a speech bubble (speechBubbles.lua)
-- Every player sees them: the game shows them on one PC only, so the seats taken in your vehicles go to
-- the server (convoy_seats) once they changed, and those of the others are taken here (SHARE_EVERY).
--
-- Messages: the server's seats.lua.

local seats = {}

local util, speechBubbles

local PERSON_WEIGHT = 89 -- kg (the game's own default for a seat occupant)
local SHARE_EVERY = 1 -- s
-- red, green and blue (0..255): blue, gray, brown, olive, wine, green, beige, teal, black
local CLOTHES_COLORS = {
	{ 38, 52, 84 },
	{ 92, 94, 98 },
	{ 92, 68, 48 },
	{ 84, 88, 54 },
	{ 96, 38, 46 },
	{ 44, 74, 58 },
	{ 150, 136, 112 },
	{ 42, 84, 92 },
	{ 40, 40, 44 },
}
local GAME_COLOR_LOWEST, GAME_COLOR_HIGHEST = 64, 240 -- what the game picks each part of a color from

-- the upper points of a seat (nodes of the game's part occupant_generic), front, rear left and right, and how
-- far above their middle the head is
local UPPER_POINTS, HEAD_ABOVE = { "3", "4l", "4r" }, 0.35 -- m

local taken = {} -- vehicle id -> {seat id -> true}: the people put there, also in other players' vehicles
local reported = {} -- player id -> {server vehicle id -> list of seat ids}: what the other players sent
local sentKey = "" -- the own seats sent last, as one string
local sinceShare = 0

--== The seats of a vehicle ======================================================

-- The game's seat occupants (newer game versions), or nil.
local function seatSystem()
	local seatOccupants = util.extension("gameplay_seatOccupants")
	return seatOccupants
			and type(seatOccupants.getSeats) == "function"
			and type(seatOccupants.setDummyOccupant) == "function"
			and seatOccupants
		or nil
end

-- The passenger seats of a vehicle (gameplay_seatOccupants.getSeats), {} without any, and the seat system.
local function passengerSeats(id)
	local seatOccupants = seatSystem()
	if not seatOccupants or not id or not be:getObjectByID(id) then
		return {}
	end
	local ok, all = pcall(seatOccupants.getSeats, id)
	local out = {}
	for _, seat in ipairs(ok and type(all) == "table" and all or {}) do
		if type(seat.seatId) == "string" and not seat.isDriver then
			table.insert(out, seat)
		end
	end
	return out, seatOccupants
end

-- Whether one of the people put there sits on this seat (an entry of passengerSeats).
local function isOurs(id, seat)
	return seat.occupantType == "dummy" and taken[id] ~= nil and taken[id][seat.seatId] == true
end

function seats.usableIn(id)
	local all = passengerSeats(id)
	if #all == 0 then
		return nil
	end
	local rear, front = {}, {}
	for _, seat in ipairs(all) do
		if not seat.occupied or isOurs(id, seat) then
			table.insert(seat.seatId:sub(1, 1) == "F" and front or rear, seat.seatId)
		end
	end
	return rear, front
end

-- A person sits down on a seat; returns whether it worked. The game gives everyone a random, garish
-- color and has no setting for it: while it seats this one, its random numbers for the color are those
-- of our clothes. Should the game pick colors another way one day, they are garish again.
local function setDown(seatOccupants, id, seatId)
	local color = CLOTHES_COLORS[math.random(#CLOTHES_COLORS)]
	local gameRandom, part = math.random, 0
	math.random = function(...)
		local lowest, highest = ...
		if part < #color and lowest == GAME_COLOR_LOWEST and highest == GAME_COLOR_HIGHEST then
			part = part + 1
			return color[part]
		end
		return gameRandom(...)
	end
	local ok, seated = pcall(seatOccupants.setDummyOccupant, id, seatId, PERSON_WEIGHT)
	math.random = gameRandom
	return ok and seated == true
end

function seats.take(id, seatIds)
	local wanted, sitting = {}, {}
	for _, seatId in ipairs(seatIds) do
		wanted[seatId] = true
	end
	local all, seatOccupants = passengerSeats(id)
	for _, seat in ipairs(all) do
		local seatId = seat.seatId
		if isOurs(id, seat) then
			if wanted[seatId] then
				sitting[seatId] = true
			else
				pcall(seatOccupants.clearDummyOccupant, id, seatId)
			end
		elseif wanted[seatId] and not seat.occupied then
			sitting[seatId] = setDown(seatOccupants, id, seatId) or nil
		end
	end
	taken[id] = next(sitting) and sitting or nil
end

function seats.fill(id, count)
	local sitting, free = {}, {}
	local rear, front = seats.usableIn(id)
	for _, list in ipairs({ rear or {}, front or {} }) do
		for _, seatId in ipairs(list) do
			table.insert(taken[id] and taken[id][seatId] and sitting or free, seatId)
		end
	end
	while #sitting > count do
		table.remove(sitting, math.random(#sitting))
	end
	while #sitting < count and #free > 0 do
		table.insert(sitting, table.remove(free, math.random(#free)))
	end
	seats.take(id, sitting)
end

--== What they say ===============================================================

-- The nodes around the head of whoever sits on a seat (UPPER_POINTS), or nil (a seat built another way).
local function headNodes(vehicleData, seatId)
	local nodes = {}
	for nodeId, node in pairs(vehicleData.nodes or {}) do
		for _, point in ipairs(UPPER_POINTS) do
			if node.name == "ocp" .. seatId .. point then
				nodes[point] = node.cid or nodeId
			end
		end
	end
	return nodes["3"] and nodes["4l"] and nodes["4r"] and nodes or nil
end

-- A function that returns where the head of whoever sits there is now (nil: it can't be told, such as
-- without a seat id: nobody is seen).
local function headFinder(id, seatId)
	local data = core_vehicle_manager.getVehicleData(id)
	local builtAs = data and data.vdata
	local nodes = builtAs and seatId and headNodes(builtAs, seatId)
	return function()
		local vehicle, now = be:getObjectByID(id), core_vehicle_manager.getVehicleData(id)
		-- built anew: its nodes are others now
		if not nodes or not vehicle or not now or now.vdata ~= builtAs then
			return nil
		end
		local function at(point)
			return vec3(vehicle:getNodePositionXYZ(nodes[point]))
		end
		local middle = (at("3") + (at("4l") + at("4r")) * 0.5) * 0.5
		return vec3(vehicle:getPositionXYZ()) + middle + vehicle:getDirectionVectorUp() * HEAD_ABOVE
	end
end

function seats.complain(id, text)
	local seatIds = tableKeys(taken[id] or {})
	local speaker = seatIds[math.random(math.max(1, #seatIds))]
	speechBubbles.say(text, headFinder(id, speaker), id)
end

--== For every player ============================================================

-- The seats taken in your vehicles go to the server if they changed.
local function shareOwn(multiplayerVehicles)
	local own, keys = {}, {}
	for id, sitting in pairs(taken) do
		local serverId = util.isOwnVehicle(id) and util.serverIdOf(multiplayerVehicles, id)
		if serverId then
			own[serverId] = {}
			for seatId in pairs(sitting) do
				table.insert(own[serverId], seatId)
			end
			table.sort(own[serverId])
			table.insert(keys, serverId .. ":" .. table.concat(own[serverId], ","))
		end
	end
	table.sort(keys)
	local key = table.concat(keys, ";")
	if key ~= sentKey then
		sentKey = key
		util.send("convoy_seats", { vehicles = own })
	end
end

-- People sit in the other players' vehicles as reported, also once one spawned late or was rebuilt here.
local function showOthers(multiplayerVehicles)
	local shown = {}
	for _, vehicles in pairs(reported) do
		for serverId, seatIds in pairs(vehicles) do
			local id = util.gameIdOf(multiplayerVehicles, serverId)
			if id and not util.isOwnVehicle(id) then
				shown[id] = true
				seats.take(id, seatIds)
			end
		end
	end
	for id in pairs(taken) do
		if not shown[id] and not util.isOwnVehicle(id) then
			seats.take(id, {})
		end
	end
end

local function receiveSeats(data)
	local message = util.decode(data)
	if message and message.playerId ~= nil and type(message.vehicles) == "table" then
		reported[tostring(message.playerId)] = message.vehicles
	end
end

--== Hooks =====================================================================

function seats.onUpdate(dtReal)
	sinceShare = sinceShare + (tonumber(dtReal) or 0)
	if sinceShare < SHARE_EVERY then
		return
	end
	sinceShare = 0
	local multiplayerVehicles = util.isMP() and util.multiplayerVehicles()
	if multiplayerVehicles then
		shareOwn(multiplayerVehicles)
		showOthers(multiplayerVehicles)
	end
end

function seats.onVehicleDestroyed(id)
	taken[id] = nil
end

function seats.onBeamMPServerLeave()
	taken, reported, sentKey, sinceShare = {}, {}, "", 0
end

function seats.onExtensionLoaded()
	util = extensions.careerConvoy_util
	speechBubbles = extensions.careerConvoy_speechBubbles
	util.on("convoy_seats", receiveSeats)
end

seats.onInit = function()
	setExtensionUnloadMode(seats, "manual")
end

return seats
