-- Career-Convoy :: buildingSigns: signs the mod hangs on buildings of a map
--
-- Each sign is a model of the mod (levels/<map>/art/shapes/careerConvoy/<sign>/, made by
-- tools/signs/), placed when the map is ready and removed when you leave the server. Its file
-- names change with its content, so the game's cache can't show an old sign after an update;
-- <sign>.json there names the current model and says where its lights are (signLights.lua
-- draws them; it gets the placed signs from M.placed()).
-- Only the building's door and the rough direction out of it are known; the sign finds the
-- facade itself. For every direction within FAN degrees of the rough one, RAYS parallel rays
-- (SPREAD m to each side of the door, LIFT m up) go towards the building. Seen square, a flat
-- facade is hit by many rays at the same distance; window bars and pillars stick out of it and
-- don't count. The direction where most rays hit one flat part wins, and the sign hangs flat
-- on it, over the door (moved `shift` m to the right). Without such a facade it hangs in the rough direction.

local M = {}

local U

local SIGN_DIR = "/levels/west_coast_usa/art/shapes/careerConvoy/"

-- the signs per map: door = the building's entrance, facing = rough direction out of the door
-- (degrees: 0 north, 90 east, 180 south), shift = m to the right of the door (seen from the front)
local SIGNS = {
	west_coast_usa = {
		{
			name = "careerConvoyCasinoSign",
			model = SIGN_DIR .. "casino_sign/casino_sign.json",
			door = { x = -507.005, y = 255.681, z = 102.587 },
			facing = 157.5,
			shift = 0.12,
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

local placed = {} -- name -> {object, pos = {x, y, z} (middle), out = {x, y}, model = <sign>.json}

-- The direction (x, y, length 1) of a heading in degrees.
local function headingDir(deg)
	local r = math.rad(deg)
	return { x = math.sin(r), y = math.cos(r) }
end

-- The ground at the door (z), or the door's own height.
local function groundAt(door)
	local hit = U.castRay(vec3(door.x, door.y, door.z + GROUND_RAY), vec3(0, 0, -1), 2 * GROUND_RAY)
	return hit and door.z + GROUND_RAY - hit or door.z
end

-- The flat part of the facade seen from direction `out` at height z: how many rays hit it, how
-- far it is from the rays' start and how uneven it is (m).
local function flatPart(door, out, z)
	local dists = {}
	for i = 0, RAYS - 1 do
		local s = SPREAD * (2 * i / (RAYS - 1) - 1)
		local x = door.x + out.x * LOOK_FROM + out.y * s
		local y = door.y + out.y * LOOK_FROM - out.x * s
		local d = U.castRay(vec3(x, y, z), vec3(-out.x, -out.y, 0), RAY_RANGE)
		if d then
			table.insert(dists, d)
		end
	end
	table.sort(dists)
	local count, dist, uneven = 0, nil, nil
	local first = 1
	for last = 1, #dists do
		while dists[last] - dists[first] > FLAT do
			first = first + 1
		end
		local n, spread = last - first + 1, dists[last] - dists[first]
		if n > count or (n == count and spread < uneven) then
			count, dist, uneven = n, dists[first], spread
		end
	end
	return count, dist, uneven
end

-- The best facade {out, count, dist, uneven} of the directions `center` ± `range` degrees in
-- steps of `step` (nearer to `center` first: it wins a tie), or `best` when none is better.
local function search(door, z, center, range, step, best)
	for a = 0, range + step / 2, step do
		for _, turn in ipairs(a == 0 and { 0 } or { a, -a }) do
			local heading = center + turn
			local out = headingDir(heading)
			local count, dist, uneven = flatPart(door, out, z)
			local better = not best or count > best.count or (count == best.count and uneven < best.uneven)
			if count >= MIN_FLAT and better then
				best = { heading = heading, out = out, count = count, dist = dist, uneven = uneven }
			end
		end
	end
	return best
end

-- Where the sign hangs {x, y} and the direction out of the facade {x, y}, at height z.
local function onFacade(sign, z)
	local best = search(sign.door, z, sign.facing, FAN, FAN_STEP, nil)
	if best then
		best = search(sign.door, z, best.heading, FAN_STEP, FINE_STEP, best)
	end
	if not best then
		U.log("W", "signs", sign.name .. ": no facade found, hangs in the rough direction")
		local out = headingDir(sign.facing)
		return { x = sign.door.x + out.x * GAP, y = sign.door.y + out.y * GAP }, out
	end
	local out, away = best.out, LOOK_FROM - best.dist + GAP
	U.log(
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
	local z = groundAt(sign.door) + LIFT
	local pos, out = onFacade(sign, z)
	local shift = sign.shift or 0
	pos = { x = pos.x - out.y * shift, y = pos.y + out.x * shift }
	local rot = quatFromDir(vec3(out.x, out.y, 0), vec3(0, 0, 1))
	local model = jsonReadFile(sign.model)
	if type(model) ~= "table" or type(model.shape) ~= "string" then
		U.log("W", "signs", sign.name .. ": no model in " .. sign.model)
		return
	end
	local o = createObject("TSStatic")
	o.shapeName = model.shape
	o:setPosRot(pos.x, pos.y, z, rot.x, rot.y, rot.z, rot.w)
	o:registerObject(sign.name)
	-- part of the map: the game removes it with the map
	scenetree.MissionGroup:addObject(o)
	placed[sign.name] = { object = o, pos = { x = pos.x, y = pos.y, z = z }, out = out, model = model }
end

local function placeAll()
	local level = type(getCurrentLevelIdentifier) == "function" and getCurrentLevelIdentifier() or nil
	if not level or not U.isMP() then
		return
	end
	for _, sign in ipairs(SIGNS[level] or {}) do
		local ok, err = pcall(place, sign)
		if not ok then
			U.log("W", "signs", "could not place " .. sign.name .. ": " .. tostring(err))
		end
	end
end

local function removeAll()
	for name, p in pairs(placed) do
		pcall(function()
			p.object:delete()
		end)
		placed[name] = nil
	end
end

--- The signs hanging on this map: {[name] = {pos = {x, y, z} (middle), out = {x, y} (direction
--- its front faces), model = its <sign>.json}}. Don't change them.
function M.placed()
	return placed
end

--== Hooks =====================================================================

function M.onWorldReadyState(state)
	if state == 2 then
		placeAll()
	end
end

-- The map goes away and its signs with it.
function M.onClientEndMission()
	placed = {}
end

function M.onBeamMPServerLeave()
	removeAll()
end

function M.onExtensionLoaded()
	U = extensions.careerConvoy_util
	-- The mod was reloaded while the map was already ready.
	if rawget(_G, "worldReadyState") == 2 then
		M.onWorldReadyState(2)
	end
end

M.onInit = function()
	setExtensionUnloadMode(M, "manual")
end

return M
