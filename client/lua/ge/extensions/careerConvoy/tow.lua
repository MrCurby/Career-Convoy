-- Career-Convoy :: the Tow app – a rope with a winch, as a remote control
--
-- Built for moving vehicles that can't drive: drag one out of a ditch, pull it onto a tow truck,
-- tow it behind another car. One rope at a time (rope.lua, kind TOW); everything runs in the phone
-- app "Tow":
--
--   attach    where you look (middle of the view), or to one of your vehicles nearby (the point
--             of that vehicle closest to you). While the app is open, a blue ball shows where it
--             would attach
--   anchor    the remote (ropeRemote.lua, shared with the Straps app): buttons forward/back/
--             left/right (as seen from the camera) and up/down, hold to move; "to my view" puts it
--             in the middle of the view; fine mode = quarter speed
--   winch     haul in (pulls the vehicle slowly to the anchor) / stop (the vehicle hangs on the
--             rope) / pay out
--   hook on   the anchor can go onto another of your vehicles (also the one you sit in) – at any
--             point of it. Near a vehicle, the point where it would hook on shows as a ring with a
--             dashed line from the anchor (green on a tow hitch, white elsewhere) and the app
--             offers "Hook on"; nothing hooks on by itself. Rings also mark the tow hitches within a
--             few meters. Hooked on, the anchor moves with that vehicle: drive off and you tow on
--             the rope, or haul in with the winch "on" the tow truck. "Unhook" leaves the anchor
--             where it is. If the anchor vehicle is gone or reset, the anchor stays where it was
--   strength  30/60/100/150 % of the vehicle's weight
--   strap down  once the vehicle is pulled up onto the one the anchor is hooked on (anchor on a
--             vehicle, winch stopped, rope at most STRAP_ROPE m): straps it onto that vehicle
--             (straps.lua), the same as "Strap down" in the Straps app, without aiming
--   flip      while that vehicle lies on its roof or side: the game's own "Flip upright" puts it
--             back on its wheels where it is, damage included (see "Flip upright" below)
--   to road   the game's own recovery "Tow to road" for the vehicle on the rope, or without a rope
--             for the vehicle you look at; free of charge (see "Tow to the road" below)
--   remove
--
-- The rope only pulls when it is taut, never pushes; moving the anchor pays out rope, so the
-- vehicle only moves when the winch runs.
--
-- What you see, besides the rope itself (rope.lua):
--   anchor    a pin (post with a ball on top): white = resting, cyan = being moved, orange =
--             hauling in (the ball pulses), purple = paying out. Above the ground a dashed drop
--             line and a disc on the ground show where it is. On a vehicle: a ball on the point
--   winch gauge   above the anchor, while it hauls in: a small ring that always faces you and
--             fills with the winch's load (share of its pull limit), green -> yellow -> orange; at
--             the limit it blinks red. A small drum in its middle. With the Tow app open, a sign
--             above shows "Winch 72 %" (stopped: "Locked")
--
-- Server settings: client.allowRopes (on/off, with the Straps app), client.winchSpeed (m/s the
-- winch hauls in at most), client.winchStrength (the highest force limit a player may pick, in %
-- of the vehicle's weight), client.allowTowToRoad (on/off): the "Tow to the road" button.

local tow = {}

local util, rope, ropeRemote

local NEARBY_RANGE = 60 -- m: vehicles listed in the Tow app
local APP_PUSH_EVERY = 0.2 -- s: how often the Tow app gets the state while it's open
local STRENGTHS = { 30, 60, 100, 150 } -- strength choices in the Tow app (% of the vehicle's weight)
local STRAP_ROPE = 3 -- m: a locked rope this short to a vehicle = the car is pulled up onto it

local towRope = nil -- the tow rope (rope.lua), with nudge = {forward, right, up} while a button is held
local fine = false -- fine mode
local strengthPick = 60 -- the player's pick
local appOpen = false -- the Tow app is open on the phone
local sinceAppPush = 0
local pushApp -- defined with the app below

local function towToRoadAllowed()
	local config = util.config()
	return rope.allowed() and config.allowTowToRoad == true
end

local function numberSetting(key, default, low, high)
	local config = util.config()
	local value = config and tonumber(config[key])
	if not value or value <= 0 then
		return default
	end
	return math.max(low, math.min(high, value))
end

-- m/s the winch hauls in at most, and the force limit in % of the vehicle's weight
local function winchSpeed()
	return numberSetting("winchSpeed", 1, 0.2, 5)
end
local function maxStrength()
	return numberSetting("winchStrength", 150, 10, 150)
end
local function winchStrength()
	return math.min(strengthPick, maxStrength())
end

--== The rope ======================================================================

-- every frame, before the rope goes to the vehicle: the remote moves the anchor, the settings
local function update(tiedRope, seconds)
	ropeRemote.move(tiedRope, seconds, fine and ropeRemote.FINE or 1)
	tiedRope.speed = winchSpeed() * (fine and ropeRemote.FINE or 1)
	tiedRope.strength = winchStrength()
end

local drawEnd -- defined with the drawing below

local function attach(id, tieCommand)
	rope.stopProbe()
	towRope = rope.create(rope.TOW, id, tieCommand)
	towRope.update = update
	towRope.drawEnd = drawEnd
	towRope.anchored = function(tiedRope)
		rope.message("Hooked onto the " .. tiedRope.anchorOnVehicle.name)
		pushApp()
	end
	towRope.gone = function(tiedRope)
		if towRope == tiedRope then
			towRope = nil
		end
		pushApp()
	end
	towRope.speed, towRope.strength = winchSpeed(), winchStrength()
end

--- Removes the rope; with a text, the player is told why.
function tow.release(text)
	rope.release(towRope, text)
end

--- Winch: 1 haul in, 0 stop, -1 pay out.
function tow.setWinch(mode)
	if not towRope then
		return false
	end
	mode = tonumber(mode) or 0
	towRope.winch = mode > 0 and 1 or (mode < 0 and -1 or 0)
	towRope.since = 1
	return true
end

-- Attach where you look (the middle of the view; the cursor is on the phone).
local function attachAtView()
	if not rope.allowed() then
		rope.message("Ropes are off on this server")
		return false
	end
	local cameraPosition, viewDirection = rope.cameraPos(), rope.viewDir()
	local found = cameraPosition and viewDirection and rope.vehicleOnRay(cameraPosition, viewDirection)
	local ok, errorMessage = rope.canRope(found and found.vehicle, found and found.id)
	if not ok then
		rope.message(errorMessage)
		return false
	end
	-- the vehicle ties the rope to the node closest to the aim line and reports it (onRopeTied)
	attach(found.id, function(ropeId)
		return string.format(
			"careerConvoyRope.tieRay(%d, %d, %.3f, %.3f, %.3f, %.4f, %.4f, %.4f, %d, %.2f, %.1f)",
			ropeId,
			rope.TOW,
			cameraPosition.x,
			cameraPosition.y,
			cameraPosition.z,
			viewDirection.x,
			viewDirection.y,
			viewDirection.z,
			rope.MAX_DISTANCE,
			winchSpeed(),
			winchStrength()
		)
	end)
	return true
end

--== Tow to the road =============================================================
-- For a vehicle the rope can't free (e.g. wrapped around a lamp post) – the one on the rope, or
-- without a rope the one you look at (picked like "attach where I look"): the game's own recovery
-- "Tow to road" (core/recoveryPrompt.lua, towToRoad) puts it on the last road it drove on and keeps
-- the damage – spawn.teleportToLastRoad(vehicle, {resetVehicle = false}). The career charges $75 for
-- it (free with roadside assistance); here it is free. Like in the game, only while the vehicle is
-- (nearly) standing still and not in a police chase.

local TOW_MAX_SPEED = 2 -- m/s: the vehicle must be slower than this

local function speedOf(vehicle)
	if type(vehicle.getVelocity) ~= "function" then
		return 0
	end
	local ok, velocity = pcall(vehicle.getVelocity, vehicle)
	velocity = ok and util.plainVector(velocity)
	if not velocity then
		return 0
	end
	return math.sqrt(velocity.x * velocity.x + velocity.y * velocity.y + velocity.z * velocity.z)
end

-- true if the police chase this vehicle (the traffic system's pursuit data)
local function inPursuit(id)
	local traffic = rawget(_G, "gameplay_traffic")
	if type(traffic) ~= "table" or type(traffic.getTrafficData) ~= "function" then
		return false
	end
	local ok, data = pcall(traffic.getTrafficData)
	local entry = ok and type(data) == "table" and data[id]
	local pursuit = type(entry) == "table" and entry.pursuit
	return type(pursuit) == "table" and (tonumber(pursuit.mode) or 0) > 0
end

-- The vehicle to tow: the one on the rope, otherwise the one in the middle of the view.
-- Returns the vehicle and its id, or nil and a message.
local function towTarget()
	if towRope then
		local vehicle = be:getObjectByID(towRope.vehicleId)
		if not vehicle then
			return nil, "Vehicle not found"
		end
		return vehicle, towRope.vehicleId
	end
	local cameraPosition, viewDirection = rope.cameraPos(), rope.viewDir()
	local found = cameraPosition and viewDirection and rope.vehicleOnRay(cameraPosition, viewDirection)
	local ok, errorMessage = rope.canRope(found and found.vehicle, found and found.id)
	if not ok then
		return nil, errorMessage
	end
	return found.vehicle, found.id
end

--== Flip upright ==================================================================
-- A vehicle on its roof or side (a crashed car of a towing job, a rollover): the game's own
-- recovery "Flip upright" (core/recoveryPrompt.lua, flipUpright) turns it onto its wheels where it
-- is and keeps the damage – spawn.safeTeleport(vehicle, its position, upright, ..., false). The career
-- charges $50 for it; here it is free, with the Tow app (client.allowRopes). The button shows only
-- while the vehicle is tilted more than FLIP_TILT.

local FLIP_TILT = 0.5 -- the vehicle's up direction points up less than this (about 60 degrees tilted)

-- true if the vehicle lies on its roof or side
local function tilted(vehicle)
	if not vehicle or type(vehicle.getDirectionVectorUp) ~= "function" then
		return false
	end
	local ok, up = pcall(vehicle.getDirectionVectorUp, vehicle)
	up = ok and util.plainVector(up)
	return up ~= nil and up.z < FLIP_TILT
end

--- Turns the vehicle on the rope (or the one you look at) onto its wheels where it is.
--- Returns true, or false and a message.
function tow.flipUpright()
	if not rope.allowed() then
		return false, "Off on this server"
	end
	local vehicle, id = towTarget()
	if not vehicle then
		return false, id
	end
	if not tilted(vehicle) then
		return false, "It stands on its wheels"
	end
	if not (spawn and type(spawn.safeTeleport) == "function") then
		return false, "Not available in this game version"
	end
	if inPursuit(id) then
		return false, "Not during a police chase"
	end
	if speedOf(vehicle) > TOW_MAX_SPEED then
		return false, "Stop the vehicle first"
	end
	if towRope then
		tow.release()
	end
	local ok, errorMessage = pcall(function()
		spawn.safeTeleport(
			vehicle,
			vehicle:getPosition(),
			quatFromDir(vehicle:getDirectionVector()),
			nil,
			nil,
			nil,
			nil,
			false
		)
	end)
	if not ok then
		util.log("E", "tow", "flipping upright failed: " .. tostring(errorMessage))
		return false, "Flipping failed"
	end
	util.log("I", "tow", "vehicle " .. tostring(id) .. " flipped upright")
	return true
end

--- Puts the vehicle on the rope (or the one you look at) on the last road it drove on.
--- Returns true, or false and a message.
function tow.towToRoad()
	if not towToRoadAllowed() then
		return false, "Off on this server"
	end
	local vehicle, id = towTarget()
	if not vehicle then
		return false, id
	end
	if not (spawn and type(spawn.teleportToLastRoad) == "function") then
		return false, "Not available in this game version"
	end
	if inPursuit(id) then
		return false, "Not during a police chase"
	end
	if speedOf(vehicle) > TOW_MAX_SPEED then
		return false, "Stop the vehicle first"
	end
	if towRope then
		tow.release()
	end
	local ok, errorMessage = pcall(spawn.teleportToLastRoad, vehicle, { resetVehicle = false })
	if not ok then
		util.log("E", "tow", "tow to the road failed: " .. tostring(errorMessage))
		return false, "Towing to the road failed"
	end
	util.log("I", "tow", "vehicle " .. tostring(id) .. " towed to the road")
	return true
end

--== Drawing (the anchor's end; the rope itself: rope.lua) ===========================

-- anchor colors {r, g, b, a}
local ANCHOR_MOVING = { 0.3, 0.9, 1, 0.9 }
local ANCHOR_HAULING = { 1, 0.55, 0.1, 0.9 }
local ANCHOR_PAYING = { 0.75, 0.55, 1, 0.9 }

-- The winch gauge: a ring facing the camera that fills with the winch's load, a small drum inside.
local GAUGE_RADIUS = 0.2 -- m
local function winchGauge(center, strain)
	local shapes = rope.shapes
	local viewDirection = rope.viewDir()
	if not viewDirection then
		return
	end
	-- the camera's right and up, so the ring faces it
	local rightX, rightY = viewDirection.y, -viewDirection.x
	local rightLength = math.sqrt(rightX * rightX + rightY * rightY)
	if rightLength < 0.01 then
		rightX, rightY, rightLength = 1, 0, 1
	end
	rightX, rightY = rightX / rightLength, rightY / rightLength
	local upX, upY, upZ =
		rightY * viewDirection.z, -rightX * viewDirection.z, rightX * viewDirection.y - rightY * viewDirection.x -- right x forward
	local function at(angle, radius)
		local rightAmount, upAmount = math.sin(angle) * radius, math.cos(angle) * radius
		return {
			x = center.x + rightX * rightAmount + upX * upAmount,
			y = center.y + rightY * rightAmount + upY * upAmount,
			z = center.z + upZ * upAmount,
		}
	end
	local limit = strain >= 0.95
	local blink = limit and (0.55 + 0.45 * math.sin(rope.clock() * 2 * math.pi * 2.5)) or 1
	local red, green, blue = rope.winchColor(strain)
	if limit then
		red, green, blue = 1, 0.18, 0.12
	end
	local back = ColorF(1, 1, 1, 0.25)
	local fill = ColorF(red, green, blue, 0.95 * blink)
	local steps, filled = 24, math.floor(24 * math.min(1, strain) + 0.5)
	for segment = 0, steps - 1 do
		local startAngle, endAngle = segment / steps * 2 * math.pi, (segment + 1) / steps * 2 * math.pi
		shapes.line(at(startAngle, GAUGE_RADIUS), at(endAngle, GAUGE_RADIUS), back)
		if segment < filled then
			shapes.line(at(startAngle, GAUGE_RADIUS * 0.92), at(endAngle, GAUGE_RADIUS * 0.92), fill)
			shapes.line(at(startAngle, GAUGE_RADIUS * 1.08), at(endAngle, GAUGE_RADIUS * 1.08), fill)
		end
	end
	-- the drum: a short barrel across the ring's middle
	local drumHalfWidth = 0.07
	if
		not shapes.cylinder(
			{ x = center.x - rightX * drumHalfWidth, y = center.y - rightY * drumHalfWidth, z = center.z },
			{ x = center.x + rightX * drumHalfWidth, y = center.y + rightY * drumHalfWidth, z = center.z },
			0.045,
			fill
		)
	then
		shapes.line(
			{ x = center.x - rightX * drumHalfWidth, y = center.y - rightY * drumHalfWidth, z = center.z },
			{ x = center.x + rightX * drumHalfWidth, y = center.y + rightY * drumHalfWidth, z = center.z },
			fill
		)
	end
end

function drawEnd(tiedRope, from, to, seconds)
	local shapes = rope.shapes
	local rgb = tiedRope.nudge and ANCHOR_MOVING
		or tiedRope.winch == 1 and ANCHOR_HAULING
		or tiedRope.winch == -1 and ANCHOR_PAYING
		or rope.ANCHOR_RESTING
	local pulse = tiedRope.winch == 1 and not tiedRope.nudge and 1 + 0.25 * math.sin(rope.clock() * 2 * math.pi * 1.5)
		or 1
	if tiedRope.anchorOnVehicle then
		-- on a vehicle: a shackle on the point, no post and no ground marker
		shapes.ball(to, 0.08 * pulse, ColorF(rgb[1], rgb[2], rgb[3], rgb[4]))
	else
		shapes.pin(to, ColorF(rgb[1], rgb[2], rgb[3], rgb[4]), pulse)
		ropeRemote.groundMarker(to, rgb)
		ropeRemote.drawHookPoints(tiedRope, to)
	end
	-- the winch gauge above the anchor, while the winch hauls in
	local gaugeAt = { x = to.x, y = to.y, z = to.z + (tiedRope.anchorOnVehicle and 0.45 or rope.PIN_HEIGHT + 0.4) }
	if tiedRope.winch == 1 then
		winchGauge(gaugeAt, tiedRope.strain or 0)
	end
	if appOpen then
		local text = tiedRope.winch == 1
				and string.format("Winch %d %%", math.floor((tiedRope.strain or 0) * 100 + 0.5))
			or (tiedRope.winch == -1 and "Paying out" or "Locked")
		shapes.sign({ x = gaugeAt.x, y = gaugeAt.y, z = gaugeAt.z + 0.35 }, text)
	end
end

--== Tow app (phone) =============================================================

local function straps()
	return util.extension("careerConvoy_straps")
end

-- The vehicle on the rope is pulled up onto the one the anchor is hooked on and not strapped yet.
local function canStrapDown()
	local strapsApp = straps()
	return towRope ~= nil
		and towRope.anchorOnVehicle ~= nil
		and towRope.winch == 0
		and towRope.length ~= nil
		and towRope.length <= STRAP_ROPE
		and strapsApp ~= nil
		and not strapsApp.isStrapped(towRope.vehicleId)
end

-- own vehicles near the camera that can take a rope, nearest first (at most 6)
local function nearbyVehicles()
	local cameraPosition = rope.cameraPos()
	if not cameraPosition then
		return {}
	end
	local list = {}
	local count = type(be.getObjectCount) == "function" and be:getObjectCount() or 0
	for index = 0, count - 1 do
		local vehicle = be:getObject(index)
		if vehicle and type(vehicle.getID) == "function" and type(vehicle.getPosition) == "function" then
			local id = vehicle:getID()
			if rope.canRope(vehicle, id) then
				local distance = util.distance(util.plainVector(vehicle:getPosition()), cameraPosition)
				if distance <= NEARBY_RANGE then
					table.insert(
						list,
						{ id = id, name = rope.vehicleName(vehicle), distance = math.floor(distance + 0.5) }
					)
				end
			end
		end
	end
	table.sort(list, function(first, second)
		return first.distance < second.distance
	end)
	while #list > 6 do
		table.remove(list)
	end
	return list
end

--- State for the Tow app.
function tow.appState()
	local maximum = maxStrength()
	local choices = {}
	for _, strength in ipairs(STRENGTHS) do
		if strength <= maximum then
			table.insert(choices, strength)
		end
	end
	if #choices == 0 or choices[#choices] < maximum then
		table.insert(choices, math.floor(maximum + 0.5))
	end
	local target = rope.allowed() and towTarget() or nil
	local state = {
		allowed = rope.allowed(),
		attached = towRope ~= nil,
		fine = fine,
		towToRoad = towToRoadAllowed(),
		flip = tilted(target),
		strength = winchStrength(),
		maxStrength = maximum,
		strengths = choices,
	}
	if towRope then
		local vehicle = be:getObjectByID(towRope.vehicleId)
		state.vehicle = vehicle and rope.vehicleName(vehicle) or "?"
		state.winch = towRope.winch
		state.moving = towRope.nudge ~= nil
		state.strain = towRope.strain or 0
		state.ropeLoad = towRope.ropeLoad or 0
		state.slack = towRope.slack ~= false
		state.stuck = rope.stuck(towRope)
		state.length = towRope.length
		if towRope.anchorOnVehicle then
			state.anchorVehicle = towRope.anchorOnVehicle.name
			state.anchorHitch = towRope.anchorOnVehicle.hitch
			state.strapDown = canStrapDown()
			state.strapBusy = state.strapDown and straps().busy()
		else
			state.hookOn = ropeRemote.hookOnState(towRope)
		end
		local grip = rope.gripNow(towRope)
		if grip and towRope.target then
			state.distance = util.distance(grip, towRope.target)
		end
	else
		state.nearby = nearbyVehicles()
	end
	return state
end

function pushApp()
	if guihooks and type(guihooks.trigger) == "function" then
		guihooks.trigger("CareerConvoyTow", tow.appState())
	end
end

function tow.setAppOpen(on)
	appOpen = on == true
	if not appOpen then
		rope.stopProbe()
		if towRope then
			towRope.nudge = nil
		end
	end
	pushApp()
end

-- buttons of the Tow app
--- Strap the vehicle on the rope onto the vehicle the anchor is hooked on.
function tow.uiStrapDown()
	if not canStrapDown() then
		return false
	end
	local ok, errorMessage = straps().strapOnto(towRope.vehicleId, towRope.anchorOnVehicle.id)
	if not ok and errorMessage then
		rope.message(errorMessage)
	end
	pushApp()
	return ok
end
function tow.uiAttachView()
	local ok = attachAtView()
	pushApp()
	return ok
end
function tow.uiAttachVehicle(id)
	if not rope.allowed() then
		return false
	end
	id = tonumber(id)
	local vehicle = id and be:getObjectByID(id)
	local ok, errorMessage = rope.canRope(vehicle, id)
	local cameraPosition = rope.cameraPos()
	if not ok or not cameraPosition then
		rope.message(errorMessage or "Vehicle not found")
		return false
	end
	attach(id, function(ropeId)
		return string.format(
			"careerConvoyRope.tieNearest(%d, %d, %.3f, %.3f, %.3f, %.2f, %.1f)",
			ropeId,
			rope.TOW,
			cameraPosition.x,
			cameraPosition.y,
			cameraPosition.z,
			winchSpeed(),
			winchStrength()
		)
	end)
	pushApp()
	return true
end
function tow.uiRelease()
	tow.release()
	pushApp()
end
--- Hook the anchor onto the point the ring shows.
function tow.uiHookOn()
	return ropeRemote.hookOn(towRope)
end
--- The anchor comes off its vehicle and stays where it is.
function tow.uiUnhook()
	rope.unhook(towRope)
	pushApp()
end
function tow.uiFlipUpright()
	local ok, errorMessage = tow.flipUpright()
	rope.message(ok and "On its wheels" or errorMessage)
	pushApp()
	return ok
end
function tow.uiTowToRoad()
	local ok, errorMessage = tow.towToRoad()
	rope.message(ok and "Back on the road" or errorMessage)
	pushApp()
	return ok
end
function tow.uiWinch(mode)
	tow.setWinch(mode)
	pushApp()
end
function tow.uiFine(on)
	fine = on == true
	pushApp()
end
--- Pull strength in % of the vehicle's weight (capped at the server's client.winchStrength).
function tow.uiStrength(strength)
	strength = tonumber(strength)
	if not strength then
		return
	end
	strengthPick = math.max(10, math.min(150, strength))
	if towRope then
		towRope.since = 1
	end
	pushApp()
end
--- The remote (ropeRemote.lua, remote.html): move the anchor while a button is held (forward,
--- right, up; -1..1), not while it is hooked onto a vehicle; "to my view" puts it in the
--- middle of the view, at its current distance from you.
function tow.uiNudge(forward, right, up)
	ropeRemote.nudge(towRope, forward, right, up)
	pushApp()
end
function tow.uiNudgeStop()
	ropeRemote.nudgeStop(towRope)
	pushApp()
end
function tow.uiToView()
	ropeRemote.toView(towRope)
	pushApp()
end

-- the Tow app on the phone
local function registerPhoneApp()
	local phone = util.extension("careerConvoy_phone")
	if not phone or type(phone.registerApp) ~= "function" then
		return
	end
	if rope.allowed() then
		phone.registerApp({
			id = "tow",
			title = "Tow",
			icon = "tow",
			color = "#e8730c",
			order = 10,
			onOpen = function()
				tow.setAppOpen(true)
			end,
			onClose = function()
				tow.setAppOpen(false)
			end,
		})
	else
		phone.unregisterApp("tow")
		tow.setAppOpen(false)
	end
end

function tow.onConfigChanged()
	registerPhoneApp()
end

function tow.isHolding()
	return towRope ~= nil
end

--- The tow rope (rope.lua), or nil.
function tow.rope()
	return towRope
end

--== Hooks =====================================================================

function tow.onUpdate(dtReal)
	-- the preview of where a rope would attach, while the app is open and no rope is on
	if appOpen and not towRope and rope.allowed() then
		rope.probe()
	end
	if appOpen then
		sinceAppPush = sinceAppPush + (tonumber(dtReal) or 0)
		if sinceAppPush >= APP_PUSH_EVERY then
			sinceAppPush = 0
			pcall(pushApp)
		end
	end
end

function tow.onCareerActive(active)
	if active and util.isMP() then
		registerPhoneApp()
	end
end

function tow.onExtensionLoaded()
	util = extensions.careerConvoy_util
	rope = extensions.careerConvoy_rope
	ropeRemote = extensions.careerConvoy_ropeRemote
end

tow.onInit = function()
	setExtensionUnloadMode(tow, "manual")
end

return tow
