-- Career-Convoy :: the remote for a rope's loose end – shared by the Tow and Straps apps
--
-- A rope (rope.lua) whose other end isn't on a vehicle yet has a loose end in the world: the Tow
-- app's anchor, or the end of a strap added by hand. The remote moves it, and shows where it
-- would hook on; the app only adds its own buttons and colors:
--
--   move      hold a button: forward/back and left/right as seen from the camera, up/down
--             (nudge / nudgeStop; the app's update calls move every frame). An app can keep the
--             end within `reach` m of where the rope is tied (a strap)
--   to view   the end goes to the middle of the view, at its distance from you (toView)
--   hook on   your vehicles near the end are asked where it would hook on (rope.lua, hook points):
--             a ring there with a dashed line from the end – green on a tow hitch, white elsewhere
--             – and rings on the tow hitches within a few meters, brighter as the end gets close.
--             The app offers "Hook on" (hookOnState, hookOn); nothing hooks on by itself
--   ground    an end above the ground gets a dashed drop line and a disc on the ground, so you can
--             tell where in the world it is (groundMarker)
--
-- The phone's buttons for it are one template, ui/modules/apps/CareerConvoy-Phone/shared/remote.html;
-- they call the open app's uiNudge, uiNudgeStop and uiToView.

local ropeRemote = {}

local rope, util

local NUDGE_SPEED = 1 -- m/s the end moves while a button is held
ropeRemote.FINE = 0.25 -- fine mode: speed factor
local MIN_DISTANCE = 3 -- m, closest "to view" puts the end
local HITCH_NEAR = 3 -- m: closer than this, a hitch ring lights up

-- The remote's direction (forward, right, up) in the world, as seen from the camera.
local function nudgeVector(nudge)
	local viewDirection = rope.viewDir() or { x = 0, y = 1, z = 0 }
	local length = math.sqrt(viewDirection.x * viewDirection.x + viewDirection.y * viewDirection.y)
	local forwardX, forwardY = 0, 1
	if length > 0.01 then
		forwardX, forwardY = viewDirection.x / length, viewDirection.y / length
	end
	local rightX, rightY = forwardY, -forwardX
	return {
		x = forwardX * nudge.forward + rightX * nudge.right,
		y = forwardY * nudge.forward + rightY * nudge.right,
		z = nudge.up,
	}
end

-- `point`, pulled back to at most `reach` m from where the rope is tied (no reach: `point`)
local function withinReach(tiedRope, point, reach)
	local grip = reach and rope.gripNow(tiedRope)
	if not grip then
		return point
	end
	local distance = rope.distance(grip, point)
	if distance <= reach then
		return point
	end
	local scale = reach / distance
	return {
		x = grip.x + (point.x - grip.x) * scale,
		y = grip.y + (point.y - grip.y) * scale,
		z = grip.z + (point.z - grip.z) * scale,
	}
end

--- Hold a button: move the loose end (forward, right, up; -1..1). Not while it is on a
--- vehicle.
function ropeRemote.nudge(tiedRope, forward, right, up)
	if not tiedRope or tiedRope.anchorOnVehicle then
		return
	end
	tiedRope.nudge = { forward = tonumber(forward) or 0, right = tonumber(right) or 0, up = tonumber(up) or 0 }
	tiedRope.since = 1
end

function ropeRemote.nudgeStop(tiedRope)
	if not tiedRope then
		return
	end
	tiedRope.nudge = nil
	tiedRope.since = 1
end

--- Every frame, from the app's update: moves the loose end while a button is held, `factor` times
--- the normal speed (fine mode), at most `reach` m from where the rope is tied (nil: anywhere).
--- Sets tiedRope.moving and asks for the hook points while the end is loose.
function ropeRemote.move(tiedRope, seconds, factor, reach)
	if tiedRope.nudge and tiedRope.target and not tiedRope.anchorOnVehicle then
		local direction, step = nudgeVector(tiedRope.nudge), NUDGE_SPEED * (factor or 1) * seconds
		tiedRope.target = withinReach(tiedRope, {
			x = tiedRope.target.x + direction.x * step,
			y = tiedRope.target.y + direction.y * step,
			z = tiedRope.target.z + direction.z * step,
		}, reach)
	end
	tiedRope.moving = tiedRope.nudge ~= nil
	tiedRope.wantHookPoints = not tiedRope.anchorOnVehicle
end

--- The loose end to the middle of the view, at its current distance from you (at most `reach` m
--- from where the rope is tied). Returns true if it moved.
function ropeRemote.toView(tiedRope, reach)
	if not tiedRope or not tiedRope.target or tiedRope.anchorOnVehicle then
		return false
	end
	local cameraPosition, viewDirection = rope.cameraPos(), rope.viewDir()
	if not cameraPosition or not viewDirection then
		return false
	end
	local distance = math.max(MIN_DISTANCE, math.min(rope.MAX_DISTANCE, rope.distance(tiedRope.target, cameraPosition)))
	tiedRope.target = withinReach(tiedRope, {
		x = cameraPosition.x + viewDirection.x * distance,
		y = cameraPosition.y + viewDirection.y * distance,
		z = cameraPosition.z + viewDirection.z * distance,
	}, reach)
	tiedRope.payOutOnce = true
	tiedRope.since = 1
	return true
end

--- Where the end would hook on, for the app: {vehicle (name), hitch} or nil.
function ropeRemote.hookOnState(tiedRope)
	local hookPoint = rope.hookPoint(tiedRope)
	return hookPoint and { vehicle = hookPoint.name, hitch = hookPoint.hitch } or nil
end

--- Hook the end on where the ring shows. Returns true if there is such a point.
function ropeRemote.hookOn(tiedRope)
	local hookPoint = rope.hookPoint(tiedRope)
	if not hookPoint then
		return false
	end
	rope.hook(tiedRope, hookPoint.vehicleId, hookPoint.nodeId)
	return true
end

--== Drawing =========================================================================

-- The ground's height below a point, or nil: castRayStatic (static geometry and terrain) straight down.
-- The last answer is kept while the point stays where it is.
local GROUND_RANGE = 60 -- m
local groundCache = nil -- {x, y, z, ground}
local function groundBelow(point)
	local cached = groundCache
	if
		cached
		and math.abs(cached.x - point.x) < 0.01
		and math.abs(cached.y - point.y) < 0.01
		and math.abs(cached.z - point.z) < 0.01
	then
		return cached.ground
	end
	local from = point.z + 0.05
	local hit = util.castRay(vec3(point.x, point.y, from), vec3(0, 0, -1), GROUND_RANGE)
	local ground = hit and from - hit
	groundCache = { x = point.x, y = point.y, z = point.z, ground = ground }
	return ground
end

local GROUND_MIN = 0.3 -- m above the ground before the marker shows
local DASH = 0.15 -- m: dash and gap of the drop line

--- A loose end above the ground: a dashed drop line to the ground and a disc there, in its color
--- {r, g, b}.
function ropeRemote.groundMarker(point, rgb)
	local shapes = rope.shapes
	local color = ColorF(rgb[1], rgb[2], rgb[3], 0.7)
	local ground = groundBelow(point)
	if not ground or point.z - ground < GROUND_MIN then
		return
	end
	local dashTop = point.z
	while dashTop > ground do
		local dashBottom = math.max(ground, dashTop - DASH)
		shapes.line({ x = point.x, y = point.y, z = dashTop }, { x = point.x, y = point.y, z = dashBottom }, color)
		dashTop = dashBottom - DASH
	end
	local disc = ColorF(rgb[1], rgb[2], rgb[3], 0.3)
	if
		not shapes.cylinder(
			{ x = point.x, y = point.y, z = ground + 0.005 },
			{ x = point.x, y = point.y, z = ground + 0.02 },
			0.3,
			disc
		)
	then
		shapes.line(
			{ x = point.x - 0.3, y = point.y, z = ground + 0.02 },
			{ x = point.x + 0.3, y = point.y, z = ground + 0.02 },
			color
		)
		shapes.line(
			{ x = point.x, y = point.y - 0.3, z = ground + 0.02 },
			{ x = point.x, y = point.y + 0.3, z = ground + 0.02 },
			color
		)
	end
end

--- The tow hitches near the loose end `looseEnd` (rings, brighter as it gets close) and the point where it
--- would hook on (a ring and a dashed line from `looseEnd`).
function ropeRemote.drawHookPoints(tiedRope, looseEnd)
	local shapes = rope.shapes
	for vehicleId, answer in pairs(rope.hookAnswers(tiedRope)) do
		local vehicle = be:getObjectByID(vehicleId)
		for _, nodeId in ipairs(answer.targets or {}) do
			local hitchPosition = rope.nodePos(vehicle, nodeId)
			if hitchPosition then
				local near = math.max(0, math.min(1, 1 - (rope.distance(hitchPosition, looseEnd) - 0.7) / HITCH_NEAR))
				local color = ColorF(0.3 + 0.1 * near, 0.75 + 0.2 * near, 0.45, 0.25 + 0.4 * near)
				shapes.circle(hitchPosition, 0.22, color)
			end
		end
	end
	local hookPoint = rope.hookPoint(tiedRope)
	if hookPoint then
		shapes.hookPoint(hookPoint.position, hookPoint.hitch)
		shapes.dashed(
			looseEnd,
			hookPoint.position,
			hookPoint.hitch and ColorF(0.4, 0.95, 0.55, 0.8) or ColorF(1, 1, 1, 0.7)
		)
	end
end

--== Hooks =====================================================================

function ropeRemote.onExtensionLoaded()
	rope, util = extensions.careerConvoy_rope, extensions.careerConvoy_util
end

ropeRemote.onInit = function()
	setExtensionUnloadMode(ropeRemote, "manual")
end

return ropeRemote
