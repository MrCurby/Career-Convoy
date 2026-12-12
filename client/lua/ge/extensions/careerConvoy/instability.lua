-- Career-Convoy :: physics glitches: invalid sync values are blocked, a glitch is logged and shown
--
-- Now and then the physics of a vehicle blows up ("Instability detected": its nodes get invalid
-- values, NaN). With BeamMP this happens more often, also to several vehicles in the same moment,
-- and it tears parts off (wheels, bumpers). BeamMP cleans up after it (beammp/multiplayer.lua,
-- onInstabilityDetected): it resets the vehicle's physics, which puts a car of yours back where it
-- was spawned (in the career: the garage, with the engine off), and deactivates a vehicle that
-- blows up more than 3 times within 4 seconds.
-- That is left as it is. Here:
--
-- 1. Blocking causes: BeamMP sets another player's vehicle in place when it is too far off
--    (positionGE.setPositionRotationVelocity: position, rotation and velocity straight into the
--    physics).
--    - It never checks the numbers. That call is dropped if a value is not a finite number, or
--      if the vehicle itself already is (its velocity or direction). The forces BeamMP uses
--      otherwise are guarded inside the vehicle (careerConvoySyncGuard.lua).
--    - A long jump tears the vehicle apart. That happens when another player's traffic takes a
--      car from its hidden reserve and puts it somewhere else (gameplay_traffic: the pool, then
--      spawn.safeTeleport): the copy here jumps hundreds of meters at once. A placement further
--      than JUMP_DISTANCE plus JUMP_SECONDS of driving resets the copy at its new place instead,
--      as BeamMP does when the owner resets a vehicle (onServerVehicleResetted).
--    Dropped and reset placements are summed up in the log every LOG_PLACEMENTS_EVERY seconds.
--
-- 2. Finding the cause: each vehicle in the log line also says what happened just before -
--    its speed, how long ago it was spawned, reset or set in place by BeamMP, whether it was
--    coupled, the nearest other player's vehicle (distance, owner, hidden or not) and the game
--    speed. A glitch that hit one of your own vehicles goes to the server too (convoy_glitch), so
--    the server log has every player's glitches in one place.
--
-- 3. Showing a glitch: all reports of onInstabilityDetected within BURST seconds belong to one
--    glitch. If one of your own vehicles that is not traffic was hit, one toast says so and names
--    the other players whose vehicles blew up in the same moment. The log has every vehicle (id,
--    model, owner) and a summary, also for glitches without a toast.
--
-- Messages: the server's instability.lua.

local instability = {}

local util

local CHECK_EVERY = 1 -- s between two checks of the BeamMP patch
local LOG_PLACEMENTS_EVERY = 10 -- s: dropped and reset placements are summed up in the log
local JUMP_DISTANCE = 50 -- m: a placement further than this (plus JUMP_SECONDS of driving) is a jump
local JUMP_SECONDS = 1 -- s of driving at the vehicle's speed that still count as catching up
local BURST = 0.5 -- s: reports within this time belong to one glitch
local TOAST_SECONDS = 8
local NEAR_RANGE = 50 -- m: the nearest other player's vehicle is named only within this range
local MAX_LISTED = 5 -- own vehicles listed in one convoy_glitch

local sinceCheck = CHECK_EVERY
-- placements that were not passed on to BeamMP, per reason: {count, owners = {[name] = true}}
local function newTallies()
	return { invalid = { count = 0, owners = {} }, jump = { count = 0, owners = {} } }
end
local tallies = newTallies()
local sinceLoggedPlacements = 0
local burst = nil -- {since, hits = {[game id] = {own, owner, playerVehicle, context}}}
-- game id -> {spawned, reset, placed}: when that last happened (clock); placedDistance: how far
-- (m) the last placement moved it
local recent = {}

local function finite(number)
	return type(number) == "number" and number == number and number > -math.huge and number < math.huge
end

local function finiteVector(vector)
	vector = util.plainVector(vector)
	if vector and finite(vector.x) and finite(vector.y) and finite(vector.z) then
		return vector
	end
	return nil
end

local function call(vehicle, method)
	if type(vehicle[method]) ~= "function" then
		return nil
	end
	local ok, result = pcall(vehicle[method], vehicle)
	return ok and result or nil
end

