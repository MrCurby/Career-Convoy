-- Career-Convoy :: buildingSigns: signs the mod hangs on buildings of a map, and posters on its
-- billboards
--
-- Each sign is a model of the mod (levels/<map>/art/shapes/careerConvoy/<sign>/, made by
-- tools/signs/), placed when the map is ready and removed when you leave the server. Its file
-- names change with its content, so the game's cache can't show an old sign after an update;
-- <sign>.json there names the current model and says where its lights are (signLights.lua
-- draws them; it gets the placed signs from buildingSigns.placed()).
-- Only the building's door and the rough direction out of it are known; the sign finds the
-- facade itself. For every direction within FAN degrees of the rough one, RAYS parallel rays
-- (SPREAD m to each side of the door, LIFT m up) go towards the building. Seen square, a flat
-- facade is hit by many rays at the same distance; window bars and pillars stick out of it and
-- don't count. The direction where most rays hit one flat part wins, and the sign hangs flat
-- on it, over the door (moved `shift` m to the right). Without such a facade it hangs in the rough direction.
-- A poster on a billboard needs no search: its model is already turned and sized for its
-- billboard and is placed `at` the billboard's own place.

local buildingSigns = {}

local util

local SIGN_DIR = "/levels/west_coast_usa/art/shapes/careerConvoy/"

-- the signs per map: door = the building's entrance, facing = rough direction out of the door
-- (degrees: 0 north, 90 east, 180 south), shift = m to the right of the door (seen from the front);
-- a poster: at = the billboard's place instead
local SIGNS = {
	west_coast_usa = {
		{
			name = "careerConvoyCasinoSign",
			model = SIGN_DIR .. "casino_sign/casino_sign.json",
			door = { x = -507.005, y = 255.681, z = 102.587 },
			facing = 157.5,
			shift = 0.12,
		},
		-- "CASINO" and an arrow to the way in on both faces of the billboard south of it; the
		-- glowing arrows on them blink (signLights.lua)
		{
			name = "careerConvoyCasinoBillboard",
			model = SIGN_DIR .. "casino_billboard/casino_billboard.json",
			at = { x = -516.104, y = 173.573, z = 99.438 },
		},
		{
			name = "careerConvoyCasinoBillboardArrows",
			model = SIGN_DIR .. "casino_billboard/casino_billboard_arrows.json",
			at = { x = -516.104, y = 173.573, z = 99.438 },
		},
	},
}

local LIFT = 7.04 -- m from the ground at the door to the middle of the sign
local GAP = 0.07 -- m from the facade to the middle of the sign (half its depth and a little)
local LOOK_FROM = 8 -- m in front of the door the rays start
local FAN = 60 -- degrees to each side of the rough direction that are tried
local FAN_STEP = 1 -- degrees between two directions
local FINE_STEP = 0.1 -- degrees between two directions around the best one
local RAYS = 13 -- parallel rays per direction
local SPREAD = 3 -- m to each side of the door the rays cover
local FLAT = 0.05 -- m: hits this close to each other are on one flat part
local MIN_FLAT = 5 -- rays that must hit one flat part to count as the facade
local RAY_RANGE = 20 -- m a ray looks
local GROUND_RAY = 3 -- m above and below the door the ground is looked for

local placed = {} -- name -> {object, pos = {x, y, z} (middle; a poster: `at`), out = {x, y} (not a poster), model = <sign>.json}

-- The direction (x, y, length 1) of a heading in degrees.
local function headingDirection(degrees)
	local radians = math.rad(degrees)
	return { x = math.sin(radians), y = math.cos(radians) }
end

-- The ground at the door (its height), or the door's own height.
local function groundAt(door)
	local hit = util.castRay(vec3(door.x, door.y, door.z + GROUND_RAY), vec3(0, 0, -1), 2 * GROUND_RAY)
	return hit and door.z + GROUND_RAY - hit or door.z
end

-- The flat part of the facade seen from direction `out` at `height`: how many rays hit it, how
-- far it is from the rays' start and how uneven it is (m).
local function flatPart(door, out, height)
	local distances = {}
	for rayIndex = 0, RAYS - 1 do
		local sideways = SPREAD * (2 * rayIndex / (RAYS - 1) - 1)
		local startX = door.x + out.x * LOOK_FROM + out.y * sideways
		local startY = door.y + out.y * LOOK_FROM - out.x * sideways
		local hitDistance = util.castRay(vec3(startX, startY, height), vec3(-out.x, -out.y, 0), RAY_RANGE)
		if hitDistance then
			table.insert(distances, hitDistance)
		end
	end
	table.sort(distances)
	local count, distance, uneven = 0, nil, nil
	local first = 1
	for last = 1, #distances do
		while distances[last] - distances[first] > FLAT do
			first = first + 1
		end
		local flatCount, spread = last - first + 1, distances[last] - distances[first]
		if flatCount > count or (flatCount == count and spread < uneven) then
			count, distance, uneven = flatCount, distances[first], spread
		end
	end
	return count, distance, uneven
