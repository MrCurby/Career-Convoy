-- Career-Convoy :: figures: people who stand, wait and walk (taxi passengers, people at a bus stop)
--
-- Models of the mod (PEOPLE_DIR, made by tools/figures/), as static meshes that only this PC sees:
-- a body and, apart from it, the legs. For a walk there are the legs of every pose of a step; one
-- after the other is shown, as far as the figure has come. people.json there names the models and
-- says how everyone walks. Who is `slow` walks badly and needs a bus lowered.
--   pick(count, slowCount)     `count` different people at random (names), `slowCount` of them slow
--                              (nil: as it comes)
--   place(position, face, people)  puts these people side by side around `position`, looking towards
--                              `face` ({x, y}, length 1; nil: north), each on the ground. Returns them,
--                              a list (figure.person: the name)
--   takeNearest(list, position)  takes the one nearest to `position` out of the list and returns it,
--                              the slow ones last (nil: the list is empty)
--   walk(figure, position)     it walks there and is gone then (figure.arrived). While figure.waits is
--                              true it stands still
--   remove(list)               takes them all away, walking ones too (nil: nothing to do)

local figures = {}

local util

local PEOPLE_DIR = "/art/shapes/careerConvoy/people/"
local FIGURE_GAP = 0.8 -- m between two of them
local GROUND_ABOVE, GROUND_BELOW = 1.5, 3 -- m above and below `position` the ground is looked for
local STRIDES_PER_SECOND = 1.3 -- how often both feet move: who takes long steps is faster

local models -- people.json: {material, people = {name -> {slow, stride (m), body, stand, walk = {{legs, drop (m)}}}}}
-- the figures on their way: {person, model, body, legs (shown now), stand, walk = {legs of each pose},
-- position (vec3), target (vec3), walked (m), arrived, waits}
local walking = {}

--== The people ==================================================================

-- people.json, read once.
local function readModels()
	if not models then
		local content = jsonReadFile(PEOPLE_DIR .. "people.json")
		if type(content) ~= "table" or type(content.people) ~= "table" then
			util.log("W", "figures", "no people in " .. PEOPLE_DIR)
			content = { people = {} }
		end
		models = content
	end
	return models
end

-- The game loads only the materials of the map and of vehicles; a map change drops ours.
local function loadMaterial()
	if not scenetree.findObject(readModels().material) then
		loadJsonMaterialsFile(PEOPLE_DIR .. "main.materials.json")
	end
end