local function positionOf(vehicle)
	return util.plainVector(call(vehicle, "getPosition"))
end

-- serverId, entry of a game id in BeamMP's list, or nil
local function entryOf(multiplayerVehicles, gameId)
	for serverId, entry in pairs(multiplayerVehicles.getVehicles() or {}) do
		if entry.gameVehicleID == gameId then
			return serverId, entry
		end
	end
	return nil
end

--== 1. Blocking invalid sync values ============================================

local function finiteQuaternion(quaternion)
	local ok, quaternionX, quaternionY, quaternionZ, quaternionW = pcall(function()
		return quaternion.x, quaternion.y, quaternion.z, quaternion.w
	end)
	return ok
		and finite(quaternionX)
		and finite(quaternionY)
		and finite(quaternionZ)
		and finite(quaternionW)
		and (
				quaternionX * quaternionX
				+ quaternionY * quaternionY
				+ quaternionZ * quaternionZ
				+ quaternionW * quaternionW
			)
			> 0.25
end

-- true if BeamMP may set this vehicle in place with these values
local function validPlacement(vehicle, data)
	if not vehicle or type(data) ~= "table" then
		return false
	end
	if
		not (
			finiteVector(data.pos)
			and finiteVector(data.vel)
			and finiteVector(data.rvel)
			and finiteVector(data.vehVel)
		)
	then
		return false
	end
	if not finiteQuaternion(data.rot) then
		return false
	end
	-- the vehicle itself: BeamMP turns and subtracts with these
	return finiteVector(call(vehicle, "getVelocity")) ~= nil
		and finiteVector(call(vehicle, "getDirectionVector")) ~= nil
		and finiteVector(call(vehicle, "getDirectionVectorUp")) ~= nil
end

-- how far the placement (already checked by validPlacement) moves the vehicle, and whether that
-- is further than its speed explains; nil if the vehicle's position is not known
local function placementDistance(vehicle, positionData)
	local here = positionOf(vehicle)
	if not here then
		return nil, false
	end
	local distance = util.distance(here, finiteVector(positionData.pos))
	local velocity = finiteVector(positionData.vel)
	local speed = math.sqrt(velocity.x ^ 2 + velocity.y ^ 2 + velocity.z ^ 2)
	return distance, distance > JUMP_DISTANCE + speed * JUMP_SECONDS
end

-- puts the vehicle at the placement's position and rotation with a reset, like BeamMP's
-- onServerVehicleResetted; true if that worked
local function resetAtPlacement(vehicle, positionData)
	local position, rotation = finiteVector(positionData.pos), positionData.rot
	return pcall(function()
		vehicle:setPositionRotation(position.x, position.y, position.z, rotation.x, rotation.y, rotation.z, rotation.w)
		vehicle:resetBrokenFlexMesh()
	end)
end

local function countPlacement(tally, gameVehicleId)
	tally.count = tally.count + 1
	local multiplayerVehicles, entry = util.multiplayerVehicles(), nil
	if multiplayerVehicles then
		entry = select(2, entryOf(multiplayerVehicles, gameVehicleId))
	end
	tally.owners[entry and entry.ownerName or "unknown"] = true
end

local function makeSetPositionRotationVelocity(original)
	return function(gameVehicleId, positionData, ...)
		local vehicle = be:getObjectByID(gameVehicleId)
		if not validPlacement(vehicle, positionData) then
			countPlacement(tallies.invalid, gameVehicleId)
			return
		end
		local distance, jump = placementDistance(vehicle, positionData)
		recent[gameVehicleId] = recent[gameVehicleId] or {}
		recent[gameVehicleId].placed = os.clockhp()
		recent[gameVehicleId].placedDistance = distance
		if jump and resetAtPlacement(vehicle, positionData) then
			countPlacement(tallies.jump, gameVehicleId)
			return
		end
		return original(gameVehicleId, positionData, ...)
	end
end

local function ownerList(tally)
	local owners = {}
	for name in pairs(tally.owners) do
		table.insert(owners, name)
	end
	table.sort(owners)
	return table.concat(owners, ", ")
end

