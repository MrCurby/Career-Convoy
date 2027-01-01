-- Career-Convoy :: figures: people who stand and wait (taxi passengers, people at a bus stop)
--
-- The game's own figure (FIGURE_SHAPE) as static meshes that only this PC sees.
--   place(position, face, count)  puts `count` of them side by side around `position`, looking towards `face`
--                                 ({x, y}, length 1; nil: north), each on the ground. Returns them, a list
--                                 for keep and remove
--   keep(list, count)             takes them away one by one until only `count` are left
--   remove(list)                  takes them all away (nil: nothing to do)

local figures = {}

local util

local FIGURE_SHAPE = "/vehicles/simple_traffic/traffic_character.dae" -- body and head
local FIGURE_GAP = 0.8 -- m between two of them
local GROUND_ABOVE, GROUND_BELOW = 1.5, 3 -- m above and below `position` the ground is looked for

function figures.place(position, face, count)
	local list = {}
	local middle, direction = util.plainVector(position), util.plainVector(face) or { x = 0, y = 1 }
	if not middle or type(createObject) ~= "function" then
		return list
	end
	local rotation = quatFromDir(vec3(direction.x, direction.y, 0), vec3(0, 0, 1))
	for index = 1, count do
		local offset = (index - (count + 1) / 2) * FIGURE_GAP
		local spot = { x = middle.x + direction.y * offset, y = middle.y - direction.x * offset, z = middle.z }
		local ok, errorMessage = pcall(function()
			local figure = createObject("TSStatic")
			figure.shapeName = FIGURE_SHAPE
			figure:setPosRot(
				spot.x,
				spot.y,
				util.groundHeight(spot, GROUND_ABOVE, GROUND_BELOW) or spot.z,
				rotation.x,
				rotation.y,
				rotation.z,
				rotation.w
			)
			figure:registerObject("")
			table.insert(list, figure)
		end)
		if not ok then
			util.log("W", "figures", "could not place a figure: " .. tostring(errorMessage))
		end
	end
	return list
end

function figures.keep(list, count)
	while #list > count do
		local figure = table.remove(list)
		pcall(function()
			figure:delete()
		end)
	end
end

function figures.remove(list)
	figures.keep(list or {}, 0)
end

--== Hooks =====================================================================

function figures.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

figures.onInit = function()
	setExtensionUnloadMode(figures, "manual")
end

return figures
