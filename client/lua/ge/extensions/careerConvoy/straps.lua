-- Career-Convoy :: the Straps app – ratchet straps that hold a car on a trailer or truck
--
-- A car on a flatbed or trailer slides off in the first curve. Straps hold it down: each one runs
-- from a point of the car to a point of the vehicle below it (rope.lua, kind STRAP). A strap has
-- no winch: when it is hooked on, the vehicle pulls it tight a little and it keeps that length
-- (careerConvoyRope.lua, "Ropes"). Everything runs in the phone app "Straps":
--
--   Strap down   look at the car: four straps at once, one at each corner. The car names four
--                sturdy, low points at the corners of its body (strapCorners); your vehicles near
--                it each name the nearest sturdy point below every corner (hookBelow), and each
--                corner takes the nearest answer. A corner without one is left out
--                ("3 of 4 strapped"). Not twice on the same car
--   Add strap    one strap by hand, in two steps: 1. aim at the car with the middle of the view (a
--                blue ball shows where it is tied) -> "Here"; 2. move the strap's end with the
--                remote (ropeRemote.lua, the same as the Tow app's anchor; at most STRAP_REACH m
--                from the car) to the truck or trailer: a ring shows where it would hook on, with a
--                dashed line to it -> "Hook on". "Cancel" in between takes it off again
--   Tighten      pulls every strap tight like a very weak winch: it hauls in at TIGHTEN_SPEED until
--                it holds TIGHTEN_STRENGTH % of the car's weight, then it is locked again (or after
--                TIGHTEN_TIME s). A strap that is already that tight stays as it is
--   the list     every strap with a dot for its load (green, yellow, red); remove one, or all
--   Remove rope  while the tow rope (Tow app) is still on a strapped car: takes it off, so you
--                don't need to go back to the Tow app
-- The Tow app has its own "Strap down" (strapOnto): once the car on the rope is pulled up onto the
-- vehicle the rope is hooked on, it straps it onto that vehicle, without aiming.
--
-- What you see: straps are a wide yellow band (rope.lua) with a ratchet at the lower end – a
-- dark block with a yellow lever. They turn orange and red as their load gets close to breaking.
-- A strap comes off when one of the two vehicles is reset or removed, when the part it holds
-- tears off, or when it snaps.
--
-- Server setting: client.allowRopes (on/off, together with the Tow app).

local straps = {}

local util, rope, ropeRemote

local STRAP_REACH = 3 -- m: a strap's end by hand stays this close to the car
local CARRIER_SEARCH = 12 -- m from the car: your vehicles this close are asked for points below it
local STRAP_WAIT = 0.5 -- s to wait for the vehicles' answers (Strap down)
local MAX_STRAPS = 16 -- straps at most, on all vehicles
local APP_PUSH_EVERY = 0.2 -- s: how often the app gets the state while it's open
local TIGHTEN_SPEED = 0.1 -- m/s Tighten hauls a strap in at most
local TIGHTEN_STRENGTH = 25 -- % of the car's weight: Tighten stops at this pull, per strap
local TIGHTEN_TIME = 6 -- s: Tighten stops after this long anyway
local TIGHT = 0.95 -- a strap's winch load (1 = TIGHTEN_STRENGTH) from which it counts as tight

local appOpen = false
local fine = false -- fine mode for the remote
local sinceAppPush = 0
local clock = 0
local pick = nil -- adding a strap by hand: {step = 1} or {step = 2, rope}
local tightenUntil = nil -- Tighten runs until this clock time
local pending = nil -- Strap down: {requestId, cargo, at, corners = {{nodeId, x, y, z}}, asked = {vehicleId = true},
--  best = {[corner] = {vehicleId, nodeId, distance}}}
local nextRequestId = 1
local pushApp -- defined with the app below

local function strapRopes()
	return rope.list(rope.STRAP)
end

