-- Career-Convoy :: casinoRoom: the room inside the casino on West Coast USA
--
-- The room is a model of the mod (levels/west_coast_usa/art/shapes/careerConvoy/casino_room/,
-- made by tools/casino/): floor, walls, ceiling, the door, the tables, slot machines and the
-- cashier, hidden inside the casino building. Two models: the room with its door, which collides
-- as it looks, and the furniture, which collides only with plain blocks for the tables, the slot
-- machines and the cashier (no edge to get stuck on; stools you walk through).
-- On the big map and the minimap a pin marks the entrance (no marker on the ground: the
-- column there is the way in).
-- It lies across the building behind its entrance (MIDDLE, turned with FACING): its front wall
-- faces the street like the building's front. It is placed when the map is ready (like the
-- building signs) and removed when you leave the server; then the game builds its collision
-- again, so you can walk on its floor.
--   in    on foot in your career, without a job: a column of light in front of the casino's door.
--         Stand in it for WAIT s and you are inside, next to the door.
--   out   the ring on the floor at the door inside: stand in it for WAIT s and you are outside,
--         in front of the door again.
--   cashier  lines around the rug in front of the cashier's windows (green while you stand on it):
--         stand on it for WAIT s and the cashier opens (chips.lua); once more only after you
--         stepped off it.
--   blackjack  the same around each stool at the blackjack table: the game opens (blackjack.lua).
--   roulette  the same around each stool at the roulette table: the table opens (roulette.lua).
--   poker   the same around each stool at the poker table: its lobbies open (poker.lua).
--   slots   the same around the stool of each slot machine: the game opens (slots.lua).
--   jukebox the same in front of the jukebox: it opens (jukebox.lua, which also asks
--         jukeboxHearing() how far you are from its sound).
--   light while you are inside, a light shines from each lamp: over the tables, at the cashier and
--         on the wall columns, a faint green one at the exit sign, a soft one at the slot machines'
--         screens (only then: lights cost frames); the jukebox's light slowly runs
--         through the colors (JUKEBOX_CYCLE).
-- casino_room.json (written by the same tool) names the models and says where the exit ring, the
-- place you arrive at, the cashier's rug, the blackjack, roulette and poker stools, the slot
-- machines' stools, the jukebox (where you stand, where its sound and its light are) and the
-- lights are (each with its radius and
-- brightness), in m in the room: x right, y towards the back wall, seen from the front wall; 0, 0
-- is the middle of the floor.

local casinoRoom = {}

local util

local MODEL = "/levels/west_coast_usa/art/shapes/careerConvoy/casino_room/casino_room.json"
local OBJECT_NAME = "careerConvoyCasinoRoom"
local LEVEL = "west_coast_usa"

-- the casino's entrance: the glass wall at the back of the recess under the sign (z: the ground)
local DOOR = { x = -508.147, y = 256.959, z = 102.587 }
local FACING = 133.2 -- degrees the building's front faces (0 north, 90 east, 180 south)
-- the middle of the room's floor: its front wall about 3.5 m behind the entrance's glass wall, so
-- the stone pillars around the entrance stay outside the room; about halfway between the
-- building's side walls; high enough that the ground under the building (it rises to the back)
-- stays below the floor
local MIDDLE = { x = -513.762, y = 265.489, z = 103.3 }
local ENTRANCE_OUT = 1.5 -- m in front of the door: the middle of the column to walk into
local ARRIVE_OUT = 3.5 -- m in front of the door: where you come out
local ZONE_RADIUS = 0.9 -- m: the column outside and the ring inside
local WAIT = 1.5 -- s to stand in the column or the ring
local SEAT_HALF = 0.35 -- m: half the side of the square around a stool

local LIGHT_COLOR = "1 0.7 0.42 1" -- warm, like old bulbs (a light of the layout may have its own)
local JUKEBOX_CYCLE = 24 -- s the jukebox's light takes through all colors
local COLOR_STEP = 0.1 -- s between two changes of its color

