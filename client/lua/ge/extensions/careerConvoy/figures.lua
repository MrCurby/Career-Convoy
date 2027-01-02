-- Career-Convoy :: figures: people who stand, wait, walk and sit (taxi passengers, people at a bus stop)
--
-- Models of the mod (PEOPLE_DIR, made by tools/figures/), as static meshes that only this PC sees: one for
-- every part of the body and one for every face (figurePoses.lua moves them), or one for all of somebody
-- who sits, apart from the head. people.json there names the models and has everyone's measures. Who is
-- `slow` walks badly and needs a bus lowered. The server can have the game's own figure instead
-- (client.customFigures): a single mesh that stands, and glides along when it walks; on the seats
-- there is the game's own one then (seats.lua).
--   areCustom()                whether our own people are shown
--   pick(count, slowCount, others)  `count` different people at random (names), `slowCount` of them slow
--                              (nil: as it comes), if possible none of the `others` (a list; nil: nobody)
--   place(position, face, people)  puts these people side by side around `position`, looking towards
--                              `face` ({x, y}, length 1; nil: north), each on the ground and not in something
--                              that stands there (freePlaces). Returns them, a list
--   takeNearest(list, position)  takes the one nearest to `position` out of the list and returns it,
--                              the slow ones last (nil: the list is empty)
--   walk(figure, position)     it walks there and is gone then
--   remove(list)               takes them all away, walking ones too (nil: nothing to do)
--   sit(person, seat)          one of our own people for a seat, hidden until put there; seat: what kind
--                              ("bus", "car")
--   putOnSeat(figure, frame, seconds)  where it sits now, `seconds` s after the last time; frame: the middle
--                              of the seat's points (figurePoses.lua)
--   hide(figure)               not shown until it is put on the seat again
--   headOf(figure)             where its head is (vec3), or nil once it is gone
-- A figure: {person (the name), arrived (it walked where it should), and what you may set: waits (it
-- stands still on its way), mood ("happy", "angry"; nil: calm), looksAt (vec3; nil: nothing), waves}.
--
-- They move right before the picture is drawn (onPreRender), so they never lag behind a vehicle.

local figures = {}

local util, figurePoses

local PEOPLE_DIR = "/art/shapes/careerConvoy/people/"
local GAME_FIGURE = "/vehicles/simple_traffic/traffic_character.dae"
local GAME_FIGURE_MEASURES = { reach = 0.28 } -- m, see people.json
local GAME_FIGURE_HEAD = 1.65 -- m above the ground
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
local UNEVEN, UNEVEN_TURN = 0.07, 0.2 -- m and rad they don't stand exactly in line
local GROUND_ABOVE, GROUND_BELOW = 1.5, 3 -- m above and below `position` the ground is looked for
local TURN_RATE, SPEED_RATE, GROUND_RATE = 7, 5, 12 -- 1/s: how fast they turn, speed up, follow the ground
local NEAR = 0.25 -- m from where they walk: they are there
local BUILT_PER_FRAME = 2 -- meshes made in one frame, so it doesn't stutter
local IDLE_RANGE = 60 -- m from the camera: farther away they stand still
local LONGEST_STEP = 0.1 -- s one frame counts at most

local people -- people.json: {material, people = {name -> its measures and shapes = {part -> file}}}
local placed = {} -- the figures on the ground
local toBuild = {} -- {figure, part, shape}: the meshes still to make, the next one first

--== The people ==================================================================

-- people.json, read once. Without it there is one person, the game's figure.
local function readPeople()
	if not people then
		local content = jsonReadFile(PEOPLE_DIR .. "people.json")
		if type(content) ~= "table" or type(content.people) ~= "table" or not next(content.people) then
			util.log("W", "figures", "no people in " .. PEOPLE_DIR)
			content = { people = { game = GAME_FIGURE_MEASURES } }
		end
		people = content
	end
	return people
end

function figures.areCustom()
	local config = util.config()
	return readPeople().material ~= nil and not (config and config.customFigures == false)
end

-- The game loads only the materials of the map and of vehicles; a map change drops ours.
local function loadMaterial()
	if not scenetree.findObject(readPeople().material) then
		loadJsonMaterialsFile(PEOPLE_DIR .. "main.materials.json")
	end
end

local function isSlow(person)
	return readPeople().people[person].slow == true
end

