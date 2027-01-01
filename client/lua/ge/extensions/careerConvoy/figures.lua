-- Career-Convoy :: figures: people who stand and wait (taxi passengers, people at a bus stop)
--
-- The game's own figure (FIGURE_SHAPE) as static meshes that only this PC sees.
--   place(position, face, count)  puts `count` of them side by side around `position`, looking towards `face`
--                                 ({x, y}, length 1; nil: north). Returns them, a list for remove
--   remove(list)                  takes them away (nil: nothing to do)

local figures = {}

local util

local FIGURE_SHAPE = "/vehicles/simple_traffic/traffic_character.dae" -- body and head
local FIGURE_GAP = 0.8 -- m between two of them

function figures.place(position, face, count)
	local list = {}
	local middle, direction = util.plainVector(position), util.plainVector(face) or { x = 0, y = 1 }
	if not middle or type(createObject) ~= "function" then
		return list
	end
	local rotation = quatFromDir(vec3(direction.x, direction.y, 0), vec3(0, 0, 1))
	for index = 1, count do
		local offset = (index - (count + 1) / 2) * FIGURE_GAP
		local ok, errorMessage = pcall(function()
			local figure = createObject("TSStatic")
			figure.shapeName = FIGURE_SHAPE
			figure:setPosRot(
				middle.x + direction.y * offset,
				middle.y - direction.x * offset,
				middle.z,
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

function figures.remove(list)
	for _, figure in ipairs(list or {}) do
		pcall(function()
			figure:delete()
		end)
	end
end

--== Hooks =====================================================================

function figures.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

figures.onInit = function()
	setExtensionUnloadMode(figures, "manual")
end

return figures