-- Adds `count` of the names to `people`, nobody twice before everybody was there.
local function addRandom(people, names, count)
	local left = {}
	for _ = 1, #names > 0 and count or 0 do
		if #left == 0 then
			left = shallowcopy(names)
		end
		table.insert(people, table.remove(left, math.random(#left)))
	end
end

function figures.pick(count, slowCount)
	local everyone, slow, others, people = {}, {}, {}, {}
	for name, model in pairs(readModels().people) do
		table.insert(everyone, name)
		table.insert(model.slow and slow or others, name)
	end
	if slowCount then
		addRandom(people, others, count - slowCount)
		addRandom(people, slow, slowCount)
	else
		addRandom(people, everyone, count)
	end
	return people
end

--== Standing ====================================================================

-- Turns and moves one mesh of a figure, `drop` m lower than it stands. The models look towards -y.
local function poseMesh(figure, mesh, drop)
	local position, rotation = figure.position, quatFromDir(-figure.direction, vec3(0, 0, 1))
	mesh:setPosRot(position.x, position.y, position.z - drop, rotation.x, rotation.y, rotation.z, rotation.w)
end

local function addMesh(figure, shape)
	local mesh = createObject("TSStatic")
	mesh.shapeName = shape
	poseMesh(figure, mesh, 0)
	mesh:registerObject("")
	return mesh
end

-- Shows these legs of a figure instead of the ones before.
local function showLegs(figure, legs)
	if figure.legs ~= legs then
		if figure.legs then
			figure.legs.hidden = true
		end
		legs.hidden = false
		figure.legs = legs
	end
end

-- `position` ({x, y, z}) on the ground there, as a vec3.
local function onGround(position)
	local height = util.groundHeight(position, GROUND_ABOVE, GROUND_BELOW) or position.z
	return vec3(position.x, position.y, height)
end

-- Takes a figure away, wherever it is.
local function delete(figure)
	for index = #walking, 1, -1 do
		if walking[index] == figure then
			table.remove(walking, index)
		end
	end
	local meshes = { figure.body, figure.stand }
	for _, legs in ipairs(figure.walk or {}) do
		table.insert(meshes, legs)
	end
	for _, mesh in pairs(meshes) do
		pcall(function()
			mesh:delete()
		end)
	end
end

function figures.place(position, face, people)
	local list = {}
	local middle, direction = util.plainVector(position), util.plainVector(face) or { x = 0, y = 1 }
	if not middle or type(createObject) ~= "function" then
		return list
	end
	for index, person in ipairs(people) do
		local offset = (index - (#people + 1) / 2) * FIGURE_GAP
		local figure = { person = person, model = readModels().people[person] }
		local ok, errorMessage = pcall(function()
			loadMaterial()
			figure.direction = vec3(direction.x, direction.y, 0)
			figure.position = onGround({
				x = middle.x + direction.y * offset,
				y = middle.y - direction.x * offset,
				z = middle.z,
			})
			figure.body = addMesh(figure, figure.model.body)
			figure.stand = addMesh(figure, figure.model.stand)
			showLegs(figure, figure.stand)
		end)
		if ok then
			table.insert(list, figure)
		else
			delete(figure)
			util.log("W", "figures", "could not place a figure: " .. tostring(errorMessage))
		end
	end
	return list
end

function figures.takeNearest(list, position)
	local nearest, nearestDistance
	for index, figure in ipairs(list) do
		local distance = figure.position:distance(vec3(position.x, position.y, position.z))
		local wasSlow = nearest and list[nearest].model.slow
		if
			not nearest
			or wasSlow and not figure.model.slow
			or wasSlow == figure.model.slow and distance < nearestDistance
		then
			nearest, nearestDistance = index, distance
		end
	end
	return nearest and table.remove(list, nearest)
end

function figures.remove(list)
	for _, figure in ipairs(list or {}) do
		delete(figure)
	end
end

--== Walking =====================================================================

function figures.walk(figure, position)
	figure.target, figure.walked = onGround(position), 0
	figure.walk = {}
	for index, pose in ipairs(figure.model.walk) do
		figure.walk[index] = addMesh(figure, pose.legs)
		figure.walk[index].hidden = true
	end
	table.insert(walking, figure)
end

-- One frame of a walking figure's way.
local function step(figure, seconds)
	if figure.waits then
		if figure.legs ~= figure.stand then
			showLegs(figure, figure.stand)
			poseMesh(figure, figure.stand, 0)
			poseMesh(figure, figure.body, 0)
		end
		return
	end
	local model = figure.model
	local way, moved = figure.target - figure.position, model.stride * STRIDES_PER_SECOND * seconds
	local distance = way:length()
	if distance <= moved then
		figure.arrived = true
		delete(figure)
		return
	end
	figure.position = figure.position + way * (moved / distance)
	figure.direction = vec3(way.x, way.y, 0):normalized()
	figure.walked = figure.walked + moved
	local pose = math.floor(figure.walked / model.stride * #model.walk) % #model.walk + 1
	showLegs(figure, figure.walk[pose])
	poseMesh(figure, figure.legs, 0)
	poseMesh(figure, figure.body, model.walk[pose].drop)
end

--== Hooks =====================================================================

function figures.onUpdate(dtReal)
	for index = #walking, 1, -1 do
		step(walking[index], tonumber(dtReal) or 0)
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
