-- Career-Convoy :: figures: people who stand, wait and walk (taxi passengers, people at a bus stop)
--
-- The game's own figure (FIGURE_SHAPE) as static meshes that only this PC sees. It has no steps: a
-- walking one glides.
--   place(position, face, count)  puts `count` of them side by side around `position`, looking towards `face`
--                                 ({x, y}, length 1; nil: north), each on the ground. Returns them, a list
--   takeNearest(list, position)   takes the one nearest to `position` out of the list and returns it (nil:
--                                 the list is empty)
--   walk(figure, position)        it walks there and is gone then (figure.arrived). While figure.waits is
--                                 true it stands still
--   remove(list)                  takes them all away, walking ones too (nil: nothing to do)

local figures = {}

local util

local FIGURE_SHAPE = "/vehicles/simple_traffic/traffic_character.dae" -- body and head
local FIGURE_GAP = 0.8 -- m between two of them
local GROUND_ABOVE, GROUND_BELOW = 1.5, 3 -- m above and below `position` the ground is looked for
local WALK_SPEED = 2 -- m/s

local walking = {} -- the figures on their way: {mesh, position (vec3), target (vec3), arrived, waits}

-- Puts a figure's mesh at its position, looking towards `direction` (vec3 on the level, length 1). Its
-- face is on the back (-y) of the mesh.
local function pose(figure, direction)
	local position, rotation = figure.position, quatFromDir(-direction, vec3(0, 0, 1))
	figure.mesh:setPosRot(position.x, position.y, position.z, rotation.x, rotation.y, rotation.z, rotation.w)
end

-- `position` ({x, y, z}) on the ground there, as a vec3.
local function onGround(position)
	local height = util.groundHeight(position, GROUND_ABOVE, GROUND_BELOW) or position.z
	return vec3(position.x, position.y, height)
end

function figures.place(position, face, count)
	local list = {}
	local middle, direction = util.plainVector(position), util.plainVector(face) or { x = 0, y = 1 }
	if not middle or type(createObject) ~= "function" then
		return list
	end
	for index = 1, count do
		local offset = (index - (count + 1) / 2) * FIGURE_GAP
		local ok, errorMessage = pcall(function()
			local figure = {
				mesh = createObject("TSStatic"),
				position = onGround({
					x = middle.x + direction.y * offset,
					y = middle.y - direction.x * offset,
					z = middle.z,
				}),
			}
			figure.mesh.shapeName = FIGURE_SHAPE
			pose(figure, vec3(direction.x, direction.y, 0))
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
	figure.target = onGround(position)
	table.insert(walking, figure)
end

-- Takes a figure away, wherever it is.
local function delete(figure)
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

-- One frame of a walking figure's way.
local function step(figure, seconds)
	local way = figure.target - figure.position
	local distance, stride = way:length(), WALK_SPEED * seconds
	if distance <= stride then
		figure.arrived = true
		delete(figure)
		return
	end
	figure.position = figure.position + way * (stride / distance)
	pose(figure, vec3(way.x, way.y, 0):normalized())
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
