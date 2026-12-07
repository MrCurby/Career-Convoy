-- Career-Convoy :: vehicle Lua (runs in every vehicle)
--
-- Called from the GE side via queueLuaCommand:
--   setGhost(enabled)              collisions with this vehicle on/off (vehicles.lua; ghost mode
--                                  for other players' cars / players on foot)
--   setAiTuning(gap, sightFactor)  traffic AI reacts earlier to obstacles (traffic.lua)
--   ropeTieRay / ropeTieNearest / ropeTieNode / ropeUpdate / ropeRelease / tieProbe
--                                  ropes and straps from this vehicle (rope.lua), see "Ropes" below
--   anchorNear / anchorHook / anchorPull / anchorRelease / strapCorners / hookBelow
--                                  this vehicle holds the other end of a rope or strap, see
--                                  "Anchor on a vehicle" below
--   jobBreakDown / jobReportDamage the broken-down vehicle of a towing job (jobs.lua), see
--                                  "Towing jobs" below
--
-- AI tuning: two values inside the game's lua/vehicle/ai.lua that have no official setter.
--   ego.race_time_gap      safety gap in seconds that the AI keeps to a vehicle on its path
--                          (game: 0.3 s). Larger = starts braking earlier, keeps more distance.
--   traffic.Rfl_fun(speed) how far ahead (meters) the AI checks its path for other vehicles
--                          (game: (speed + 10) * 3, clamped to 60..200 m). Larger factor = sees
--                          obstacles earlier.
-- Both live in local tables of ai.lua. They are found through the upvalues of the functions
-- in the `ai` module (Lua debug library), never by editing game files. If they can't be found
-- (a game update renamed them, or the debug library is unavailable), nothing is changed and
-- one line is logged. A value of 0 restores the game's own value.

local careerConvoyVehicle = {}

local SEARCH_DEPTH = 4

function careerConvoyVehicle.setGhost(enabled)
	obj:setGhostEnabled(enabled and true or false)
end

--== Finding the AI tables =====================================================

-- Walks the upvalues of all functions in the ai module (and of functions found there) and
-- returns the `ego` and `traffic` tables, or nil for the ones that weren't found.
local function findAiTables(aiModule)
	if type(debug) ~= "table" or type(debug.getupvalue) ~= "function" then
		return nil, nil
	end
	local ego, traffic
	local visited = {}
	local queue = {}
	for _, candidate in pairs(aiModule) do
		if type(candidate) == "function" and not visited[candidate] then
			visited[candidate] = true
			table.insert(queue, { candidate, 1 })
		end
	end
	local head = 1
	while head <= #queue and not (ego and traffic) do
		local candidate, depth = queue[head][1], queue[head][2]
		head = head + 1
		local upvalueIndex = 1
		while true do
			local ok, name, value = pcall(debug.getupvalue, candidate, upvalueIndex)
			if not ok or name == nil then
				break
			end
			if name == "ego" and type(value) == "table" and type(value.race_time_gap) == "number" then
				ego = value
			elseif name == "traffic" and type(value) == "table" and type(value.Rfl_fun) == "function" then
				traffic = value
			elseif type(value) == "function" and not visited[value] and depth < SEARCH_DEPTH then
				visited[value] = true
				table.insert(queue, { value, depth + 1 })
			end
			upvalueIndex = upvalueIndex + 1
		end
	end
	return ego, traffic
end
careerConvoyVehicle.findAiTables = findAiTables

--== Applying the values =======================================================

local original = nil -- {gap, sight} = the game's values, remembered on first use
local warned = false

local function sightFunction(factor)
	local maxRange = math.max(200, math.min(300, 60 * factor))
	return function(speed)
		return math.max(60, math.min(maxRange, ((tonumber(speed) or 0) + 10) * factor))
	end
end

--- gap: safety gap in seconds (0 = game value). sightFactor: range factor (0 = game value).
--- Returns true if the AI tables were found.
function careerConvoyVehicle.setAiTuning(gap, sightFactor)
	if type(ai) ~= "table" then
		return false
	end
	local ego, traffic = findAiTables(ai)
	if not ego or not traffic then
		if not warned then
			warned = true
			log("W", "careerConvoy.ai", "AI tuning not applied: ai.lua internals not found (game update?)")
		end
		return false
	end
	gap, sightFactor = tonumber(gap) or 0, tonumber(sightFactor) or 0
	if not original then
		original = { gap = ego.race_time_gap, sight = traffic.Rfl_fun }
		-- once per vehicle, so an in-game test can confirm it in beamng.log
		-- (pcall: only a log line, it must never stop the tuning itself)
		pcall(function()
			log(
				"I",
				"careerConvoy.ai",
				string.format(
					"AI tuning active: safety gap %.2f s -> %.2f s, sight range at 100 km/h %d m -> %d m",
					original.gap,
					gap > 0 and gap or original.gap,
					math.floor(original.sight(27.8) + 0.5),
					math.floor((sightFactor > 0 and sightFunction(sightFactor) or original.sight)(27.8) + 0.5)
				)
			)
		end)
	end
	ego.race_time_gap = gap > 0 and gap or original.gap
	traffic.Rfl_fun = sightFactor > 0 and sightFunction(sightFactor) or original.sight
	return true
end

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
--     (onRopePull) – the GE side hands it on, so the other vehicle feels the load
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

local ropes = {} -- rid -> {kind, nodes = {{cid, m}}, velNodes = {{cid, w}}, tie (cid), ref (cid),
--  refDist, gripMass, vehMass, ax, ay, az (anchor; nil for a strap until it is
--  hooked on), placed (it jumped: pay out to it), onVehicle (the anchor is on a
--  vehicle), avx, avy, avz (the anchor's speed), pullX, pullY, pullZ (force on the
--  anchor, summed over the frame's steps), length, drum (m/s the rope runs out,
--  < 0 = in), winch, moving, speed, strength, tension (last step), peak (highest
--  since the last report), tensionF (averaged for snapping), tensionSum,
--  tensionTime (since the last frame), strain, slack, since,
--  last = {x, y, z} (tie node one frame ago)}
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
			table.insert(
				found,
				{ cid = nodeId, m = nodeMass, d2 = offsetX * offsetX + offsetY * offsetY + offsetZ * offsetZ }
			)
		end
	end
	table.sort(found, function(first, second)
		return first.d2 < second.d2
	end)
	local nodes, gripMass = {}, 0
	for rank, entry in ipairs(found) do
		if rank > GRIP_MAX_NODES or (rank > GRIP_MIN_NODES and entry.d2 > GRIP_RADIUS * GRIP_RADIUS) then
			break
		end
		if entry.m > 0 then
			table.insert(nodes, entry)
			gripMass = gripMass + entry.m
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
		return first.m > second.m
	end)
	local velocityNodes, velocityMass = {}, 0
	for index = 1, math.min(VELOCITY_NODES, #heavy) do
		velocityMass = velocityMass + heavy[index].m
	end
	for index = 1, math.min(VELOCITY_NODES, #heavy) do
		table.insert(velocityNodes, { cid = heavy[index].cid, w = heavy[index].m / velocityMass })
	end
	local tieNode, referenceId = nodes[1].cid, referenceNode()
	local strap = tonumber(kind) == KIND_STRAP
	ropes[ropeId] = {
		kind = strap and KIND_STRAP or KIND_TOW,
		nodes = nodes,
		velNodes = velocityNodes,
		tie = tieNode,
		ref = referenceId,
		gripMass = gripMass,
		vehMass = vehicleMass,
		-- a tow rope's anchor starts at the grip; a strap has none until it is hooked on
		ax = not strap and atX or nil,
		ay = not strap and atY or nil,
		az = not strap and atZ or nil,
		refDist = referenceId and distance(obj:getAbsNodePosition(tieNode), obj:getAbsNodePosition(referenceId)) or nil,
		length = nil,
		drum = 0,
		winch = 0,
		moving = false,
		slack = true,
		speed = tonumber(speed) or 1,
		strength = tonumber(strength) or 60,
		tension = 0,
		tensionF = 0,
		tensionSum = 0,
		tensionTime = 0,
		strain = 0,
		peak = 0,
		avx = 0,
		avy = 0,
		avz = 0,
		pullX = 0,
		pullY = 0,
		pullZ = 0,
		since = REPORT_EVERY,
	}
	switchOnPhysicsStep("rope")
	return true
end
careerConvoyVehicle.ropeTie = tie

-- The node closest to a ray (camera position + direction): {cid, t, x, y, z} or nil.
-- t = distance along the ray.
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
				if not best or miss < best.miss - 0.01 or (miss < best.miss + 0.01 and along < best.t) then
					best = { cid = nodeId, t = along, miss = miss, x = position.x, y = position.y, z = position.z }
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
function careerConvoyVehicle.ropeTieRay(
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
	reportTied(ropeId, hit.t)
	return true
end

--- Ties rope `ropeId` at the node closest to a point (the player's camera) – for the Tow app's
--- vehicle list. Reports onRopeTied like ropeTieRay.
function careerConvoyVehicle.ropeTieNearest(ropeId, kind, pointX, pointY, pointZ, speed, strength)
	local best = nil
	for _, node in pairs(allNodes()) do
		local nodeId = type(node) == "table" and node.cid
		if nodeId then
			local position = obj:getAbsNodePosition(nodeId)
			local offsetX, offsetY, offsetZ = position.x - pointX, position.y - pointY, position.z - pointZ
			local squaredDistance = offsetX * offsetX + offsetY * offsetY + offsetZ * offsetZ
			if not best or squaredDistance < best.d2 then
				best = { d2 = squaredDistance, x = position.x, y = position.y, z = position.z }
			end
		end
	end
	if not best or not tie(ropeId, kind, best.x, best.y, best.z, speed, strength) then
		lose(ropeId, LOST_NO_GRIP)
		return false
	end
	reportTied(ropeId, math.sqrt(best.d2))
	return true
end

--- Ties rope `ropeId` at node `nodeId` (one of the corners from strapCorners). Reports onRopeTied.
function careerConvoyVehicle.ropeTieNode(ropeId, kind, nodeId)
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
function careerConvoyVehicle.tieProbe(cameraX, cameraY, cameraZ, directionX, directionY, directionZ, maxDistance)
	local hit = nodeOnRay(cameraX, cameraY, cameraZ, directionX, directionY, directionZ, tonumber(maxDistance) or 120)
	if hit then
		reportToGE("onTieProbe", "%.3f, %.3f, %.3f", hit.x, hit.y, hit.z)
	end
end

--- Rope state from the GE side: anchor point, winch (1 haul in, 0 stop, -1 pay out), anchor being
--- moved, settings; onVehicle = 1: the anchor sits on a vehicle and moves at anchorVelocityX/Y/Z m/s.
function careerConvoyVehicle.ropeUpdate(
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
	if not ropeState.onVehicle and ropeState.ax then
		local jump =
			math.sqrt((anchorX - ropeState.ax) ^ 2 + (anchorY - ropeState.ay) ^ 2 + (anchorZ - ropeState.az) ^ 2)
		if jump > ANCHOR_JUMP then
			ropeState.placed = true
		end
	end
	ropeState.ax, ropeState.ay, ropeState.az = anchorX, anchorY, anchorZ
	if ropeState.onVehicle then
		ropeState.avx, ropeState.avy, ropeState.avz =
			tonumber(anchorVelocityX) or 0, tonumber(anchorVelocityY) or 0, tonumber(anchorVelocityZ) or 0
	else
		ropeState.avx, ropeState.avy, ropeState.avz = 0, 0, 0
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

function careerConvoyVehicle.ropeRelease(ropeId)
	ropes[ropeId] = nil
end

function careerConvoyVehicle.ropeInfo(ropeId)
	return ropes[ropeId]
end

-- the vehicle was reset (R, recovery, a new config): no rope must pull it back
-- forward declaration: the towing jobs section below fills it in
local jobAfterReset

-- the vehicle was reset (R, recovery, a new config): no rope must pull it back; a broken-down
-- car of a towing job turns its hazard lights on again
function careerConvoyVehicle.onReset()
	for ropeId in pairs(ropes) do
		lose(ropeId, LOST_RESET)
	end
	jobAfterReset()
end

-- the grip's speed (mass-weighted over its heaviest nodes)
local function gripVelocity(ropeState)
	local velocityX, velocityY, velocityZ = 0, 0, 0
	for _, entry in ipairs(ropeState.velNodes) do
		local vel = obj:getNodeVelocityVector(entry.cid)
		velocityX, velocityY, velocityZ =
			velocityX + vel.x * entry.w, velocityY + vel.y * entry.w, velocityZ + vel.z * entry.w
	end
	return velocityX, velocityY, velocityZ
end

-- One step of a rope: the winch changes the rope's length, a taut rope pulls the grip towards
-- the anchor. perFrame: forces for the whole frame (no physics step).
local function ropeStep(ropeId, ropeState, seconds, perFrame)
	if not ropeState.ax then
		return
	end -- a strap that isn't hooked on yet
	-- an anchor on a vehicle moves on at its speed until the next message
	ropeState.ax, ropeState.ay, ropeState.az =
		ropeState.ax + ropeState.avx * seconds,
		ropeState.ay + ropeState.avy * seconds,
		ropeState.az + ropeState.avz * seconds
	local tieAt = obj:getAbsNodePosition(ropeState.tie)
	local offsetX, offsetY, offsetZ = ropeState.ax - tieAt.x, ropeState.ay - tieAt.y, ropeState.az - tieAt.z
	local span = math.sqrt(offsetX * offsetX + offsetY * offsetY + offsetZ * offsetZ)
	local strap = ropeState.kind == KIND_STRAP
	-- a strap is pulled tight once, when it is hooked on
	if not ropeState.length then
		ropeState.length = strap and math.max(STRAP_MIN, span - STRAP_PRELOAD) or span
	end
	local weight = ropeState.vehMass * GRAVITY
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
				(velocityX - ropeState.avx) * unitX
				+ (velocityY - ropeState.avy) * unitY
				+ (velocityZ - ropeState.avz) * unitZ
			) - ropeState.drum
		local stiffness = weight
			/ (strap and STRAP_STRETCH or math.max(ROPE_STRETCH_MIN, ROPE_STRAIN * ropeState.length))
		stiffness = math.min(stiffness, STABLE_K * ropeState.gripMass / (seconds * seconds))
		local damping = math.min(
			ROPE_DAMPING * 2 * math.sqrt(stiffness * ropeState.vehMass),
			STABLE_C * ropeState.gripMass / seconds
		)
		tension = math.max(0, stiffness * stretch + damping * stretchRate)
		for _, entry in ipairs(ropeState.nodes) do
			local force = tension * entry.m / ropeState.gripMass
			if perFrame then
				obj:applyForceVectorTime(entry.cid, vec3(unitX * force, unitY * force, unitZ * force), seconds)
			else
				obj:applyForceVector(entry.cid, vec3(unitX * force, unitY * force, unitZ * force))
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
	ropeState.tensionF = ropeState.tensionF + (tension - ropeState.tensionF) * math.min(1, seconds / BREAK_FILTER)
	if ropeState.tensionF > ROPE_BREAK * weight then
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

local anchors = {} -- rid -> {node, nodes = {{cid, m}}, mass, fx, fy, fz, age}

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
				table.insert(found, { cid = id, m = nodeMass, d = distance(obj:getAbsNodePosition(id), center) })
			end
		end
	end
	table.sort(found, function(first, second)
		return first.d < second.d
	end)
	local nodes, mass = {}, 0
	for rank, entry in ipairs(found) do
		if rank > GRIP_MAX_NODES or (rank > GRIP_MIN_NODES and entry.d > GRIP_RADIUS) then
			break
		end
		table.insert(nodes, entry)
		mass = mass + entry.m
	end
	if mass <= 0 then
		return false
	end
	anchors[ropeId] = { node = nodeId, nodes = nodes, mass = mass, fx = 0, fy = 0, fz = 0, age = ANCHOR_PULL_KEEP }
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
				if nodeDistance <= HITCH_SNAP and (not bestHitch or nodeDistance < bestHitch.d) then
					bestHitch = { cid = nodeId, d = nodeDistance }
				end
			elseif nodeDistance <= NODE_SNAP then
				if not bestAny or nodeDistance < bestAny.d then
					bestAny = { cid = nodeId, d = nodeDistance }
				end
				if
					(tonumber(obj:getNodeMass(nodeId)) or 0) >= minMass
					and (not bestSturdy or nodeDistance < bestSturdy.d)
				then
					bestSturdy = { cid = nodeId, d = nodeDistance }
				end
			end
		end
	end
	if bestHitch then
		return bestHitch.cid, true, targets
	end
	local best = bestSturdy or bestAny
	return best and best.cid or nil, false, targets
end

--- A rope's loose end is at endX/endY/endZ: report the tow hitches near it and where it would hook on.
function careerConvoyVehicle.anchorNear(ropeId, endX, endY, endZ)
	local nodeId, hitch, targets =
		hookPointNear({ x = tonumber(endX) or 0, y = tonumber(endY) or 0, z = tonumber(endZ) or 0 })
	reportToGE("onAnchorNear", "%d, %q, %d, %d", ropeId, table.concat(targets, ","), nodeId or -1, hitch and 1 or 0)
end

--- Hooks rope `ropeId` on at node `nodeId` (the hook point the GE side was told).
function careerConvoyVehicle.anchorHook(ropeId, nodeId)
	local node = nodeWithId(tonumber(nodeId))
	if not node then
		return false
	end
	return anchorAt(ropeId, node.cid, isHitch(node))
end

function careerConvoyVehicle.anchorPull(ropeId, pullX, pullY, pullZ)
	local anchor = anchors[ropeId]
	if not anchor then
		return
	end
	anchor.fx, anchor.fy, anchor.fz = tonumber(pullX) or 0, tonumber(pullY) or 0, tonumber(pullZ) or 0
	anchor.age = 0
end

function careerConvoyVehicle.anchorRelease(ropeId)
	anchors[ropeId] = nil
end

function careerConvoyVehicle.anchorInfo(ropeId)
	return anchors[ropeId]
end

local function anchorStep(seconds, perFrame)
	for _, anchor in pairs(anchors) do
		if anchor.age < ANCHOR_PULL_KEEP then
			for _, entry in ipairs(anchor.nodes) do
				local share = entry.m / anchor.mass
				local force = vec3(anchor.fx * share, anchor.fy * share, anchor.fz * share)
				if perFrame then
					obj:applyForceVectorTime(entry.cid, force, seconds)
				else
					obj:applyForceVector(entry.cid, force)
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
function careerConvoyVehicle.strapCorners(requestId)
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
					cid = nodeId,
					p = position,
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
				table.insert(list, string.format("%d,%.3f,%.3f,%.3f", best.cid, best.p.x, best.p.y, best.p.z))
			end
		end
	end
	reportToStraps("onStrapCorners", "%d, %q", tonumber(requestId) or 0, table.concat(list, ";"))
end

--- This vehicle may carry the load: for each corner (x,y,z;...) the nearest sturdy node below it
--- (at most STRAP_ABOVE higher) within STRAP_REACH m. Reports onHookBelow(id, requestId,
--- "corner,nodeId,distance;...").
function careerConvoyVehicle.hookBelow(requestId, corners)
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
					and (not best or nodeDistance < best.d)
				then
					best = { cid = nodeId, d = nodeDistance }
				end
			end
		end
		if best then
			table.insert(out, string.format("%d,%d,%.3f", cornerIndex, best.cid, best.d))
		end
	end
	reportToStraps("onHookBelow", "%d, %q", tonumber(requestId) or 0, table.concat(out, ";"))
end

--== Towing jobs: the broken-down vehicle ========================================
-- jobBreakDown(flatTire, faults): neutral, parking brake on (so it doesn't roll away; the player
-- can release it to tow or roll it), ignition on and hazard lights on, optionally a flat tire,
-- and what `faults` says is broken ({engine = true, ...}):
--   engine      engines off and disabled (they don't start again; a crash always has this one)
--   clutch      the clutch no longer grips (CLUTCH_GRIP of its torque); a car without a friction
--               clutch (automatic, DCT) gets a broken gearbox instead
--   gearbox     the gearboxes break (the game's own break: no gear drives any more)
--   radiator    the radiator leaks its coolant (RADIATOR_DAMAGE, the game's radiator damage) and
--               steams: the game lets a broken radiator steam while the coolant is hot (heavy above
--               95 degrees C), so the engine is kept at STEAM_TEMP at least until the player is
--               there (jobCoolDown); then it cools down on its own and the steam fades. All of the
--               engine, not just the coolant: the coolant passes its heat on to the block within seconds
--   oilpan      the oil pan leaks its oil (OILPAN_DAMAGE, the game's oil pan damage); driving it
--               without oil ruins the engine
--   windshield  the windshield breaks
--   taillights  the tail lights break
-- Reports careerConvoy_towJobs.onJobBrokenDown(id, damage) with the damage so far (beamstate.damage),
-- so the job can tell new damage at the drop-off (jobReportDamage -> onJobDamage). Every step is
-- optional: a vehicle without one of them breaks down without it.
-- Ignition and hazard lights: with the ignition off (level 0) the game clears the hazard lights
-- every frame, and it can set the ignition back on its own right after a spawn or a reset. So for
-- HAZARD_HOLD s after the breakdown (and after every reset) the car turns the ignition back to
-- level 2 (on, the engine doesn't start) and the hazard lights back on whenever they went off.

-- the deform groups a fault breaks, by parts of their names
local FAULT_PARTS = { windshield = { "windshield" }, taillights = { "tailgatelight", "taillight" } }
local CLUTCH_GRIP = 0.02 -- share of its torque a broken clutch still passes on
local RADIATOR_DAMAGE = 0.05 -- the game's radiator damage: it leaks above 0.015, steams more the higher
local STEAM_TEMP = 100 -- degrees C an engine with a broken radiator is kept at least
local ENGINE_TEMPS = { "coolantTemperature", "engineBlockTemperature", "cylinderWallTemperature", "oilTemperature" }
local OILPAN_DAMAGE = 0.01 -- the game's oil pan damage: about 0.1 kg of oil a second

local HAZARD_HOLD = 10 -- s the ignition and hazard lights are kept on

local jobCar = false -- this vehicle broke down for a towing job
local hazardHold = 0 -- s left to keep the ignition and hazard lights on
local hotEngines = {} -- the thermals of engines with a broken radiator (kept at STEAM_TEMP)

local function damageNow()
	return tonumber(beamstate and beamstate.damage) or 0
end

-- ignition on (level 2) if it is lower
local function ignitionOn()
	if (tonumber((electrics.values or {}).ignitionLevel) or 0) < 2 then
		electrics.setIgnitionLevel(2)
	end
end

-- the hazard lights are set again only once they are known to be off (setting them again
-- restarts the blinking)
local function keepHazards(seconds)
	if hazardHold <= 0 then
		return
	end
	hazardHold = hazardHold - seconds
	pcall(function()
		ignitionOn()
		if electrics.values.hazard_enabled == 0 then
			electrics.set_warn_signal(true)
		end
	end)
end

-- warms every engine with a broken radiator up to STEAM_TEMP (never cools one down)
local function keepSteaming()
	for thermals in pairs(hotEngines) do
		for _, name in ipairs(ENGINE_TEMPS) do
			if (tonumber(thermals[name]) or STEAM_TEMP) < STEAM_TEMP then
				thermals[name] = STEAM_TEMP
			end
		end
	end
end

-- a reset repairs the radiator (the job breaks it again)
jobAfterReset = function()
	hotEngines = {}
	if jobCar then
		hazardHold = HAZARD_HOLD
	end
end

local function reportToJobs(functionName, value)
	if type(obj.queueGameEngineLua) ~= "function" then
		return
	end
	obj:queueGameEngineLua(
		string.format(
			"if careerConvoy_towJobs then careerConvoy_towJobs.%s(%d, %.1f) end",
			functionName,
			obj:getId(),
			value
		)
	)
end

-- Breaks every part whose deform group contains `name`; a vehicle without one keeps it whole.
local function breakPart(name)
	local replay = beamstate and type(beamstate.onBeamDeformed) == "function" and beamstate.onBeamDeformed
	local beams = type(v) == "table" and type(v.data) == "table" and type(v.data.beams) == "table" and v.data.beams
	if not (replay and beams) then
		return
	end
	for _, beam in pairs(beams) do
		if type(beam.deformGroup) == "string" and beam.deformGroup:find(name, 1, true) then
			pcall(replay, beam.cid, 1)
		end
	end
end

-- The powertrain devices `test` picks.
local function devicesWhere(test)
	local found = {}
	pcall(function()
		for _, device in pairs(powertrain.getDevices()) do
			if test(device) then
				table.insert(found, device)
			end
		end
	end)
	return found
end

local function isEngine(device)
	return device.type == "combustionEngine" or device.type == "electricMotor"
end

local function isClutch(device)
	return device.type == "frictionClutch"
end

local function isGearbox(device)
	return type(device.type) == "string" and device.type:find("Gearbox$") ~= nil
end

-- the cooling and oil of a combustion engine (none for an electric motor)
local function thermalsOf(device)
	return device.type == "combustionEngine" and type(device.thermals) == "table" and device.thermals or nil
end

-- shows the device as broken in the game's damage display
local function markBroken(device)
	pcall(function()
		damageTracker.setDamage("powertrain", device.name, true)
	end)
end

local function breakGearboxes()
	for _, device in ipairs(devicesWhere(isGearbox)) do
		if type(device.onBreak) == "function" and pcall(device.onBreak, device) then
			markBroken(device)
		end
	end
end

-- what each powertrain fault does
local POWERTRAIN_FAULTS = {
	engine = function()
		for _, device in ipairs(devicesWhere(isEngine)) do
			if type(device.disable) == "function" then
				pcall(device.disable, device)
			end
		end
	end,
	clutch = function()
		local clutches = devicesWhere(isClutch)
		if #clutches == 0 then
			breakGearboxes()
		end
		for _, device in ipairs(clutches) do
			device.damageLockTorqueCoef, device.clutchPermanentlyDamaged = CLUTCH_GRIP, true
			markBroken(device)
		end
	end,
	gearbox = breakGearboxes,
	radiator = function()
		for _, device in ipairs(devicesWhere(thermalsOf)) do
			if pcall(device.thermals.applyDeformGroupDamageRadiator, RADIATOR_DAMAGE) then
				hotEngines[device.thermals] = true
			end
		end
	end,
	oilpan = function()
		for _, device in ipairs(devicesWhere(thermalsOf)) do
			pcall(device.thermals.applyDeformGroupDamageOilpan, OILPAN_DAMAGE)
		end
	end,
}

function careerConvoyVehicle.jobBreakDown(flatTire, faults)
	faults = type(faults) == "table" and faults or {}
	for kind, apply in pairs(POWERTRAIN_FAULTS) do
		if faults[kind] then
			apply()
		end
	end
	pcall(function()
		controller.mainController.shiftToGearIndex(0)
	end)
	pcall(function()
		input.event("parkingbrake", 1, FILTER_DIRECT)
	end)
	pcall(function()
		ignitionOn()
		electrics.set_warn_signal(true)
	end)
	jobCar, hazardHold = true, HAZARD_HOLD
	if flatTire then
		pcall(function()
			beamstate.deflateRandomTire()
		end)
	end
	for kind, parts in pairs(FAULT_PARTS) do
		if faults[kind] then
			for _, part in ipairs(parts) do
				breakPart(part)
			end
		end
	end
	reportToJobs("onJobBrokenDown", damageNow())
end

function careerConvoyVehicle.jobCoolDown()
	hotEngines = {}
end

function careerConvoyVehicle.jobReportDamage()
	reportToJobs("onJobDamage", damageNow())
end

function careerConvoyVehicle.onPhysicsStep(seconds)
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
		ropeState.ref
		and ropeState.refDist
		and math.abs(distance(tieAt, obj:getAbsNodePosition(ropeState.ref)) - ropeState.refDist) > TIE_TEAR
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
	local weight = ropeState.vehMass * GRAVITY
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

function careerConvoyVehicle.updateGFX(seconds)
	if not seconds or seconds <= 0 then
		return
	end
	keepHazards(seconds)
	keepSteaming()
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

return careerConvoyVehicle
