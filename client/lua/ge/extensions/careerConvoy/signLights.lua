-- Career-Convoy :: signLights: lights on the building signs
--
-- While you are within RANGE m of a sign (buildingSigns.lua places the signs, tools/signs/
-- writes their <sign>.json):
--   bulbs     the marquee bulbs around the edge light up in turns, drawn every frame with
--             debugDrawer (like the job markers) where the <sign>.json has a layout. The
--             pattern changes every SHOW_EVERY s: a chase around the sign, filling up and
--             emptying, all blinking together, every other bulb in turns.
--   blink     a sign whose <sign>.json says blink (the glowing arrows on the casino's billboard)
--             is shown and hidden in turns, ARROW_BLINK s each; out of range it stays shown.
-- Positions in the layout are m on the sign's front: right and up from its middle, seen from
-- the front.

local signLights = {}

local util

local RANGE = 150 -- m from the sign the lights are drawn
local SHOW_EVERY = 8 -- s per bulb pattern
local CHASE_SPEED = 9 -- bulbs per second a chase moves
local BLINK = 0.45 -- s on and off when blinking
local ARROW_BLINK = 0.6 -- s a blinking sign is shown, then hidden

local BULB_ON = { 1, 0.93, 0.7 }
local BULB_GLOW = { 1, 0.62, 0.15 }
local BULB_OFF = { 0.32, 0.18, 0.07 }

local clock = 0
local hidden = {} -- name -> true: a blinking sign that is hidden right now
local broken = false -- drawing failed once: logged, not tried again

-- Whether bulb `bulbIndex` (from 0) of `bulbCount` is lit, per pattern.
local PATTERNS = {
	-- chase: two on, two off, running around the sign
	function(bulbIndex)
		return (bulbIndex - math.floor(clock * CHASE_SPEED)) % 4 < 2
	end,
	-- fill up one by one, then go out one by one
	function(bulbIndex, bulbCount)
		local step = math.floor(clock * CHASE_SPEED * 2) % (2 * bulbCount)
		return (step < bulbCount and bulbIndex < step) or (step >= bulbCount and bulbIndex >= step - bulbCount)
	end,
	-- all together
	function()
		return clock % (2 * BLINK) < BLINK
	end,
	-- every other one
	function(bulbIndex)
		return (bulbIndex + math.floor(clock / BLINK)) % 2 == 0
	end,
}

local function color(rgb, alpha)
	return ColorF(rgb[1], rgb[2], rgb[3], alpha)
end

-- The world point `ahead` m in front of the sign's front, `right` m right and `up` m up of its middle.
local function front(sign, right, up, ahead)
	local outward, middle = sign.out, sign.pos
	local forward = sign.model.size[3] / 2 + ahead
	return vec3(
		middle.x - outward.y * right + outward.x * forward,
		middle.y + outward.x * right + outward.y * forward,
		middle.z + up
	)
end

local function drawBulbs(sign)
	local bulbs, radius = sign.model.bulbs, sign.model.bulbRadius
	local lit = PATTERNS[math.floor(clock / SHOW_EVERY) % #PATTERNS + 1]
	for bulbIndex, bulb in ipairs(bulbs) do
		local bulbPosition = front(sign, bulb[1], bulb[2], radius * 0.3)
		if lit(bulbIndex - 1, #bulbs) then
			debugDrawer:drawSphere(bulbPosition, radius * 1.35, color(BULB_ON, 1))
			debugDrawer:drawSphere(bulbPosition, radius * 3, color(BULB_GLOW, 0.28))
		else
			debugDrawer:drawSphere(bulbPosition, radius * 1.2, color(BULB_OFF, 1))
		end
	end
end

-- Whether the sign's <sign>.json has everything the lights need.
local function hasLayout(model)
	return type(model.size) == "table" and type(model.bulbs) == "table" and tonumber(model.bulbRadius)
end

local function draw()
	local signs = util.extension("careerConvoy_buildingSigns")
	local me = signs and next(signs.placed()) and util.myPosition()
	if not me then
		return
	end
	for name, sign in pairs(signs.placed()) do
		local offsetX, offsetY, offsetZ = me.x - sign.pos.x, me.y - sign.pos.y, me.z - sign.pos.z
		local near = offsetX * offsetX + offsetY * offsetY + offsetZ * offsetZ <= RANGE * RANGE
		if near and hasLayout(sign.model) then
			drawBulbs(sign)
		end
		if sign.model.blink == true then
			local hide = near and clock % (2 * ARROW_BLINK) >= ARROW_BLINK
			if hide ~= (hidden[name] == true) then
				sign.object:setHidden(hide)
				hidden[name] = hide or nil
			end
		end
	end
end

--== Hooks =====================================================================

function signLights.onUpdate(dtReal)
	clock = clock + (tonumber(dtReal) or 0)
	if broken or not (debugDrawer and ColorF and vec3) then
		return
	end
	local ok, errorMessage = pcall(draw)
	if not ok then
		broken = true
		util.log("E", "signs", "drawing the sign lights failed: " .. tostring(errorMessage))
	end
end

-- The map goes away and its signs with it: placed again, they are shown.
function signLights.onClientEndMission()
	hidden = {}
end

function signLights.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

signLights.onInit = function()
	setExtensionUnloadMode(signLights, "manual")
end

return signLights