local POI = "careerConvoyCasino" -- id and type of the point of interest on the map
local ICON = "poi_entrance_round" -- big map pin, like the license office's (the game's icon atlas)
local LIST_ICON = "doorIn" -- big map list (the UI's icon font, other names than the atlas)

local room = nil -- {objects, middle = {x, y, z}, turn (radians), layout = casino_room.json}
local lights = {} -- the light objects while you are inside
local jukeboxLight = nil -- the jukebox's light (one of lights)
local colorWait = 0 -- s until its color changes again
local standing = 0 -- s you stand in the column or a ring
local used = nil -- the label of the zone you used and still stand in (it waits until you step out)
local broken = false -- the update failed once: logged, not tried again

--== Where things are ===========================================================

local function headingDirection(degrees)
	local radians = math.rad(degrees)
	return { x = math.sin(radians), y = math.cos(radians) }
end

-- The world point of a point in the room (m: right, back, up from the middle of the floor).
local function toWorld(right, back, up)
	local cosine, sine = math.cos(room.turn), math.sin(room.turn)
	return {
		x = room.middle.x + right * cosine - back * sine,
		y = room.middle.y + right * sine + back * cosine,
		z = room.middle.z + (up or 0),
	}
end

-- The room's point (right, back, up) of a world point.
local function toRoom(point)
	local cosine, sine = math.cos(room.turn), math.sin(room.turn)
	local offsetX, offsetY = point.x - room.middle.x, point.y - room.middle.y
	return offsetX * cosine + offsetY * sine, -offsetX * sine + offsetY * cosine, point.z - room.middle.z
end

local function isInside(point)
	local size = room.layout.size
	local right, back, up = toRoom(point)
	return math.abs(right) <= size[1] / 2 and math.abs(back) <= size[2] / 2 and up > -1 and up < size[3]
end

-- In front of the door, `distance` m out.
local function outside(distance)
	local out = headingDirection(FACING)
	return { x = DOOR.x + out.x * distance, y = DOOR.y + out.y * distance, z = DOOR.z }
end

--== The room ==================================================================

local function place()
	if room or scenetree.findObject(OBJECT_NAME) then
		return
	end
	local layout = jsonReadFile(MODEL)
	if type(layout) ~= "table" or type(layout.shape) ~= "string" or type(layout.size) ~= "table" then
		util.log("W", "casino", "no room model in " .. MODEL)
		return
	end
	-- the room's back (+y) points into the building, so its front wall faces the street
	local inward = headingDirection(FACING + 180)
	local turn = math.atan2(inward.y, inward.x) - math.pi / 2
	-- the game turns a model so that its +y points this way
	local rotation = quatFromDir(vec3(-math.sin(turn), math.cos(turn), 0), vec3(0, 0, 1))
	local function placeModel(shape, collision, name)
		local object = createObject("TSStatic")
		object.shapeName = shape
		object:setField("collisionType", 0, collision)
		object:setPosRot(MIDDLE.x, MIDDLE.y, MIDDLE.z, rotation.x, rotation.y, rotation.z, rotation.w)
		object:registerObject(name)
		-- part of the map: the game removes it with the map
		scenetree.MissionGroup:addObject(object)
		return object
	end
	local objects = { placeModel(layout.shape, "Visible Mesh Final", OBJECT_NAME) }
	-- the furniture collides only with plain blocks for its tables, slot machines and cashier: an
	-- edge that sticks out would catch you; stools you walk through
	if type(layout.furniture) == "string" then
		table.insert(objects, placeModel(layout.furniture, "Collision Mesh", OBJECT_NAME .. "Furniture"))
	end
	room = { objects = objects, middle = MIDDLE, turn = turn, layout = layout }
	-- objects placed after loading have no collision until the game builds it again
	local started = os.clock()
	local ok, errorMessage = pcall(function()
		be:reloadStaticCollision(true)
	end)
	if ok then
		util.log("I", "casino", string.format("room placed, collision built in %.2f s", os.clock() - started))
	else
		util.log("W", "casino", "room placed, but its collision failed: " .. tostring(errorMessage))
	end
end

local function lightsOn()
	for index, spot in ipairs(room.layout.lights or {}) do
		local light = createObject("PointLight")
		local position = toWorld(spot[1], spot[2], spot[3])
		light:setField("radius", 0, tostring(spot[4]))
		light:setField("brightness", 0, tostring(spot[5]))
		local color = type(spot[6]) == "table" and string.format("%s %s %s 1", spot[6][1], spot[6][2], spot[6][3])
			or LIGHT_COLOR
		light:setField("color", 0, color)
		light:setField("castShadows", 0, "0")
		light:setPosRot(position.x, position.y, position.z, 0, 0, 0, 1)
		light:registerObject(OBJECT_NAME .. "Light" .. index)
		table.insert(lights, light)
	end
	local spot = room.layout.jukeboxLight
	if spot then
		jukeboxLight = createObject("PointLight")
		local position = toWorld(spot[1], spot[2], spot[3])
		jukeboxLight:setField("radius", 0, tostring(spot[4]))
		jukeboxLight:setField("brightness", 0, tostring(spot[5]))
		jukeboxLight:setField("castShadows", 0, "0")
		jukeboxLight:setPosRot(position.x, position.y, position.z, 0, 0, 0, 1)
		jukeboxLight:registerObject(OBJECT_NAME .. "JukeboxLight")
		table.insert(lights, jukeboxLight)
	end
end

-- The jukebox's light a little further through the colors of the rainbow.
local function cycleJukeboxLight(seconds)
	colorWait = colorWait - seconds
	if not jukeboxLight or colorWait > 0 then
		return
	end
	colorWait = COLOR_STEP
	local hue = (os.clock() / JUKEBOX_CYCLE) % 1 * 6
	local rising = hue % 1
	local color = ({
		{ 1, rising, 0 },
		{ 1 - rising, 1, 0 },
		{ 0, 1, rising },
		{ 0, 1 - rising, 1 },
		{ rising, 0, 1 },
		{ 1, 0, 1 - rising },
	})[math.floor(hue) + 1]
	jukeboxLight:setField("color", 0, string.format("%.2f %.2f %.2f 1", color[1], color[2], color[3]))
end

local function lightsOff()
	for _, light in ipairs(lights) do
		pcall(function()
			light:delete()
		end)
	end
	lights, jukeboxLight = {}, nil
end

local function removeRoom()
	lightsOff()
	for _, object in ipairs(room and room.objects or {}) do
		pcall(function()
			object:delete()
		end)
	end
	room = nil
end

--== In and out ==================================================================

-- Puts you (on foot) at `point`, looking towards `direction` {x, y}.
local function teleport(point, direction)
	local id = be:getPlayerVehicleID(0)
	local walker = id and id >= 0 and be:getObjectByID(id)
	if not walker or not (spawn and type(spawn.safeTeleport) == "function") then
		return
	end
	local rotation = quatFromDir(vec3(direction.x, direction.y, 0), vec3(0, 0, 1))
	local ok, errorMessage =
		pcall(spawn.safeTeleport, walker, vec3(point.x, point.y, point.z), rotation, nil, nil, nil, nil, false)
	if not ok then
		util.log("E", "casino", "teleport failed: " .. tostring(errorMessage))
	end
end

local function goIn()
	local arrive = room.layout.arrive
	local cosine, sine = math.cos(room.turn), math.sin(room.turn)
	-- facing into the room (its +x)
	teleport(toWorld(arrive[1], arrive[2], 0.1), { x = cosine, y = sine })
end

local function goOut()
	teleport(outside(ARRIVE_OUT), headingDirection(FACING))
end

-- Whether you may go in now: career running, on foot, no job.
local function mayEnter()
	local jobs = util.extension("careerConvoy_jobs")
	return util.careerActive() and not (jobs and jobs.getActive())
end

local function openCashier()
	local chips = util.extension("careerConvoy_chips")
	if chips then
		chips.openCashier()
	end
end

-- What opens casino game `game` (its extension careerConvoy_<game>).
local function gameOpener(game)
	return function()
		local extension = util.extension("careerConvoy_" .. game)
		if extension then
			extension.open()
		end
	end
end

-- A square of SEAT_HALF around `middle` [x, y] that opens a game.
local function seatZone(middle, label, action)
	return {
		point = toWorld(middle[1], middle[2], 0),
		area = { middle[1] - SEAT_HALF, middle[2] - SEAT_HALF, middle[1] + SEAT_HALF, middle[2] + SEAT_HALF },
		label = label,
		action = action,
	}
end

-- The zones you can stand in now: {point, label, action, ceiling (inside: the room's ceiling)};
-- an area on the floor also has `area` (its corners in the room: right, back, right, back).
local function zonesFor(walking, inside)
	if inside then
		local exit, cashier, ceiling = room.layout.exit, room.layout.cashier, room.layout.size[3]
		local zones = { { point = toWorld(exit[1], exit[2], 0), label = "Leave", action = goOut, ceiling = ceiling } }
		if cashier then
			table.insert(zones, {
				point = toWorld((cashier[1] + cashier[3]) / 2, (cashier[2] + cashier[4]) / 2, 0),
				area = {
					math.min(cashier[1], cashier[3]),
					math.min(cashier[2], cashier[4]),
					math.max(cashier[1], cashier[3]),
					math.max(cashier[2], cashier[4]),
				},
				label = "Cashier",
				action = openCashier,
			})
		end
		for seat, middle in ipairs(room.layout.blackjack or {}) do
			table.insert(zones, seatZone(middle, "Blackjack " .. seat, gameOpener("blackjack")))
		end
		for seat, middle in ipairs(room.layout.roulette or {}) do
			table.insert(zones, seatZone(middle, "Roulette " .. seat, gameOpener("roulette")))
		end
		for seat, middle in ipairs(room.layout.poker or {}) do
			table.insert(zones, seatZone(middle, "Poker " .. seat, gameOpener("poker")))
		end
		for machine, middle in ipairs(room.layout.slots or {}) do
			table.insert(zones, seatZone(middle, "Slots " .. machine, gameOpener("slots")))
		end
		if room.layout.jukebox then
			table.insert(zones, seatZone(room.layout.jukebox, "Jukebox", gameOpener("jukebox")))
		end
		return zones
	elseif walking and mayEnter() then
		return { { point = outside(ENTRANCE_OUT), label = "Walk in", action = goIn } }
	end
	return {}
end

local function inZone(zone, walking)
	if math.abs(walking.z - zone.point.z) >= 2 then
		return false
	end
	if zone.area then
		local right, back = toRoom(walking)
		local area = zone.area
		return right >= area[1] and right <= area[3] and back >= area[2] and back <= area[4]
	end
	local offsetX, offsetY = walking.x - zone.point.x, walking.y - zone.point.y
	return offsetX * offsetX + offsetY * offsetY <= ZONE_RADIUS * ZONE_RADIUS
end

-- An area on the floor: thin lines around it, blue, green while you stand in it.
local function drawArea(zone, waiting)
	if not (debugDrawer and ColorF and vec3) then
		return
	end
	local area = zone.area
	local corners = {
		toWorld(area[1], area[2], 0.03),
		toWorld(area[3], area[2], 0.03),
		toWorld(area[3], area[4], 0.03),
		toWorld(area[1], area[4], 0.03),
	}
	local red, green, blue = 0.25, 0.55, 1
	if waiting then
		red, green, blue = 0.3, 0.9, 0.45
	end
	for index, from in ipairs(corners) do
		local to = corners[index % #corners + 1]
		local fromPoint, toPoint = vec3(from.x, from.y, from.z), vec3(to.x, to.y, to.z)
		debugDrawer:drawCylinder(fromPoint, toPoint, 0.025, ColorF(red, green, blue, 0.95))
		debugDrawer:drawCylinder(fromPoint, toPoint, 0.07, ColorF(red, green, blue, 0.15))
	end
end

local function update(seconds)
	local walking = util.walkingPosition()
	local inside = walking and isInside(walking)
	if inside and #lights == 0 then
		lightsOn()
	elseif not inside and #lights > 0 then
		lightsOff()
	end
	cycleJukeboxLight(seconds)
	local jobs = util.extension("careerConvoy_jobs")
	local standingIn = nil
	for _, zone in ipairs(zonesFor(walking, inside)) do
		local standsIn = inZone(zone, walking)
		if standsIn then
			standingIn = zone
		end
		-- a zone that was used waits until you step out of it
		local waitLeft = standsIn and used ~= zone.label and math.max(0, WAIT - standing) or nil
		if zone.area then
			drawArea(zone, waitLeft ~= nil)
		elseif jobs then
			jobs.drawDropOff(zone.point, ZONE_RADIUS, zone.label, waitLeft, "Casino", zone.ceiling)
		end
	end
	if not standingIn or used == standingIn.label then
		standing = 0
		used = standingIn and used or nil
		return
	end
	standing = standing + seconds
	if standing >= WAIT then
		standing, used = 0, standingIn.label
		standingIn.action()
	end
end

--- Whether the casino is on this map and open (the room is placed): the welcome dialog names it then.
function casinoRoom.isPlaced()
	return room ~= nil
end

--- How far you are (your vehicle, or you on foot) from the jukebox's sound (m), and whether you are
--- in the room; nil when there is no room or no jukebox.
function casinoRoom.jukeboxHearing()
	local sound = room and room.layout.jukeboxSound
	local position = sound and util.myPosition()
	if not position then
		return nil
	end
	return util.distance(position, toWorld(sound[1], sound[2], sound[3])), isInside(position)
end

--== Hooks =====================================================================

-- The game collects the points of interest of a map: only a pin on the big map and the minimap.
function casinoRoom.onGetRawPoiListForLevel(level, elements)
	if level ~= LEVEL or not util.isMP() or not util.careerActive() then
		return
	end
	local entrance = outside(ENTRANCE_OUT)
	local position = vec3(entrance.x, entrance.y, entrance.z)
	table.insert(elements, {
		id = POI,
		data = { type = POI, id = POI, date = 0 },
		markerInfo = {
			bigmapMarker = {
				pos = position,
				icon = ICON,
				cardIcon = LIST_ICON,
				name = "Casino",
				description = "Walk in at the door.",
				previews = {},
			},
		},
	})
end

function casinoRoom.onCareerActive()
	util.refreshPois()
end

function casinoRoom.onWorldReadyState(state)
	local level = type(getCurrentLevelIdentifier) == "function" and getCurrentLevelIdentifier() or nil
	if state ~= 2 or level ~= LEVEL or not util.isMP() then
		return
	end
	local ok, errorMessage = pcall(place)
	if not ok then
		util.log("W", "casino", "could not place the room: " .. tostring(errorMessage))
	end
end

function casinoRoom.onUpdate(dtReal)
	if not room or broken then
		return
	end
	local ok, errorMessage = pcall(update, tonumber(dtReal) or 0)
	if not ok then
		broken = true
		util.log("E", "casino", "casino room failed: " .. tostring(errorMessage))
		pcall(lightsOff)
	end
end

-- The map goes away and the room with it.
function casinoRoom.onClientEndMission()
	lights, jukeboxLight, room, standing, used = {}, nil, nil, 0, nil
end

function casinoRoom.onBeamMPServerLeave()
	removeRoom()
	util.refreshPois()
end

function casinoRoom.onExtensionLoaded()
	util = extensions.careerConvoy_util
	-- The mod was reloaded while the map was already ready.
	if rawget(_G, "worldReadyState") == 2 then
		casinoRoom.onWorldReadyState(2)
	end
end

casinoRoom.onInit = function()
	setExtensionUnloadMode(casinoRoom, "manual")
end

return casinoRoom
