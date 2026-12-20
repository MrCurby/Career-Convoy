-- Career-Convoy :: vehicle Lua for ropes and straps (runs in every vehicle)
--
-- Called from the GE side (rope.lua, tow.lua, straps.lua) via queueLuaCommand:
--   tieRay / tieNearest / tieNode / update / release / tieProbe
--                       a rope or strap from this vehicle, see "Ropes" below
--   anchorNear / anchorHook / anchorPull / anchorRelease / strapCorners / hookBelow
--                       this vehicle holds the other end of a rope or strap, see "Anchor on a
--                       vehicle" below

local careerConvoyRope = {}

--== Ropes: a rope from this vehicle to an anchor ===================================
-- Ropes that the GE side places (rope.lua, for the Tow and Straps apps). This vehicle can hold
-- several at once, each under the id the GE side gave it (ropeId). A rope is tied to one node (the
-- "tie node"); its pull is spread over the nodes around it (the grip) by their mass, so thin panels
-- don't bend. Two kinds:
--   KIND_TOW    a portable winch with its line (staked to the ground, or on another vehicle):
--               the Tow app
--   KIND_STRAP  a ratchet strap to another vehicle (a car on a trailer): the Straps app. Once its
--               other end is hooked on, it is pulled tight by STRAP_PRELOAD and keeps that length.
--               "Tighten" hauls it in like a very weak winch (winch 1 with the speed and strength
--               the GE side sends; never paying out) down to STRAP_MIN. It stretches STRAP_STRETCH
--               under the vehicle's weight (webbing gives a little, and a softer strap stays calm
--               while both vehicles drive)
-- A tow rope is computed like this:
--   * stiff: under the vehicle's weight it stretches ROPE_STRAIN of its length (at least
--     ROPE_STRETCH_MIN), like a steel or synthetic winch line, so it catches the vehicle instead of
--     springing it back like rubber; what is left of a swing (a cm or so) dies down quickly through
--     the rope's own damping
--   * it only pulls when it is taut (tie node farther from the anchor than the rope is long); it
--     never pushes (straps neither)
--   * winch 1 (haul in): the motor winds the rope in at most `speed` m/s; the harder the rope
--     pulls, the slower it turns (like a winch's series-wound motor: WINCH_FULL_LOAD of the speed
--     just below the pull limit), and at the pull limit (`strength` % of the vehicle's weight) it
--     stalls. Over the last WINCH_SOFT_END m before ROPE_MIN it slows down
--   * winch -1 (pay out): the rope gets longer at `speed` m/s, e.g. to lower a lifted end
--   * the motor needs a moment to get up to speed and to stop (WINCH_ACCEL_IN); paying out, the
--     drum speeds up and slows down slowly (WINCH_ACCEL_OUT), so a hanging load follows it instead
--     of dropping into the rope
--   * winch 0 (stop): the drum is locked – the rope keeps its length like a tow rope, whatever
--     pulls on it, until the rope itself snaps. The strength only matters while hauling in
--   * while the anchor is being moved, the drum turns freely: the rope pays out, the vehicle stays.
--     An anchor that jumps more than ANCHOR_JUMP between two messages was placed somewhere else
--     ("to my view"): the rope pays out to it as well – a jump is no shock load on the rope
--   * the anchor can sit on another vehicle (see "Anchor on a vehicle"): then it moves with that
--     vehicle. The GE side sends its position and speed every frame; between two messages it moves
--     on at that speed (so a fast tow doesn't jolt the rope), the rope's damping works on the speed
--     between the two vehicles, and the pull on the anchor vehicle goes back every frame
--     (onRopePull) – the GE side hands it on, smoothed, so the other vehicle feels the load
--   * the rope snaps above ROPE_BREAK times the vehicle's weight: only a shock load does that, e.g.
--     a vehicle that drops or drives into the taut rope; the winch alone can't break it
-- Ropes are computed at the physics rate (onPhysicsStep, about 2000 times per second, switched on
-- with the game's enablePhysicsStepHook once a rope is tied); only that makes a stiff rope
-- possible. If the game doesn't offer the hook, the same runs once per frame in updateGFX with
-- forces for the whole frame (obj:applyForceVectorTime), and the rope is made as soft as a frame
-- needs to stay stable (STABLE_K, STABLE_C). A long frame (a hitch) counts as at most ROPE_MAX_DT.
-- An error in the physics step is logged once and the ropes go on once per frame (never takes the
-- vehicle down).
--
-- Called from the GE side:
--   ropeTieRay(ropeId, kind, cameraX, cameraY, cameraZ, directionX, directionY, directionZ,
--              maxDistance, speed, strength)
--                 tie where the view ray meets the vehicle (the node closest to it)
--   ropeTieNearest(ropeId, kind, pointX, pointY, pointZ, speed, strength)
--                 tie at the node closest to a point
--   ropeTieNode(ropeId, kind, nodeId)
--                 tie at this node (Strap down)
--     each reports careerConvoy_rope.onRopeTied(id, ropeId, t, x, y, z, tie node) or onRopeLost
--   ropeUpdate(ropeId, anchorX, anchorY, anchorZ, winch, moving, speed, strength,
--              anchorVelocityX, anchorVelocityY, anchorVelocityZ, onVehicle)
--   ropeRelease(ropeId)
--   tieProbe(cameraX, cameraY, cameraZ, directionX, directionY, directionZ, maxDistance)
--                 preview: where would a rope be tied? -> onTieProbe(id, x, y, z)
-- Every REPORT_EVERY s each rope reports onRopeState(id, ropeId, x, y, z (tie node), strain,
-- slack, length, ropeLoad).
-- A rope comes off by itself and tells the GE side (onRopeLost(id, ropeId, reason)):
--   LOST_NO_GRIP  nothing to tie to where you aimed
--   LOST_RESET    the vehicle was reset (onReset) – the rope would pull it back to the old anchor
--   LOST_JUMP     the vehicle jumped (moved without a reset, e.g. teleported)
--   LOST_TORN     the tie node moved far from the vehicle's reference node: the part tore off or
--                 bent away; pulling on would only drag the loose part
--   LOST_SNAPPED  the rope itself snapped (overload)

local KIND_TOW, KIND_STRAP = 0, 1

local GRIP_RADIUS = 0.8 -- m around the tie node: the grip
local GRIP_MIN_NODES = 4 -- at least this many nodes, even if fewer are inside the radius
local GRIP_MAX_NODES = 24
local VELOCITY_NODES = 6 -- the grip's speed is measured on its heaviest nodes
local ROPE_MAX_DT = 0.05 -- s: the longest frame the rope works with (without the physics step)
local TIE_JUMP = 2 -- m the tie node may move in one frame beyond what its speed explains
local TIE_TEAR = 2 -- m the tie node may move away from (or towards) the reference node
local ROPE_MIN = 0.5 -- m: the winch doesn't haul in further than this
local ROPE_MAX = 150 -- m: the winch doesn't pay out further than this
local ROPE_STRAIN = 0.005 -- share of its length the rope stretches under the vehicle's weight
local ROPE_STRETCH_MIN = 0.01 -- m it stretches at least under the vehicle's weight (a short rope)
local ROPE_DAMPING = 0.3 -- the rope's own damping, as a share of critical damping (for the vehicle)
local ROPE_BREAK = 4 -- the rope snaps at this many times the vehicle's weight
local BREAK_FILTER = 0.01 -- s the tension is averaged over before it can snap the rope
local STRAP_STRETCH = 0.04 -- m a strap stretches under the vehicle's weight
local STRAP_PRELOAD = 0.012 -- m a strap is pulled tight by when it is hooked on (about 0.3 of the
-- vehicle's weight per strap)
local STRAP_MIN = 0.1 -- m: the shortest strap
local WINCH_SOFT_END = 1 -- m before ROPE_MIN over which the winch slows down
local WINCH_SOFT_MIN = 0.15 -- share of the speed it keeps at the very end
local WINCH_ACCEL_IN = 10 -- m/s^2 the motor speeds up hauling in (about 0.1 s to full speed)
local WINCH_ACCEL_OUT = 2 -- m/s^2 the drum speeds up and slows down paying out (a hanging load
-- follows it instead of dropping into the rope)
local WINCH_FULL_LOAD = 0.2 -- share of the speed the motor still makes just below the pull limit
local TAUT_ABOVE = 0.03 -- share of the weight: a slack rope counts as taut above this tension
local SLACK_BELOW = 0.01 -- share of the weight: a taut rope counts as slack again below this
local STABLE_K = 0.25 -- stiffness limit for a stable step: k * dt^2 / grip mass
local STABLE_C = 0.5 -- damping limit for a stable step: c * dt / grip mass
local ANCHOR_JUMP = 0.2 -- m the anchor may move between two messages before it counts as placed
local GRAVITY = 9.81

local LOST_NO_GRIP, LOST_RESET, LOST_JUMP, LOST_TORN, LOST_SNAPPED = 0, 1, 2, 3, 4

local REPORT_EVERY = 0.1 -- s: how often each rope's state goes back to the GE side

-- ropeId -> {kind, nodes = {{nodeId, mass}}, velocityNodes = {{nodeId, weight}}, tie (node id),
--  referenceNode (node id), referenceDistance, gripMass, vehicleMass, anchorX, anchorY, anchorZ
--  (anchor; nil for a strap until it is hooked on), placed (it jumped: pay out to it), onVehicle
--  (the anchor is on a vehicle), anchorVelocityX, anchorVelocityY, anchorVelocityZ (the anchor's
--  speed), pullX, pullY, pullZ (force on the anchor, summed over the frame's steps), length, drum
--  (m/s the rope runs out, < 0 = in), winch, moving, speed, strength, tension (last step), peak
--  (highest since the last report), tensionFiltered (averaged for snapping), tensionSum,
--  tensionTime (since the last frame), strain, slack, since, last = {x, y, z} (tie node one frame
--  ago)}
local ropes = {}
local physicsStep = false -- the game calls onPhysicsStep for this vehicle

-- tell the GE side something about this vehicle (module: careerConvoy_rope unless named)
local function reportToGE(functionName, argumentFormat, ...)
	if type(obj.queueGameEngineLua) ~= "function" then
		return
	end
	local argumentText = argumentFormat and (", " .. string.format(argumentFormat, ...)) or ""
	local module = "careerConvoy_rope"
	obj:queueGameEngineLua(
		string.format("if %s then %s.%s(%d%s) end", module, module, functionName, obj:getId(), argumentText)
	)
end

local function reportToStraps(functionName, argumentFormat, ...)
	if type(obj.queueGameEngineLua) ~= "function" then
		return
	end
	obj:queueGameEngineLua(
		string.format(
			"if careerConvoy_straps then careerConvoy_straps.%s(%d, %s) end",
			functionName,
			obj:getId(),
			string.format(argumentFormat, ...)
		)
	)
end

local function lose(ropeId, reason)
	ropes[ropeId] = nil
	reportToGE("onRopeLost", "%d, %d", ropeId, reason)
end

local function allNodes()
	local nodes = v and v.data and v.data.nodes
	return type(nodes) == "table" and nodes or {}
end

-- the vehicle's reference nodes (the game's refNodes[0]: ref, back, left, up), or nil
local function referenceNodes()
	local refs = v and v.data and v.data.refNodes
	local references = type(refs) == "table" and refs[0]
	return type(references) == "table" and references or nil
end

local function referenceNode()
	local references = referenceNodes()
	return references and references.ref or nil
end

local function distance(from, to)
	local offsetX, offsetY, offsetZ = from.x - to.x, from.y - to.y, from.z - to.z
	return math.sqrt(offsetX * offsetX + offsetY * offsetY + offsetZ * offsetZ)
end

local function switchOnPhysicsStep(what)
	if physicsStep or type(enablePhysicsStepHook) ~= "function" then
		return
	end
	local ok, errorMessage = pcall(enablePhysicsStepHook)
	physicsStep = ok
	if not ok then
		log(
			"W",
			"careerConvoy.rope",
			"physics-step hook not available, " .. what .. " once per frame: " .. tostring(errorMessage)
		)
	end
end

-- Sturdy nodes: heavier than half the vehicle's average node. Light ones are panels, glass and
-- mirrors – a rope or strap would only tear them off. A guess from the masses, but a safe one: if
-- no sturdy node is in reach, any node will do.
local function sturdyMass()
	local total, count = 0, 0
	for _, node in pairs(allNodes()) do
		local nodeId = type(node) == "table" and node.cid
		if nodeId then
			total = total + (tonumber(obj:getNodeMass(nodeId)) or 0)
			count = count + 1
		end
	end
	return count > 0 and 0.5 * total / count or 0
end

--- Ties rope `ropeId` around the world point atX/atY/atZ (the nodes around it). Returns true.
local function tie(ropeId, kind, atX, atY, atZ, speed, strength)
	local found, vehicleMass = {}, 0
	for _, node in pairs(allNodes()) do
		local nodeId = type(node) == "table" and node.cid
		if nodeId then
			local nodeMass = tonumber(obj:getNodeMass(nodeId)) or 0
			vehicleMass = vehicleMass + nodeMass
			local position = obj:getAbsNodePosition(nodeId)
			local offsetX, offsetY, offsetZ = position.x - atX, position.y - atY, position.z - atZ
			table.insert(found, {
				nodeId = nodeId,
				mass = nodeMass,
				squaredDistance = offsetX * offsetX + offsetY * offsetY + offsetZ * offsetZ,
			})
		end
	end
	table.sort(found, function(first, second)
		return first.squaredDistance < second.squaredDistance
	end)
	local nodes, gripMass = {}, 0
	for rank, entry in ipairs(found) do
		if rank > GRIP_MAX_NODES or (rank > GRIP_MIN_NODES and entry.squaredDistance > GRIP_RADIUS * GRIP_RADIUS) then
			break
		end
		if entry.mass > 0 then
			table.insert(nodes, entry)
			gripMass = gripMass + entry.mass
		end
	end
	if #nodes == 0 or gripMass <= 0 or vehicleMass <= 0 then
		ropes[ropeId] = nil
		return false
	end
	-- the grip's speed: measured on its heaviest nodes (light panel nodes shake)
	local heavy = {}
	for _, entry in ipairs(nodes) do
		table.insert(heavy, entry)
	end
	table.sort(heavy, function(first, second)
		return first.mass > second.mass
	end)
	local velocityNodes, velocityMass = {}, 0
	for index = 1, math.min(VELOCITY_NODES, #heavy) do
		velocityMass = velocityMass + heavy[index].mass
	end
	for index = 1, math.min(VELOCITY_NODES, #heavy) do
		table.insert(velocityNodes, { nodeId = heavy[index].nodeId, weight = heavy[index].mass / velocityMass })
	end
	local tieNode, referenceId = nodes[1].nodeId, referenceNode()
	local strap = tonumber(kind) == KIND_STRAP
	ropes[ropeId] = {
		kind = strap and KIND_STRAP or KIND_TOW,
		nodes = nodes,
		velocityNodes = velocityNodes,
		tie = tieNode,
		referenceNode = referenceId,
		gripMass = gripMass,
		vehicleMass = vehicleMass,
		-- a tow rope's anchor starts at the grip; a strap has none until it is hooked on
		anchorX = not strap and atX or nil,
		anchorY = not strap and atY or nil,
		anchorZ = not strap and atZ or nil,
		referenceDistance = referenceId
				and distance(obj:getAbsNodePosition(tieNode), obj:getAbsNodePosition(referenceId))
			or nil,
		length = nil,
		drum = 0,
		winch = 0,
		moving = false,
		slack = true,
		speed = tonumber(speed) or 1,
		strength = tonumber(strength) or 60,
		tension = 0,
		tensionFiltered = 0,
		tensionSum = 0,
		tensionTime = 0,
		strain = 0,
		peak = 0,
		anchorVelocityX = 0,
		anchorVelocityY = 0,
		anchorVelocityZ = 0,
		pullX = 0,
		pullY = 0,
		pullZ = 0,
		since = REPORT_EVERY,
	}
	switchOnPhysicsStep("rope")
	return true
end
careerConvoyRope.tie = tie

-- The node closest to a ray (camera position + direction): {nodeId, along, x, y, z} or nil.
-- along = distance along the ray.
local function nodeOnRay(cameraX, cameraY, cameraZ, directionX, directionY, directionZ, maxDistance)
	local best = nil
	for _, node in pairs(allNodes()) do
		local nodeId = type(node) == "table" and node.cid
		if nodeId then
			local position = obj:getAbsNodePosition(nodeId)
			local relativeX, relativeY, relativeZ = position.x - cameraX, position.y - cameraY, position.z - cameraZ
			local along = relativeX * directionX + relativeY * directionY + relativeZ * directionZ
			if along > 0.3 and along <= maxDistance then
				local missX, missY, missZ =
					relativeX - directionX * along, relativeY - directionY * along, relativeZ - directionZ * along
				local miss = missX * missX + missY * missY + missZ * missZ
				-- closest to the ray; among nearly equal ones the front-most (the one you see)
				if not best or miss < best.miss - 0.01 or (miss < best.miss + 0.01 and along < best.along) then
					best =
						{ nodeId = nodeId, along = along, miss = miss, x = position.x, y = position.y, z = position.z }
				end
			end
		end
	end
	return best
end

-- after tying: tell the GE side where the rope is tied (distance, position, tie node)
local function reportTied(ropeId, tieDistance)
	local position = obj:getAbsNodePosition(ropes[ropeId].tie)
	reportToGE(
		"onRopeTied",
		"%d, %.3f, %.3f, %.3f, %.3f, %d",
		ropeId,
		tieDistance,
		position.x,
		position.y,
		position.z,
		ropes[ropeId].tie
	)
end

--- Ties rope `ropeId` where the view ray from the camera meets the vehicle (the node closest to the
--- ray) and reports it: careerConvoy_rope.onRopeTied(id, ropeId, t, x, y, z, tie node).
function careerConvoyRope.tieRay(
	ropeId,
	kind,
	cameraX,
	cameraY,
	cameraZ,
	directionX,
	directionY,
	directionZ,
	maxDistance,
	speed,
	strength
)
	local hit = nodeOnRay(cameraX, cameraY, cameraZ, directionX, directionY, directionZ, tonumber(maxDistance) or 120)
	if not hit or not tie(ropeId, kind, hit.x, hit.y, hit.z, speed, strength) then
		lose(ropeId, LOST_NO_GRIP)
		return false
	end
	reportTied(ropeId, hit.along)
	return true
end

--- Ties rope `ropeId` at the node closest to a point (the player's camera) – for the Tow app's
--- vehicle list. Reports onRopeTied like ropeTieRay.
function careerConvoyRope.tieNearest(ropeId, kind, pointX, pointY, pointZ, speed, strength)
	local best = nil
	for _, node in pairs(allNodes()) do
		local nodeId = type(node) == "table" and node.cid
		if nodeId then
			local position = obj:getAbsNodePosition(nodeId)
			local offsetX, offsetY, offsetZ = position.x - pointX, position.y - pointY, position.z - pointZ
			local squaredDistance = offsetX * offsetX + offsetY * offsetY + offsetZ * offsetZ
			if not best or squaredDistance < best.squaredDistance then
				best = { squaredDistance = squaredDistance, x = position.x, y = position.y, z = position.z }
			end
		end
	end
	if not best or not tie(ropeId, kind, best.x, best.y, best.z, speed, strength) then
		lose(ropeId, LOST_NO_GRIP)
		return false
	end
	reportTied(ropeId, math.sqrt(best.squaredDistance))
	return true
end

--- Ties rope `ropeId` at node `nodeId` (one of the corners from strapCorners). Reports onRopeTied.
function careerConvoyRope.tieNode(ropeId, kind, nodeId)
	local known = false
	for _, node in pairs(allNodes()) do
		if type(node) == "table" and node.cid == nodeId then
			known = true
		end
	end
	local position = known and obj:getAbsNodePosition(nodeId)
	if not position or not tie(ropeId, kind, position.x, position.y, position.z) then
		lose(ropeId, LOST_NO_GRIP)
		return false
	end
	reportTied(ropeId, 0)
	return true
end

--- Preview: where would "where I look" tie the rope? Reports onTieProbe(id, x, y, z).
function careerConvoyRope.tieProbe(cameraX, cameraY, cameraZ, directionX, directionY, directionZ, maxDistance)
	local hit = nodeOnRay(cameraX, cameraY, cameraZ, directionX, directionY, directionZ, tonumber(maxDistance) or 120)
	if hit then
		reportToGE("onTieProbe", "%.3f, %.3f, %.3f", hit.x, hit.y, hit.z)
	end
end

--- Rope state from the GE side: anchor point, winch (1 haul in, 0 stop, -1 pay out), anchor being
--- moved, settings; onVehicle = 1: the anchor sits on a vehicle and moves at anchorVelocityX/Y/Z m/s.
function careerConvoyRope.update(
	ropeId,
	anchorX,
	anchorY,
	anchorZ,
	winch,
	moving,
	speed,
	strength,
	anchorVelocityX,
	anchorVelocityY,
	anchorVelocityZ,
	onVehicle
)
	local ropeState = ropes[ropeId]
	if not ropeState then
		return
	end
	ropeState.onVehicle = onVehicle == 1 or onVehicle == true
	-- an anchor on a vehicle moves by itself; only a jump elsewhere means it was placed
	if not ropeState.onVehicle and ropeState.anchorX then
		local jump = math.sqrt(
			(anchorX - ropeState.anchorX) ^ 2 + (anchorY - ropeState.anchorY) ^ 2 + (anchorZ - ropeState.anchorZ) ^ 2
		)
		if jump > ANCHOR_JUMP then
			ropeState.placed = true
		end
	end
	ropeState.anchorX, ropeState.anchorY, ropeState.anchorZ = anchorX, anchorY, anchorZ
	if ropeState.onVehicle then
		ropeState.anchorVelocityX, ropeState.anchorVelocityY, ropeState.anchorVelocityZ =
			tonumber(anchorVelocityX) or 0, tonumber(anchorVelocityY) or 0, tonumber(anchorVelocityZ) or 0
	else
		ropeState.anchorVelocityX, ropeState.anchorVelocityY, ropeState.anchorVelocityZ = 0, 0, 0
	end
	if winch == true then
		winch = 1
	elseif winch == false then
		winch = 0
	end
	winch = tonumber(winch) or 0
	-- a strap only hauls in (Tighten), it never pays out
	ropeState.winch = winch > 0 and 1 or (ropeState.kind == KIND_TOW and winch < 0 and -1 or 0)
	ropeState.moving = ropeState.kind == KIND_TOW and (moving == true or moving == 1)
	if tonumber(speed) then
		ropeState.speed = tonumber(speed)
	end
	if tonumber(strength) then
		ropeState.strength = tonumber(strength)
	end
end

function careerConvoyRope.release(ropeId)
	ropes[ropeId] = nil
end

-- the grip's speed (mass-weighted over its heaviest nodes)
local function gripVelocity(ropeState)
	local velocityX, velocityY, velocityZ = 0, 0, 0
	for _, entry in ipairs(ropeState.velocityNodes) do
		local nodeVelocity = obj:getNodeVelocityVector(entry.nodeId)
		velocityX, velocityY, velocityZ =
			velocityX + nodeVelocity.x * entry.weight,
			velocityY + nodeVelocity.y * entry.weight,
			velocityZ + nodeVelocity.z * entry.weight
	end
	return velocityX, velocityY, velocityZ
end

-- One step of a rope: the winch changes the rope's length, a taut rope pulls the grip towards
-- the anchor. perFrame: forces for the whole frame (no physics step).
local function ropeStep(ropeId, ropeState, seconds, perFrame)
	if not ropeState.anchorX then
		return
	end -- a strap that isn't hooked on yet
	-- an anchor on a vehicle moves on at its speed until the next message
	ropeState.anchorX, ropeState.anchorY, ropeState.anchorZ =
		ropeState.anchorX + ropeState.anchorVelocityX * seconds,
		ropeState.anchorY + ropeState.anchorVelocityY * seconds,
		ropeState.anchorZ + ropeState.anchorVelocityZ * seconds
	local tieAt = obj:getAbsNodePosition(ropeState.tie)
	local offsetX, offsetY, offsetZ =
		ropeState.anchorX - tieAt.x, ropeState.anchorY - tieAt.y, ropeState.anchorZ - tieAt.z
	local span = math.sqrt(offsetX * offsetX + offsetY * offsetY + offsetZ * offsetZ)
	local strap = ropeState.kind == KIND_STRAP
	-- a strap is pulled tight once, when it is hooked on
	if not ropeState.length then
		ropeState.length = strap and math.max(STRAP_MIN, span - STRAP_PRELOAD) or span
	end
	local weight = ropeState.vehicleMass * GRAVITY
	do
		local pull = weight * ropeState.strength / 100
		-- the winch: the motor slows down under load and stalls at once at the pull limit (it can't
		-- pull harder); otherwise the drum follows the wanted speed at its acceleration
		local want = 0
		if ropeState.winch == 1 then
			local soft = strap and 1
				or math.max(WINCH_SOFT_MIN, math.min(1, (ropeState.length - ROPE_MIN) / WINCH_SOFT_END))
			local load = ropeState.tension / pull
			want = load >= 1 and 0 or -ropeState.speed * soft * (1 - (1 - WINCH_FULL_LOAD) * load)
		elseif ropeState.winch == -1 then
			want = ropeState.speed
		end
		-- the motor speeds up and stops quickly; only paying out changes speed slowly
		local step = ((ropeState.winch == 1 or ropeState.drum < 0) and WINCH_ACCEL_IN or WINCH_ACCEL_OUT) * seconds
		ropeState.drum = ropeState.drum + math.max(-step, math.min(step, want - ropeState.drum))
		if ropeState.winch == 1 then
			ropeState.drum = math.max(ropeState.drum, want)
		end -- the motor stalls at once under load
		ropeState.length =
			math.max(strap and STRAP_MIN or ROPE_MIN, math.min(ROPE_MAX, ropeState.length + ropeState.drum * seconds))
		if ropeState.moving then
			ropeState.length = math.max(ropeState.length, span)
		end
		if ropeState.placed then
			ropeState.length = math.min(ROPE_MAX, math.max(ropeState.length, span))
			ropeState.placed = false
		end
	end
	-- a taut rope: stiff spring with about critical damping, pulling only
	local tension = 0
	local stretch = span - ropeState.length
	if stretch > 0 and span > 0.001 then
		local unitX, unitY, unitZ = offsetX / span, offsetY / span, offsetZ / span
		local velocityX, velocityY, velocityZ = gripVelocity(ropeState)
		-- the stretch grows when the grip moves away from the anchor (or the anchor away from the
		-- grip) and when the drum winds in
		local stretchRate = -(
				(velocityX - ropeState.anchorVelocityX) * unitX
				+ (velocityY - ropeState.anchorVelocityY) * unitY
				+ (velocityZ - ropeState.anchorVelocityZ) * unitZ
			) - ropeState.drum
		local stiffness = weight
			/ (strap and STRAP_STRETCH or math.max(ROPE_STRETCH_MIN, ROPE_STRAIN * ropeState.length))
		stiffness = math.min(stiffness, STABLE_K * ropeState.gripMass / (seconds * seconds))
		local damping = math.min(
			ROPE_DAMPING * 2 * math.sqrt(stiffness * ropeState.vehicleMass),
			STABLE_C * ropeState.gripMass / seconds
		)
		tension = math.max(0, stiffness * stretch + damping * stretchRate)
		for _, entry in ipairs(ropeState.nodes) do
			local force = tension * entry.mass / ropeState.gripMass
			if perFrame then
				obj:applyForceVectorTime(entry.nodeId, vec3(unitX * force, unitY * force, unitZ * force), seconds)
			else
				obj:applyForceVector(entry.nodeId, vec3(unitX * force, unitY * force, unitZ * force))
			end
		end
		-- the same pull, the other way, on the anchor
		ropeState.pullX, ropeState.pullY, ropeState.pullZ =
			ropeState.pullX - unitX * tension * seconds,
			ropeState.pullY - unitY * tension * seconds,
			ropeState.pullZ - unitZ * tension * seconds
	end
	ropeState.tension = tension
	ropeState.peak = math.max(ropeState.peak, tension)
	ropeState.tensionSum, ropeState.tensionTime =
		ropeState.tensionSum + tension * seconds, ropeState.tensionTime + seconds
	ropeState.tensionFiltered = ropeState.tensionFiltered
		+ (tension - ropeState.tensionFiltered) * math.min(1, seconds / BREAK_FILTER)
	if ropeState.tensionFiltered > ROPE_BREAK * weight then
		lose(ropeId, LOST_SNAPPED)
	end
end

--== Anchor on a vehicle: this vehicle holds the other end of a rope ===============
-- This vehicle can hold the other end of several ropes (a tow rope, straps), each under its rope
-- id. Nothing hooks on by itself: the player hooks it on with a button, and the GE side asks
-- first where it would go.
--   anchorNear(ropeId, x, y, z)
--               a rope's loose end (the remote: Tow app, Straps app) is near this vehicle (a few
--               times per second). Answers onAnchorNear(id, ropeId, "nodeId,nodeId,...", nodeId,
--               isHitch): its tow hitches within TARGET_RANGE m (shown as rings), and the hook point
--               – a tow hitch within HITCH_SNAP m (a coupler node whose tag names a hitch, fifth
--               wheel or gooseneck), otherwise the nearest sturdy node within NODE_SNAP m (any node
--               if no sturdy one is in reach); nodeId -1 = none
--   anchorHook(ropeId, nodeId)
--               hook rope `ropeId` on at node `nodeId` -> onAnchorNode(id, ropeId, nodeId, isHitch)
--   anchorPull(ropeId, pullX, pullY, pullZ)
--               the rope's pull on this vehicle (N, from the roped vehicle, every frame), spread
--               over the nodes around the anchor node by their mass like the grip; it stops by
--               itself ANCHOR_PULL_KEEP s after the last message
--   anchorRelease(ropeId)
--               no more rope `ropeId` on this vehicle
-- For "Strap down" (Straps app):
--   strapCorners(requestId)
--               this vehicle is the load: four sturdy, low nodes at the corners of its body
--               -> careerConvoy_straps.onStrapCorners(id, requestId, "nodeId,x,y,z;...")
--   hookBelow(requestId, "x,y,z;...")
--               this vehicle may carry the load: for each corner its best hook point below it
--               within STRAP_REACH m -> onHookBelow(id, requestId, "corner,nodeId,distance;...")

local ANCHOR_PULL_KEEP = 0.25 -- s a pull message is applied without a new one
local HITCH_SNAP = 0.7 -- m: a tow hitch this close is the hook point
local NODE_SNAP = 0.5 -- m: otherwise a node this close
local TARGET_RANGE = 6 -- m: tow hitches this close to the anchor are reported for the rings
local HITCH_TAGS = { "hitch", "fifthwheel", "gooseneck" }
local STRAP_REACH = 2.5 -- m: a strap's carrier end at most this far from its corner
local STRAP_ABOVE = 0.2 -- m: a carrier end at most this much higher than its corner

local anchors = {} -- ropeId -> {node, nodes = {{nodeId, mass}}, mass, forceX, forceY, forceZ, age}

local function isHitch(node)
	local tag = node.couplerTag or node.tag
	if type(tag) ~= "string" then
		return false
	end
	tag = tag:lower()
	for _, hitchTag in ipairs(HITCH_TAGS) do
		if tag:find(hitchTag, 1, true) then
			return true
		end
	end
	return false
end

local function nodeWithId(nodeId)
	for _, node in pairs(allNodes()) do
		if type(node) == "table" and node.cid == nodeId then
			return node
		end
	end
	return nil
end

-- Rope `ropeId` goes onto this node: the nodes around it carry the pull (like the grip of the roped
-- vehicle). Reports onAnchorNode.
local function anchorAt(ropeId, nodeId, hitch)
	local center = obj:getAbsNodePosition(nodeId)
	local found = {}
	for _, node in pairs(allNodes()) do
		local id = type(node) == "table" and node.cid
		if id then
			local nodeMass = tonumber(obj:getNodeMass(id)) or 0
			if nodeMass > 0 then
				table.insert(
					found,
					{ nodeId = id, mass = nodeMass, distance = distance(obj:getAbsNodePosition(id), center) }
				)
			end
		end
	end
	table.sort(found, function(first, second)
		return first.distance < second.distance
	end)
	local nodes, mass = {}, 0
	for rank, entry in ipairs(found) do
		if rank > GRIP_MAX_NODES or (rank > GRIP_MIN_NODES and entry.distance > GRIP_RADIUS) then
			break
		end
		table.insert(nodes, entry)
		mass = mass + entry.mass
	end
	if mass <= 0 then
		return false
	end
	anchors[ropeId] =
		{ node = nodeId, nodes = nodes, mass = mass, forceX = 0, forceY = 0, forceZ = 0, age = ANCHOR_PULL_KEEP }
	switchOnPhysicsStep("anchor")
	reportToGE("onAnchorNode", "%d, %d, %d", ropeId, nodeId, hitch and 1 or 0)
	return true
end

-- The best hook point near `point`: a tow hitch within HITCH_SNAP, otherwise the nearest sturdy node
-- within NODE_SNAP (any node if none is sturdy). Also the hitches within TARGET_RANGE.
-- Returns nodeId or nil, isHitch, targets.
local function hookPointNear(point)
	local minMass = sturdyMass()
	local targets, bestHitch, bestSturdy, bestAny = {}, nil, nil, nil
	for _, node in pairs(allNodes()) do
		local nodeId = type(node) == "table" and node.cid
		if nodeId then
			local nodeDistance = distance(obj:getAbsNodePosition(nodeId), point)
			if isHitch(node) then
				if nodeDistance <= TARGET_RANGE then
					table.insert(targets, tostring(nodeId))
				end
				if nodeDistance <= HITCH_SNAP and (not bestHitch or nodeDistance < bestHitch.distance) then
					bestHitch = { nodeId = nodeId, distance = nodeDistance }
				end
			elseif nodeDistance <= NODE_SNAP then
				if not bestAny or nodeDistance < bestAny.distance then
					bestAny = { nodeId = nodeId, distance = nodeDistance }
				end
				if
					(tonumber(obj:getNodeMass(nodeId)) or 0) >= minMass
					and (not bestSturdy or nodeDistance < bestSturdy.distance)
				then
					bestSturdy = { nodeId = nodeId, distance = nodeDistance }
				end
			end
		end
	end
	if bestHitch then
		return bestHitch.nodeId, true, targets
	end
	local best = bestSturdy or bestAny
	return best and best.nodeId or nil, false, targets
end

--- A rope's loose end is at endX/endY/endZ: report the tow hitches near it and where it would hook on.
function careerConvoyRope.anchorNear(ropeId, endX, endY, endZ)
	local nodeId, hitch, targets =
		hookPointNear({ x = tonumber(endX) or 0, y = tonumber(endY) or 0, z = tonumber(endZ) or 0 })
	reportToGE("onAnchorNear", "%d, %q, %d, %d", ropeId, table.concat(targets, ","), nodeId or -1, hitch and 1 or 0)
end

--- Hooks rope `ropeId` on at node `nodeId` (the hook point the GE side was told).
function careerConvoyRope.anchorHook(ropeId, nodeId)
	local node = nodeWithId(tonumber(nodeId))
	if not node then
		return false
	end
	return anchorAt(ropeId, node.cid, isHitch(node))
end

function careerConvoyRope.anchorPull(ropeId, pullX, pullY, pullZ)
	local anchor = anchors[ropeId]
	if not anchor then
		return
	end
	anchor.forceX, anchor.forceY, anchor.forceZ = tonumber(pullX) or 0, tonumber(pullY) or 0, tonumber(pullZ) or 0
	anchor.age = 0
end

function careerConvoyRope.anchorRelease(ropeId)
	anchors[ropeId] = nil
end

local function anchorStep(seconds, perFrame)
	for _, anchor in pairs(anchors) do
		if anchor.age < ANCHOR_PULL_KEEP then
			for _, entry in ipairs(anchor.nodes) do
				local share = entry.mass / anchor.mass
				local force = vec3(anchor.forceX * share, anchor.forceY * share, anchor.forceZ * share)
				if perFrame then
					obj:applyForceVectorTime(entry.nodeId, force, seconds)
				else
					obj:applyForceVector(entry.nodeId, force)
				end
			end
		end
	end
end

-- The vehicle's axes from its reference nodes (forward, left, up; unit vectors), or nil.
local function axes()
	local references = referenceNodes()
	if not (references and references.ref and references.back and references.left) then
		return nil
	end
	local origin, back, leftPoint =
		obj:getAbsNodePosition(references.ref),
		obj:getAbsNodePosition(references.back),
		obj:getAbsNodePosition(references.left)
	local function unit(vectorX, vectorY, vectorZ)
		local length = math.sqrt(vectorX * vectorX + vectorY * vectorY + vectorZ * vectorZ)
		if length < 1e-6 then
			return nil
		end
		return { x = vectorX / length, y = vectorY / length, z = vectorZ / length }
	end
	local forward = unit(origin.x - back.x, origin.y - back.y, origin.z - back.z)
	local left = unit(leftPoint.x - origin.x, leftPoint.y - origin.y, leftPoint.z - origin.z)
	if not (forward and left) then
		return nil
	end
	local up = unit(
		forward.y * left.z - forward.z * left.y,
		forward.z * left.x - forward.x * left.z,
		forward.x * left.y - forward.y * left.x
	)
	if not up then
		return nil
	end
	return forward, left, up, origin
end

--- This vehicle is the load: four corners for straps (front left, front right, back left, back
--- right) – sturdy nodes in the lower half of the body, as far out at each corner as possible.
function careerConvoyRope.strapCorners(requestId)
	local forward, left, up, origin = axes()
	local list = {}
	if forward then
		local minMass = sturdyMass()
		local points, lowest, highest = {}, math.huge, -math.huge
		for _, node in pairs(allNodes()) do
			local nodeId = type(node) == "table" and node.cid
			if nodeId and (tonumber(obj:getNodeMass(nodeId)) or 0) >= minMass then
				local position = obj:getAbsNodePosition(nodeId)
				local relativeX, relativeY, relativeZ =
					position.x - origin.x, position.y - origin.y, position.z - origin.z
				local height = relativeX * up.x + relativeY * up.y + relativeZ * up.z
				table.insert(points, {
					nodeId = nodeId,
					position = position,
					f = relativeX * forward.x + relativeY * forward.y + relativeZ * forward.z,
					l = relativeX * left.x + relativeY * left.y + relativeZ * left.z,
					h = height,
				})
				lowest, highest = math.min(lowest, height), math.max(highest, height)
			end
		end
		local lowHalf = lowest + 0.5 * (highest - lowest)
		for _, corner in ipairs({ { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } }) do
			local best, bestScore = nil, -math.huge
			for _, candidate in ipairs(points) do
				if candidate.h <= lowHalf then
					local score = corner[1] * candidate.f + corner[2] * candidate.l
					if score > bestScore then
						best, bestScore = candidate, score
					end
				end
			end
			if best then
				table.insert(
					list,
					string.format("%d,%.3f,%.3f,%.3f", best.nodeId, best.position.x, best.position.y, best.position.z)
				)
			end
		end
	end
	reportToStraps("onStrapCorners", "%d, %q", tonumber(requestId) or 0, table.concat(list, ";"))
end

--- This vehicle may carry the load: for each corner (x,y,z;...) the nearest sturdy node below it
--- (at most STRAP_ABOVE higher) within STRAP_REACH m. Reports onHookBelow(id, requestId,
--- "corner,nodeId,distance;...").
function careerConvoyRope.hookBelow(requestId, corners)
	local minMass = sturdyMass()
	local out, cornerIndex = {}, 0
	for cornerX, cornerY, cornerZ in tostring(corners or ""):gmatch("([-%d%.]+),([-%d%.]+),([-%d%.]+)") do
		cornerIndex = cornerIndex + 1
		local corner = { x = tonumber(cornerX), y = tonumber(cornerY), z = tonumber(cornerZ) }
		local best = nil
		for _, node in pairs(allNodes()) do
			local nodeId = type(node) == "table" and node.cid
			if nodeId and (tonumber(obj:getNodeMass(nodeId)) or 0) >= minMass then
				local position = obj:getAbsNodePosition(nodeId)
				local nodeDistance = distance(position, corner)
				if
					position.z <= corner.z + STRAP_ABOVE
					and nodeDistance <= STRAP_REACH
					and (not best or nodeDistance < best.distance)
				then
					best = { nodeId = nodeId, distance = nodeDistance }
				end
			end
		end
		if best then
			table.insert(out, string.format("%d,%d,%.3f", cornerIndex, best.nodeId, best.distance))
		end
	end
	reportToStraps("onHookBelow", "%d, %q", tonumber(requestId) or 0, table.concat(out, ";"))
end

-- Once per frame for one rope: the checks (teleported, torn off), the rope without the physics
-- step, the pull for the anchor vehicle and the report to the GE side.
local function ropeFrame(ropeId, ropeState, seconds)
	local tieAt = obj:getAbsNodePosition(ropeState.tie)
	local tieX, tieY, tieZ = tieAt.x, tieAt.y, tieAt.z
	-- jumped further than its speed explains: moved by the game (teleport), not by the rope
	local last = ropeState.last
	if last then
		local velocityX, velocityY, velocityZ = gripVelocity(ropeState)
		local jumpX, jumpY, jumpZ =
			tieX - last.x - velocityX * seconds,
			tieY - last.y - velocityY * seconds,
			tieZ - last.z - velocityZ * seconds
		if jumpX * jumpX + jumpY * jumpY + jumpZ * jumpZ > TIE_JUMP * TIE_JUMP then
			lose(ropeId, LOST_JUMP)
			return
		end
	end
	ropeState.last = { x = tieX, y = tieY, z = tieZ }
	if
		ropeState.referenceNode
		and ropeState.referenceDistance
		and math.abs(distance(tieAt, obj:getAbsNodePosition(ropeState.referenceNode)) - ropeState.referenceDistance)
			> TIE_TEAR
	then
		lose(ropeId, LOST_TORN)
		return
	end
	if not physicsStep then
		ropeStep(ropeId, ropeState, math.min(seconds, ROPE_MAX_DT), true)
		if not ropes[ropeId] then
			return
		end
	end
	-- what this frame's steps pulled on average
	local weight = ropeState.vehicleMass * GRAVITY
	local tension = ropeState.tensionTime > 0 and ropeState.tensionSum / ropeState.tensionTime or ropeState.tension
	if ropeState.onVehicle and ropeState.tensionTime > 0 then
		local pullTime = ropeState.tensionTime
		reportToGE(
			"onRopePull",
			"%d, %.1f, %.1f, %.1f",
			ropeId,
			ropeState.pullX / pullTime,
			ropeState.pullY / pullTime,
			ropeState.pullZ / pullTime
		)
	end
	ropeState.tensionSum, ropeState.tensionTime = 0, 0
	ropeState.pullX, ropeState.pullY, ropeState.pullZ = 0, 0, 0
	-- slack or taut, with a margin in between so the display doesn't flicker
	if ropeState.slack then
		ropeState.slack = tension <= TAUT_ABOVE * weight
	else
		ropeState.slack = tension < SLACK_BELOW * weight
	end
	-- strain: how hard the winch works while it hauls in, share of its pull limit (1 = the motor's
	-- limit), smoothed for the display; 0 otherwise (stopped it is locked, paying out it gives way)
	local pull = weight * ropeState.strength / 100
	local working = ropeState.winch == 1 and math.min(1, tension / pull) or 0
	ropeState.strain = ropeState.strain + (working - ropeState.strain) * math.min(1, seconds * 6)
	ropeState.since = ropeState.since + seconds
	if ropeState.since >= REPORT_EVERY then
		ropeState.since = 0
		-- the rope's load: its highest pull since the last report, share of its breaking load (a short
		-- jolt shows up too). Before the first step (no length yet, or a strap not hooked on yet) it
		-- reports too, so the GE side knows the vehicle is there
		local ropeLoad = ropeState.peak / (ROPE_BREAK * weight)
		ropeState.peak = 0
		reportToGE(
			"onRopeState",
			"%d, %.3f, %.3f, %.3f, %.2f, %d, %.2f, %.3f",
			ropeId,
			tieX,
			tieY,
			tieZ,
			ropeState.strain,
			ropeState.slack and 1 or 0,
			ropeState.length or 0,
			ropeLoad
		)
	end
end

--== Hooks =====================================================================

-- the vehicle was reset (R, recovery, a new config): no rope must pull it back
function careerConvoyRope.onReset()
	for ropeId in pairs(ropes) do
		lose(ropeId, LOST_RESET)
	end
end

function careerConvoyRope.onPhysicsStep(seconds)
	if not (physicsStep and (next(ropes) or next(anchors)) and seconds and seconds > 0) then
		return
	end
	local ok, errorMessage = pcall(function()
		for ropeId, ropeState in pairs(ropes) do
			ropeStep(ropeId, ropeState, seconds, false)
		end
		anchorStep(seconds, false)
	end)
	if not ok then
		-- never take the vehicle down: log it once, the ropes go on once per frame
		physicsStep = false
		log(
			"E",
			"careerConvoy.rope",
			"rope at the physics rate failed, going on once per frame: " .. tostring(errorMessage)
		)
	end
end

function careerConvoyRope.updateGFX(seconds)
	if not seconds or seconds <= 0 then
		return
	end
	if next(anchors) then
		if not physicsStep then
			anchorStep(math.min(seconds, ROPE_MAX_DT), true)
		end
		for _, anchor in pairs(anchors) do
			anchor.age = anchor.age + seconds
		end
	end
	for ropeId, ropeState in pairs(ropes) do
		ropeFrame(ropeId, ropeState, seconds)
	end
end

return careerConvoyRope
