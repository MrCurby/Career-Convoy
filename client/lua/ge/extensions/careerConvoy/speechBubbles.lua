-- Career-Convoy :: speechBubbles: what people say, as bubbles in the world (taxi passengers, people in a bus)
--
--   say(text, headAt, vehicleId)   a bubble above somebody's head for SHOWN_FOR s, again when it follows
--                    another one of the same vehicle. headAt(): where the head is now (vec3), or nil: nobody to
--                    be seen. vehicleId: the vehicle they sit in (nil: on the ground)
-- When you can't see the head as they begin to speak, such as from the driver's seat with everyone behind you,
-- the bubble is in front of you instead, fixed to the vehicle.

local speechBubbles = {}

local SHOWN_FOR = 3.5 -- s
local ABOVE_HEAD = 0.42 -- m
local POINT_LENGTH, POINT_WIDTH = 0.3, 0.016 -- m; share of the distance to the camera
local BEFORE_YOU, BELOW_EYES = 1.6, 0.32 -- m: where it is in front of you
local SEEN_ANGLE = 0.62 -- share of the camera's field of view to each side of its middle
local BACKGROUND = { 20, 22, 26, 235 } -- red, green, blue, opacity (0..255)

-- {text, headAt, vehicleId, left (s), before (where it is in the vehicle; nil: at the head)}
local bubbles = {}

--== Where it is =================================================================

-- The directions of a vehicle: {origin, ahead, left, up}.
local function frameOf(vehicle)
	local ahead, up = vehicle:getDirectionVector(), vehicle:getDirectionVectorUp()
	return { origin = vehicle:getPosition(), ahead = ahead, up = up, left = up:cross(ahead) }
end

local function isSeen(position)
	local way = (position - core_camera.getPosition()):normalized()
	return way:dot(core_camera.getForward()) > math.cos(core_camera.getFovRad() * SEEN_ANGLE)
end

-- The place in front of the camera, from the vehicle: it moves with it and doesn't shake.
local function placeBefore(vehicle)
	local frame = frameOf(vehicle)
	local way = core_camera.getPosition() + core_camera.getForward() * BEFORE_YOU - frame.origin
	return vec3(way:dot(frame.left), way:dot(frame.ahead), way:dot(frame.up) - BELOW_EYES)
end

-- Where a bubble is now and the head it points at (nil: none); nil: nowhere (nobody is there yet or any more).
local function positionOf(bubble)
	if bubble.before then
		local vehicle = be:getObjectByID(bubble.vehicleId)
		if not vehicle then
			return nil
		end
		local frame, before = frameOf(vehicle), bubble.before
		return frame.origin + frame.left * before.x + frame.ahead * before.y + frame.up * before.z
	end
	local head = bubble.headAt()
	return head and head + vec3(0, 0, ABOVE_HEAD), head
end

--== Showing it ==================================================================

function speechBubbles.say(text, headAt, vehicleId)
	for index = #bubbles, 1, -1 do
		if vehicleId and bubbles[index].vehicleId == vehicleId then
			table.remove(bubbles, index)
		end
	end
	local bubble = { text = text, headAt = headAt, vehicleId = vehicleId, left = SHOWN_FOR }
	local vehicle, head = vehicleId and be:getObjectByID(vehicleId), headAt()
	if vehicle and not (head and isSeen(head)) then
		bubble.before = placeBefore(vehicle)
	end
	table.insert(bubbles, bubble)
end

-- The point of a bubble: a triangle from it towards the head, as wide wherever you are.
local function drawPoint(position, head)
	local aside = core_camera.getRight() * (position:distance(core_camera.getPosition()) * POINT_WIDTH)
	local tip = head + vec3(0, 0, ABOVE_HEAD - POINT_LENGTH)
	local background = color(unpack(BACKGROUND)) -- a number: triangles take no ColorI
	debugDrawer:drawTriSolid(position - aside, position + aside, tip, background)
	debugDrawer:drawTriSolid(position + aside, position - aside, tip, background)
end

local function draw(position, head, text)
	if head then
		drawPoint(position, head)
	end
	debugDrawer:drawTextAdvanced(position, String(text), ColorF(1, 1, 1, 1), true, false, ColorI(unpack(BACKGROUND)))
end

--== Hooks =====================================================================

function speechBubbles.onPreRender(realSeconds)
	for index = #bubbles, 1, -1 do
		local bubble = bubbles[index]
		bubble.left = bubble.left - (tonumber(realSeconds) or 0)
		local position, head = positionOf(bubble)
		if bubble.left <= 0 then
			table.remove(bubbles, index)
		elseif position then
			draw(position, head, bubble.text)
		end
	end
end

function speechBubbles.onBeamMPServerLeave()
	bubbles = {}
end

speechBubbles.onInit = function()
	setExtensionUnloadMode(speechBubbles, "manual")
end

return speechBubbles
