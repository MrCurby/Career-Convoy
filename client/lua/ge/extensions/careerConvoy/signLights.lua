-- Career-Convoy :: signLights: lights on the building signs
--
-- Drawn every frame with debugDrawer (like the job markers) while you are within RANGE m of a
-- sign whose <sign>.json has a layout (buildingSigns.lua places the signs, tools/signs/ writes
-- the layout):
--   bulbs     the marquee bulbs around the edge light up in turns. The pattern changes every
--             SHOW_EVERY s: a chase around the sign, filling up and emptying, all blinking
--             together, every other bulb in turns.
--   sun       a ring of light rays that slowly turns, and a soft glow that breathes
--   sparkles  small stars flash up over the text now and then
-- Positions in the layout are m on the sign's front: right and up from its middle, seen from
-- the front.

local M = {}

local U

local RANGE = 150 -- m from the sign the lights are drawn
local SHOW_EVERY = 8 -- s per bulb pattern
local CHASE_SPEED = 9 -- bulbs per second a chase moves
local BLINK = 0.45 -- s on and off when blinking
local RAYS = 12 -- light rays around the sun
local RAY_TURN = 25 -- degrees per second the rays turn
local SPARKLE_EVERY = 0.35 -- s between two sparkles (on average)
local SPARKLE_LIFE = 0.6 -- s a sparkle lasts

local BULB_ON = { 1, 0.93, 0.7 }
local BULB_GLOW = { 1, 0.62, 0.15 }
local BULB_OFF = { 0.32, 0.18, 0.07 }
local SUN = { 1, 0.72, 0.2 }
local SPARKLE = { 1, 1, 0.92 }

local clock = 0
local sparkles = {} -- {sign = name, u, v, born}
local nextSparkle = 0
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

local function drawSun(sign)
	local middle, disc, reach = sign.model.sun[1], sign.model.sun[2], sign.model.sun[3]
	local u, v = middle[1], middle[2]
	local breathe = 0.5 + 0.5 * math.sin(clock * 2)
	-- the glow: a ball mostly behind the front, so only a flat dome over the disc shows
	debugDrawer:drawSphere(front(sign, u, v, -disc * 0.6), disc * 1.25, color(SUN, 0.12 + 0.13 * breathe))
	local from = disc * 1.12
	for k = 0, RAYS - 1 do
		local a = math.rad(clock * RAY_TURN + k * 360 / RAYS)
		local c, s = math.cos(a), math.sin(a)
		-- long and short rays in turns
		local to = reach * (k % 2 == 0 and 1.1 or 0.85) * (1 + 0.12 * breathe)
		debugDrawer:drawCylinder(
			front(sign, u + c * from, v + s * from, 0.02),
			front(sign, u + c * to, v + s * to, 0.02),
			k % 2 == 0 and 0.02 or 0.013,
			color(SUN, 0.55 + 0.3 * breathe)
		)
	end
end

local function drawSparkles(name, sign)
	local low, high = sign.model.text[1], sign.model.text[2]
	if clock >= nextSparkle then
		nextSparkle = clock + SPARKLE_EVERY * (0.5 + math.random())
		table.insert(sparkles, {
			sign = name,
			u = low[1] + (high[1] - low[1]) * math.random(),
			v = low[2] + (high[2] - low[2]) * math.random(),
			born = clock,
		})
	end
	for i = #sparkles, 1, -1 do
		local s = sparkles[i]
		local age = (clock - s.born) / SPARKLE_LIFE
		if age >= 1 then
			table.remove(sparkles, i)
		elseif s.sign == name then
			local size = math.sin(math.pi * age)
			local arm = 0.3 * size
			debugDrawer:drawSphere(front(sign, s.u, s.v, 0.03), 0.07 * size, color(SPARKLE, 0.95))
			debugDrawer:drawSphere(front(sign, s.u, s.v, 0.03), 0.16 * size, color(SPARKLE, 0.25 * size))
			debugDrawer:drawCylinder(
				front(sign, s.u - arm, s.v, 0.03),
				front(sign, s.u + arm, s.v, 0.03),
				0.012,
				color(SPARKLE, 0.8 * size)
			)
			debugDrawer:drawCylinder(
				front(sign, s.u, s.v - arm, 0.03),
				front(sign, s.u, s.v + arm, 0.03),
				0.012,
				color(SPARKLE, 0.8 * size)
			)
		end
	end
end

-- Whether the sign's <sign>.json has everything the lights need.
local function hasLayout(model)
	return type(model.size) == "table"
		and type(model.bulbs) == "table"
		and tonumber(model.bulbRadius)
		and type(model.sun) == "table"
		and type(model.text) == "table"
end

local function draw()
	local signs = U.ext("careerConvoy_buildingSigns")
	local me = signs and next(signs.placed()) and U.myPosition()
	if not me then
		return
	end
	for name, sign in pairs(signs.placed()) do
		local dx, dy, dz = me.x - sign.pos.x, me.y - sign.pos.y, me.z - sign.pos.z
		if dx * dx + dy * dy + dz * dz <= RANGE * RANGE and hasLayout(sign.model) then
			drawBulbs(sign)
			drawSun(sign)
			drawSparkles(name, sign)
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

function M.onBeamMPServerLeave()
	sparkles = {}
end

function M.onExtensionLoaded()
	U = extensions.careerConvoy_util
end

M.onInit = function()
	setExtensionUnloadMode(M, "manual")
end

return M
