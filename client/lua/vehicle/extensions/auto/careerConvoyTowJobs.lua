-- Career-Convoy :: vehicle Lua for towing jobs: the broken-down vehicle (runs in every vehicle)
--
-- Called from the GE side (towJobs.lua) via queueLuaCommand: breakDown, coolDown, reportDamage.
--
-- breakDown(flatTire, faults): neutral, parking brake on (so it doesn't roll away; the player
-- can release it to tow or roll it), ignition on and hazard lights on, optionally a flat tire,
-- and what `faults` says is broken ({engine = true, ...}):
--   engine      engines off and disabled (they don't start again; a crash always has this one)
--   clutch      the clutch no longer grips (CLUTCH_GRIP of its torque); a car without a friction
--               clutch (automatic, DCT) gets a broken gearbox instead
--   gearbox     the gearboxes break (the game's own break: no gear drives any more)
--   radiator    the radiator leaks its coolant (RADIATOR_DAMAGE, the game's radiator damage) and
--               steams: the game lets a broken radiator steam while the coolant is hot (heavy above
--               95 degrees C), so the engine is kept at STEAM_TEMP at least until the player is
--               there (coolDown); then it cools down on its own and the steam fades. All of the
--               engine, not just the coolant: the coolant passes its heat on to the block within seconds
--   oilpan      the oil pan leaks its oil (OILPAN_DAMAGE, the game's oil pan damage); driving it
--               without oil ruins the engine
--   windshield  the windshield breaks
--   taillights  the tail lights break
-- Reports careerConvoy_towJobs.onJobBrokenDown(id, damage) with the damage so far (beamstate.damage),
-- so the job can tell new damage at the drop-off (reportDamage -> onJobDamage). Every step is
-- optional: a vehicle without one of them breaks down without it.
-- Ignition and hazard lights: with the ignition off (level 0) the game clears the hazard lights
-- every frame, and it can set the ignition back on its own right after a spawn or a reset. So for
-- HAZARD_HOLD s after the breakdown (and after every reset) the car turns the ignition back to
-- level 2 (on, the engine doesn't start) and the hazard lights back on whenever they went off.

local careerConvoyTowJobs = {}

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
local function afterReset()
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

function careerConvoyTowJobs.breakDown(flatTire, faults)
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

function careerConvoyTowJobs.coolDown()
	hotEngines = {}
end

function careerConvoyTowJobs.reportDamage()
	reportToJobs("onJobDamage", damageNow())
end

--== Hooks =====================================================================

-- the vehicle was reset (R, recovery, a new config): a broken-down car turns its hazard lights on
-- again
function careerConvoyTowJobs.onReset()
	afterReset()
end

function careerConvoyTowJobs.updateGFX(seconds)
	if not seconds or seconds <= 0 then
		return
	end
	keepHazards(seconds)
	keepSteaming()
end

return careerConvoyTowJobs