local function strapCount(cargo)
	local count = 0
	for _, strap in ipairs(strapRopes()) do
		if cargo == nil or strap.vehicleId == cargo then
			count = count + 1
		end
	end
	return count
end

--== Drawing ======================================================================

local LOOSE_END = { 1, 0.78, 0.15 }

-- the ratchet at the strap's lower end: a dark block along the strap, a yellow lever on it. A
-- loose end (adding a strap by hand) also gets the remote's ground marker and hook points.
local function drawEnd(strap, from, to)
	local shapes = rope.shapes
	if not strap.anchorOnVehicle then
		shapes.ball(to, 0.05, ColorF(LOOSE_END[1], LOOSE_END[2], LOOSE_END[3], 0.95))
		ropeRemote.groundMarker(to, LOOSE_END)
		ropeRemote.drawHookPoints(strap, to)
	end
	local distance = rope.distance(from, to)
	if distance < 0.01 then
		return
	end
	local share = math.min(0.15, distance / 2) / distance
	local top =
		{ x = to.x + (from.x - to.x) * share, y = to.y + (from.y - to.y) * share, z = to.z + (from.z - to.z) * share }
	local body = ColorF(0.18, 0.18, 0.2, 0.95)
	if not shapes.cylinder(to, top, 0.05, body) then
		shapes.line(to, top, body)
	end
	shapes.ball(top, 0.035, ColorF(1, 0.78, 0.15, 0.95))
end

--== Straps ========================================================================

local function newStrap(cargo, tieCommand)
	local strap = rope.create(rope.STRAP, cargo, tieCommand)
	strap.drawEnd = drawEnd
	strap.anchored = function(hooked)
		if pick and pick.rope == hooked then
			pick = nil
			hooked.update = nil
		end
		pushApp()
	end
	strap.gone = function(gone)
		if pick and pick.rope == gone then
			pick = nil
		end
		pushApp()
	end
	return strap
end

-- The car you look at, or nil and a message.
local function cargoInView()
	local cameraPosition, viewDirection = rope.cameraPos(), rope.viewDir()
	local found = cameraPosition
		and viewDirection
		and rope.vehicleOnRay(cameraPosition, viewDirection, function(vehicle, id)
			return rope.canRope(vehicle, id)
		end)
	if not found then
		return nil, "Look at the car"
	end
	return found
end

-- Four straps at the corners of a car: onto `carrier` only, or with nil onto any of your vehicles
-- near it.
local function strapCar(cargo, carrier)
	if not rope.allowed() then
		return false, "Ropes are off on this server"
	end
	if pending then
		return false
	end
	if strapCount(cargo) > 0 then
		return false, "Already strapped"
	end
	if strapCount() + 4 > MAX_STRAPS then
		return false, "Too many straps"
	end
	pending = { requestId = nextRequestId, cargo = cargo, carrier = carrier, at = clock, asked = {}, best = {} }
	nextRequestId = nextRequestId + 1
	rope.sendToVehicle(cargo, string.format("careerConvoyRope.strapCorners(%d)", pending.requestId))
	return true
end

--- Strap down: four straps at the corners of the car you look at.
function straps.strapDown()
	if not rope.allowed() then
		return false, "Ropes are off on this server"
	end
	local found, errorMessage = cargoInView()
	if not found then
		return false, errorMessage
	end
	return strapCar(found.id)
end

--- Strap a car down onto one vehicle (the Tow app: the car on the rope onto the vehicle the rope is
--- hooked on).
function straps.strapOnto(cargo, carrier)
	return strapCar(cargo, carrier)
end

--- The car has straps on.
function straps.isStrapped(cargo)
	return strapCount(cargo) > 0
end

--- A Strap down is waiting for the vehicles' answers.
function straps.busy()
	return pending ~= nil
end

