-- Career-Convoy :: seats: people on the seats of a vehicle (taxi passengers, people in a bus)
--
-- They are the game's seat occupants (gameplay_seatOccupants: a figure of PERSON_WEIGHT kg that shows
-- and hides on a seat made for one). A vehicle without such seats (older or mod vehicles) has none to
-- take: whoever rides in it is not seen. Who sits there looks like the one who got in: the game's figure
-- keeps the seat and its weight but is hidden, and one of ours (figures.lua) is put there every frame, right
-- before the picture is drawn. With client.customFigures off the game's figure stays; it wears one of
-- CLOTHES_COLORS: see setDown.
--   usableIn(id)        the seats of vehicle `id` passengers can take: two lists of seat ids, the rear and
--                       the front ones, each in the game's order (by name). Not the driver's, none that
--                       someone else sits on. nil: the game can't tell
--   take(id, people)    these people (seat id -> name, see figures.pick) sit in vehicle `id`, and the others
--                       put there before are gone ({}: all of them). Again with the same people: who the
--                       game took out sits down again
--   fill(id, people)    these people (a list) sit in it, on seats picked at random; who sits stays. More than
--                       it has seats: the rest is not seen
--   complain(id, text, byAll)  one of them says so and looks angry for a while (byAll: all look angry)
-- Every player sees them: the game shows them on one PC only, so who sits in your vehicles goes to the
-- server (convoy_seats) once it changed, and those of the others are taken here (SHARE_EVERY).
--
-- Messages: the server's seats.lua.

local seats = {}

local util, figures, speechBubbles

