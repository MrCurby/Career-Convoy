-- Career-Convoy :: busLines: the bus lines of the map (for the bus jobs)
--
-- The game's maps bring their bus lines along (levels/<map>/buslines/*.buslines.json, made for the
-- game's own bus mode): West Coast USA has six, most of them in both directions, each direction
-- a line of its own here. Their stops are triggers on the map; the game's core_busRouteManager
-- looks them up and also feeds the signs of a bus (showOn). A map without such files has no lines.
--   list()           this map's lines, {} until they are worked out: that takes LEGS_PER_FRAME ways
--                    from stop to stop a frame, begins with the first call, and then the Jobs app
--                    gets told (jobs.refreshApp)
--   byPick(pick)     the line of a picked job (jobs.lua), or nil
--   isAtStop(stop, position)  whether the middle of a bus at `position` is in the stop's bay
--   aheadToMiddle(stop, position, forward)  how far a bus at `position` that looks towards `forward` has to
--                    drive until its middle is in the middle of the bay (m along the bay; below 0: back)
--   waitingPlace(stop)        where people wait: {position, face (x, y: towards the road)}
--   besideStart(line)         a place beside the bus at the line's start, away from the road: {x, y, z}
--   showOn(busId, line)       the line and its stops on the signs of a bus
--   showPassed(busId, line, index)  stop `index` is done: the screens in the bus go on to the one after it
-- line = {pick ("line5a": the id of its job), number ("5"), destination (its sign, "Star Diner"),
--         color ("#3b9c00"), stops = {{name, position, axes}, ...}, legs = {{length (m), points}, ...}
--         (the way by road from each stop to the next one), length (m), timetable = {s after leaving
--         the first stop the bus is due at each stop, ...}, tier, vehicle = {model,
--         config} (the bus the game gives it), start = {position, rotation} (where that bus stands),
--         reverse (the pick of the other direction, or nil), route (the game's own entry)}
-- The tier (1 easy .. 4 hard, see the server's levels.lua) follows from how long the line is from
-- stop to stop in a straight line (TIER_LENGTHS; both directions: the longer one). The shortest line of
-- a map is always tier 1, so there is one to begin with.

local busLines = {}

local util, jobs

local LEGS_PER_FRAME = 1 -- ways from stop to stop worked out per frame (each searches the roads)
local TIER_LENGTHS = { 2000, 2500, 4000 } -- m: a line shorter than this is tier 1, 2, 3; else tier 4
local BAY_MARGIN = 1 -- m the middle of the bus may be outside the stop's bay
local BAY_HEIGHT = 8 -- m above or below the ground of the bay
local TIMETABLE_SPEED = 30 / 3.6 -- m/s the timetable drives from stop to stop
local TIMETABLE_STOP = 20 -- s it stays at each stop
local BESIDE_BUS = 4 -- m from the middle of the bus at the line's start to the place beside it
local KERB_GAP = 1 -- m from the edge of the bay to the people waiting
local DEFAULT_BUS = { model = "citybus", config = "base" }

local mapOfLines = nil -- the map `lines` are of
local lines = {} -- this map's lines
local linesByPick = {}
local legsToDo = {} -- ways not worked out yet: {line, index}

--== Reading the lines ===========================================================

-- A stop from the game's entry {trigger, name, position, rotation, size} (lists of numbers). position: on
-- the ground (the game's is the middle of a box some 12 m high). axes: the bay's two directions on the
-- ground (length 1) with half its size that way.
local function stopOf(entry)
	local position, size = entry[3], entry[5]
	local rotation = quat(entry[4][1], entry[4][2], entry[4][3], entry[4][4])
	local function axis(direction, length)
		local turned = rotation * direction
		return { x = turned.x, y = turned.y, half = length / 2 }
	end
	local middle = { x = position[1], y = position[2], z = position[3] }
	return {
		name = util.translate(entry[2]) or tostring(entry[2] or "Bus stop"),
		position = { x = middle.x, y = middle.y, z = util.groundHeight(middle, 0, size[3]) or middle.z },
		axes = { axis(vec3(1, 0, 0), size[1]), axis(vec3(0, 1, 0), size[2]) },
	}
end

-- Where the game puts the line's bus: {position, rotation (as core_vehicles.spawnNewVehicle takes
-- it: that turns every vehicle around once more)}, or nil.
local function startOf(route)
	local location = route.spawnLocation
	local position = type(location) == "table" and util.plainVector(location.pos)
	if not position then
		return nil
	end
	local rotation = location.rot
	if location.rotAngAxisF then
		local turn = location.rotAngAxisF
		rotation = AngAxisF(turn.x, turn.y, turn.z, math.rad(turn.w)):toQuatF()
	end
	return { position = position, rotation = rotation and quat(0, 0, 1, 0) * quat(rotation) or nil }
end

-- A line from the game's entry in a *.buslines.json, or nil: fewer than two of its stops are there.
local function lineOf(entry)
	local route = core_busRouteManager.setLine(nil, entry.routeID, entry.variance)
	local start = route and startOf(route)
	if not start or #route.tasklist < 2 then
		return nil
	end
	local stops = {}
	for _, stopEntry in ipairs(route.tasklist) do
		table.insert(stops, stopOf(stopEntry))
	end
	local number, variance = tostring(route.routeID), tostring(route.variance)
	return {
		pick = "line" .. (number .. variance):gsub("[^%w_]", "_"),
		number = number,
		destination = util.translate(route.direction) or tostring(route.direction or stops[#stops].name),
		color = route.routeColor,
		stops = stops,
		legs = {},
		vehicle = type(route.vehicle) == "table" and route.vehicle or DEFAULT_BUS,
		start = start,
		route = route,
	}
end

-- Reads the lines of `map`; the ways from stop to stop are still to do (workOut).
local function read(mapName)
	mapOfLines, lines, linesByPick, legsToDo = mapName, {}, {}, {}
	local files = FS:findFiles("/levels/" .. mapName .. "/buslines/", "*.buslines.json", -1, true, false)
	if #files == 0 then
		return
	end
	extensions.load("core_busRouteManager")
	for _, file in ipairs(files) do
		local content = jsonReadFile(file)
		for _, entry in ipairs(type(content) == "table" and content.routes or {}) do
			local line = lineOf(entry)
			if line then
				table.insert(lines, line)
				linesByPick[line.pick] = line
				for index = 1, #line.stops - 1 do
					table.insert(legsToDo, { line = line, index = index })
				end
			end
		end
	end
	for _, line in ipairs(lines) do
		for _, other in ipairs(lines) do
			if other ~= line and other.number == line.number then
				line.reverse = other.pick
			end
		end
	end
	util.log("I", "busLines", string.format("%d bus lines on %s", #lines, mapName))
end

--== Lengths and tiers ===========================================================

local function straightLength(line)
	local length = 0
	for index = 1, #line.stops - 1 do
		length = length + jobs.distance2D(line.stops[index].position, line.stops[index + 1].position)
	end
	return length
end

-- The tier of a line this long (m, in a straight line from stop to stop).
local function tierOf(length)
	for tier, longest in ipairs(TIER_LENGTHS) do
		if length < longest then
			return tier
		end
	end
	return #TIER_LENGTHS + 1
end

-- Every way is known: the lines get their length, timetable and tier.
local function finish()
	local shortest = math.huge
	local byNumber = {} -- the longer direction of each line
	for _, line in ipairs(lines) do
		line.length, line.timetable = 0, { 0 }
		for index, leg in ipairs(line.legs) do
			line.length = line.length + leg.length
			line.timetable[index + 1] = line.timetable[index] + leg.length / TIMETABLE_SPEED + TIMETABLE_STOP
		end
		byNumber[line.number] = math.max(byNumber[line.number] or 0, straightLength(line))
	end
	for _, length in pairs(byNumber) do
		shortest = math.min(shortest, length)
	end
	for _, line in ipairs(lines) do
		local length = byNumber[line.number]
		line.tier = length == shortest and 1 or tierOf(length)
	end
	jobs.refreshApp()
end

local function workOut()
	for _ = 1, math.min(LEGS_PER_FRAME, #legsToDo) do
		local leg = table.remove(legsToDo)
		local from, to = leg.line.stops[leg.index].position, leg.line.stops[leg.index + 1].position
		local points = jobs.drivePath(from, to) or { from, to }
		leg.line.legs[leg.index] = { length = jobs.roadLength(from, to), points = points }
	end
	if #legsToDo == 0 then
		finish()
	end
end

-- The bay's directions: across it and along it (the longer one).
local function acrossAndAlong(stop)
	local first, second = stop.axes[1], stop.axes[2]
	if first.half < second.half then
		return first, second
	end
	return second, first
end

--== For the bus jobs ==============================================================

function busLines.list()
	local mapName = type(getCurrentLevelIdentifier) == "function" and getCurrentLevelIdentifier() or nil
	if mapName and mapName ~= mapOfLines then
		read(mapName)
	end
	return #legsToDo == 0 and lines or {}
end

function busLines.byPick(pick)
	return linesByPick[pick]
end

function busLines.isAtStop(stop, position)
	local offsetX, offsetY = position.x - stop.position.x, position.y - stop.position.y
	for _, axis in ipairs(stop.axes) do
		if math.abs(offsetX * axis.x + offsetY * axis.y) > axis.half + BAY_MARGIN then
			return false
		end
	end
	return math.abs(position.z - stop.position.z) <= BAY_HEIGHT
end

function busLines.aheadToMiddle(stop, position, forward)
	local _, along = acrossAndAlong(stop)
	local ahead = (stop.position.x - position.x) * along.x + (stop.position.y - position.y) * along.y
	return forward.x * along.x + forward.y * along.y < 0 and -ahead or ahead
end

-- The middle of the road nearest to `position` (vec3), or nil.
local function roadMiddle(position)
	local firstName, secondName = map.findClosestRoad(position)
	local nodes = map.getMap().nodes
	local first, second = nodes[firstName], nodes[secondName]
	if not (first and second) then
		return nil
	end
	local along = math.max(0, math.min(1, position:xnormOnLine(first.pos, second.pos)))
	return linePointFromXnorm(first.pos, second.pos, along)
end

--- Beside the bay's middle, on the side away from the middle of the road.
function busLines.waitingPlace(stop)
	local position = vec3(stop.position.x, stop.position.y, stop.position.z)
	local across = acrossAndAlong(stop)
	local middle = roadMiddle(position)
	local towardsRoad = middle and (middle.x - position.x) * across.x + (middle.y - position.y) * across.y or 0
	local side = towardsRoad > 0 and -1 or 1
	local out = side * (across.half + KERB_GAP)
	local place = { x = position.x + across.x * out, y = position.y + across.y * out, z = position.z }
	return { position = place, face = { x = -side * across.x, y = -side * across.y } }
end

function busLines.besideStart(line)
	local start = line.start.position
	local middle = roadMiddle(vec3(start.x, start.y, start.z)) or vec3(start.x, start.y + 1, start.z)
	local offsetX, offsetY = start.x - middle.x, start.y - middle.y
	local distance = math.max(0.1, math.sqrt(offsetX * offsetX + offsetY * offsetY))
	return {
		x = start.x + offsetX / distance * BESIDE_BUS,
		y = start.y + offsetY / distance * BESIDE_BUS,
		z = start.z,
	}
end

function busLines.showOn(busId, line)
	core_busRouteManager.setLine(busId, line.route.routeID, line.route.variance)
end

-- As if the bus left the stop's trigger: the game itself only notices a bus that is in the bay as a whole.
function busLines.showPassed(busId, line, index)
	core_busRouteManager.onBeamNGTrigger({
		type = "busstop",
		event = "exit",
		triggerName = line.route.tasklist[index][1],
		subjectID = busId,
	})
end

--== Hooks =====================================================================

function busLines.onUpdate()
	if #legsToDo > 0 then
		workOut()
	end
end

function busLines.onBeamMPServerLeave()
	mapOfLines, lines, linesByPick, legsToDo = nil, {}, {}, {}
end

function busLines.onExtensionLoaded()
	util = extensions.careerConvoy_util
	jobs = extensions.careerConvoy_jobs
end

busLines.onInit = function()
	setExtensionUnloadMode(busLines, "manual")
end

return busLines
