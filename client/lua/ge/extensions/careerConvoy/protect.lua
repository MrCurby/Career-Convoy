-- Career-Convoy :: protection during the career start
--
-- Problem 1: career.lua cleans up the world on activation as if you were alone:
--   * removeVehicles == true  -> core_vehicles.removeAll()  (deletes ALL vehicles)
--   * otherwise               -> removeNonTrafficVehicles(), only spares IDs from
--                                gameplay_traffic.getTrafficList() and parked cars
-- In multiplayer those are the other players' cars. Both paths are intercepted here for
-- the duration of the start: removeAll only deletes our own vehicles, and the "safe"
-- list additionally contains all remote vehicles.
--
-- The protection is set in the onBeforeCareerActivate hook, which career.lua fires at the
-- very beginning of activateCareer. That way it works on every path into the career (join,
-- loading from the pause menu), even when activateCareer is called locally inside.
--
-- Problem 2: onCareerActive is sent to all modules without error protection. If one
-- throws, the following ones don't run any more (e.g. insurance without data). So during
-- the start every handler gets an xpcall around it.

local protect = {}

local util

local PROTECTION_MAX_SECONDS = 60
local GUARD_MAX_SECONDS = 120

local protection = nil -- {remote = {[gameId]=true}, since, originals...}
local guard = nil -- {since, wrapped = {[module] = {original, wrapper}}}

--== remote vehicles ===========================================================

local function remoteVehicleIds()
	local remote = {}
	local multiplayerVehicles = rawget(_G, "MPVehicleGE")
	if type(multiplayerVehicles) ~= "table" or type(multiplayerVehicles.getVehicles) ~= "function" then
		return remote
	end
	for _, vehicle in pairs(multiplayerVehicles.getVehicles() or {}) do
		local id = vehicle.gameVehicleID
		if id and id ~= -1 and not multiplayerVehicles.isOwn(id) then
			remote[id] = true
		end
	end
	return remote
end

local function installProtection()
	if protection then
		return
	end
	local remote = remoteVehicleIds()
	protection = { remote = remote, since = os.clockhp() }

	if gameplay_traffic and type(gameplay_traffic.getTrafficList) == "function" then
		local original = gameplay_traffic.getTrafficList
		protection.getTrafficList = original
		gameplay_traffic.getTrafficList = function(...)
			-- New table: the game returns its live list and appends entries to it afterwards.
			-- If we wrote into that list, it would be broken afterwards.
			local safe = {}
			local list = original(...)
			if type(list) == "table" then
				for _, id in ipairs(list) do
					table.insert(safe, id)
				end
			end
			for id in pairs(remote) do
				table.insert(safe, id)
			end
			return safe
		end
	end

	if core_vehicles and type(core_vehicles.removeAll) == "function" then
		protection.removeAll = core_vehicles.removeAll
		core_vehicles.removeAll = function()
			local spared = 0
			for index = be:getObjectCount() - 1, 0, -1 do
				local object = be:getObject(index)
				local id = object and object:getID()
				if id then
					if remote[id] then
						spared = spared + 1
					else
						object:delete()
					end
				end
			end
			util.log("I", "protect", "career start: spared " .. spared .. " vehicle(s) of other players")
		end
	end
	local count = 0
	for _ in pairs(remote) do
		count = count + 1
	end
	util.log("D", "protect", "protection active for " .. count .. " vehicle(s) of other players")
end

local function removeProtection()
	if not protection then
		return
	end
	if protection.getTrafficList and gameplay_traffic then
		gameplay_traffic.getTrafficList = protection.getTrafficList
	end
	if protection.removeAll and core_vehicles then
		core_vehicles.removeAll = protection.removeAll
	end
	protection = nil
end

--== protecting onCareerActive =================================================

local failures = {}