local function logPlacements(seconds)
	sinceLoggedPlacements = sinceLoggedPlacements + seconds
	if sinceLoggedPlacements < LOG_PLACEMENTS_EVERY then
		return
	end
	sinceLoggedPlacements = 0
	if tallies.invalid.count > 0 then
		util.log(
			"W",
			"instability",
			"blocked "
				.. tallies.invalid.count
				.. " placement(s) with invalid values for: "
				.. ownerList(tallies.invalid)
		)
	end
	if tallies.jump.count > 0 then
		util.log(
			"I",
			"instability",
			"reset "
				.. tallies.jump.count
				.. " vehicle(s) at their new place instead of a long jump for: "
				.. ownerList(tallies.jump)
		)
	end
	tallies = newTallies()
end

function instability.ensurePatches()
	util.replaceInBeamMP("positionGE", "setPositionRotationVelocity", makeSetPositionRotationVelocity, "instability")
end

--== 2. What happened just before ===============================================

local function ago(time, now)
	return time and math.floor((now - time) * 10 + 0.5) / 10 or nil
end

-- "player" (one of a player's cars), "traffic", "parked" or nil (not known)
local function kindOf(vehicleId, vehicle)
	local vehicles = util.extension("careerConvoy_vehicles")
	if not vehicles then
		return nil
	end
	local ok, kind = pcall(vehicles.trafficKind, vehicleId, vehicle)
	if not ok then
		return nil
	end
	return kind or "player"
end

local function contextOf(multiplayerVehicles, vehicleId, vehicle, serverId)
	local now = os.clockhp()
	local times = recent[vehicleId] or {}
	local velocity = finiteVector(call(vehicle, "getVelocity"))
	local couplings = util.extension("careerConvoy_couplings")
	local coupled = nil -- nil: not known
	if serverId and couplings and type(couplings.isCoupled) == "function" then
		coupled = couplings.isCoupled(serverId) == true
	end
	local context = {
		model = vehicle.JBeam,
		speed = velocity and math.floor(math.sqrt(velocity.x ^ 2 + velocity.y ^ 2 + velocity.z ^ 2) * 3.6 + 0.5) or nil,
		spawned = ago(times.spawned, now),
		reset = ago(times.reset, now),
		placed = ago(times.placed, now),
		placedDistance = times.placedDistance and math.floor(times.placedDistance + 0.5) or nil,
		coupled = coupled,
	}
	local here = positionOf(vehicle)
	if not here then
		return context
	end
	local best
	for _, entry in pairs(multiplayerVehicles.getVehicles() or {}) do
		local id = entry.gameVehicleID
		local other = id and id ~= vehicleId and id ~= -1 and not multiplayerVehicles.isOwn(id) and be:getObjectByID(id)
		local position = other and positionOf(other)
		local nearDistance = position and util.distance(here, position)
		if nearDistance and nearDistance <= NEAR_RANGE and (not best or nearDistance < best.nearDistance) then
			best = { nearDistance = nearDistance, owner = entry.ownerName, hidden = call(other, "getActive") == false }
		end
	end
	if best then
		context.near = math.floor(best.nearDistance * 10 + 0.5) / 10
		context.nearOwner = best.owner
		context.nearHidden = best.hidden
	end
	return context
end

-- "speed 12 km/h, reset 0.4 s ago, placed 0 s ago over 312 m, near Borian 2.1 m (hidden)"
local function describe(context)
	local parts = {}
	local function add(text)
		table.insert(parts, text)
	end
	if context.kind then
		add(context.kind)
	end
	if context.speed then
		add("speed " .. context.speed .. " km/h")
	end
	for _, what in ipairs({ "spawned", "reset", "placed" }) do
		if context[what] then
			local distance = what == "placed" and context.placedDistance
			add(what .. " " .. context[what] .. " s ago" .. (distance and (" over " .. distance .. " m") or ""))
		end
	end
	if context.coupled then
		add("coupled")
	end
	if context.near then
		add(
			"near "
				.. tostring(context.nearOwner or "unknown")
				.. " "
				.. context.near
				.. " m"
				.. (context.nearHidden and " (hidden)" or "")
		)
	end
	return table.concat(parts, ", ")
end

local function simSpeed()
	local position = rawget(_G, "positionGE")
	if type(position) == "table" and type(position.getActualSimSpeed) == "function" then
		local ok, speed = pcall(position.getActualSimSpeed)
		if ok and finite(speed) then
			return speed
		end
	end
	return nil
end

--== 3. Showing a glitch ========================================================

-- "Borian" / "Borian, Max" / "Borian and 2 more"
local function names(list)
	if #list <= 2 then
		return table.concat(list, ", ")
	end
	return list[1] .. " and " .. (#list - 1) .. " more"
end

local function finishBurst()
	local hits = burst.hits
	burst = nil
	local mine, total, others, seenOwner, listed = false, 0, {}, {}, {}
	for _, hit in pairs(hits) do
		total = total + 1
		if hit.own then
			mine = mine or hit.playerVehicle
			if #listed < MAX_LISTED then
				table.insert(listed, hit.context)
			end
		elseif hit.owner and not seenOwner[hit.owner] then
			seenOwner[hit.owner] = true
			table.insert(others, hit.owner)
		end
	end
	table.sort(others)
	if #listed > 0 then
		util.send("convoy_glitch", { mine = listed, others = others, total = total, simSpeed = simSpeed() })
	end
	util.log(
		"W",
		"instability",
		string.format(
			"physics glitch: %d vehicle(s), one of your cars: %s, other players: %s, game speed: %s",
			total,
			tostring(mine),
			#others > 0 and table.concat(others, ", ") or "none",
			tostring(simSpeed() or "unknown")
		)
	)
	if not mine then
		return
	end
	local message = "Physics glitch"
	if #others > 0 then
		message = message .. " (also " .. names(others) .. ")"
	end
	util.toast("warning", message, TOAST_SECONDS)
end

--== Hooks =====================================================================

function instability.onInstabilityDetected(vehicleId)
	if not util.isMP() then
		return
	end
	local multiplayerVehicles = util.multiplayerVehicles()
	local vehicle = multiplayerVehicles and vehicleId and be:getObjectByID(vehicleId)
	if not vehicle then
		return
	end
	burst = burst or { since = os.clockhp(), hits = {} }
	if burst.hits[vehicleId] then
		return -- the game reports the same glitch more than once
	end
	local own = multiplayerVehicles.isOwn(vehicleId) == true
	local serverId, entry = entryOf(multiplayerVehicles, vehicleId)
	local vehicles = util.extension("careerConvoy_vehicles")
	local hit = {
		own = own,
		owner = not own and entry and entry.ownerName or nil,
		playerVehicle = vehicleId == be:getPlayerVehicleID(0)
			or (serverId ~= nil and vehicles ~= nil and vehicles.isPlayerVehicle(serverId)),
		context = contextOf(multiplayerVehicles, vehicleId, vehicle, serverId),
	}
	if own then
		hit.context.kind = kindOf(vehicleId, vehicle)
	end
	burst.hits[vehicleId] = hit
	util.log(
		"W",
		"instability",
		string.format(
			"vehicle %d (%s, %s) blew up: %s",
			vehicleId,
			tostring(vehicle.JBeam),
			own and "yours" or ("of " .. tostring(hit.owner or "unknown")),
			describe(hit.context)
		)
	)
end

local function remember(vehicleId, what)
	if vehicleId then
		recent[vehicleId] = recent[vehicleId] or {}
		recent[vehicleId][what] = os.clockhp()
	end
end

function instability.onVehicleSpawned(vehicleId)
	if vehicleId then
		recent[vehicleId] = nil
		remember(vehicleId, "spawned")
	end
end

function instability.onVehicleResetted(vehicleId)
	remember(vehicleId, "reset")
end

function instability.onVehicleDestroyed(vehicleId)
	if vehicleId then
		recent[vehicleId] = nil
	end
end

function instability.onUpdate(dtReal)
	if burst and os.clockhp() - burst.since >= BURST then
		finishBurst()
	end
	local seconds = tonumber(dtReal) or 0
	sinceCheck = sinceCheck + seconds
	if util.isMP() then
		logPlacements(seconds)
	end
	if sinceCheck < CHECK_EVERY then
		return
	end
	sinceCheck = 0
	if util.isMP() then
		instability.ensurePatches()
	end
end

function instability.onBeamMPServerLeave()
	burst, sinceCheck, recent = nil, CHECK_EVERY, {}
	tallies, sinceLoggedPlacements = newTallies(), 0
end

function instability.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

instability.onInit = function()
	setExtensionUnloadMode(instability, "manual")
end

return instability