-- Adds `count` of the names to `chosen`, nobody twice before everybody was there; `others` come last.
local function addRandom(chosen, names, count, others)
	local left = {}
	for _, name in ipairs(names) do
		if not arrayFindValueIndex(others, name) then
			table.insert(left, name)
		end
	end
	for _ = 1, #names > 0 and count or 0 do
		if #left == 0 then
			left = shallowcopy(names)
		end
		table.insert(chosen, table.remove(left, math.random(#left)))
	end
end

function figures.pick(count, slowCount, others)
	local everyone, slow, fast, chosen = {}, {}, {}, {}
	for name in pairs(readPeople().people) do
		table.insert(everyone, name)
		table.insert(isSlow(name) and slow or fast, name)
	end
	if slowCount then
		addRandom(chosen, fast, count - slowCount, others or {})
		addRandom(chosen, slow, slowCount, others or {})
	else
		addRandom(chosen, everyone, count, others or {})
	end
	return chosen
end

--== The meshes ==================================================================

-- A new figure of this person; its meshes are made one after the other. bodyParts: besides the faces.
local function newFigure(person, bodyParts)
	local measures = readPeople().people[person] or select(2, next(readPeople().people))
	local figure = { person = person, measures = measures, meshes = {}, missing = 0, isShown = {} }
	local shapes = {}
	if figures.areCustom() then
		loadMaterial()
		figure.motion = figurePoses.newMotion(measures)
		for _, part in ipairs(bodyParts) do
			shapes[part] = measures.shapes[part]
		end
		for _, face in ipairs(figurePoses.FACES) do
			shapes["face_" .. face] = measures.shapes["face_" .. face]
		end
	else
		figure.measures = GAME_FIGURE_MEASURES
		shapes.trunk = GAME_FIGURE
	end
	for part, shape in pairs(shapes) do
		figure.missing = figure.missing + 1
		table.insert(toBuild, { figure = figure, part = part, shape = shape })
	end
	return figure
end

local function buildNext()
	local entry = table.remove(toBuild, 1)
	local figure = entry.figure
	if figure.isGone then
		return
	end
	local ok, errorMessage = pcall(function()
		local mesh = createObject("TSStatic")
		mesh.shapeName = entry.shape
		mesh:setField("collisionType", 0, "None")
		mesh:registerObject("")
		mesh.hidden = true
		figure.meshes[entry.part] = mesh
	end)
	figure.missing = figure.missing - 1
	if not ok then
		util.log("W", "figures", "could not make a figure: " .. tostring(errorMessage))
	end
end

-- Takes a figure away, wherever it is.
local function delete(figure)
	figure.isGone = true
	local index = arrayFindValueIndex(placed, figure)
	if index then
		table.remove(placed, index)
	end
	for _, mesh in pairs(figure.meshes) do
		pcall(function()
			mesh:delete()
		end)
	end
	figure.meshes = {}
end

function figures.remove(list)
	for index = #(list or {}), 1, -1 do
		delete(list[index])
	end
end

local function show(figure, part, isShown)
	if (figure.isShown[part] or false) ~= isShown then
		figure.meshes[part].hidden = not isShown
		figure.isShown[part] = isShown
	end
end

-- Shows the parts where `poses` says (part -> frame, from `base`), with the face they make now.
local function showPoses(figure, base, poses)
	local face = figure.motion and "face_" .. figurePoses.faceOf(figure.motion)
	if face then
		poses[face] = poses.head
	end
	for part, mesh in pairs(figure.meshes) do
		local pose = poses[part]
		if pose then
			local frame = figurePoses.inside(base, pose)
			local rotation = quatFromDir(-frame.ahead, frame.up) -- the models look towards -y
			local origin = frame.origin
			mesh:setPosRot(origin.x, origin.y, origin.z, rotation.x, rotation.y, rotation.z, rotation.w)
		end
		show(figure, part, pose ~= nil)
	end
	figure.head = poses.head and figurePoses.inside(base, poses.head).origin
		or base.origin + base.up * GAME_FIGURE_HEAD
end

function figures.hide(figure)
	for part in pairs(figure.meshes) do
		show(figure, part, false)
	end
end

function figures.headOf(figure)
	return not figure.isGone and figure.head or nil
end

-- What a figure does now, for figurePoses.step; base: where it is.
local function doingOf(figure, base, isSeated)
	local look
	if figure.looksAt and figure.head then
		local way = figure.looksAt - figure.head
		look = vec3(way:dot(base.left), way:dot(base.ahead), way:dot(base.up))
	end
	return {
		speed = isSeated and 0 or figure.speed.value,
		turning = isSeated and 0 or figure.heading.speed,
		look = look,
		mood = figure.mood,
		waves = figure.waves,
		isSeated = isSeated,
	}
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

--== On the ground ===============================================================

local function aheadOf(figure)
	return vec3(math.cos(figure.heading.value), math.sin(figure.heading.value), 0)
end

local function baseOf(figure)
	local ahead = aheadOf(figure)
	return { origin = figure.position, left = vec3(-ahead.y, ahead.x, 0), ahead = ahead, up = vec3(0, 0, 1) }
end

local function pose(figure, seconds)
	local base = baseOf(figure)
	if figure.motion then
		figurePoses.step(figure.motion, seconds, doingOf(figure, base, false))
		showPoses(figure, base, figurePoses.standing(figure.motion))
	else
		showPoses(figure, base, { trunk = figurePoses.upright() })
	end
	figure.isPosed = true
end

function figures.place(position, face, persons)
	local list = {}
	local middle, ahead = util.plainVector(position), util.plainVector(face) or { x = 0, y = 1 }
	if not middle or type(createObject) ~= "function" then
		return list
	end
	local heading = math.atan2(ahead.y, ahead.x)
	local places = freePlaces(middle, ahead, #persons)
	for index, person in ipairs(persons) do
		local figure = newFigure(person, figurePoses.PARTS)
		local unevenTurn = #persons > 1 and (math.random() * 2 - 1) * UNEVEN_TURN or 0
		local uneven = #persons > 1 and vec3(math.random() * 2 - 1, math.random() * 2 - 1, 0) * UNEVEN or vec3(0, 0, 0)
		figure.position = places[index] + uneven
		figure.heading = { value = heading + unevenTurn, speed = 0 }
		figure.speed, figure.way = { value = 0, speed = 0 }, {}
		figure.ground = { value = figure.position.z, speed = 0 }
		table.insert(placed, figure)
		table.insert(list, figure)
	end
	return list
end

function figures.takeNearest(list, position)
	local nearest, nearestDistance
	for index, figure in ipairs(list) do
		local distance = figure.position:distance(vec3(position.x, position.y, position.z))
		local slow, nearestIsSlow = isSlow(figure.person), nearest and isSlow(list[nearest].person)
		if not nearest or nearestIsSlow and not slow or nearestIsSlow == slow and distance < nearestDistance then
			nearest, nearestDistance = index, distance
		end
	end
	return nearest and table.remove(list, nearest)
end

-- The shortest way from a figure to `target` around what stands in between: a list of places.
local function wayAround(figure, target)
	if isClear(figure.position, target) then
		return { target }
	end
	local way, shortest = { target }, math.huge
	local ahead = aheadOf(figure)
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

function figures.walk(figure, position)
	figure.way, figure.isWalking = wayAround(figure, onGround(position)), true
end

-- Goes on by `seconds` on its way: it turns towards where it goes and only then walks fast.
local function goOn(figure, seconds)
	local target, wanted = figure.way[1], 0
	if target and not figure.waits then
		local way = vec3(target.x - figure.position.x, target.y - figure.position.y, 0)
		local heading, turn = figure.heading, math.atan2(way.y, way.x)
		-- the shorter way around
		turn = (turn - heading.value + math.pi) % (2 * math.pi) - math.pi
		figurePoses.follow(heading, heading.value + turn, TURN_RATE, seconds)
		wanted = figurePoses.topSpeed(figure.measures) * math.max(0, math.cos(turn)) ^ 2
		if way:length() <= NEAR then
			table.remove(figure.way, 1)
		end
	else
		figurePoses.follow(figure.heading, figure.heading.value, TURN_RATE, seconds)
	end
	local speed = math.max(0, figurePoses.follow(figure.speed, wanted, SPEED_RATE, seconds))
	local moved = figure.position + aheadOf(figure) * (speed * seconds)
	if speed > 0.01 then
		figurePoses.follow(figure.ground, onGround(moved).z, GROUND_RATE, seconds)
	end
	figure.position = vec3(moved.x, moved.y, figure.ground.value)
	if figure.isWalking and #figure.way == 0 then
		figure.arrived = true
		delete(figure)
	end
end

local function moveAll(seconds)
	local camera = core_camera.getPosition()
	for index = #placed, 1, -1 do
		local figure = placed[index]
		if figure.missing == 0 then
			if figure.isWalking then
				goOn(figure, seconds)
			end
			local isNear = figure.position:distance(camera) <= IDLE_RANGE
			if not figure.isGone and (figure.isWalking or isNear or not figure.isPosed) then
				pose(figure, seconds)
			end
		end
	end
end

--== On a seat ===================================================================

function figures.sit(person, seat)
	local figure = newFigure(person, { "sit_" .. seat, "head" })
	figure.seat = seat
	return figure
end

function figures.putOnSeat(figure, frame, seconds)
	if figure.missing > 0 or figure.isGone then
		return
	end
	figure.head = figure.head or frame.origin
	figurePoses.step(figure.motion, math.min(seconds, LONGEST_STEP), doingOf(figure, frame, true))
	showPoses(figure, frame, figurePoses.seated(figure.motion, figure.seat))
end

--== Hooks =====================================================================

function figures.onPreRender(_, simulationSeconds)
	for _ = 1, math.min(BUILT_PER_FRAME, #toBuild) do
		buildNext()
	end
	if #placed > 0 then
		moveAll(math.min(tonumber(simulationSeconds) or 0, LONGEST_STEP))
	end
end

function figures.onBeamMPServerLeave()
	figures.remove(placed)
end

-- The map goes, and with it the meshes.
function figures.onClientEndMission()
	for _, figure in ipairs(placed) do
		figure.isGone, figure.meshes = true, {}
	end
	placed, toBuild = {}, {}
end

function figures.onExtensionLoaded()
	util = extensions.careerConvoy_util
	figurePoses = extensions.careerConvoy_figurePoses
end

figures.onInit = function()
	setExtensionUnloadMode(figures, "manual")
end

return figures