local function wrapHandlers()
	local loadedExtensions = extensions
	if type(loadedExtensions) ~= "table" or type(loadedExtensions.getLoadedExtensionsNames) ~= "function" then
		return
	end
	for _, name in ipairs(loadedExtensions.getLoadedExtensionsNames() or {}) do
		local extension = rawget(loadedExtensions, name) or rawget(_G, name)
		local original = type(extension) == "table" and rawget(extension, "onCareerActive")
		if type(original) == "function" and not guard.wrapped[extension] then
			local wrapper = function(...)
				local ok, errorMessage = xpcall(original, debug.traceback, ...)
				if not ok then
					table.insert(failures, name)
					util.log(
						"E",
						"protect",
						name .. ".onCareerActive failed (the other handlers still run): " .. tostring(errorMessage)
					)
				end
			end
			guard.wrapped[extension] = { original = original, wrapper = wrapper }
			extension.onCareerActive = wrapper
		end
	end
	-- The hook cache has to be rebuilt, otherwise it keeps calling the old functions.
	if type(loadedExtensions.hookUpdate) == "function" then
		loadedExtensions.hookUpdate("onCareerActive")
	end
end

local function unwrapHandlers()
	if not guard then
		return
	end
	for extension, entry in pairs(guard.wrapped) do
		if rawget(extension, "onCareerActive") == entry.wrapper then
			extension.onCareerActive = entry.original
		end
	end
	guard.wrapped = {}
	if type(extensions) == "table" and type(extensions.hookUpdate) == "function" then
		extensions.hookUpdate("onCareerActive")
	end
end

-- extensions.hook is replaced for the duration of the start: exactly when "onCareerActive"
-- is sent out, all career modules are loaded – that's when they get wrapped.
local function installGuard()
	if guard then
		return
	end
	local loadedExtensions = extensions
	if type(loadedExtensions) ~= "table" or type(loadedExtensions.hook) ~= "function" then
		return
	end
	guard = { since = os.clockhp(), wrapped = {}, originalHook = loadedExtensions.hook }
	local current = guard
	guard.hook = function(funcName, ...)
		if funcName ~= "onCareerActive" or guard ~= current then
			return current.originalHook(funcName, ...)
		end
		failures = {}
		wrapHandlers()
		return current.originalHook(funcName, ...)
	end
	loadedExtensions.hook = guard.hook
end

local function removeGuard()
	if not guard then
		return
	end
	unwrapHandlers()
	if extensions.hook == guard.hook then
		extensions.hook = guard.originalHook
	end
	guard = nil
end

--== Hooks =====================================================================

function protect.onBeforeCareerActivate()
	if not util.isMP() then
		return
	end
	installProtection()
	installGuard()
end

-- Runs itself as one of the onCareerActive handlers; the wrappers are removed afterwards.
function protect.onCareerActive(active)
	removeProtection()
	-- Remove only in the next frame: we are in the middle of the hook loop right now.
	if guard then
		guard.removeNextFrame = true
	end
end

--- Runs fn with the protection active. Returns (true, results...) or (false, error).
function protect.run(action, ...)
	installProtection()
	installGuard()
	local arguments = util.pack(...)
	local results = util.pack(xpcall(function()
		return action(util.unpack(arguments, 1, arguments.n))
	end, debug.traceback))
	-- On a level change onCareerActive only comes later; the protection then stays until
	-- then (or until the timeout). On an error it is removed immediately.
	if not results[1] then
		removeProtection()
		removeGuard()
	end
	return util.unpack(results, 1, results.n)
end

function protect.getFailures()
	local out = {}
	for index, name in ipairs(failures) do
		out[index] = name
	end
	return out
end

function protect.onUpdate()
	if guard and guard.removeNextFrame then
		removeGuard()
	end
	local now = os.clockhp()
	if protection and now - protection.since > PROTECTION_MAX_SECONDS then
		util.log("W", "protect", "protection removed after timeout")
		removeProtection()
	end
	if guard and now - guard.since > GUARD_MAX_SECONDS then
		removeGuard()
	end
end

function protect.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

function protect.onExtensionUnloaded()
	removeProtection()
	removeGuard()
end

protect.onInit = function()
	setExtensionUnloadMode(protect, "manual")
end

return protect
