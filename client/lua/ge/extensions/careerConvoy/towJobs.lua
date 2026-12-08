-- Career-Convoy :: towing jobs: broken-down cars at the roadside, towed to a repair shop
--
-- A job type of the Jobs app (jobs.lua: the shared list, taking, giving up, the pay). This file
-- brings what a towing job is about:
--   making one up (generate), by tier (TIERS: the higher, the harder and the better paid)
--     a place     beside a normal road (jobs.randomRoadside: only a side with nothing in the way
--                 and ground at the road's height), far from every vehicle, standing along the
--                 road. Without that check a spot in a tunnel wall made the game put the car under
--                 the tunnel
--     a vehicle   by the tier's heavy share a heavy vehicle (HEAVY_MODELS), else an old one from
--                 the career's own delivery filter (gameplay/delivery/vehicles.deliveryVehicles.json,
--                 JUNKER_FILTER) via util_configListGenerator; a pickup, van, bus or truck from it is
--                 drawn again (up to CAR_TRIES times) unless the tier's truck share lets it stay; a
--                 few common cars if that is missing. The higher the tier, the more trucks
--     a shop      a garage of the map (freeroam_facilities, the middle of its doors), as far away
--                 as the tier says in a straight line (jobs.pickDestination: the nearest fit if none is)
--     the pay     (PAY_BASE + PAY_PER_KM per km of the tow (jobs.roadLength: by road, else the
--                 straight line x 1.3)) x the tier's pay, x PAY_FLAT with a flat tire, x client.jobPay
--     faults     what is broken (FAULTS: engine, clutch, gearbox, radiator, oil pan, windshield,
--                tail lights), each by its chance, at least one; a crash always has a broken engine
--     a crash    from tier 2 on, some jobs are crashes (the tier's crash chance) instead of a
--                breakdown: the car is wrecked (see "Crashes" below)
--     its kind    car, suv, pickup, van, bus or truck (KINDS, from the game's "Body Style", else its
--                 "Type"): the icon of the job in the Jobs app (iconOf)
--     job.data = {vehicle = {model, config}, kind, flatTire, heavy, crash = {kind, speed}, faults, direction};
--     job.title = the vehicle's body style (model, else config), else its name
--   doing it
--     1. the route leads to the place; within SPAWN_RANGE m the broken-down vehicle appears there
--        (spawned by this player, so it is theirs: the rope works on it, BeamMP shows it to
--        everyone). The vehicle breaks down: neutral, parking brake on, hazard lights on, a flat
--        tire and its faults if the job says so (careerConvoyTowJobs.breakDown). A reset
--        (R) repairs it, so the job breaks it down again
--     2. near the vehicle the route switches to the repair shop, and a broken radiator's engine
--        that was kept hot so it steams from afar may cool down (careerConvoyTowJobs.coolDown)
--     3. standing still in the drop-off zone (DROP_RADIUS m around the shop's doors) for
--        DROP_STILL s, nobody inside: handed over (jobs.handOver). New damage since the breakdown
--        costs up to PENALTY_MAX of the pay (DAMAGE_FOR_MAX damage points cost all of it)
--     Crashes: the car is spawned in the air, tilted the way the crash kind says (CRASHES: nose,
--     tail, side, corner or roof first), and falls onto the roadside: it hits the ground at the
--     crash's speed (the height is worked out from it), so the game's own physics bends it like a
--     real crash. It is spawned without the game's safe spawn, which would put it on its wheels on
--     the ground. Only once it lies still (CRASH_STILL s) does it break down, so the crash doesn't
--     count as new damage against the pay. If it landed too far away (rolled down a slope, fell
--     through the ground), it is removed and comes back as a plain breakdown. BeamMP shows the fall
--     to the others.
--     When the job ends (paid, given up, taken away), the vehicle is removed. A vehicle that
--     vanished (deleted, reloaded, or refused by the server's vehicle limit) appears again at its
--     place when you come near, at most every SPAWN_RETRY s.
--   What you see: a marker above the broken-down vehicle while you drive there, and the drop-off
--   zone (a column of light on the ground with a sign) near the repair shop while you tow.

local towJobs = {}

local util, jobs

local SPAWN_RANGE = 400 -- m: the broken-down vehicle appears when you are this close
local FAR_FROM_VEHICLES = 350 -- m: a new job is never made up closer to any vehicle
local PLACE_TRIES = 40
local NEAR_VEHICLE = 30 -- m: close enough to the vehicle, the route goes to the shop
local DROP_RADIUS = 14 -- m around the middle of the shop's doors
local DROP_STILL = 3 -- s standing still in the drop-off zone
local DROP_SPEED = 0.5 -- m/s: slower counts as standing still
local DAMAGE_WAIT = 3 -- s for the vehicle's damage report; then no deduction
local PAY_BASE, PAY_PER_KM = 150, 120
local PAY_FLAT = 1.25
-- the tiers: how far to the shop (m), how often a flat tire, how often a heavy vehicle, how often a
-- truck may come from the delivery filter otherwise, the pay; how often a crash, and its speed (m/s
-- when it hits the ground)
local TIERS = {
	{ destMin = 800, destMax = 2500, flatTire = 0.1, heavy = 0, trucks = 0, pay = 1, crash = 0 },
	{
		destMin = 1500,
		destMax = 4000,
		flatTire = 0.2,
		heavy = 0,
		trucks = 0.2,
		pay = 1.3,
		crash = 0.3,
		crashSpeed = { 6, 9 },
	},
	{
		destMin = 2500,
		destMax = 6000,
		flatTire = 0.3,
		heavy = 0.5,
		trucks = 0.4,
		pay = 1.7,
		crash = 0.5,
		crashSpeed = { 8, 12 },
	},
	{
		destMin = 3500,
		destMax = 8000,
		flatTire = 0.5,
		heavy = 0.7,
		trucks = 0.6,
		pay = 2.2,
		crash = 0.7,
		crashSpeed = { 10, 14 },
	},
}
-- the kinds of crash: how the car is tilted when it falls (pitch: nose down, roll: to the right, in
-- degrees), how much of the tier's speed (a car on its roof crushes at less), and its tag
local CRASHES = {
	{ kind = "front", pitch = 70, roll = 0, speed = 1, tag = "Crash" },
	{ kind = "rear", pitch = -70, roll = 0, speed = 1, tag = "Crash" },
	{ kind = "side", pitch = 0, roll = 80, speed = 0.8, tag = "Crash" },
	{ kind = "corner", pitch = 45, roll = 45, speed = 1, tag = "Crash" },
	{ kind = "roof", pitch = 0, roll = 180, speed = 0.5, tag = "On its roof" },
}

-- what can be broken on a broken-down car (not a crash): how often, and its tag; at least one always is
local FAULTS = {
	{ kind = "engine", chance = 0.1, tag = "Engine failure" },
	{ kind = "clutch", chance = 0.15, tag = "Broken clutch" },
	{ kind = "gearbox", chance = 0.15, tag = "Broken gearbox" },
	{ kind = "radiator", chance = 0.15, tag = "Broken radiator" },
	{ kind = "oilpan", chance = 0.2, tag = "Oil leak" },
	{ kind = "windshield", chance = 0.7, tag = "Broken windshield" },
	{ kind = "taillights", chance = 0.3, tag = "Broken taillights" },
}

local CRASH_CLEAR = 3 -- m above the ground the car's middle is at least (a tilted car is tall)
local CRASH_STILL = 2 -- s lying still: the crash is over
local CRASH_WAIT = 15 -- s at most for that; then it counts as over
local CRASH_DRIFT = 20 -- m: landed farther from its place than this, it comes back as a breakdown
local PENALTY_MAX = 0.5 -- share of the pay new damage can cost at most
local DAMAGE_FOR_MAX = 40000 -- damage points (beamstate.damage) that cost PENALTY_MAX
local BREAKDOWN_RETRY = 3 -- s without the vehicle's answer: break it down again
local SPAWN_RETRY = 10 -- s before a vehicle that vanished right away is spawned again
local MARKER_COLOR = { 1, 0.6, 0.1 } -- orange

local JUNKER_FILTER = "junkerVehFilter"
local FILTER_FILE = "gameplay/delivery/vehicles.deliveryVehicles.json"
local FALLBACK_MODELS = { "fullsize", "midsize", "covet", "pessima" }
local HEAVY_MODELS =
	{ { model = "pickup", kind = "pickup" }, { model = "van", kind = "van" }, { model = "roamer", kind = "suv" } }
local CAR_TRIES = 8 -- draws from the delivery filter for a vehicle that isn't a truck
-- the kinds of vehicle (each an icon in the Jobs app), by the words in the game's "Body Style" (else
-- its "Type") that make it one, the first that fits; none fits: a car. truck: counts as a truck
-- for the tier's truck share
local KINDS = {
	{ kind = "bus", words = { "bus" }, truck = true },
	{ kind = "van", words = { "van" }, truck = true },
	{ kind = "pickup", words = { "pickup" }, truck = true },
	{ kind = "suv", words = { "suv", "crossover" } },
	{ kind = "truck", words = { "truck" }, truck = true },
}

towJobs.id = "tow"
towJobs.name = "Towing"
towJobs.icon = "tow"
towJobs.branch = "commercial"
towJobs.steps = { "Pick up", "Tow", "Paid" }

local clock = 0
local current = nil -- the towing job that is yours (jobs.lua's job state), for the
-- vehicle's replies: + vehicleId, spawnedAt, brokenDown, sentAt,
-- damageStart, phase, stillFor, checkingSince, damageNow

--== Making up a job =============================================================

-- The game's info of a model: {model = {Name, Brand, Type, ["Body Style"], ...}, configs = {...}},
-- or nil.
local function modelInfo(model)
	if not (core_vehicles and type(core_vehicles.getModel) == "function") then
		return nil
	end
	local ok, data = pcall(core_vehicles.getModel, model)
	return ok and type(data) == "table" and type(data.model) == "table" and data or nil
end

local function modelName(model)
	local modelData = modelInfo(model)
	if modelData and modelData.model.Name then
		return (modelData.model.Brand and (modelData.model.Brand .. " ") or "") .. modelData.model.Name
	end
	return (model:gsub("^%l", string.upper))
end

-- The body style of a vehicle ("Sedan", "Pickup", ...): its model's, else its config's; or nil.
local function bodyStyle(vehicle)
	local modelData = modelInfo(vehicle.model)
	if not modelData then
		return nil
	end
	local configInfo = vehicle.config and type(modelData.configs) == "table" and modelData.configs[vehicle.config]
	return type(modelData.model["Body Style"]) == "string" and modelData.model["Body Style"]
		or (type(configInfo) == "table" and type(configInfo["Body Style"]) == "string" and configInfo["Body Style"])
		or nil
end

local function kindOf(kind)
	for _, kindEntry in ipairs(KINDS) do
		if kindEntry.kind == kind then
			return kindEntry
		end
	end
	return nil
end

--- The kind of a vehicle ("car", "pickup", ... see KINDS): from its config's info, else its model's;
--- its body style first, else its type.
function towJobs.vehicleKind(model, vehicleInfo)
	local function has(candidate)
		return type(candidate) == "table"
			and (type(candidate["Body Style"]) == "string" or type(candidate.Type) == "string")
	end
	if not has(vehicleInfo) then
		local modelData = modelInfo(model)
		vehicleInfo = modelData and modelData.model
	end
	if not has(vehicleInfo) then
		return "car"
	end
	for _, field in ipairs({ "Body Style", "Type" }) do
		local text = tostring(vehicleInfo[field] or ""):lower()
		for _, kindEntry in ipairs(KINDS) do
			for _, word in ipairs(kindEntry.words) do
				if text:find(word, 1, true) then
					return kindEntry.kind
				end
			end
		end
	end
	return "car"
end

-- One old vehicle from the career's delivery filter: {model, config, name, kind}, or nil.
local function fromFilter()
	local gen = rawget(_G, "util_configListGenerator")
	if not (gen and type(gen.getRandomVehicleInfos) == "function" and type(jsonReadFile) == "function") then
		return nil
	end
	local ok, vehicleInfo = pcall(function()
		local filters = jsonReadFile(FILTER_FILE)
		local filter = type(filters) == "table" and filters[JUNKER_FILTER]
		if not filter then
			return nil
		end
		local eligible = type(gen.getEligibleVehicles) == "function" and gen.getEligibleVehicles(false, false) or nil
		local infos = gen.getRandomVehicleInfos(filter, 1, eligible)
		return infos and infos[1]
	end)
	if not ok or type(vehicleInfo) ~= "table" or not vehicleInfo.model_key then
		return nil
	end
	local name = vehicleInfo.Name and ((vehicleInfo.Brand and (vehicleInfo.Brand .. " ") or "") .. vehicleInfo.Name)
		or vehicleInfo.model_key
	return {
		model = vehicleInfo.model_key,
		config = vehicleInfo.key,
		name = name,
		kind = towJobs.vehicleKind(vehicleInfo.model_key, vehicleInfo),
	}
end

-- The vehicle of a tier: a heavy one by its heavy share, else an old one from the delivery filter,
-- a truck only as often as its truck share allows: {model, config, name, kind, heavy}.
local function pickVehicle(tierSettings)
	if math.random() < (tierSettings.heavy or 0) then
		local heavyModel = HEAVY_MODELS[math.random(#HEAVY_MODELS)]
		return { model = heavyModel.model, name = modelName(heavyModel.model), kind = heavyModel.kind, heavy = true }
	end
	local truckOk = math.random() < (tierSettings.trucks or 0)
	for _ = 1, CAR_TRIES do
		local vehicle = fromFilter()
		if not vehicle then
			break
		end
		local kind = kindOf(vehicle.kind)
		if truckOk or not (kind and kind.truck) then
			return vehicle
		end
	end
	local model = FALLBACK_MODELS[math.random(#FALLBACK_MODELS)]
	return { model = model, name = modelName(model), kind = towJobs.vehicleKind(model) }
end

local function tierOf(tier)
	return TIERS[math.max(1, math.min(#TIERS, tonumber(tier) or 1))]
end

local function crashOf(kind)
	for _, crash in ipairs(CRASHES) do
		if crash.kind == kind then
			return crash
		end
	end
	return nil
end

-- A crash for a job of this tier, or nil for a breakdown: {kind, speed (m/s when it hits the ground)}.
local function pickCrash(tierSettings)
	if not tierSettings.crashSpeed or math.random() >= tierSettings.crash then
		return nil
	end
	local crash = CRASHES[math.random(#CRASHES)]
	local slowest, fastest = tierSettings.crashSpeed[1], tierSettings.crashSpeed[2]
	return {
		kind = crash.kind,
		speed = math.floor((slowest + math.random() * (fastest - slowest)) * crash.speed * 10 + 0.5) / 10,
	}
end

local function faultOf(kind)
	for _, fault in ipairs(FAULTS) do
		if fault.kind == kind then
			return fault
		end
	end
	return nil
end

-- What is broken on a broken-down car: each fault by its chance, at least one ({"clutch", ...}).
local function pickFaults()
	local faults = {}
	for _, fault in ipairs(FAULTS) do
		if math.random() < fault.chance then
			table.insert(faults, fault.kind)
		end
	end
	if #faults == 0 then
		table.insert(faults, FAULTS[math.random(#FAULTS)].kind)
	end
	return faults
end

--- The pay for a tow of `length` m at level 1 (a flat tire and a higher tier pay more).
function towJobs.payFor(length, flatTire, tier)
	local pay = (PAY_BASE + PAY_PER_KM * length / 1000)
		* tierOf(tier).pay
		* (flatTire and PAY_FLAT or 1)
		* jobs.payFactor()
	return jobs.roundTo(pay, 10)
end

--- Makes up a towing job of a tier on this map, or returns nil and why not.
function towJobs.generate(tier)
	local tierSettings = tierOf(tier)
	-- the repair shops: the map's garages (dealerships if there are none)
	local shops = jobs.facilityPlaces({ "garages", "dealerships" })
	if #shops == 0 then
		return nil, "no repair shops on this map"
	end
	for _ = 1, PLACE_TRIES do
		local spot, why = jobs.randomRoadside()
		if why then
			return nil, why
		end
		if spot and jobs.farFromVehicles(spot.position, FAR_FROM_VEHICLES) then
			local pick = jobs.pickDestination(shops, spot.position, tierSettings.destMin, tierSettings.destMax)
			if pick then
				local length = jobs.roadLength(spot.position, pick.place.position)
				local flatTire = math.random() < tierSettings.flatTire
				local vehicle = pickVehicle(tierSettings)
				local crash = pickCrash(tierSettings)
				local faults = crash and { "engine" } or pickFaults()
				return {
					title = bodyStyle(vehicle) or vehicle.name,
					position = spot.position,
					destination = { name = pick.place.name, position = pick.place.position },
					length = length,
					pay = towJobs.payFor(length, flatTire, tier),
					data = {
						vehicle = { model = vehicle.model, config = vehicle.config },
						kind = vehicle.kind,
						flatTire = flatTire,
						heavy = vehicle.heavy == true,
						crash = crash,
						faults = faults,
						direction = spot.direction,
					},
				}
			end
		end
	end
	return nil, "no free place found"
end

--- The icon of a towing job in the Jobs app: the kind of its vehicle ("car", "pickup", ...); nil for
--- a job without one (then the job type's icon).
function towJobs.iconOf(job)
	local kind = type(job.data) == "table" and job.data.kind
	return (kind == "car" or kindOf(kind)) and kind or nil
end

--- The labels of a towing job in the Jobs app.
function towJobs.tags(job)
	local jobData = type(job.data) == "table" and job.data or {}
	local crash = type(jobData.crash) == "table" and crashOf(jobData.crash.kind)
	local tags = {}

	if crash then
		table.insert(tags, { text = crash.tag, kind = "crash" })
	else
		for _, faultKind in ipairs(type(jobData.faults) == "table" and jobData.faults or {}) do
			local fault = faultOf(faultKind)
			if fault then
				table.insert(tags, { text = fault.tag, kind = fault.kind })
			end
		end
	end

	if jobData.flatTire == true then
		table.insert(tags, { text = "Flat tire", kind = "tire" })
	end
	if jobData.heavy == true then
		table.insert(tags, { text = "Heavy", kind = "heavy" })
	end
	return tags
end

--== Doing it ======================================================================

local function data(activeJob)
	return type(activeJob.job.data) == "table" and activeJob.job.data or {}
end

local function removeVehicle(activeJob)
	local vehicle = activeJob.vehicleId and be:getObjectByID(activeJob.vehicleId)
	if vehicle then
		pcall(function()
			vehicle:delete()
		end)
	end
end

local function breakDown(activeJob)
	activeJob.brokenDown, activeJob.sentAt = false, clock

	local faults = {}
	for _, kind in ipairs(type(data(activeJob).faults) == "table" and data(activeJob).faults or {}) do
		if faultOf(kind) then
			table.insert(faults, kind .. " = true")
		end
	end

	local command = string.format(
		"careerConvoyTowJobs.breakDown(%s, {%s})",
		tostring(data(activeJob).flatTire == true),
		table.concat(faults, ", ")
	)
	if activeJob.phase == "toDestination" then
		command = command .. "; careerConvoyTowJobs.coolDown()" -- the player is there already
	end
	jobs.sendToVehicle(activeJob.vehicleId, command)
end

-- The way the car faces: forward along the road, tilted for a crash (pitch: nose down, roll: to
-- the right, in degrees). Returns forward and up as {x, y, z}.
local function facing(direction, pitch, roll)
	local length = math.sqrt(direction.x * direction.x + direction.y * direction.y)
	local flatForward = length > 0.01 and { x = direction.x / length, y = direction.y / length, z = 0 }
		or { x = 0, y = 1, z = 0 }
	local right = { x = flatForward.y, y = -flatForward.x, z = 0 } -- right of forward, with up = z
	local pitchRadians, rollRadians = math.rad(pitch or 0), math.rad(roll or 0)
	local forward = {
		x = flatForward.x * math.cos(pitchRadians),
		y = flatForward.y * math.cos(pitchRadians),
		z = -math.sin(pitchRadians),
	}
	local up = {
		x = flatForward.x * math.sin(pitchRadians),
		y = flatForward.y * math.sin(pitchRadians),
		z = math.cos(pitchRadians),
	}
	up = {
		x = up.x * math.cos(rollRadians) + right.x * math.sin(rollRadians),
		y = up.y * math.cos(rollRadians) + right.y * math.sin(rollRadians),
		z = up.z * math.cos(rollRadians),
	}
	return forward, up
end

-- The crash this vehicle falls into, or nil (a breakdown, or a crash that went wrong before).
local function crashFor(activeJob)
	local crashData = data(activeJob).crash
	if activeJob.crashFailed or type(crashData) ~= "table" or not crashOf(crashData.kind) then
		return nil
	end
	return crashOf(crashData.kind), math.max(1, tonumber(crashData.speed) or 8)
end

local function spawnVehicle(activeJob)
	local job, jobData = activeJob.job, data(activeJob)
	local vehicle = type(jobData.vehicle) == "table" and jobData.vehicle or {}
	if not (core_vehicles and type(core_vehicles.spawnNewVehicle) == "function") or type(vehicle.model) ~= "string" then
		return
	end
	local crash, speed = crashFor(activeJob)
	local forward, up = facing(
		type(jobData.direction) == "table"
				and { x = tonumber(jobData.direction.x) or 0, y = tonumber(jobData.direction.y) or 1 }
			or { x = 0, y = 1 },
		crash and crash.pitch,
		crash and crash.roll
	)
	-- a crash falls from the height that makes it hit the ground at its speed: v^2 / 2g
	local height = crash and (CRASH_CLEAR + speed * speed / (2 * 9.81)) or 0
	-- a crash: no safe spawn, else the game (spawn.setSafePosition) turns a car on its roof back
	-- onto its wheels and puts it on the ground, so it doesn't fall and isn't bent
	local options = {
		pos = vec3(job.position.x, job.position.y, job.position.z + height),
		autoEnterVehicle = false,
		cling = not crash,
		safeSpawn = not crash,
		config = vehicle.config,
	}
	if type(quatFromDir) == "function" then
		options.rot = quatFromDir(vec3(forward.x, forward.y, forward.z), vec3(up.x, up.y, up.z))
	end
	local ok, spawnedVehicle = pcall(core_vehicles.spawnNewVehicle, vehicle.model, options)
	if not ok or not spawnedVehicle then
		util.log("E", "jobs", "could not spawn the broken-down vehicle: " .. tostring(spawnedVehicle))
		return
	end
	activeJob.vehicleId, activeJob.spawnedAt = spawnedVehicle:getID(), clock
	util.log(
		"I",
		"jobs",
		string.format(
			"job %s: %s spawned (%s)%s",
			tostring(job.id),
			job.title,
			tostring(activeJob.vehicleId),
			crash and string.format(", crash %s at %.1f m/s", crash.kind, speed) or ""
		)
	)
	if crash then
		activeJob.crashing, activeJob.stillFor = { since = clock, still = 0 }, 0
	else
		breakDown(activeJob)
	end
end

-- While the crashed car falls and settles: once it lies still it breaks down (the crash is not new
-- damage against the pay). Landed too far away: removed, it comes back as a plain breakdown.
local function settle(activeJob, vehicle, seconds)
	local position = util.plainVector(vehicle:getPosition())
	activeJob.crashing.still = jobs.speedOf(vehicle) <= DROP_SPEED and activeJob.crashing.still + seconds or 0
	if activeJob.crashing.still < CRASH_STILL and clock - activeJob.crashing.since < CRASH_WAIT then
		return
	end
	activeJob.crashing = nil
	local jobPosition = activeJob.job.position
	if not position or jobs.distance2D(position, jobPosition) > CRASH_DRIFT or position.z < jobPosition.z - 5 then
		util.log(
			"W",
			"jobs",
			"job " .. tostring(activeJob.job.id) .. ": the crashed car landed too far away – a breakdown instead"
		)
		removeVehicle(activeJob)
		activeJob.vehicleId, activeJob.crashFailed = nil, true
		activeJob.spawnedAt = clock - SPAWN_RETRY -- spawned again at once
		return
	end
	breakDown(activeJob)
end

-- Handed over: new damage since the breakdown costs part of the pay.
local function finish(activeJob)
	local penalty = 0
	if activeJob.damageNow and activeJob.damageStart then
		penalty = math.min(
			PENALTY_MAX,
			math.max(0, activeJob.damageNow - activeJob.damageStart) / DAMAGE_FOR_MAX * PENALTY_MAX
		)
	end
	util.log(
		"I",
		"jobs",
		string.format(
			"job %s done: damage %s -> %s, %d %% of the pay",
			tostring(activeJob.job.id),
			tostring(activeJob.damageStart),
			tostring(activeJob.damageNow),
			math.floor((1 - penalty) * 100 + 0.5)
		)
	)
	jobs.handOver(activeJob, 1 - penalty)
end

function towJobs.start(activeJob)
	activeJob.phase, activeJob.stillFor = "toVehicle", 0
	current = activeJob
	util.toast("info", "Route set: drive to the " .. activeJob.job.title, 6)
end

function towJobs.step(activeJob, seconds)
	local job = activeJob.job
	local me = util.myPosition()
	local vehicle = activeJob.vehicleId and be:getObjectByID(activeJob.vehicleId)
	if activeJob.vehicleId and not vehicle then
		-- deleted, reloaded or refused by the server: it appears again at its place
		util.log("W", "jobs", "the vehicle of job " .. tostring(job.id) .. " is gone")
		if clock - (activeJob.spawnedAt or -math.huge) < 2 then
			util.toast("warning", "Car removed – vehicle limit reached?", 6)
		end
		activeJob.vehicleId, activeJob.brokenDown = nil, false
		activeJob.phase = "toVehicle"
	end
	if not vehicle then
		local waited = clock - (activeJob.spawnedAt or -math.huge) >= SPAWN_RETRY
		if waited and me and jobs.distance2D(me, job.position) <= SPAWN_RANGE then
			spawnVehicle(activeJob)
		end
		return
	end
	if activeJob.crashing then
		settle(activeJob, vehicle, seconds)
		return
	end
	if not activeJob.brokenDown and clock - activeJob.sentAt >= BREAKDOWN_RETRY then
		breakDown(activeJob)
	end
	local position = util.plainVector(vehicle:getPosition())
	if activeJob.phase == "toVehicle" and me and position and jobs.distance2D(me, position) <= NEAR_VEHICLE then
		activeJob.phase = "toDestination"
		jobs.sendToVehicle(activeJob.vehicleId, "careerConvoyTowJobs.coolDown()")
		util.toast("info", "Route set: tow it to " .. job.destination.name, 6)
	end
	local inZone = position
		and jobs.distance2D(position, job.destination.position) <= DROP_RADIUS
		and jobs.speedOf(vehicle) <= DROP_SPEED
		and be:getPlayerVehicleID(0) ~= activeJob.vehicleId
	if activeJob.checkingSince then
		if activeJob.damageNow or clock - activeJob.checkingSince >= DAMAGE_WAIT then
			finish(activeJob)
		end
	elseif inZone then
		activeJob.stillFor = activeJob.stillFor + seconds
		if activeJob.stillFor >= DROP_STILL then
			activeJob.checkingSince, activeJob.damageNow = clock, nil
			jobs.sendToVehicle(activeJob.vehicleId, "careerConvoyTowJobs.reportDamage()")
		end
	else
		activeJob.stillFor = 0
	end
end

function towJobs.status(activeJob)
	local inZone = (activeJob.stillFor or 0) > 0
	if activeJob.phase == "toDestination" then
		local vehicle = activeJob.vehicleId and be:getObjectByID(activeJob.vehicleId)
		return {
			step = 1,
			target = activeJob.job.destination.position,
			from = vehicle and util.plainVector(vehicle:getPosition()) or nil,
			inZone = inZone,
			text = inZone and "In the ring – wait" or ("to " .. activeJob.job.destination.name),
			short = inZone and "In the ring – wait" or ("Tow to " .. activeJob.job.destination.name),
			hint = "Damage costs pay. Park it in the ring at the shop.",
		}
	end
	return {
		step = 0,
		target = activeJob.job.position,
		text = "to the " .. activeJob.job.title,
		short = "Drive to the breakdown",
		hint = "Damage costs pay. Park it in the ring at the shop.",
	}
end

function towJobs.stop(activeJob)
	removeVehicle(activeJob)
	if current == activeJob then
		current = nil
	end
end

-- the reset (R) repairs the broken-down vehicle: break it down again
function towJobs.vehicleReset(activeJob, id)
	if activeJob.vehicleId == id then
		breakDown(activeJob)
	end
end

--== Replies from the vehicle ======================================================

function towJobs.onJobBrokenDown(vehicleId, damage)
	if not current or current.vehicleId ~= vehicleId then
		return
	end
	current.brokenDown = true
	current.damageStart = tonumber(damage) or 0
end

function towJobs.onJobDamage(vehicleId, damage)
	if not current or current.vehicleId ~= vehicleId then
		return
	end
	current.damageNow = tonumber(damage) or 0
end

--== Drawing ======================================================================

function towJobs.draw(activeJob)
	if activeJob.phase == "toVehicle" then
		local vehicle = activeJob.vehicleId and be:getObjectByID(activeJob.vehicleId)
		jobs.drawMarker(vehicle and util.plainVector(vehicle:getPosition()) or activeJob.job.position, MARKER_COLOR)
	elseif activeJob.phase == "toDestination" then
		local waitLeft = (activeJob.stillFor or 0) > 0 and DROP_STILL - activeJob.stillFor or nil
		jobs.drawDropOff(activeJob.job.destination.position, DROP_RADIUS, activeJob.job.destination.name, waitLeft)
	end
end

--== Hooks =====================================================================

function towJobs.onUpdate(dtReal)
	clock = clock + (tonumber(dtReal) or 0)
end

function towJobs.onBeamMPServerLeave()
	current = nil
end

function towJobs.onExtensionLoaded()
	util = extensions.careerConvoy_util
	jobs = extensions.careerConvoy_jobs
	jobs.registerType(towJobs)
end

towJobs.onInit = function()
	setExtensionUnloadMode(towJobs, "manual")
end

return towJobs
