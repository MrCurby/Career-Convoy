-- Career-Convoy :: signLights: lights on the building signs
--
-- Drawn every frame with debugDrawer (like the job markers) while you are within RANGE m of a
-- sign whose <sign>.json has a layout (buildingSigns.lua places the signs, tools/signs/ writes
-- the layout):
--   bulbs     the marquee bulbs around the edge light up in turns. The pattern changes every
--             SHOW_EVERY s: a chase around the sign, filling up and emptying, all blinking
--             together, every other bulb in turns.
-- Positions in the layout are m on the sign's front: right and up from its middle, seen from
-- the front.

local M = {}

local U

local RANGE = 150 -- m from the sign the lights are drawn
local SHOW_EVERY = 8 -- s per bulb pattern
local CHASE_SPEED = 9 -- bulbs per second a chase moves
local BLINK = 0.45 -- s on and off when blinking

local BULB_ON = { 1, 0.93, 0.7 }
local BULB_GLOW = { 1, 0.62, 0.15 }
local BULB_OFF = { 0.32, 0.18, 0.07 }

local clock = 0
local broken = false -- drawing failed once: logged, not tried again

-- Whether bulb i (from 0) of n is lit, per pattern.
local PATTERNS = {
	-- chase: two on, two off, running around the sign
	function(i)
		return (i - math.floor(clock * CHASE_SPEED)) % 4 < 2
	end,
	-- fill up one by one, then go out one by one
	function(i, n)
		local k = math.floor(clock * CHASE_SPEED * 2) % (2 * n)
		return (k < n and i < k) or (k >= n and i >= k - n)
	end,
	-- all together
	function()
		return clock % (2 * BLINK) < BLINK
	end,
	-- every other one
	function(i)
		return (i + math.floor(clock / BLINK)) % 2 == 0
	end,
}

local function color(c, alpha)
	return ColorF(c[1], c[2], c[3], alpha)
end

-- The world point `ahead` m in front of the sign's front, `u` m right and `v` m up of its middle.
local function front(sign, u, v, ahead)
	local o, p = sign.out, sign.pos
	local d = sign.model.size[3] / 2 + ahead
	return vec3(p.x - o.y * u + o.x * d, p.y + o.x * u + o.y * d, p.z + v)
end

local function drawBulbs(sign)
	local bulbs, r = sign.model.bulbs, sign.model.bulbRadius
	local lit = PATTERNS[math.floor(clock / SHOW_EVERY) % #PATTERNS + 1]
	for i, b in ipairs(bulbs) do
		local p = front(sign, b[1], b[2], r * 0.3)
		if lit(i - 1, #bulbs) then
			debugDrawer:drawSphere(p, r * 1.35, color(BULB_ON, 1))
			debugDrawer:drawSphere(p, r * 3, color(BULB_GLOW, 0.28))
		else
			debugDrawer:drawSphere(p, r * 1.2, color(BULB_OFF, 1))
		end
	end
end

-- Whether the sign's <sign>.json has everything the lights need.
local function hasLayout(model)
	return type(model.size) == "table" and type(model.bulbs) == "table" and tonumber(model.bulbRadius)
end

local function draw()
	local signs = U.ext("careerConvoy_buildingSigns")
	local me = signs and next(signs.placed()) and U.myPosition()
	if not me then
		return
	end
	for _, sign in pairs(signs.placed()) do
		local dx, dy, dz = me.x - sign.pos.x, me.y - sign.pos.y, me.z - sign.pos.z
		if dx * dx + dy * dy + dz * dz <= RANGE * RANGE and hasLayout(sign.model) then
			drawBulbs(sign)
		end
	end
end

--== Hooks =====================================================================

function M.onUpdate(dtReal)
	clock = clock + (tonumber(dtReal) or 0)
	if broken or not (debugDrawer and ColorF and vec3) then
		return
	end
	local ok, err = pcall(draw)
	if not ok then
		broken = true
		U.log("E", "signs", "drawing the sign lights failed: " .. tostring(err))
	end
end

function M.onExtensionLoaded()
	U = extensions.careerConvoy_util
end

M.onInit = function()
	setExtensionUnloadMode(M, "manual")
end

return M