-- All answers are in (or the time is up): tie a strap at each corner that has a point below it.
local function finishStrapDown()
	local finished = pending
	pending = nil
	local count = 0
	for cornerIndex, corner in ipairs(finished.corners or {}) do
		local best = finished.best[cornerIndex]
		if best and be:getObjectByID(finished.cargo) then
			local strap = newStrap(finished.cargo, function(ropeId)
				return string.format("careerConvoyRope.tieNode(%d, %d, %d)", ropeId, rope.STRAP, corner.nodeId)
			end)
			strap.hookAfterTie = { vehicleId = best.vehicleId, nodeId = best.nodeId }
			count = count + 1
		end
	end
	if count == 0 then
		rope.message("Nothing below to strap to")
	elseif count < #finished.corners then
		rope.message(string.format("%d of %d strapped", count, #finished.corners))
	else
		rope.message("Strapped down")
	end
	pushApp()
end

--- The car names its corners ("nodeId,x,y,z;..."): ask your vehicles near it for points below them.
function straps.onStrapCorners(id, requestId, list)
	if not pending or pending.requestId ~= requestId or pending.cargo ~= id then
		return
	end
	local corners = {}
	for nodeId, cornerX, cornerY, cornerZ in tostring(list or ""):gmatch("(%d+),([-%d%.]+),([-%d%.]+),([-%d%.]+)") do
		table.insert(
			corners,
			{ nodeId = tonumber(nodeId), x = tonumber(cornerX), y = tonumber(cornerY), z = tonumber(cornerZ) }
		)
	end
	pending.corners = corners
	local cargo = be:getObjectByID(id)
	local at = cargo and type(cargo.getPosition) == "function" and rope.plainVector(cargo:getPosition())
	if #corners == 0 or not at then
		pending = nil
		rope.message("Can't strap this car")
		return
	end
	local text = {}
	for _, corner in ipairs(corners) do
		table.insert(text, string.format("%.3f,%.3f,%.3f", corner.x, corner.y, corner.z))
	end
	local count = type(be.getObjectCount) == "function" and be:getObjectCount() or 0
	for index = 0, count - 1 do
		local vehicle = be:getObject(index)
		local vehicleId = vehicle and type(vehicle.getID) == "function" and vehicle:getID()
		local position = vehicleId
			and type(vehicle.getPosition) == "function"
			and rope.plainVector(vehicle:getPosition())
		if
			position
			and (not pending.carrier or vehicleId == pending.carrier)
			and rope.canHold(vehicle, vehicleId, id)
			and rope.distance(position, at) <= CARRIER_SEARCH
		then
			pending.asked[vehicleId] = true
			rope.sendToVehicle(
				vehicleId,
				string.format("careerConvoyRope.hookBelow(%d, %q)", requestId, table.concat(text, ";"))
			)
		end
	end
	if not next(pending.asked) then
		pending = nil
		rope.message("Nothing below to strap to")
	end
end

--- A vehicle near the car names, per corner, its nearest point below it ("corner,nodeId,distance;...").
function straps.onHookBelow(id, requestId, list)
	if not pending or pending.requestId ~= requestId or not pending.asked[id] then
		return
	end
	pending.asked[id] = nil
	for cornerIndex, nodeId, distance in tostring(list or ""):gmatch("(%d+),(%d+),([%d%.]+)") do
		cornerIndex, nodeId, distance = tonumber(cornerIndex), tonumber(nodeId), tonumber(distance)
		local best = pending.best[cornerIndex]
		if not best or distance < best.distance then
			pending.best[cornerIndex] = { vehicleId = id, nodeId = nodeId, distance = distance }
		end
	end
	if not next(pending.asked) then
		finishStrapDown()
	end
end

--- Adding a strap by hand: start (step 1, aim at the car).
function straps.addStrap()
	if not rope.allowed() then
		return false
	end
	if strapCount() >= MAX_STRAPS then
		return false, "Too many straps"
	end
	straps.cancel()
	pick = { step = 1 }
	return true
end

-- adding a strap by hand, step 2: the remote moves the strap's end, close to the car
local function moveEnd(strap, seconds)
	ropeRemote.move(strap, seconds, fine and ropeRemote.FINE or 1, STRAP_REACH)
end

--- "Here" (step 1): ties the strap to the car you look at; its end then hangs there for the remote.
function straps.here()
	if not (pick and pick.step == 1) then
		return false
	end
	local found, errorMessage = cargoInView()
	if not found then
		return false, errorMessage
	end
	local cameraPosition, viewDirection = rope.cameraPos(), rope.viewDir()
	local strap = newStrap(found.id, function(ropeId)
		return string.format(
			"careerConvoyRope.tieRay(%d, %d, %.3f, %.3f, %.3f, %.4f, %.4f, %.4f, %d)",
			ropeId,
			rope.STRAP,
			cameraPosition.x,
			cameraPosition.y,
			cameraPosition.z,
			viewDirection.x,
			viewDirection.y,
			viewDirection.z,
			rope.MAX_DISTANCE
		)
	end)
	strap.update = moveEnd
	pick = { step = 2, rope = strap }
	rope.stopProbe()
	return true
end

--- "Hook on" (step 2): the strap's end goes onto the point the ring shows.
function straps.hookOn()
	if not (pick and pick.step == 2) then
		return false
	end
	if not ropeRemote.hookOn(pick.rope) then
		return false, "Move it to your truck or trailer"
	end
	return true
end

--- Tighten: every strap hauls in like a very weak winch until it is tight.
function straps.tighten()
	local any = false
	for _, strap in ipairs(strapRopes()) do
		if strap.anchorOnVehicle then
			strap.winch, strap.speed, strap.strength, strap.strain = 1, TIGHTEN_SPEED, TIGHTEN_STRENGTH, 0
			any = true
		end
	end
	tightenUntil = any and clock + TIGHTEN_TIME or nil
	return any
end

-- every frame while Tighten runs: a strap that is tight is locked again, all of them at the end
local function tightenStep()
	local running = false
	for _, strap in ipairs(strapRopes()) do
		if strap.winch == 1 then
			if clock >= tightenUntil or (strap.strain or 0) >= TIGHT then
				strap.winch = 0
			else
				running = true
			end
		end
	end
	if not running then
		tightenUntil = nil
	end
end

--- Stop adding a strap by hand; a strap tied in step 1 comes off again.
function straps.cancel()
	if pick and pick.rope then
		local strap = pick.rope
		pick = nil
		rope.release(strap)
	end
	pick = nil
end

--== Straps app (phone) ============================================================

-- The tow rope (Tow app), while it is on a car that has straps: then the Straps app offers to
-- take it off.
local function towRopeOnStrapped()
	local tow = util.extension("careerConvoy_tow")
	local strap = tow and tow.rope()
	if strap and strapCount(strap.vehicleId) > 0 then
		return strap
	end
	return nil
end

--- State for the Straps app.
function straps.appState()
	local state = {
		allowed = rope.allowed(),
		step = pick and pick.step or 0,
		busy = pending ~= nil,
		straps = {},
		towRope = towRopeOnStrapped() ~= nil,
		fine = fine,
		tightening = tightenUntil ~= nil,
	}
	if pick and pick.step == 2 then
		state.hookOn = ropeRemote.hookOnState(pick.rope)
	end
	local count = 0
	for _, strap in ipairs(strapRopes()) do
		if strap.anchorOnVehicle then
			count = count + 1
			local vehicle = be:getObjectByID(strap.vehicleId)
			table.insert(state.straps, {
				id = strap.id,
				number = count,
				vehicle = vehicle and rope.vehicleName(vehicle) or "?",
				load = strap.ropeLoad or 0,
				slack = strap.slack ~= false,
			})
		end
	end
	return state
end

function pushApp()
	if guihooks and type(guihooks.trigger) == "function" then
		guihooks.trigger("CareerConvoyStraps", straps.appState())
	end
end

function straps.setAppOpen(on)
	appOpen = on == true
	if not appOpen then
		straps.cancel()
		rope.stopProbe()
		fine = false
	end
	pushApp()
end

local function tell(ok, errorMessage)
	if not ok and errorMessage then
		rope.message(errorMessage)
	end
	pushApp()
	return ok
end

-- buttons of the Straps app
function straps.uiStrapDown()
	return tell(straps.strapDown())
end
function straps.uiAddStrap()
	return tell(straps.addStrap())
end
function straps.uiHere()
	return tell(straps.here())
end
function straps.uiHookOn()
	return tell(straps.hookOn())
end
function straps.uiTighten()
	return tell(straps.tighten())
end
function straps.uiFine(on)
	fine = on == true
	pushApp()
end
--- The remote (ropeRemote.lua, remote.html) for the strap's end while adding one by hand.
function straps.uiNudge(forward, right, up)
	if pick and pick.rope then
		ropeRemote.nudge(pick.rope, forward, right, up)
	end
	pushApp()
end
function straps.uiNudgeStop()
	if pick and pick.rope then
		ropeRemote.nudgeStop(pick.rope)
	end
	pushApp()
end
function straps.uiToView()
	if pick and pick.rope then
		ropeRemote.toView(pick.rope, STRAP_REACH)
	end
	pushApp()
end
function straps.uiCancel()
	straps.cancel()
	pushApp()
end
function straps.uiRemove(ropeId)
	rope.release(rope.get(tonumber(ropeId)))
	pushApp()
end
function straps.uiRemoveAll()
	straps.cancel()
	rope.releaseAll(rope.STRAP)
	pushApp()
end
--- The tow rope comes off the strapped car.
function straps.uiRemoveRope()
	if towRopeOnStrapped() then
		util.extension("careerConvoy_tow").release()
	end
	pushApp()
end

local function registerPhoneApp()
	local phone = util.extension("careerConvoy_phone")
	if not phone or type(phone.registerApp) ~= "function" then
		return
	end
	if rope.allowed() then
		phone.registerApp({
			id = "straps",
			title = "Straps",
			icon = "straps",
			color = "#c9971c",
			order = 11,
			onOpen = function()
				straps.setAppOpen(true)
			end,
			onClose = function()
				straps.setAppOpen(false)
			end,
		})
	else
		phone.unregisterApp("straps")
		straps.setAppOpen(false)
	end
end

function straps.onConfigChanged()
	if not rope.allowed() then
		straps.cancel()
		pending, tightenUntil = nil, nil
	end
	registerPhoneApp()
end

--== Hooks =====================================================================

function straps.onUpdate(dtReal)
	local seconds = tonumber(dtReal) or 0
	clock = clock + seconds
	if pending and clock - pending.at > STRAP_WAIT then
		if pending.corners then
			finishStrapDown()
		else
			pending = nil
			rope.message("Can't strap this car")
			pushApp()
		end
	end
	if tightenUntil then
		tightenStep()
	end
	if appOpen and pick and pick.step == 1 then
		rope.probe()
	end
	if appOpen then
		sinceAppPush = sinceAppPush + seconds
		if sinceAppPush >= APP_PUSH_EVERY then
			sinceAppPush = 0
			pcall(pushApp)
		end
	end
end

function straps.onCareerActive(active)
	if active and util.isMP() then
		registerPhoneApp()
	end
end

function straps.onBeamMPServerLeave()
	pick, pending, tightenUntil = nil, nil, nil
end

function straps.onExtensionLoaded()
	util = extensions.careerConvoy_util
	rope = extensions.careerConvoy_rope
	ropeRemote = extensions.careerConvoy_ropeRemote
end

straps.onInit = function()
	setExtensionUnloadMode(straps, "manual")
end

return straps
