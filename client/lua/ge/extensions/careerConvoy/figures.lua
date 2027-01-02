-- Career-Convoy :: figures: people who stand, wait and walk (taxi passengers, people at a bus stop)
--
-- The game's own figure (FIGURE_SHAPE) as static meshes that only this PC sees. It has no steps: a
-- walking one glides.
--   place(position, face, count)  puts `count` of them side by side around `position`, looking towards `face`
--                                 ({x, y}, length 1; nil: north), each on the ground and not in something that
--                                 stands there (freePlaces). Returns them, a list
--   takeNearest(list, position)   takes the one nearest to `position` out of the list and returns it (nil:
--                                 the list is empty)
--   walk(figure, position)        it walks there, around what is in the way, and is gone then
--                                 (figure.arrived). While figure.waits is true it stands still
--   remove(list)                  takes them all away, walking ones too (nil: nothing to do)
--   headOf(figure)                where its head is (vec3), or nil once it is gone

local figures = {}

local util

local FIGURE_SHAPE = "/vehicles/simple_traffic/traffic_character.dae" -- body and head
local HEAD_HEIGHT = 1.65 -- m above the ground
local FIGURE_GAP = 0.8 -- m between two of them
local ROW_GAP = 0.8 -- m between two rows of them
local SECOND_ROW_LATER = 3.2 -- m: a place in the first row this much farther aside is still better
local PLACES_ASIDE = 7 -- places tried to each side of the middle
local BODY_RADIUS = 0.3 -- m around somebody that must be free
local BODY_HEIGHTS = { 0.3, 1, 1.6 } -- m above the ground where that is checked
local BODY_RAYS = { -1, -0.67, -0.33, 0, 0.33, 0.67, 1 } -- where across the body, as a share of BODY_RADIUS
local STEP_HEIGHT = 0.2 -- m the ground may be higher or lower than where the others stand
-- m ahead and to the side somebody may go first if something is in the way
local DETOURS_AHEAD, DETOURS_ASIDE = { 0.8, 1.6, 0, -0.8 }, { 0, 0.8, -0.8, 1.6, -1.6, 2.4, -2.4, 3.2, -3.2 }
local GROUND_ABOVE, GROUND_BELOW = 1.5, 3 -- m above and below `position` the ground is looked for
local WALK_SPEED = 2 -- m/s

-- the figures on their way: {mesh, position (vec3), ahead (vec3 on the level, length 1: where it looks),
-- way (the places it goes to, the next one first), arrived, waits, isGone}
local walking = {}

-- Puts a figure's mesh at its position. Its face is on the back (-y) of the mesh.
local function pose(figure)
	local position, rotation = figure.position, quatFromDir(-figure.ahead, vec3(0, 0, 1))
	figure.mesh:setPosRot(position.x, position.y, position.z, rotation.x, rotation.y, rotation.z, rotation.w)
end

--== Finding a place =============================================================

-- `position` ({x, y, z}) on the ground there, as a vec3.
local function onGround(position)
	local height = util.groundHeight(position, GROUND_ABOVE, GROUND_BELOW) or position.z
	return vec3(position.x, position.y, height)
end

-- Whether somebody fits through from `from` to `to` (on the ground): nothing stands in between.
local function isClear(from, to)
	local way = vec3(to.x - from.x, to.y - from.y, 0)
	local length = way:length()
	if length < 0.01 then
		return true
	end
	way = way:normalized()
	local aside = vec3(-way.y, way.x, 0) * BODY_RADIUS
	for _, height in ipairs(BODY_HEIGHTS) do
		for _, share in ipairs(BODY_RAYS) do
			local offset = aside * share + vec3(0, 0, height)
			-- both ways: a ray sees only the front of a face
			if util.castRay(from + offset, way, length) or util.castRay(to + offset, -way, length) then
				return false
			end
		end
	end
	return true
end

-- Whether nothing is where somebody would stand.
local function isFree(place)
	local long, wide = vec3(BODY_RADIUS, 0, 0), vec3(0, BODY_RADIUS, 0)
	return isClear(place - long, place + long) and isClear(place - wide, place + wide)
end