local PERSON_WEIGHT = 89 -- kg (the game's own default for a seat occupant)
local SHARE_EVERY = 1 -- s
-- the points of a seat (nodes of the game's part occupant_generic): front, rear left and right, at the
-- bottom and 0.46 m higher
local POINTS = { "1", "2l", "2r", "3", "4l", "4r" }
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

local SHOWN_RANGE = 120 -- m from the camera: farther away nobody is seen on the seats
local ANGRY_FOR = 6 -- s
local HEAD_ABOVE = 0.35 -- m: the head of the game's figure above the upper points of its seat

local taken = {} -- vehicle id -> {seat id -> name}: the people put there, also in other players' vehicles
-- vehicle id -> {seat id -> {person, data (of the vehicle as it was built), nodes (POINTS -> node id), meshes
-- (the names of the game's figure), figure (ours)}}: who is seen there as one of ours
local shown = {}
local reported = {} -- player id -> {server vehicle id -> {seat id -> name}}: what the other players sent
local sentKey = "" -- who sat in your vehicles when it was sent last, as one string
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
	return seat.occupantType == "dummy" and taken[id] ~= nil and taken[id][seat.seatId] ~= nil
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

--== Our own people on the seats =================================================

-- The nodes of a seat by POINTS, or nil (a seat built another way).
local function nodesOf(vehicleData, seatId)
	local byName, nodes = {}, {}
	for nodeId, node in pairs(vehicleData.nodes or {}) do
		if node.name then
			byName[node.name] = node.cid or nodeId
		end
	end
	for _, point in ipairs(POINTS) do
		nodes[point] = byName["ocp" .. seatId .. point]
		if not nodes[point] then
			return nil
		end
	end
	return nodes
end

-- The middle of a seat's points now and its directions (a frame, see figurePoses.lua).
local function seatFrame(vehicle, nodes)
	local base, points = vec3(vehicle:getPositionXYZ()), {}
	for point, node in pairs(nodes) do
		points[point] = base + vec3(vehicle:getNodePositionXYZ(node))
	end
	local low = (points["1"] + (points["2l"] + points["2r"]) * 0.5) * 0.5
	local high = (points["3"] + (points["4l"] + points["4r"]) * 0.5) * 0.5
	local up = (high - low):normalized()
	local left = points["2l"] - points["2r"] + points["4l"] - points["4r"]
	left = (left - up * left:dot(up)):normalized()
	return { origin = low, left = left, ahead = left:cross(up), up = up }
end

-- The names of the meshes of the game's figure on a seat.
local function gameMeshes(vehicleData, partPath)
	local meshes = {}
	for _, list in ipairs({ vehicleData.flexbodies or {}, vehicleData.props or {} }) do
		for _, entry in pairs(list) do
			local kind = entry.originalMesh or entry.mesh
			if entry.partPath == partPath and (kind == "character_torso" or kind == "character_head") then
				table.insert(meshes, entry.mesh)
			end
		end
	end
	return meshes
end

-- The game shows its figures again whenever something changes in the vehicle.
local function hideGameFigure(vehicle, entry)
	for _, mesh in ipairs(entry.meshes) do
		if vehicle:getMeshAlpha(mesh) > 0 then
			vehicle:setMeshAlpha(0, mesh)
		end
	end
end

-- Everyone put into vehicle `id` is seen there as one of ours, and nobody else. Where that doesn't work the
-- game's figure stays.
local function showPeople(id)
	local vehicle = be:getObjectByID(id)
	local data = vehicle and core_vehicle_manager.getVehicleData(id)
	local isCustom = figures.areCustom() and settings.getValue("enableSeatOccupants", true) ~= false
	local people = data and isCustom and taken[id] or {}
	local before, now, wasShown = shown[id] or {}, {}, false
	local seat = vehicle and util.vehicleKind(util.modelOf(vehicle)) == "bus" and "bus" or "car"
	for _, place in ipairs(next(people) and passengerSeats(id) or {}) do
		local seatId, person = place.seatId, people[place.seatId]
		local entry = before[seatId]
		if entry and entry.person == person and entry.data == data.vdata then
			now[seatId], before[seatId] = entry, nil
		elseif person then
			local nodes = nodesOf(data.vdata, seatId)
			if nodes then
				entry = { person = person, data = data.vdata, nodes = nodes, angryLeft = 0 }
				entry.meshes = gameMeshes(data.vdata, place.partPath)
				entry.figure = figures.sit(person, seat)
				hideGameFigure(vehicle, entry)
				now[seatId] = entry
			end
		end
	end
	for _, entry in pairs(before) do
		figures.remove({ entry.figure })
		wasShown = true
	end
	shown[id] = next(now) and now or nil
	if wasShown and not isCustom and vehicle then
		seatSystem().refreshOccupantMeshes(id)
	end
end

-- Puts ours where the seats are now.
local function putOnSeats(id, seconds)
	local vehicle = be:getObjectByID(id)
	if not vehicle then
		return
	end
	local isNear = vehicle:getPosition():distance(core_camera.getPosition()) <= SHOWN_RANGE
	for _, entry in pairs(shown[id]) do
		hideGameFigure(vehicle, entry)
		if isNear then
			entry.angryLeft = entry.angryLeft - seconds
			entry.figure.mood = entry.angryLeft > 0 and "angry" or nil
			figures.putOnSeat(entry.figure, seatFrame(vehicle, entry.nodes), seconds)
		else
			figures.hide(entry.figure)
		end
	end
end

--== Sitting down ================================================================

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

function seats.take(id, people)
	local sitting = {}
	local all, seatOccupants = passengerSeats(id)
	for _, seat in ipairs(all) do
		local seatId = seat.seatId
		if isOurs(id, seat) then
			if people[seatId] then
				sitting[seatId] = people[seatId]
			else
				pcall(seatOccupants.clearDummyOccupant, id, seatId)
			end
		elseif people[seatId] and not seat.occupied then
			sitting[seatId] = setDown(seatOccupants, id, seatId) and people[seatId] or nil
		end
	end
	taken[id] = next(sitting) and sitting or nil
	showPeople(id)
end

function seats.fill(id, people)
	local sitting, free, standing = {}, {}, shallowcopy(people)
	local rear, front = seats.usableIn(id)
	for _, list in ipairs({ rear or {}, front or {} }) do
		for _, seatId in ipairs(list) do
			local person = taken[id] and taken[id][seatId]
			local index = person and arrayFindValueIndex(standing, person)
			if index then
				sitting[seatId] = table.remove(standing, index)
			else
				table.insert(free, seatId)
			end
		end
	end
	while #standing > 0 and #free > 0 do
		sitting[table.remove(free, math.random(#free))] = table.remove(standing, 1)
	end
	seats.take(id, sitting)
end

-- Where the head of whoever sits there is now, or nil (nobody, or it can't be told).
local function headOf(id, seatId)
	local entry = shown[id] and shown[id][seatId]
	if entry then
		return entry.figure and figures.headOf(entry.figure) or nil
	end
	local vehicle = taken[id] and taken[id][seatId] and be:getObjectByID(id)
	local points = vehicle and nodesOf(core_vehicle_manager.getVehicleData(id).vdata, seatId)
	local frame = points and seatFrame(vehicle, points)
	return frame and frame.origin + frame.up * (0.46 + HEAD_ABOVE) or nil
end

function seats.complain(id, text, byAll)
	local seatIds = tableKeys(taken[id] or {})
	local speaker = seatIds[math.random(math.max(1, #seatIds))]
	for seatId, entry in pairs(shown[id] or {}) do
		if byAll or seatId == speaker then
			entry.angryLeft = ANGRY_FOR
		end
	end
	speechBubbles.say(text, function()
		return speaker and headOf(id, speaker)
	end, id)
end

--== For every player ============================================================

-- Who sits in your vehicles goes to the server if it changed.
local function shareOwn(multiplayerVehicles)
	local own, keys = {}, {}
	for id, sitting in pairs(taken) do
		local serverId = util.isOwnVehicle(id) and util.serverIdOf(multiplayerVehicles, id)
		if serverId then
			own[serverId] = sitting
			for seatId, person in pairs(sitting) do
				table.insert(keys, serverId .. ":" .. seatId .. ":" .. person)
			end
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
	local seen = {}
	for _, vehicles in pairs(reported) do
		for serverId, people in pairs(vehicles) do
			local id = util.gameIdOf(multiplayerVehicles, serverId)
			if id and not util.isOwnVehicle(id) then
				seen[id] = true
				seats.take(id, people)
			end
		end
	end
	for id in pairs(taken) do
		if not seen[id] and not util.isOwnVehicle(id) then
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
	for id in pairs(taken) do
		showPeople(id) -- the vehicle was rebuilt or the server's setting changed
	end
	local multiplayerVehicles = util.isMP() and util.multiplayerVehicles()
	if multiplayerVehicles then
		shareOwn(multiplayerVehicles)
		showOthers(multiplayerVehicles)
	end
end

-- Right before the picture is drawn: this way they don't lag behind the vehicle.
function seats.onPreRender(_, simulationSeconds)
	for id in pairs(shown) do
		putOnSeats(id, tonumber(simulationSeconds) or 0)
	end
end

local function removeFigures(id)
	for _, entry in pairs(shown[id] or {}) do
		figures.remove({ entry.figure })
	end
	shown[id] = nil
end

-- Built anew: its points are others now. Who sits there is shown again within SHARE_EVERY s.
function seats.onVehicleSpawned(id)
	removeFigures(id)
end

-- The map goes, and with it the vehicles and our figures.
function seats.onClientEndMission()
	taken, shown = {}, {}
end

function seats.onVehicleDestroyed(id)
	removeFigures(id)
	taken[id] = nil
end

function seats.onBeamMPServerLeave()
	for id in pairs(shown) do
		removeFigures(id)
	end
	taken, reported, sentKey, sinceShare = {}, {}, "", 0
end

function seats.onExtensionLoaded()
	util = extensions.careerConvoy_util
	figures = extensions.careerConvoy_figures
	speechBubbles = extensions.careerConvoy_speechBubbles
	util.on("convoy_seats", receiveSeats)
end

seats.onInit = function()
	setExtensionUnloadMode(seats, "manual")
end

return seats
