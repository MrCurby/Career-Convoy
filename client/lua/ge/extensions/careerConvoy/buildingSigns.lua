-- Career-Convoy :: buildingSigns: signs the mod hangs on buildings of a map
--
-- Each sign is a model of the mod (levels/<map>/art/shapes/careerConvoy/<sign>/, made by
-- tools/signs/), placed when the map is ready and removed when you leave the server.
-- Only the building's door and the rough direction out of it are known. The sign finds the
-- wall itself: rays from a point LOOK_FROM m in front of the door, in a fan towards the
-- building; the shortest one meets the wall square, its neighbours give the wall's direction.
-- The sign hangs LIFT m above the ground at the door, centered over the door, facing out.
-- Without a wall (nothing hit, or a hit far from the door) it hangs in the rough direction.

local M = {}

local U

local SIGN_DIR = "/levels/west_coast_usa/art/shapes/careerConvoy/"

-- the signs per map: door = the building's entrance, facing = rough direction out of the door
-- (degrees: 0 north, 90 east, 180 south)
local SIGNS = {
	west_coast_usa = {
		{
			name = "careerConvoyCasinoSign",
			shape = SIGN_DIR .. "casino_sign/casino_sign.dae",
			door = { x = -507.005, y = 255.681, z = 102.587 },
			facing = 157.5,
		},
	},
}

local LIFT = 3.6 -- m from the ground at the door to the middle of the sign
local GAP = 0.15 -- m from the wall to the middle of the sign (half its depth and a little)
local LOOK_FROM = 8 -- m in front of the door the rays start
local FAN = 70 -- degrees to each side of the rough direction the rays look
local FAN_STEP = 2.5 -- degrees between two rays
local RAY_RANGE = 20 -- m a ray looks
local DOOR_RANGE = 3 -- m the wall may be from the door
local GROUND_RAY = 3 -- m above and below the door the ground is looked for

local placed = {} -- name -> the sign's object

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

-- Where the sign hangs {x, y} and the direction out of the wall {x, y}, at height z.
local function onWall(sign, z)
	local out = headingDir(sign.facing)
	local from = { x = sign.door.x + out.x * LOOK_FROM, y = sign.door.y + out.y * LOOK_FROM }
	local hits = {}
	local best = nil
	for a = -FAN, FAN, FAN_STEP do
		local d = headingDir(sign.facing + 180 + a)
		local dist = U.castRay(vec3(from.x, from.y, z), vec3(d.x, d.y, 0), RAY_RANGE)
		local hit = dist and { x = from.x + d.x * dist, y = from.y + d.y * dist, dist = dist } or false
		table.insert(hits, hit)
		if hit and (not best or hit.dist < hits[best].dist) then
			best = #hits
		end
	end
	local before = { x = sign.door.x + out.x * GAP, y = sign.door.y + out.y * GAP }
	if not best then
		return before, out
	end
	-- the wall's direction from the hits next to the nearest one (or the nearest one itself)
	local a, b = hits[best - 1] or hits[best], hits[best + 1] or hits[best]
	local tx, ty = b.x - a.x, b.y - a.y
	local len = math.sqrt(tx * tx + ty * ty)
	if len < 0.01 then
		return before, out
	end
	tx, ty = tx / len, ty / len
	-- out of the wall: the side the rays came from
	local nx, ny = -ty, tx
	if nx * (from.x - hits[best].x) + ny * (from.y - hits[best].y) < 0 then
		nx, ny = -nx, -ny
	end
	-- the door, moved onto the wall
	local w = hits[best]
	local dx, dy = sign.door.x - w.x, sign.door.y - w.y
	if math.abs(dx * nx + dy * ny) > DOOR_RANGE then
		return before, out
	end
	local along = dx * tx + dy * ty
	return { x = w.x + tx * along + nx * GAP, y = w.y + ty * along + ny * GAP }, { x = nx, y = ny }
end

local function place(sign)
	if placed[sign.name] or scenetree.findObject(sign.name) then
		return
	end
	local z = groundAt(sign.door) + LIFT
	local pos, out = onWall(sign, z)
	local rot = quatFromDir(vec3(out.x, out.y, 0), vec3(0, 0, 1))
	local o = createObject("TSStatic")
	o.shapeName = sign.shape
	o:setPosRot(pos.x, pos.y, z, rot.x, rot.y, rot.z, rot.w)
	o:registerObject(sign.name)
	-- part of the map: the game removes it with the map
	scenetree.MissionGroup:addObject(o)
	placed[sign.name] = o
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
	for name, o in pairs(placed) do
		pcall(function()
			o:delete()
		end)
		placed[name] = nil
	end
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
