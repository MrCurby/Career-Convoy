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
--   curbOf(stop)     the curb people wait at, next to the bay: {middle (beside the bay's middle), ahead (the way
--                    buses drive), toRoad (both {x, y}, length 1), front, rear (m ahead of the middle: where
--                    the nose of a bus belongs, so its front door is where people wait; where the bay begins)}
--   spotAt(stop, busSize, position, forward)  how a bus of this size (buses.sizeOf) at `position` that looks
--                    towards `forward` stands at the curb (m): {ahead (still to drive; below 0: back),
--                    frontGap, rearGap (from its front and rear end to the curb; below 0: over it)}
--   waitingPlace(stop)        where people wait for the front door: {position, face (x, y: towards the road)}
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
local WAIT_BEHIND = 1 -- m from the curb to the people waiting
local NOSE_AHEAD = 5.5 -- m from the bay's middle: where the nose of a bus belongs (stop signs are about there)
local DOOR_BEHIND_NOSE = 1 -- m
-- Looking for the curb: where the ground rises by CURB_RISE m (lowest, highest) within two steps
local CURB_RISE = { 0.07, 0.35 }
local CURB_STEP = 0.1 -- m
local CURB_FROM, CURB_BEYOND = 1, 1 -- m from the bay's middle it is looked for; until so far outside the bay
local CURB_LOOKS = { -0.8, -0.5, -0.2, 0.1, 0.4, 0.6 } -- where along the bay, as a share of half its length
local CURB_LOOKS_MIN = 3 -- so many of them have to find it
local CURB_SPREAD = 0.3 -- m they may differ from the one in the middle
local CURB_RAY_UP = 2 -- m above the bay the rays start: below the roof of a shelter
-- No curb there: the edge of the bay, a little inside (signs stand close to it), in a wide bay not farther out
local NO_CURB_INSIDE, NO_CURB_MAX = 0.2, 2.5 -- m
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

-- How far from the bay's middle towards `out` the curb is, `along` m ahead of the middle; nil: none there.
local function curbDistance(stop, out, ahead, along, farthest)
	local heights = {} -- of the last two steps
	for step = 0, math.floor((farthest - CURB_FROM) / CURB_STEP) do
		local distance = CURB_FROM + step * CURB_STEP
		local height = util.groundHeight({
			x = stop.position.x + ahead.x * along + out.x * distance,
			y = stop.position.y + ahead.y * along + out.y * distance,
			z = stop.position.z,
		}, CURB_RAY_UP, CURB_RAY_UP)
		if not height then
			return nil
		end
		local rise = height - (heights[1] or height)
		if rise > CURB_RISE[2] then
			return nil -- a bench, a wall
		elseif rise >= CURB_RISE[1] then
			return distance - CURB_STEP
		end
		heights = { heights[2] or height, height }
	end
	return nil
end

-- The curb as a straight line: how far from the bay's middle it is, and how much farther per m ahead.
local function findCurb(stop, out, ahead, half, farthest)
	local found = {}
	for _, share in ipairs(CURB_LOOKS) do
		local distance = curbDistance(stop, out, ahead, share * half, farthest)
		if distance then
			table.insert(found, { along = share * half, distance = distance })
		end
	end
	table.sort(found, function(one, other)
		return one.distance < other.distance
	end)
	local usual = #found > 0 and found[math.ceil(#found / 2)].distance
	local count, alongSum, distanceSum = 0, 0, 0
	for index = #found, 1, -1 do
		local look = found[index]
		if math.abs(look.distance - usual) > CURB_SPREAD then
			table.remove(found, index)
		else
			count, alongSum, distanceSum = count + 1, alongSum + look.along, distanceSum + look.distance
		end
	end
	if count < CURB_LOOKS_MIN then
		return nil
	end
	local alongMean, distanceMean, products, squares = alongSum / count, distanceSum / count, 0, 0
	for _, look in ipairs(found) do
		products = products + (look.along - alongMean) * (look.distance - distanceMean)
		squares = squares + (look.along - alongMean) ^ 2
	end
	local slope = products / squares
	return distanceMean - slope * alongMean, slope
end

-- The curb is on the side away from the middle of the road, to the right of a bus.
local function makeCurb(stop)
	local position = vec3(stop.position.x, stop.position.y, stop.position.z)
	local across, along = acrossAndAlong(stop)
	local middle = roadMiddle(position)
	local towardsRoad = middle and (middle.x - position.x) * across.x + (middle.y - position.y) * across.y or 0
	local side = towardsRoad > 0 and -1 or 1
	local out = { x = side * across.x, y = side * across.y }
	local ahead = { x = -out.y, y = out.x }
	local distance, slope = findCurb(stop, out, ahead, along.half, across.half + CURB_BEYOND)
	util.log("I", "busLines", string.format("%s: curb %s", stop.name, distance and "found" or "not found"))
	if not distance then
		distance, slope = math.min(across.half, NO_CURB_MAX) - NO_CURB_INSIDE, 0
	end
	local length = math.sqrt(1 + slope * slope)
	ahead = { x = (ahead.x + out.x * slope) / length, y = (ahead.y + out.y * slope) / length }
	return {
		middle = { x = position.x + out.x * distance, y = position.y + out.y * distance, z = position.z },
		ahead = ahead,
		toRoad = { x = -ahead.y, y = ahead.x },
		front = math.min(along.half, NOSE_AHEAD),
		rear = -along.half,
	}
end

function busLines.curbOf(stop)
	stop.curb = stop.curb or makeCurb(stop)
	return stop.curb
end

function busLines.spotAt(stop, busSize, position, forward)
	local curb = busLines.curbOf(stop)
	local offsetX, offsetY = position.x - curb.middle.x, position.y - curb.middle.y
	local length = math.sqrt(forward.x * forward.x + forward.y * forward.y)
	-- how much the bus looks along the curb and away from it
	local straight = (forward.x * curb.ahead.x + forward.y * curb.ahead.y) / length
	local away = (forward.x * curb.toRoad.x + forward.y * curb.toRoad.y) / length
	local gap = offsetX * curb.toRoad.x + offsetY * curb.toRoad.y - busSize.width / 2 * math.abs(straight)
	local nose = offsetX * curb.ahead.x + offsetY * curb.ahead.y + busSize.length / 2 * math.abs(straight)
	return {
		ahead = (curb.front - nose) * (straight < 0 and -1 or 1),
		frontGap = gap + away * busSize.length / 2,
		rearGap = gap - away * busSize.length / 2,
	}
end

function busLines.waitingPlace(stop)
	local curb = busLines.curbOf(stop)
	local atDoor = curb.front - DOOR_BEHIND_NOSE
	return {
		position = {
			x = curb.middle.x + curb.ahead.x * atDoor - curb.toRoad.x * WAIT_BEHIND,
			y = curb.middle.y + curb.ahead.y * atDoor - curb.toRoad.y * WAIT_BEHIND,
			z = curb.middle.z,
		},
		face = curb.toRoad,
	}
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