-- `count` places in a row around `middle`, from its middle outwards, a second row behind it. None where
-- something stands or where the ground is higher or lower than beside it (a bench, a shelter, a wall),
-- as long as there are others.
local function freePlaces(middle, ahead, count)
	local places, heights = {}, {}
	for row = 0, 1 do
		for index = -PLACES_ASIDE, PLACES_ASIDE do
			local aside = (index + ((count + row) % 2 == 0 and 0.5 or 0)) * FIGURE_GAP
			local place = onGround({
				x = middle.x + ahead.y * aside - ahead.x * row * ROW_GAP,
				y = middle.y - ahead.x * aside - ahead.y * row * ROW_GAP,
				z = middle.z,
			})
			table.insert(places, { position = place, distance = math.abs(aside) + row * SECOND_ROW_LATER })
			table.insert(heights, place.z)
		end
	end
	table.sort(heights)
	table.sort(places, function(one, other)
		return one.distance < other.distance
	end)
	local usual = heights[math.ceil(#heights / 2)]
	local free, taken = {}, {}
	for _, place in ipairs(places) do
		local isLevel = math.abs(place.position.z - usual) <= STEP_HEIGHT
		if #free < count and isLevel and isFree(place.position) then
			table.insert(free, place.position)
		else
			table.insert(taken, place.position)
		end
	end
	while #free < count do
		table.insert(free, table.remove(taken, 1))
	end
	return free
end

-- The shortest way from a figure to `target` around what stands in between: a list of places.
local function wayAround(figure, target)
	if isClear(figure.position, target) then
		return { target }
	end
	local way, shortest = { target }, math.huge
	local ahead = figure.ahead
	for _, distanceAhead in ipairs(DETOURS_AHEAD) do
		for _, distanceAside in ipairs(DETOURS_ASIDE) do
			local first = figure.position + ahead * distanceAhead + vec3(-ahead.y, ahead.x, 0) * distanceAside
			local length = figure.position:distance(first) + first:distance(target)
			if length < shortest and isClear(figure.position, first) and isClear(first, target) then
				way, shortest = { onGround(first), target }, length
			end
		end
	end
	return way
end

--== The figures =================================================================

function figures.place(position, face, count)
	local list = {}
	local middle, ahead = util.plainVector(position), util.plainVector(face) or { x = 0, y = 1 }
	if not middle or count < 1 or type(createObject) ~= "function" then
		return list
	end
	for _, place in ipairs(freePlaces(middle, ahead, count)) do
		local ok, errorMessage = pcall(function()
			local figure = { mesh = createObject("TSStatic"), position = place, ahead = vec3(ahead.x, ahead.y, 0) }
			figure.mesh.shapeName = FIGURE_SHAPE
			figure.mesh:setField("collisionType", 0, "None")
			pose(figure)
			figure.mesh:registerObject("")
			table.insert(list, figure)
		end)
		if not ok then
			util.log("W", "figures", "could not place a figure: " .. tostring(errorMessage))
		end
	end
	return list
end

function figures.takeNearest(list, position)
	local nearest, nearestDistance
	for index, figure in ipairs(list) do
		local distance = figure.position:distance(vec3(position.x, position.y, position.z))
		if not nearest or distance < nearestDistance then
			nearest, nearestDistance = index, distance
		end
	end
	return nearest and table.remove(list, nearest)
end

function figures.walk(figure, position)
	figure.way = wayAround(figure, onGround(position))
	table.insert(walking, figure)
end

-- Takes a figure away, wherever it is.
local function delete(figure)
	figure.isGone = true
	for index = #walking, 1, -1 do
		if walking[index] == figure then
			table.remove(walking, index)
		end
	end
	pcall(function()
		figure.mesh:delete()
	end)
end

function figures.remove(list)
	for _, figure in ipairs(list or {}) do
		delete(figure)
	end
end

function figures.headOf(figure)
	return not figure.isGone and figure.position + vec3(0, 0, HEAD_HEIGHT) or nil
end

-- One frame of a walking figure's way.
local function step(figure, seconds)
	local way = figure.way[1] - figure.position
	local distance, stride = way:length(), WALK_SPEED * seconds
	if distance <= stride then
		table.remove(figure.way, 1)
		if #figure.way == 0 then
			figure.arrived = true
			delete(figure)
		end
		return
	end
	figure.position = figure.position + way * (stride / distance)
	figure.ahead = vec3(way.x, way.y, 0):normalized()
	pose(figure)
end

--== Hooks =====================================================================

function figures.onUpdate(dtReal)
	for index = #walking, 1, -1 do
		if not walking[index].waits then
			step(walking[index], tonumber(dtReal) or 0)
		end
	end
end

function figures.onBeamMPServerLeave()
	while #walking > 0 do
		delete(walking[1])
	end
end

function figures.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

figures.onInit = function()
	setExtensionUnloadMode(figures, "manual")
end

return figures
