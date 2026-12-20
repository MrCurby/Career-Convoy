-- Career-Convoy :: ropes between your vehicles and an anchor – the core of the Tow and Straps apps
--
-- The game's node grabber is weak in the career (the engine limits its force; a mod can't change
-- that). So Career-Convoy has its own ropes, computed with physics inside the vehicle
-- (lua/vehicle/extensions/auto/careerConvoyRope.lua, "Ropes"). This file keeps every rope that is
-- on, talks to the vehicles and draws the ropes. Two apps use it:
--   tow.lua     the Tow app: one rope with a winch, the anchor moved with a remote (kind TOW)
--   straps.lua  the Straps app: ratchet straps that hold a car on a trailer or truck (kind STRAP)
--
-- A rope (create) is tied to one of your vehicles; the vehicle picks the node and reports it
-- (onRopeTied). Its other end, the anchor, is a point in the world (a tow rope: the app moves it)
-- or a node on another of your vehicles (hook). A loose end is moved with the remote
-- (ropeRemote.lua); a strap only pulls once it is hooked on. An anchor on a vehicle moves with it: its
-- position and speed go to the roped vehicle every frame, the rope's pull comes back (onRopePull)
-- and goes on to the anchor vehicle (anchorPull), so it feels the load. Nothing hooks on by
-- itself: the app asks where it would hook on and the player decides.
--   anchor on a vehicle
--                 each vehicle has its own Lua, so only the roped vehicle computes the rope; its
--                 pull reaches the anchor vehicle a few frames late (through the GE side). A rope
--                 or strap is stiff, so that late pull swings both vehicles: they rock each other
--                 up (a tow truck and the car on its ramp, a trailer with four straps). So the
--                 anchor's speed (ANCHOR_VELOCITY_SMOOTH) and the pull passed on
--                 (ANCHOR_PULL_SMOOTH) are smoothed: the steady load and every jolt's push get
--                 through, the late shaking doesn't. Same for tow ropes and straps
--   hook points   for a loose end (wantHookPoints): a few times per second your vehicles near it
--                 are asked (anchorNear) for their tow hitches (shown as rings) and the point
--                 where it would hook on – a tow hitch within 0.7 m, otherwise the nearest sturdy
--                 point within 0.5 m. hookPoint(tiedRope) gives the nearest one; the remote
--                 (ropeRemote.lua) shows it as a ring with a dashed line, the app offers "Hook on"
--   preview       probe() while an app wants to tie a rope where you look: a blue ball where it
--                 would go (tieProbe)
--
-- Staying in step with the vehicles:
--   * vehicle reset (onVehicleResetted, and the vehicle's own onReset) or removed: rope removed
--   * the anchor vehicle reset or removed: a tow rope's anchor stays where it was, a strap comes off
--   * no word from the vehicle for SILENT_LIMIT s of game time (its Lua was reloaded, or the tie
--     never answered): rope removed – a paused game doesn't count
--
-- What you see (debugDrawer, like the game's own markers):
--   rope      from the tie node to the anchor, a thin cylinder with a line inside (the line keeps
--             it visible from far away): grey = slack; when taut, the color shows the rope's own
--             load, measured against its breaking load (ropeLoad): its own color while it is safe
--             (a tow rope light, a strap yellow), yellow to orange when it gets high, red and
--             trembling near breaking. A slack rope sags (a curve as long as the rope); it
--             straightens smoothly when it is pulled taut. Both ends follow their nodes every
--             frame (vehicle:getNodePosition), not only when the vehicle reports; drawn in
--             onPreRender, after the frame's physics, so they don't lag behind at speed
--             A tow rope running through the winch shows light marks that travel with it (towards
--             the anchor when it is hauled in); their speed is the rope's own, so they stand still
--             when the vehicle is stuck
--   grip      a small ball on the tie node, in the rope's color
--   the end   the app draws its own anchor (drawEnd): the Tow app a pin or a shackle, the Straps
--             app a ratchet
--   let go    when a rope comes off it doesn't just vanish: a taut rope snaps back to the anchor
--             with a short whip, a slack one drops; both fade out within a fraction of a second
--   flash     a growing ring where a rope just hooked on (green) or came off a vehicle (orange)
-- Balls, cylinders and the sign use debugDrawer:drawSphere/drawCylinder/drawTextAdvanced; if one
-- of them is missing or fails, that shape is drawn with lines (or left out, for the sign and the
-- rope's cylinder).
--
-- Only your own vehicles (incl. your own traffic): other players' vehicles are simulated on
-- their PCs, BeamMP would put them back immediately. Not the player on foot.
-- Server setting client.allowRopes switches ropes and straps on or off.

local rope = {}

local util

rope.TOW, rope.STRAP = 0, 1 -- kinds of rope (the vehicle's KIND_TOW / KIND_STRAP)

rope.MAX_DISTANCE = 120 -- m, how far away a vehicle can be roped
local SEND_EVERY = 1 / 30 -- s: how often the anchor is sent to the vehicle (on a vehicle: every frame)
local SILENT_LIMIT = 2 -- s of game time without word from the vehicle: the rope is gone
local MAX_STEP = 0.1 -- s: the longest frame a rope works with
local STUCK_AFTER = 2 -- s at the winch's limit: shown as "at the limit"
local PROBE_EVERY = 0.2 -- s: how often the preview asks the vehicle
local PROBE_KEEP = 0.5 -- s: how long a preview answer is shown
local PROBE_WANTED = 0.1 -- s: an app that stopped asking for the preview this long ago doesn't want it
local HOOK_ASK_EVERY = 0.2 -- s between two questions to the vehicles near a tow rope's anchor
local HOOK_SEARCH = 8 -- m from a vehicle's position: it is asked where the anchor would hook on
local HOOK_KEEP = 0.6 -- s an answer counts without a new one
local HOOK_REACH = 1 -- m: an answer whose point is farther from the anchor is old
local MESSAGE_AGAIN = 1 -- s: the same message again within this time is not shown twice
local ANCHOR_TELEPORT = 10 -- m/s: an anchor node faster than its vehicle by this much jumped
local ANCHOR_VELOCITY_SMOOTH = 0.15 -- s: the speed of an anchor on a vehicle is smoothed over about this long
local ANCHOR_PULL_SMOOTH = 0.25 -- s: the pull on an anchor vehicle is smoothed over about this long

-- what the vehicle reports with onRopeLost(id, ropeId, reason), per kind
local LOST_MESSAGES = {
	[rope.TOW] = {
		[0] = "Can't attach the rope there",
		[1] = "Vehicle reset – rope off",
		[2] = "Vehicle moved – rope off",
		[3] = "The part tore off – rope off",
		[4] = "The rope snapped",
		silent = "The rope came loose",
	},
	[rope.STRAP] = {
		[0] = "Can't strap there",
		[1] = "Vehicle reset – strap off",
		[2] = "Vehicle moved – strap off",
		[3] = "The part tore off – strap off",
		[4] = "A strap snapped",
		silent = "A strap came loose",
	},
}

local ropes = {} -- rope id -> tied rope, see rope.create
local nextId = 1
local clock = 0 -- s of real time, for pulsing shapes and the rope's speed
local letGo = {} -- ropes that just came off, while they snap back or drop (see Drawing)
local flashes = {} -- {position, age, unhooked}: a rope just hooked on (unhooked: came off)
local probe = nil -- {mode, id, x, y, z (tie) or nodeId, hitch (hook), age}
local probeWant = nil -- {mode, except, at}: what the open app wants to preview
local sinceProbe = 0
local lastMessage = nil -- {text, at}
local drawErrorLogged = false

local startLetGo -- defined with the drawing below

--== Helpers (also for tow.lua and straps.lua) ====================================

function rope.allowed()
	local config = util.config()
	return config ~= nil and config.allowRopes == true
end

function rope.sendToVehicle(id, command)
	local vehicle = be:getObjectByID(id)
	if vehicle and type(vehicle.queueLuaCommand) == "function" then
		vehicle:queueLuaCommand("if careerConvoyRope then " .. command .. " end")
	end
end
local sendToVehicle = rope.sendToVehicle

function rope.cameraPos()
	if core_camera and type(core_camera.getPosition) == "function" then
		local ok, position = pcall(core_camera.getPosition)
		if ok and position then
			return util.plainVector(position)
		end
	end
	return nil
end

-- Camera view direction (unit vector) or nil.
function rope.viewDir()
	if not (core_camera and type(core_camera.getForward) == "function") then
		return nil
	end
	local ok, forward = pcall(core_camera.getForward)
	forward = ok and util.plainVector(forward)
	if not forward then
		return nil
	end
	local length = math.sqrt(forward.x * forward.x + forward.y * forward.y + forward.z * forward.z)
	if length < 0.01 then
		return nil
	end
	return { x = forward.x / length, y = forward.y / length, z = forward.z / length }
end

-- true if this game vehicle is ours (not another player's)
local function isOwnVehicle(gameId)
	local multiplayerVehicles = rawget(_G, "MPVehicleGE")
	if type(multiplayerVehicles) ~= "table" then
		return true
	end
	if type(multiplayerVehicles.isOwn) == "function" and multiplayerVehicles.isOwn(gameId) then
		return true
	end
	if type(multiplayerVehicles.getVehicles) == "function" then
		for _, entry in pairs(multiplayerVehicles.getVehicles() or {}) do
			if type(entry) == "table" and entry.gameVehicleID == gameId then
				return entry.isLocal == true
			end
		end
	end
	return true -- not registered with BeamMP yet: a fresh vehicle of ours
end

-- Can a rope be tied to this vehicle (and can it be towed to the road)? Returns true, or false and
-- a message.
function rope.canRope(vehicle, id)
	if not vehicle or type(vehicle.queueLuaCommand) ~= "function" then
		return false, "Look at one of your vehicles"
	end
	if util.modelOf(vehicle) == "unicycle" then
		return false, "Not on players on foot"
	end
	if not isOwnVehicle(id) then
		return false, "Only your own vehicles"
	end
	local freeCam = core_camera
		and type(core_camera.getActiveGlobalCameraName) == "function"
		and core_camera.getActiveGlobalCameraName()
	if id == be:getPlayerVehicleID(0) and not freeCam then
		return false, "Get out first (or use the free camera)"
	end
	return true
end

-- Can a rope's other end go onto this vehicle? One of your own (also the one you sit in), not the
-- one the rope is tied to (except), not a player on foot.
function rope.canHold(vehicle, id, except)
	if not vehicle or type(vehicle.queueLuaCommand) ~= "function" or id == except then
		return false
	end
	return util.modelOf(vehicle) ~= "unicycle" and isOwnVehicle(id)
end

-- The vehicle closest to the aim line: {vehicle, id, along (distance along the line), miss (distance
-- from the line)}, or nil. accept(vehicle, id): only vehicles it says yes to. The ray cast itself
-- doesn't report vehicles in every game version, so we search the vehicles ourselves.
function rope.vehicleOnRay(cameraPosition, viewDirection, accept)
	local best = nil
	local count = type(be.getObjectCount) == "function" and be:getObjectCount() or 0
	for index = 0, count - 1 do
		local vehicle = be:getObject(index)
		if
			vehicle
			and type(vehicle.getPosition) == "function"
			and type(vehicle.getID) == "function"
			and (not accept or accept(vehicle, vehicle:getID()))
		then
			local position = util.plainVector(vehicle:getPosition())
			local offsetX, offsetY, offsetZ =
				position.x - cameraPosition.x, position.y - cameraPosition.y, position.z - cameraPosition.z
			local along = offsetX * viewDirection.x + offsetY * viewDirection.y + offsetZ * viewDirection.z
			if along > 0.5 and along <= rope.MAX_DISTANCE then
				local missX, missY, missZ =
					offsetX - viewDirection.x * along,
					offsetY - viewDirection.y * along,
					offsetZ - viewDirection.z * along
				local miss = math.sqrt(missX * missX + missY * missY + missZ * missZ)
				-- a vehicle counts as "pointed at" within a few meters of its center
				if miss <= math.max(3, 0.06 * along) and (not best or miss < best.miss) then
					best = { vehicle = vehicle, id = vehicle:getID(), along = along, miss = miss }
				end
			end
		end
	end
	return best
end

--- The vehicle you aim at (the middle of the view; the cursor is on the phone) that can take a rope:
--- {vehicle, id, along, miss, cameraPosition, viewDirection}, or nil and a message. The preview and
--- the apps use the same, so a rope goes where the blue ball shows. A vehicle that can't take one
--- (you on foot, e.g. standing on a trailer; the car you sit in) doesn't hide the one behind it.
function rope.aimedVehicle()
	local cameraPosition, viewDirection = rope.cameraPos(), rope.viewDir()
	if not (cameraPosition and viewDirection) then
		return nil, "Look at one of your vehicles"
	end
	local found = rope.vehicleOnRay(cameraPosition, viewDirection, rope.canRope)
	if found then
		found.cameraPosition, found.viewDirection = cameraPosition, viewDirection
		return found
	end
	-- why not: what the vehicle closest to the aim line says (not you on foot)
	local nearest = rope.vehicleOnRay(cameraPosition, viewDirection, function(vehicle)
		return util.modelOf(vehicle) ~= "unicycle"
	end)
	local _, errorMessage = rope.canRope(nearest and nearest.vehicle, nearest and nearest.id)
	return nil, errorMessage
end

-- A vehicle's position now {x, y, z}, or nil.
local function vehiclePosition(vehicle)
	return vehicle and type(vehicle.getPosition) == "function" and util.plainVector(vehicle:getPosition()) or nil
end

-- A node's position now: the vehicle's position + getNodePosition (relative to it), or nil.
function rope.nodePos(vehicle, node)
	if not (vehicle and node and type(vehicle.getNodePosition) == "function") then
		return nil
	end
	local ok, rel = pcall(vehicle.getNodePosition, vehicle, node)
	local base = vehiclePosition(vehicle)
	rel = ok and util.plainVector(rel)
	if not (rel and base) then
		return nil
	end
	return { x = base.x + rel.x, y = base.y + rel.y, z = base.z + rel.z }
end
local nodePos = rope.nodePos

function rope.vehicleName(vehicle)
	return util.modelName(util.modelOf(vehicle))
end

--- A toast; the same text again right away (several straps at once) is shown only once.
function rope.message(text)
	if lastMessage and lastMessage.text == text and clock - lastMessage.at < MESSAGE_AGAIN then
		return
	end
	lastMessage = { text = text, at = clock }
	util.toast("info", text, 3)
end
local message = rope.message

function rope.clock()
	return clock
end

--== Ropes =========================================================================

--- A new rope of `kind` on vehicle `id`. tieCommand(ropeId) returns the vehicle command that ties it
--- (ropeTieRay / ropeTieNearest / ropeTieNode). The rope (a table) is what the apps work with:
---   id, kind, vehicleId      the rope id, its kind, the roped vehicle
---   grip, node               where it is tied (from onRopeTied / onRopeState), the tie node
---   target                   the anchor point (a loose end starts where the rope is tied);
---                            anchorOnVehicle = {id, name, node, hitch} on a vehicle
---   winch, moving, speed, strength   set by the app, sent to the vehicle (a strap: only winch 1,
---                            Tighten)
---   payOutOnce               the next message pays out rope to the anchor (it jumped)
---   strain, slack, length, rate, ropeLoad   from the vehicle
---   wantHookPoints           ask the vehicles near the anchor where it would hook on
---   hookAfterTie = {vehicleId, nodeId}  hook on there once it is tied (Strap down)
--- and the app's callbacks: update(tiedRope, seconds) every frame before it is sent, drawEnd(tiedRope, from, to, seconds)
--- for the anchor's end, anchored(tiedRope) once hooked on, gone(tiedRope) when it is removed for any reason.
function rope.create(kind, id, tieCommand)
	local tiedRope = {
		id = nextId,
		kind = kind,
		vehicleId = id,
		since = SEND_EVERY,
		silent = 0,
		strain = 0,
		slack = true,
		stuckFor = 0,
		winch = 0,
		speed = 1,
		strength = 60,
	}
	nextId = nextId + 1
	ropes[tiedRope.id] = tiedRope
	sendToVehicle(id, tieCommand(tiedRope.id))
	util.log(
		"I",
		"rope",
		string.format(
			"rope %d (%s) tied to vehicle %s",
			tiedRope.id,
			kind == rope.STRAP and "strap" or "tow",
			tostring(id)
		)
	)
	return tiedRope
end

function rope.get(ropeId)
	return ropes[ropeId]
end

--- All ropes of a kind, oldest first.
function rope.list(kind)
	local out = {}
	for _, tiedRope in pairs(ropes) do
		if kind == nil or tiedRope.kind == kind then
			table.insert(out, tiedRope)
		end
	end
	table.sort(out, function(first, second)
		return first.id < second.id
	end)
	return out
end

--- Removes a rope; with a text, the player is told why.
function rope.release(tiedRope, text)
	if not tiedRope or ropes[tiedRope.id] ~= tiedRope then
		return
	end
	sendToVehicle(tiedRope.vehicleId, string.format("careerConvoyRope.release(%d)", tiedRope.id))
	if tiedRope.anchorOnVehicle then
		sendToVehicle(tiedRope.anchorOnVehicle.id, string.format("careerConvoyRope.anchorRelease(%d)", tiedRope.id))
	end
	if tiedRope.hookWanted then
		sendToVehicle(tiedRope.hookWanted.vehicleId, string.format("careerConvoyRope.anchorRelease(%d)", tiedRope.id))
	end
	startLetGo(tiedRope)
	ropes[tiedRope.id] = nil
	if text then
		message(text)
	end
	util.log("D", "rope", "rope " .. tiedRope.id .. " removed" .. (text and (": " .. text) or ""))
	if tiedRope.gone then
		tiedRope.gone(tiedRope)
	end
end

function rope.releaseAll(kind)
	for _, tiedRope in ipairs(rope.list(kind)) do
		rope.release(tiedRope)
	end
end

--- Hooks the rope's other end onto node `nodeId` of vehicle `vehicleId`. The vehicle answers onAnchorNode.
function rope.hook(tiedRope, vehicleId, nodeId)
	if not tiedRope or tiedRope.anchorOnVehicle then
		return
	end
	tiedRope.hookWanted = { vehicleId = vehicleId, nodeId = nodeId }
	sendToVehicle(vehicleId, string.format("careerConvoyRope.anchorHook(%d, %d)", tiedRope.id, nodeId))
end

--- The rope comes off its anchor vehicle; the anchor stays where it is, in the world.
function rope.unhook(tiedRope, text)
	if not tiedRope or not tiedRope.anchorOnVehicle then
		return
	end
	sendToVehicle(tiedRope.anchorOnVehicle.id, string.format("careerConvoyRope.anchorRelease(%d)", tiedRope.id))
	table.insert(flashes, { position = tiedRope.target, age = 0, unhooked = true })
	tiedRope.anchorOnVehicle, tiedRope.anchorVelocity = nil, nil
	tiedRope.since = SEND_EVERY
	if text then
		message(text)
	end
end

-- The anchor vehicle is gone or was reset: a tow rope's anchor stays in the world, a strap comes off.
local function anchorLost(tiedRope, reset)
	if tiedRope.kind == rope.STRAP then
		rope.release(tiedRope, reset and "Vehicle reset – straps off" or "Straps off")
	else
		rope.unhook(
			tiedRope,
			reset and "Anchor vehicle reset – anchor dropped" or "Anchor vehicle gone – anchor dropped"
		)
	end
end

function rope.stuck(tiedRope)
	return tiedRope ~= nil and (tiedRope.stuckFor or 0) >= STUCK_AFTER
end

--== Hook points near a loose end ====================================================

-- A few times per second: ask your vehicles near the loose end where it would hook on (and where
-- their tow hitches are, for the rings).
local function askHookPoints(tiedRope, seconds)
	if tiedRope.anchorOnVehicle or not tiedRope.target then
		return
	end
	tiedRope.sinceHookAsk = (tiedRope.sinceHookAsk or HOOK_ASK_EVERY) + seconds
	if tiedRope.sinceHookAsk < HOOK_ASK_EVERY then
		return
	end
	tiedRope.sinceHookAsk = 0
	local target = tiedRope.target
	local count = type(be.getObjectCount) == "function" and be:getObjectCount() or 0
	for index = 0, count - 1 do
		local vehicle = be:getObject(index)
		local id = vehicle and type(vehicle.getID) == "function" and vehicle:getID()
		local position = id and vehiclePosition(vehicle)
		if
			position
			and rope.canHold(vehicle, id, tiedRope.vehicleId)
			and util.distance(position, target) <= HOOK_SEARCH
		then
			sendToVehicle(
				id,
				string.format(
					"careerConvoyRope.anchorNear(%d, %.3f, %.3f, %.3f)",
					tiedRope.id,
					target.x,
					target.y,
					target.z
				)
			)
		end
	end
end

--- The vehicles' answers for the rope: {vehicleId -> {targets = {nodeId...}, nodeId (or nil), hitch, at}}.
function rope.hookAnswers(tiedRope)
	local out = {}
	for vehicleId, answer in pairs(tiedRope and tiedRope.hookPoints or {}) do
		if clock - answer.at <= HOOK_KEEP and be:getObjectByID(vehicleId) then
			out[vehicleId] = answer
		end
	end
	return out
end

--- Where the anchor would hook on now: {vehicleId, nodeId, hitch, position, distance, name}, or nil.
function rope.hookPoint(tiedRope)
	if not tiedRope or tiedRope.anchorOnVehicle or not tiedRope.target then
		return nil
	end
	local best = nil
	for vehicleId, answer in pairs(rope.hookAnswers(tiedRope)) do
		local vehicle = answer.nodeId and be:getObjectByID(vehicleId)
		local position = vehicle and nodePos(vehicle, answer.nodeId)
		local distance = position and util.distance(position, tiedRope.target)
		if distance and distance <= HOOK_REACH and (not best or distance < best.distance) then
			best = {
				vehicleId = vehicleId,
				nodeId = answer.nodeId,
				hitch = answer.hitch,
				position = position,
				distance = distance,
				name = rope.vehicleName(vehicle),
			}
		end
	end
	return best
end

--== One rope, every frame ===========================================================

-- `current` moved towards `to` by the share of `seconds` in `time` (smoothing over about `time` s)
local function smooth(current, to, seconds, time)
	if not current then
		return to
	end
	local share = math.max(0, math.min(1, seconds / time))
	return {
		x = current.x + (to.x - current.x) * share,
		y = current.y + (to.y - current.y) * share,
		z = current.z + (to.z - current.z) * share,
	}
end

-- The anchor node's speed: from its movement since the last frame (it includes the vehicle's
-- turning, which matters for a short strap), the vehicle's own speed when there is no last frame
-- or the node jumped. Smoothed (see "anchor on a vehicle" at the top).
local function anchorVelocity(tiedRope, anchorVehicle, anchorPoint, simulationSeconds)
	local anchor = tiedRope.anchorOnVehicle
	local vehVel = type(anchorVehicle.getVelocity) == "function" and util.plainVector(anchorVehicle:getVelocity())
		or { x = 0, y = 0, z = 0 }
	local previous = anchor.previousPoint
	anchor.previousPoint = anchorPoint
	local velocity = vehVel
	if previous and simulationSeconds > 0 then
		local moved = {
			x = (anchorPoint.x - previous.x) / simulationSeconds,
			y = (anchorPoint.y - previous.y) / simulationSeconds,
			z = (anchorPoint.z - previous.z) / simulationSeconds,
		}
		if util.distance(moved, vehVel) <= ANCHOR_TELEPORT then
			velocity = moved
		end
	end
	anchor.velocity = smooth(anchor.velocity, velocity, simulationSeconds, ANCHOR_VELOCITY_SMOOTH)
	return anchor.velocity
end

local function step(tiedRope, seconds, simulationSeconds)
	local vehicle = be:getObjectByID(tiedRope.vehicleId)
	if not vehicle or not rope.allowed() then
		rope.release(tiedRope)
		return
	end
	tiedRope.silent = tiedRope.silent + simulationSeconds
	if tiedRope.silent > SILENT_LIMIT then
		util.log(
			"W",
			"rope",
			"no word from vehicle " .. tostring(tiedRope.vehicleId) .. " for " .. SILENT_LIMIT .. " s"
		)
		local texts = LOST_MESSAGES[tiedRope.kind]
		rope.release(tiedRope, tiedRope.grip and texts.silent or texts[0])
		return
	end
	if tiedRope.winch == 1 and not tiedRope.slack and (tiedRope.strain or 0) > 0.95 then
		tiedRope.stuckFor = tiedRope.stuckFor + seconds
	else
		tiedRope.stuckFor = 0
	end
	if tiedRope.update then
		tiedRope.update(tiedRope, seconds)
	end
	if tiedRope.anchorOnVehicle then
		-- the anchor rides on a vehicle: its node's position now and its speed, every frame
		local anchorVehicle = be:getObjectByID(tiedRope.anchorOnVehicle.id)
		local anchorPoint = anchorVehicle and nodePos(anchorVehicle, tiedRope.anchorOnVehicle.node)
		if anchorPoint then
			tiedRope.anchorVelocity = anchorVelocity(tiedRope, anchorVehicle, anchorPoint, simulationSeconds)
			tiedRope.target = anchorPoint
			tiedRope.since = SEND_EVERY
		else
			anchorLost(tiedRope, false)
			if ropes[tiedRope.id] ~= tiedRope then
				return
			end
		end
	end
	if tiedRope.wantHookPoints then
		askHookPoints(tiedRope, seconds)
	end
	-- a strap's loose end is the app's alone: the strap pulls only once it is hooked on
	if tiedRope.kind == rope.STRAP and not tiedRope.anchorOnVehicle then
		return
	end
	tiedRope.since = tiedRope.since + seconds
	-- nothing to send until the vehicle has reported where the rope is tied, and the anchor is known
	if tiedRope.since < SEND_EVERY or not (tiedRope.grip and tiedRope.target) then
		return
	end
	tiedRope.since = 0
	local target = tiedRope.target
	local paying = tiedRope.moving or tiedRope.payOutOnce
	tiedRope.payOutOnce = nil
	local velocity = tiedRope.anchorOnVehicle and tiedRope.anchorVelocity or { x = 0, y = 0, z = 0 }
	sendToVehicle(
		tiedRope.vehicleId,
		string.format(
			"careerConvoyRope.update(%d, %.3f, %.3f, %.3f, %d, %d, %.2f, %.1f, %.3f, %.3f, %.3f, %d)",
			tiedRope.id,
			target.x,
			target.y,
			target.z,
			tiedRope.winch,
			paying and 1 or 0,
			tiedRope.speed,
			tiedRope.strength,
			velocity.x,
			velocity.y,
			velocity.z,
			tiedRope.anchorOnVehicle and 1 or 0
		)
	)
end

--== Replies from the vehicles =======================================================

-- The vehicle reported where the rope is tied: kept with where that is from the vehicle's position
-- (gripFromVehicle), so rope.gripNow can tell where the report is now while the vehicle drives on.
local function rememberGrip(tiedRope, gripX, gripY, gripZ)
	tiedRope.grip = { x = gripX, y = gripY, z = gripZ }
	local base = vehiclePosition(be:getObjectByID(tiedRope.vehicleId))
	tiedRope.gripFromVehicle = base and { x = gripX - base.x, y = gripY - base.y, z = gripZ - base.z } or nil
end

function rope.onRopeTied(id, ropeId, tieDistance, gripX, gripY, gripZ, node)
	local tiedRope = ropes[ropeId]
	if not tiedRope or tiedRope.vehicleId ~= id then
		return
	end
	rememberGrip(tiedRope, gripX, gripY, gripZ)
	tiedRope.node = tonumber(node)
	tiedRope.silent = 0
	-- the loose end starts at the grip (rope slack) until it is moved or hooked on
	if not tiedRope.target then
		tiedRope.target = { x = gripX, y = gripY, z = gripZ }
	end
	if tiedRope.hookAfterTie then
		rope.hook(tiedRope, tiedRope.hookAfterTie.vehicleId, tiedRope.hookAfterTie.nodeId)
		tiedRope.hookAfterTie = nil
	end
	util.log("D", "rope", string.format("rope %d tied at %.1f m", ropeId, tonumber(tieDistance) or 0))
end

function rope.onRopeState(id, ropeId, gripX, gripY, gripZ, strain, slack, length, ropeLoad)
	local tiedRope = ropes[ropeId]
	if not tiedRope or tiedRope.vehicleId ~= id then
		return
	end
	rememberGrip(tiedRope, gripX, gripY, gripZ)
	tiedRope.silent = 0
	-- the winch's load while it hauls in (1 = its limit) and the rope's (1 = it breaks)
	tiedRope.strain = math.max(0, math.min(1, tonumber(strain) or 0))
	tiedRope.ropeLoad = math.max(0, math.min(1, tonumber(ropeLoad) or 0))
	tiedRope.slack = slack == 1 or slack == true
	-- how fast the rope runs through the winch (m/s, < 0 = hauled in), for the marks on the rope
	local newLength = tonumber(length)
	local elapsed = tiedRope.lengthAt and clock - tiedRope.lengthAt or 0
	if newLength and tiedRope.length and elapsed > 0.02 then
		tiedRope.rate = (newLength - tiedRope.length) / elapsed
		-- faster than the winch or the remote can run it: the anchor jumped ("to my view"), not a
		-- running rope
		if math.abs(tiedRope.rate) > math.max(tiedRope.speed or 1, 1) * 1.5 then
			tiedRope.rate = 0
		end
	end
	tiedRope.length, tiedRope.lengthAt = newLength, clock
end

--- The vehicle took the rope off (reason: see LOST_MESSAGES).
function rope.onRopeLost(id, ropeId, reason)
	local tiedRope = ropes[ropeId]
	if not tiedRope or tiedRope.vehicleId ~= id then
		return
	end
	util.log("I", "rope", "vehicle " .. tostring(id) .. " lost rope " .. ropeId .. " (" .. tostring(reason) .. ")")
	rope.release(tiedRope, LOST_MESSAGES[tiedRope.kind][tonumber(reason)] or LOST_MESSAGES[tiedRope.kind].silent)
end

--- The roped vehicle reports the rope's pull on the anchor (N): smoothed, on to the anchor vehicle
--- (see "anchor on a vehicle" at the top).
function rope.onRopePull(id, ropeId, pullX, pullY, pullZ)
	local tiedRope = ropes[ropeId]
	if not tiedRope or tiedRope.vehicleId ~= id or not tiedRope.anchorOnVehicle then
		return
	end
	local pull = { x = tonumber(pullX) or 0, y = tonumber(pullY) or 0, z = tonumber(pullZ) or 0 }
	local anchor = tiedRope.anchorOnVehicle
	anchor.pull = smooth(anchor.pull, pull, clock - (anchor.pullAt or clock), ANCHOR_PULL_SMOOTH)
	anchor.pullAt = clock
	sendToVehicle(
		anchor.id,
		string.format(
			"careerConvoyRope.anchorPull(%d, %.1f, %.1f, %.1f)",
			ropeId,
			anchor.pull.x,
			anchor.pull.y,
			anchor.pull.z
		)
	)
end

--- A vehicle near a loose end: its tow hitches ("nodeId,nodeId,...") and its hook point (`nodeId`, -1 = none).
function rope.onAnchorNear(id, ropeId, list, nodeId, hitch)
	local tiedRope = ropes[ropeId]
	if not tiedRope or tiedRope.anchorOnVehicle then
		return
	end
	local nodes = {}
	for nodeText in tostring(list or ""):gmatch("%d+") do
		table.insert(nodes, tonumber(nodeText))
	end
	nodeId = tonumber(nodeId)
	tiedRope.hookPoints = tiedRope.hookPoints or {}
	tiedRope.hookPoints[id] = {
		targets = nodes,
		nodeId = nodeId and nodeId >= 0 and nodeId or nil,
		hitch = hitch == 1 or hitch == true,
		at = clock,
	}
end

--- The rope's other end is on a vehicle now (the answer to hook): it sits there from now on and
--- moves with it.
function rope.onAnchorNode(id, ropeId, node, hitch)
	local tiedRope = ropes[ropeId]
	local vehicle = be:getObjectByID(id)
	if
		not tiedRope
		or tiedRope.anchorOnVehicle
		or not tiedRope.hookWanted
		or tiedRope.hookWanted.vehicleId ~= id
		or not rope.canHold(vehicle, id, tiedRope.vehicleId)
	then
		sendToVehicle(id, string.format("careerConvoyRope.anchorRelease(%d)", ropeId))
		return
	end
	tiedRope.hookWanted = nil
	tiedRope.anchorOnVehicle =
		{ id = id, name = rope.vehicleName(vehicle), node = tonumber(node), hitch = hitch == 1 or hitch == true }
	tiedRope.hookPoints = nil
	tiedRope.target = nodePos(vehicle, tiedRope.anchorOnVehicle.node) or tiedRope.target
	tiedRope.payOutOnce = true -- a tow rope pays out to it (the hook point can be a little away)
	tiedRope.since = SEND_EVERY
	if tiedRope.target then
		table.insert(flashes, { position = tiedRope.target, age = 0 })
	end
	util.log(
		"I",
		"rope",
		string.format(
			"rope %d on vehicle %s (%s)",
			ropeId,
			tostring(id),
			tiedRope.anchorOnVehicle.hitch and "tow hitch" or "body"
		)
	)
	if tiedRope.anchored then
		tiedRope.anchored(tiedRope)
	end
end

--- Preview: where a rope would be tied.
function rope.onTieProbe(id, tieX, tieY, tieZ)
	if probeWant then
		probe = { id = id, x = tieX, y = tieY, z = tieZ, age = 0 }
	end
end

--== Preview ========================================================================

--- An open app wants the preview this frame: where a rope would be tied where you look.
function rope.probe()
	probeWant = { at = clock }
end

--- The app no longer wants the preview (closed, or the rope is on): it goes at once.
function rope.stopProbe()
	probeWant, probe = nil, nil
end

--- The preview now: {id, position} or nil.
function rope.probeResult()
	if not probe then
		return nil
	end
	return { id = probe.id, position = { x = probe.x, y = probe.y, z = probe.z } }
end

local function updateProbe(seconds)
	if probe then
		probe.age = probe.age + seconds
		if probe.age > PROBE_KEEP or not probeWant then
			probe = nil
		end
	end
	if not probeWant or not rope.allowed() then
		return
	end
	sinceProbe = sinceProbe + seconds
	if sinceProbe < PROBE_EVERY then
		return
	end
	sinceProbe = 0
	local found = rope.aimedVehicle()
	if not found then
		return
	end
	local cameraPosition, viewDirection = found.cameraPosition, found.viewDirection
	sendToVehicle(
		found.id,
		string.format(
			"careerConvoyRope.tieProbe(%.3f, %.3f, %.3f, %.4f, %.4f, %.4f, %d)",
			cameraPosition.x,
			cameraPosition.y,
			cameraPosition.z,
			viewDirection.x,
			viewDirection.y,
			viewDirection.z,
			rope.MAX_DISTANCE
		)
	)
end

--== Drawing =========================================================================

local ROPE_SAFE = 0.4 -- share of the breaking load: up to here the rope keeps its own color
local ROPE_CRITICAL = 0.7 -- from here it is red and trembles
local COLORS = { [rope.TOW] = { 0.88, 0.84, 0.74 }, [rope.STRAP] = { 1, 0.78, 0.15 } }
local ROPE_HIGH = { 1, 0.62, 0.12 }
local ROPE_RED = { 1, 0.15, 0.1 }
local RADIUS = { [rope.TOW] = 0.02, [rope.STRAP] = 0.03 } -- m

local function mix(from, to, share)
	return from[1] + (to[1] - from[1]) * share, from[2] + (to[2] - from[2]) * share, from[3] + (to[3] - from[3]) * share
end

--- The rope's color for its load (share of its breaking load): its own color while safe, yellow
--- to orange when high, red near breaking. kind: TOW (default) or STRAP.
function rope.ropeLoadColor(load, kind)
	local own = COLORS[kind or rope.TOW]
	local clampedLoad = math.max(0, math.min(1, tonumber(load) or 0))
	if clampedLoad <= ROPE_SAFE then
		return own[1], own[2], own[3]
	end
	if clampedLoad <= ROPE_CRITICAL then
		return mix(own, ROPE_HIGH, (clampedLoad - ROPE_SAFE) / (ROPE_CRITICAL - ROPE_SAFE))
	end
	return mix(ROPE_HIGH, ROPE_RED, math.min(1, (clampedLoad - ROPE_CRITICAL) / (0.9 - ROPE_CRITICAL)))
end

--- The winch gauge's color for the winch's load (1 = its limit): green -> yellow -> orange.
function rope.winchColor(strain)
	local clamped = math.max(0, math.min(1, tonumber(strain) or 0))
	if clamped < 0.6 then
		return mix({ 0.3, 0.9, 0.4 }, { 1, 0.85, 0.2 }, clamped / 0.6)
	end
	return mix({ 1, 0.85, 0.2 }, { 1, 0.5, 0.1 }, (clamped - 0.6) / 0.4)
end

local SLACK_COLOR = { 0.7, 0.7, 0.7, 0.6 }

--- Rope color {r, g, b, a}: grey when slack (taut = 0), the color of its load when taut (taut = 1),
--- blended in between.
function rope.ropeColor(load, taut, kind)
	taut = math.max(0, math.min(1, tonumber(taut) or 0))
	local red, green, blue = rope.ropeLoadColor(load, kind)
	local slackColor = SLACK_COLOR
	return slackColor[1] + (red - slackColor[1]) * taut,
		slackColor[2] + (green - slackColor[2]) * taut,
		slackColor[3] + (blue - slackColor[3]) * taut,
		slackColor[4] + (0.9 - slackColor[4]) * taut
end

-- debugDrawer, ColorF and vec3 are engine/library globals: they may be provided lazily (not
-- visible to rawget) and ColorF/vec3 are constructors of type cdata/table, not "function" – so we
-- only check that they exist (0.10.1 checked rawget + "function" and never drew anything).
local canDrawCached = false -- only a positive result is kept; a negative one is checked again
local drawWarned = false
function rope.canDraw()
	if canDrawCached then
		return true
	end
	local ok, drawer, colorConstructor, vectorConstructor = pcall(function()
		return debugDrawer, ColorF, vec3
	end)
	canDrawCached = ok and drawer ~= nil and colorConstructor ~= nil and vectorConstructor ~= nil
	if canDrawCached then
		util.log("I", "rope", "drawing available (debugDrawer)")
	elseif not drawWarned then
		drawWarned = true
		util.log(
			"W",
			"rope",
			"drawing not available: debugDrawer "
				.. tostring(drawer)
				.. ", ColorF "
				.. tostring(colorConstructor)
				.. ", vec3 "
				.. tostring(vectorConstructor)
		)
	end
	return canDrawCached
end

-- The shapes, for the apps' own drawing too (rope.shapes).
local shapes = {}
rope.shapes = shapes

function shapes.line(from, to, color)
	debugDrawer:drawLine(vec3(from.x, from.y, from.z), vec3(to.x, to.y, to.z), color)
end
local line = shapes.line

local function cross(point, size, color)
	line({ x = point.x - size, y = point.y, z = point.z }, { x = point.x + size, y = point.y, z = point.z }, color)
	line({ x = point.x, y = point.y - size, z = point.z }, { x = point.x, y = point.y + size, z = point.z }, color)
	line({ x = point.x, y = point.y, z = point.z - size }, { x = point.x, y = point.y, z = point.z + size }, color)
end

-- shapes beyond lines: tried once each; a failure is logged once and that shape falls back
local shapeBroken = {}
local function tryShape(name, drawShape)
	if shapeBroken[name] then
		return false
	end
	local ok, errorMessage = pcall(drawShape)
	if not ok then
		shapeBroken[name] = true
		util.log(
			"W",
			"rope",
			"debugDrawer:" .. name .. " not available, using lines instead: " .. tostring(errorMessage)
		)
	end
	return ok
end

--- Forget which shapes failed (tests; the game keeps the result for the session).
function rope.resetShapes()
	shapeBroken = {}
end

function shapes.cylinder(from, to, radius, color)
	return tryShape("drawCylinder", function()
		debugDrawer:drawCylinder(vec3(from.x, from.y, from.z), vec3(to.x, to.y, to.z), radius, color)
	end)
end
local cylinder = shapes.cylinder

function shapes.ball(point, radius, color)
	local ok = tryShape("drawSphere", function()
		debugDrawer:drawSphere(vec3(point.x, point.y, point.z), radius, color)
	end)
	if not ok then
		cross(point, radius * 1.6, color)
	end
end
local ball = shapes.ball

function shapes.sign(point, text)
	tryShape("drawTextAdvanced", function()
		local label = String and String(text) or text
		debugDrawer:drawTextAdvanced(
			vec3(point.x, point.y, point.z),
			label,
			ColorF(1, 1, 1, 1),
			true,
			false,
			ColorI(20, 20, 24, 190)
		)
	end)
end

-- A flat circle (lines): hitch rings, hook points, flashes.
function shapes.circle(center, radius, color)
	local previous = nil
	for index = 0, 16 do
		local angle = index / 16 * 2 * math.pi
		local point = { x = center.x + math.cos(angle) * radius, y = center.y + math.sin(angle) * radius, z = center.z }
		if previous then
			line(previous, point, color)
		end
		previous = point
	end
end
local circle = shapes.circle

-- A dashed line from a to b.
function shapes.dashed(from, to, color)
	local steps = math.max(1, math.floor(util.distance(from, to) / 0.2))
	for index = 0, steps - 1, 2 do
		local startShare, endShare = index / steps, math.min(1, (index + 1) / steps)
		line({
			x = from.x + (to.x - from.x) * startShare,
			y = from.y + (to.y - from.y) * startShare,
			z = from.z + (to.z - from.z) * startShare,
		}, {
			x = from.x + (to.x - from.x) * endShare,
			y = from.y + (to.y - from.y) * endShare,
			z = from.z + (to.z - from.z) * endShare,
		}, color)
	end
end

rope.PIN_HEIGHT = 0.6 -- m: the anchor's post, from the anchor point up
local PIN_BALL = 0.12 -- m: radius of the ball on top
function shapes.pin(point, color, pulse)
	local top = { x = point.x, y = point.y, z = point.z + rope.PIN_HEIGHT }
	if not cylinder(point, top, 0.02, color) then
		line(point, top, color)
	end
	ball(top, PIN_BALL * (pulse or 1), color)
	ball(point, 0.05, color)
end
local pin = shapes.pin

-- A hook point: a ring with a ball, green on a tow hitch, white elsewhere; pulsing gently.
function shapes.hookPoint(point, hitch)
	local pulse = 1 + 0.15 * math.sin(clock * 2 * math.pi * 2)
	local color = hitch and ColorF(0.4, 0.95, 0.55, 0.95) or ColorF(1, 1, 1, 0.9)
	circle(point, 0.2 * pulse, color)
	ball(point, 0.07, color)
end

-- how deep a slack rope sags in the middle: a parabola over the horizontal span d whose length is
-- about the rope length L (L ~ d + 8 s^2 / 3d), at most half the rope (hanging straight down)
local SAG_SEGMENTS = 12
local SAG_RATE = 8 -- 1/s: how fast the drawn sag follows the rope
local SAG_MAX = 6 -- m
local FADE_RATE = 6 -- 1/s: how fast the rope color follows slack and taut
local LOAD_FALL = 1.5 -- per s: how fast the shown rope load falls back after a jolt
local TREMBLE = 0.06 -- m: how much a rope near breaking trembles
function rope.sagDepth(span, horizontal, length)
	span, horizontal, length = tonumber(span) or 0, tonumber(horizontal) or 0, tonumber(length) or 0
	if span < 0.05 or length <= span then
		return 0
	end
	local depth = math.sqrt(3 * span * (length - span) / 8)
	depth = math.min(depth, length / 2, SAG_MAX)
	-- a steep rope hangs along itself rather than below it
	return depth * math.max(0, math.min(1, horizontal / span))
end

-- a point on the rope from `from` (share 0) to `to` (share 1) that sags `sag` m in the middle (< 0: bulges up)
local function ropePoint(from, to, sag, share)
	return {
		x = from.x + (to.x - from.x) * share,
		y = from.y + (to.y - from.y) * share,
		z = from.z + (to.z - from.z) * share - 4 * sag * share * (1 - share),
	}
end

-- the rope: lines (visible from any distance) inside thin cylinders (its body up close)
local function drawRopeBetween(from, to, sag, color, radius)
	if math.abs(sag) < 0.02 then
		line(from, to, color)
		cylinder(from, to, radius, color)
		return
	end
	local previous = from
	for index = 1, SAG_SEGMENTS do
		local point = ropePoint(from, to, sag, index / SAG_SEGMENTS)
		line(previous, point, color)
		cylinder(previous, point, radius, color)
		previous = point
	end
end

-- Marks on a running rope: short light pieces every MARK_SPACING m, `phase` m along the rope from
-- the anchor (`to`); `visible` 0..1 fades them in and out.
local MARK_SPACING = 0.6 -- m
local MARK_LENGTH = 0.12 -- m
local MARK_MIN_RATE = 0.05 -- m/s: a slower rope shows no marks (the length comes rounded to cm)
local MARK_FULL_RATE = 0.15 -- m/s: from this speed on the marks are fully visible
local RATE_RATE = 4 -- 1/s: how fast the shown rope speed follows the reported one
local RATE_STALE = 0.4 -- s without a report: the rope counts as standing
local function winchMarks(from, to, sag, rgba, phase, visible)
	local span = util.distance(from, to)
	if span < MARK_SPACING then
		return
	end
	local color = ColorF(
		rgba[1] + (1 - rgba[1]) * 0.6,
		rgba[2] + (1 - rgba[2]) * 0.6,
		rgba[3] + (1 - rgba[3]) * 0.6,
		rgba[4] * visible
	)
	local offset = phase % MARK_SPACING
	while offset + MARK_LENGTH < span do
		local markStart, markEnd =
			ropePoint(from, to, sag, 1 - (offset + MARK_LENGTH) / span), ropePoint(from, to, sag, 1 - offset / span)
		line(markStart, markEnd, color)
		cylinder(markStart, markEnd, RADIUS[rope.TOW] * 1.8, color)
		offset = offset + MARK_SPACING
	end
end

-- Where the rope is tied, now: the tie node's position from the vehicle every frame
-- (vehicle:getNodePosition is relative to the vehicle's position), otherwise the last report,
-- moved along with the vehicle. A node far from the report is not trusted (e.g. a new config). The
-- report is compared where it is now: it comes only 10 times per second, and at 80 km/h the vehicle
-- drives more than 2 m in that time.
local NODE_TRUST = 3 -- m
function rope.gripNow(tiedRope)
	local reported = tiedRope and tiedRope.grip
	if not reported then
		return nil
	end
	local vehicle = be:getObjectByID(tiedRope.vehicleId)
	local base = tiedRope.gripFromVehicle and vehiclePosition(vehicle)
	if base then
		local offset = tiedRope.gripFromVehicle
		reported = { x = base.x + offset.x, y = base.y + offset.y, z = base.z + offset.z }
	end
	local position = tiedRope.node and nodePos(vehicle, tiedRope.node)
	if not position or util.distance(position, reported) > NODE_TRUST then
		return reported
	end
	return position
end

-- Where the anchor is, now: on a vehicle its node's position this frame, else where it was put.
function rope.anchorNow(tiedRope)
	local anchor = tiedRope.anchorOnVehicle
	local anchorVehicle = anchor and be:getObjectByID(anchor.id)
	return anchorVehicle and nodePos(anchorVehicle, anchor.node) or tiedRope.target
end

rope.ANCHOR_RESTING = { 1, 1, 1, 0.8 }

-- Let go: the rope as it was last drawn, animated for a moment after it came off. A taut rope
-- snaps back to the anchor (its loose end flies there, the rope whips up and down), a slack one
-- drops (its loose end falls, the rope sags deeper); both fade out, a tow rope's anchor with them.
local SNAP_TIME = 0.35 -- s
local DROP_TIME = 0.6 -- s
local DROP_MAX = 1.5 -- m the loose end falls at most
local WHIP = 0.08 -- whip height per m of rope (at most WHIP_MAX)
local WHIP_MAX = 0.5 -- m
local GRAVITY = 9.81
local FLASH_TIME = 0.5 -- s of the hook-on flash

function startLetGo(tiedRope)
	local shown = tiedRope and tiedRope.shown
	if not shown then
		return
	end
	local snap = (tiedRope.shownTaut or 0) > 0.5
	table.insert(letGo, {
		a = shown.a,
		b = shown.b,
		rgba = shown.rgba,
		sag = shown.sag,
		snap = snap,
		age = 0,
		time = snap and SNAP_TIME or DROP_TIME,
		kind = tiedRope.kind,
		onVehicle = shown.onVehicle,
	})
end

local function drawLetGo(fallingRope, seconds)
	fallingRope.age = fallingRope.age + seconds
	local progress = fallingRope.age / fallingRope.time
	if progress >= 1 then
		return false
	end
	local from, to, rgba = fallingRope.a, fallingRope.b, fallingRope.rgba
	local loose, sag
	if fallingRope.snap then
		local whip = math.min(WHIP_MAX, WHIP * util.distance(from, to))
		loose = ropePoint(from, to, 0, 1 - (1 - progress) ^ 3) -- fast at first, then slowing down at the anchor
		sag = -whip * math.sin(progress * math.pi * 3) * (1 - progress)
	else
		local fall = math.min(DROP_MAX, 0.5 * GRAVITY * fallingRope.age * fallingRope.age)
		loose = { x = from.x, y = from.y, z = from.z - fall }
		sag = fallingRope.sag + fall / 2
	end
	local fade = 1 - progress
	drawRopeBetween(loose, to, sag, ColorF(rgba[1], rgba[2], rgba[3], rgba[4] * fade), RADIUS[fallingRope.kind])
	if fallingRope.kind == rope.TOW and not fallingRope.onVehicle then
		local rest = rope.ANCHOR_RESTING
		pin(to, ColorF(rest[1], rest[2], rest[3], rest[4] * fade))
	end
	return true
end

-- A flash: a growing, fading ring.
local function drawFlash(flash, seconds)
	flash.age = flash.age + seconds
	local progress = flash.age / FLASH_TIME
	if progress >= 1 then
		return false
	end
	local color = flash.unhooked and ColorF(1, 0.6, 0.15, 0.9 * (1 - progress))
		or ColorF(0.4, 1, 0.55, 0.9 * (1 - progress))
	circle(flash.position, 0.2 + 0.7 * progress, color)
	circle(flash.position, 0.1 + 0.35 * progress, color)
	ball(flash.position, 0.12 * (1 - progress), color)
	return true
end

-- One rope: color by its load and slack, sag, trembling near breaking, marks while it runs.
local function drawRope(tiedRope, seconds)
	-- color: the rope's load (a jump up shows at once, it fades back slowly so a short jolt is
	-- seen) and slack/taut, smoothly
	local fadeShare = 1 - math.exp(-FADE_RATE * seconds)
	local taut = tiedRope.slack and 0 or 1
	local load = tiedRope.ropeLoad or 0
	tiedRope.shownLoad = math.max(load, (tiedRope.shownLoad or 0) - LOAD_FALL * seconds)
	tiedRope.shownTaut = (tiedRope.shownTaut or taut) + (taut - (tiedRope.shownTaut or taut)) * fadeShare
	local rgba = { rope.ropeColor(tiedRope.shownLoad, tiedRope.shownTaut, tiedRope.kind) }
	local color = ColorF(rgba[1], rgba[2], rgba[3], rgba[4])
	local from, to = rope.gripNow(tiedRope), rope.anchorNow(tiedRope)
	local offsetX, offsetY, offsetZ = to.x - from.x, to.y - from.y, to.z - from.z
	local span = math.sqrt(offsetX * offsetX + offsetY * offsetY + offsetZ * offsetZ)
	local want = tiedRope.slack
			and rope.sagDepth(span, math.sqrt(offsetX * offsetX + offsetY * offsetY), tiedRope.length)
		or 0
	local sagShare = 1 - math.exp(-SAG_RATE * seconds)
	tiedRope.sag = (tiedRope.sag or want) + (want - (tiedRope.sag or want)) * sagShare
	-- near breaking the rope trembles
	local tremble = 0
	if tiedRope.shownLoad > ROPE_CRITICAL and not tiedRope.slack then
		tremble = TREMBLE
			* math.min(1, (tiedRope.shownLoad - ROPE_CRITICAL) / (1 - ROPE_CRITICAL))
			* math.sin(clock * 2 * math.pi * 14)
	end
	drawRopeBetween(from, to, tiedRope.sag + tremble, color, RADIUS[tiedRope.kind])
	if tiedRope.kind == rope.TOW then
		-- marks travelling with the rope while it runs through the winch
		local rate = clock - (tiedRope.lengthAt or clock) < RATE_STALE and tiedRope.rate or 0
		tiedRope.shownRate = (tiedRope.shownRate or 0)
			+ ((rate or 0) - (tiedRope.shownRate or 0)) * (1 - math.exp(-RATE_RATE * seconds))
		tiedRope.markPhase = (tiedRope.markPhase or 0) + tiedRope.shownRate * seconds
		local speed = math.abs(tiedRope.shownRate)
		if speed >= MARK_MIN_RATE then
			winchMarks(from, to, tiedRope.sag, rgba, tiedRope.markPhase, math.min(1, speed / MARK_FULL_RATE))
		end
	end
	ball(from, tiedRope.kind == rope.STRAP and 0.06 or 0.09, color)
	tiedRope.shown = {
		a = from,
		b = { x = to.x, y = to.y, z = to.z },
		rgba = rgba,
		sag = tiedRope.sag,
		onVehicle = tiedRope.anchorOnVehicle ~= nil,
	}
	if tiedRope.drawEnd then
		tiedRope.drawEnd(tiedRope, from, to, seconds)
	end
end

-- The preview: a blue ball where a rope would be tied.
local function drawProbe()
	local preview = rope.probeResult()
	if not preview then
		return
	end
	ball(preview.position, 0.12 * (1 + 0.12 * math.sin(clock * 2 * math.pi)), ColorF(0.3, 0.8, 1, 0.45))
end

function rope.draw(seconds)
	seconds = math.max(0, tonumber(seconds) or 0)
	clock = clock + seconds
	if not next(ropes) and not probe and #letGo == 0 and #flashes == 0 then
		return
	end
	if not rope.canDraw() then
		return
	end
	for index = #letGo, 1, -1 do
		if not drawLetGo(letGo[index], seconds) then
			table.remove(letGo, index)
		end
	end
	for index = #flashes, 1, -1 do
		if not drawFlash(flashes[index], seconds) then
			table.remove(flashes, index)
		end
	end
	for _, tiedRope in ipairs(rope.list()) do
		if tiedRope.grip and tiedRope.target then
			drawRope(tiedRope, seconds)
		end
	end
	drawProbe()
end

--== Hooks =====================================================================

function rope.onUpdate(dtReal, simulationSeconds)
	local seconds = math.min(MAX_STEP, math.max(0, tonumber(dtReal) or 0))
	local simulationSeconds = math.max(0, tonumber(simulationSeconds) or seconds)
	for _, tiedRope in ipairs(rope.list()) do
		if ropes[tiedRope.id] == tiedRope then
			local ok, errorMessage = pcall(step, tiedRope, seconds, simulationSeconds)
			if not ok then
				util.log("E", "rope", "rope " .. tiedRope.id .. " failed: " .. tostring(errorMessage))
				rope.release(tiedRope)
			end
		end
	end
	if probeWant and clock - probeWant.at > PROBE_WANTED then
		probeWant = nil
	end
	if util.isMP() then
		pcall(updateProbe, seconds)
	end
end

-- Drawn after the physics of this frame, just before it is shown: in onUpdate the vehicles are
-- still where they were one frame before (at 130 km/h and 200 frames per second 20 cm behind).
function rope.onPreRender(dtReal)
	local ok, errorMessage = pcall(rope.draw, tonumber(dtReal) or 0)
	if not ok and not drawErrorLogged then
		drawErrorLogged = true
		util.log("E", "rope", "drawing failed: " .. tostring(errorMessage))
	end
end

function rope.onVehicleDestroyed(id)
	for _, tiedRope in ipairs(rope.list()) do
		if tiedRope.vehicleId == id then
			rope.release(tiedRope)
		elseif tiedRope.anchorOnVehicle and tiedRope.anchorOnVehicle.id == id then
			anchorLost(tiedRope, false)
		end
	end
end

-- reset (R, recovery, a new config): the vehicle is somewhere else now, the old rope would pull it
-- back (the vehicle's own onReset drops it too)
function rope.onVehicleResetted(id)
	for _, tiedRope in ipairs(rope.list()) do
		if tiedRope.vehicleId == id then
			rope.release(tiedRope, LOST_MESSAGES[tiedRope.kind][1])
		elseif tiedRope.anchorOnVehicle and tiedRope.anchorOnVehicle.id == id then
			anchorLost(tiedRope, true)
		end
	end
end

function rope.onBeamMPServerLeave()
	rope.releaseAll()
	probe, probeWant = nil, nil
	letGo, flashes = {}, {}
end

function rope.onConfigChanged()
	if not rope.allowed() then
		rope.releaseAll()
	end
end

function rope.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

rope.onInit = function()
	setExtensionUnloadMode(rope, "manual")
end

return rope