end

-- The best facade {out, count, dist, uneven} of the directions `center` ± `range` degrees in
-- steps of `step` (nearer to `center` first: it wins a tie), or `best` when none is better.
local function search(door, height, center, range, step, best)
	for angle = 0, range + step / 2, step do
		for _, turn in ipairs(angle == 0 and { 0 } or { angle, -angle }) do
			local heading = center + turn
			local out = headingDirection(heading)
			local count, distance, uneven = flatPart(door, out, height)
			local better = not best or count > best.count or (count == best.count and uneven < best.uneven)
			if count >= MIN_FLAT and better then
				best = { heading = heading, out = out, count = count, dist = distance, uneven = uneven }
			end
		end
	end
	return best
end

-- Where the sign hangs {x, y} and the direction out of the facade {x, y}, at `height`.
local function onFacade(sign, height)
	local best = search(sign.door, height, sign.facing, FAN, FAN_STEP, nil)
	if best then
		best = search(sign.door, height, best.heading, FAN_STEP, FINE_STEP, best)
	end
	if not best then
		util.log("W", "signs", sign.name .. ": no facade found, hangs in the rough direction")
		local out = headingDirection(sign.facing)
		return { x = sign.door.x + out.x * GAP, y = sign.door.y + out.y * GAP }, out
	end
	local out, away = best.out, LOOK_FROM - best.dist + GAP
	util.log(
		"I",
		"signs",
		string.format(
			"%s: facade %.2f m from the door point, facing %.0f degrees (%d of %d rays flat)",
			sign.name,
			LOOK_FROM - best.dist,
			(math.deg(math.atan2(out.x, out.y)) + 360) % 360,
			best.count,
			RAYS
		)
	)
	return { x = sign.door.x + out.x * away, y = sign.door.y + out.y * away }, out
end

local function place(sign)
	if placed[sign.name] or scenetree.findObject(sign.name) then
		return
	end
	local model = jsonReadFile(sign.model)
	if type(model) ~= "table" or type(model.shape) ~= "string" then
		util.log("W", "signs", sign.name .. ": no model in " .. sign.model)
		return
	end
	local position, out, rotation = sign.at, nil, { x = 0, y = 0, z = 0, w = 1 }
	if not position then
		local height = groundAt(sign.door) + LIFT
		local onWall
		onWall, out = onFacade(sign, height)
		local shift = sign.shift or 0
		position = { x = onWall.x - out.y * shift, y = onWall.y + out.x * shift, z = height }
		rotation = quatFromDir(vec3(out.x, out.y, 0), vec3(0, 0, 1))
	end
	local object = createObject("TSStatic")
	object.shapeName = model.shape
	object:setPosRot(position.x, position.y, position.z, rotation.x, rotation.y, rotation.z, rotation.w)
	object:registerObject(sign.name)
	-- part of the map: the game removes it with the map
	scenetree.MissionGroup:addObject(object)
	placed[sign.name] = { object = object, pos = { x = position.x, y = position.y, z = position.z }, out = out, model = model }
end

local function placeAll()
	local level = type(getCurrentLevelIdentifier) == "function" and getCurrentLevelIdentifier() or nil
	if not level or not util.isMP() then
		return
	end
	for _, sign in ipairs(SIGNS[level] or {}) do
		local ok, errorMessage = pcall(place, sign)
		if not ok then
			util.log("W", "signs", "could not place " .. sign.name .. ": " .. tostring(errorMessage))
		end
	end
end

local function removeAll()
	for name, placedSign in pairs(placed) do
		pcall(function()
			placedSign.object:delete()
		end)
		placed[name] = nil
	end
end

--- The signs hanging on this map: {[name] = {pos = {x, y, z} (middle; a poster: its billboard's
--- place), out = {x, y} (direction its front faces; not for a poster), model = its <sign>.json}}.
--- Don't change them.
function buildingSigns.placed()
	return placed
end

--== Hooks =====================================================================

function buildingSigns.onWorldReadyState(state)
	if state == 2 then
		placeAll()
	end
end

-- The map goes away and its signs with it.
function buildingSigns.onClientEndMission()
	placed = {}
end

function buildingSigns.onBeamMPServerLeave()
	removeAll()
end

function buildingSigns.onExtensionLoaded()
	util = extensions.careerConvoy_util
	-- The mod was reloaded while the map was already ready.
	if rawget(_G, "worldReadyState") == 2 then
		buildingSigns.onWorldReadyState(2)
	end
end

buildingSigns.onInit = function()
	setExtensionUnloadMode(buildingSigns, "manual")
end

return buildingSigns
