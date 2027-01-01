-- Career-Convoy :: the players' UI layouts
--
-- Three jobs on join (after the career start):
--   A) remove Mileage leftovers (client.cleanupMileageApps)
--   B) add the apps "Career-Convoy Menu", "Career-Convoy Phone", "Career-Convoy Speed Limit" and
--      "Career-Convoy Bus Bar" to the career layout ONCE each
--      (client.addApps). Afterwards the mod remembers that in settings/careerConvoy/state.json;
--      players who remove an app don't get it forced on them again.
--
-- A) Mileage leftovers:
-- Mileage writes its apps (mileageplayerlist, mileageoffers, mileagerace) directly into the
-- player's UI layouts (settings/ui_apps/layouts/**.uilayout.json in the user folder) and
-- replaces the BeamMP player list with its own. Without Mileage, red "Unknown app" boxes
-- are left over – even in single player, because these are the player's own layouts.
--
-- This extension cleans that up once per server visit:
--   * apps whose name starts with "mileage" are removed from the layouts
--   * BeamMP's own list (beammpPlayerListVue) takes the place of the Mileage player list,
--     if the layout doesn't have one yet
--   * everything else (own arrangement, other mods, BeamMP chat …) stays unchanged
--   * before the first change every file is backed up as <file>.careerconvoy-backup
-- Can be switched off with client.cleanupMileageApps = false.
--
-- C) Keys bound while the mod was called SharedCareer (sharedCareerMenu, sharedCareerPhone) are
--    renamed once in the player's key bindings (settings/inputmaps/*.diff); a key that is only the
--    default anyway is dropped. Otherwise the game reports "Couldn't find action" on every start.

local cleanup = {}

local util

local LAYOUT_DIRS = { "/settings/ui_apps/layouts/", "settings/ui_apps/layouts/" }
local BACKUP_SUFFIX = ".careerconvoy-backup"
local PLAYER_LISTS = { beammpPlayerListVue = true, beammpPlayerListAngular = true }
local REPLACEMENT_LIST = "beammpPlayerListVue"

local done = false

--== B) Career-Convoy apps into the career layout once ===========================
-- Every app is added exactly ONCE (flag in settings/careerConvoy/state.json);
-- players who remove it afterwards don't get it forced on them again.

local CAREER_LAYOUT = "settings/ui_apps/layouts/default/career.uilayout.json"
local CAREER_ORIGINAL = "settings/ui_apps/originalLayouts/default/career.uilayout.json"
local APPS = {
	{
		appName = "careerConvoyMenu",
		stateKey = "menuAppAdded",
		label = "Career-Convoy menu",
		-- right, below the BeamMP player list (which reaches down to about 590 px)
		placement = {
			position = "absolute",
			right = "0px",
			top = "600px",
			width = "345px",
			height = "190px",
			left = "",
			bottom = "",
		},
	},
	{
		appName = "careerConvoyPhone",
		stateKey = "phoneAppAdded",
		label = "Career-Convoy phone",
		-- only the tab, directly below the menu: the phone itself opens on top of the page, so the
		-- app frame never blocks clicks elsewhere. BeamNG's frame around an app catches clicks over
		-- its whole area – apps must never overlap (0.8.0–0.8.3: the steering-wheel tab couldn't be
		-- clicked).
		placement = {
			position = "absolute",
			right = "0px",
			top = "790px",
			width = "30px",
			height = "80px",
			left = "",
			bottom = "",
		},
	},
	{
		appName = "careerConvoySpeedLimit",
		stateKey = "speedLimitAppAdded",
		label = "Career-Convoy speed limit sign",
		-- bottom right, above the game's speedometer, left of the phone tab (never over it)
		placement = {
			position = "absolute",
			right = "40px",
			bottom = "300px",
			width = "100px",
			height = "110px",
			left = "",
			top = "",
		},
	},
	{
		appName = "careerConvoyBusBar",
		stateKey = "busBarAppAdded",
		label = "Career-Convoy bus bar",
		-- bottom center, between the game's map and its speedometer
		placement = {
			position = "absolute",
			left = "0px",
			right = "0px",
			margin = "auto",
			bottom = "20px",
			width = "620px",
			height = "84px",
			top = "",
		},
	},
}
cleanup.APPS = APPS

--- Adds the Career-Convoy apps to the career layout if that never happened yet. Returns the
--- number of apps added now.
function cleanup.addAppsOnce()
	local state = util.readState()
	local todo = {}
	for _, newApp in ipairs(APPS) do
		if not state[newApp.stateKey] then
			table.insert(todo, newApp)
		end
	end
	if #todo == 0 then
		return 0
	end
	-- The player's own career layout, otherwise the game's original as the base
	local okCustom, custom = pcall(jsonReadFile, CAREER_LAYOUT)
	local layout = okCustom and type(custom) == "table" and custom or nil
	if not layout then
		local okOriginal, original = pcall(jsonReadFile, CAREER_ORIGINAL)
		layout = okOriginal and type(original) == "table" and original or nil
	end
	if not layout or type(layout.apps) ~= "table" then
		util.log("W", "cleanup", "career layout not found – Career-Convoy apps not added")
		return 0
	end
	local present = {}
	for _, app in ipairs(layout.apps) do
		if type(app) == "table" and app.appName then
			present[app.appName] = true
		end
	end
	local added = {}
	for _, newApp in ipairs(todo) do
		if present[newApp.appName] then
			state[newApp.stateKey] = true -- already there (added by the player): just remember it
		else
			local app = { appName = newApp.appName, placement = {} }
			for key, value in pairs(newApp.placement) do
				app.placement[key] = value
			end
			table.insert(layout.apps, app)
			table.insert(added, newApp)
		end
	end
	if #added > 0 then
		if okCustom and type(custom) == "table" and not FS:fileExists(CAREER_LAYOUT .. BACKUP_SUFFIX) then
			jsonWriteFile(CAREER_LAYOUT .. BACKUP_SUFFIX, custom, true)
		end
		if not pcall(jsonWriteFile, CAREER_LAYOUT, layout, true) then
			util.log("E", "cleanup", "could not write " .. CAREER_LAYOUT)
			return 0
		end
		for _, newApp in ipairs(added) do
			state[newApp.stateKey] = true
			util.log("I", "cleanup", newApp.label .. " added to the career layout")
		end
	end
	util.writeState(state)
	return #added
end
-- One-time corrections of apps that were already placed (each runs once per PC):
--   remove = true   the app no longer exists: take it out of the layout (otherwise BeamNG shows a
--                   red "Unknown app" box)
--   from / to       move it, but only if it is still where the mod put it
local MOVES = {
	-- 0.13.0: the fuel prices are an app on the phone now; the separate fuel window is gone
	{ stateKey = "fuelAppRetired", appName = "sharedCareerFuel", remove = true },
	-- ... and the phone tab takes its place directly below the menu
	{
		stateKey = "phoneTabUp",
		appName = "careerConvoyPhone",
		from = { right = "0px", top = "920px" },
		to = { top = "760px" },
	},
	-- 0.26.0: the menu is taller (the Time tab has the "Clock" row) ...
	{
		stateKey = "menuTaller",
		appName = "careerConvoyMenu",
		from = { right = "0px", top = "600px", height = "160px" },
		to = { height = "190px" },
	},
	-- ... and the phone tab moves down with it, so the two never overlap
	{
		stateKey = "phoneTabBelowTallerMenu",
		appName = "careerConvoyPhone",
		from = { right = "0px", top = "760px" },
		to = { top = "790px" },
	},
}

function cleanup.moveAppsOnce()
	local state = util.readState()
	local todo = {}
	for _, move in ipairs(MOVES) do
		if not state[move.stateKey] then
			table.insert(todo, move)
		end
	end
	if #todo == 0 then
		return 0
	end
	local ok, layout = pcall(jsonReadFile, CAREER_LAYOUT)
	if not ok or type(layout) ~= "table" or type(layout.apps) ~= "table" then
		return 0
	end
	local moved = 0
	for _, move in ipairs(todo) do
		if move.remove then
			for index = #layout.apps, 1, -1 do
				local app = layout.apps[index]
				if type(app) == "table" and app.appName == move.appName then
					table.remove(layout.apps, index)
					moved = moved + 1
				end
			end
		end
		for _, app in ipairs(move.remove and {} or layout.apps) do
			if type(app) == "table" and app.appName == move.appName and type(app.placement) == "table" then
				local matches = true
				for key, value in pairs(move.from) do
					if app.placement[key] ~= value then
						matches = false
					end
				end
				if matches then
					for key, value in pairs(move.to) do
						app.placement[key] = value
					end
					moved = moved + 1
				end
			end
		end
		state[move.stateKey] = true
	end
	if moved > 0 and not pcall(jsonWriteFile, CAREER_LAYOUT, layout, true) then
		util.log("E", "cleanup", "could not write " .. CAREER_LAYOUT)
		return 0
	end
	util.writeState(state)
	if moved > 0 then
		util.log("I", "cleanup", "updated " .. moved .. " Career-Convoy app(s) in the career layout")
	end
	return moved
end

--== Renamed apps ================================================================
-- An app whose name changed would show up as a red "Unknown app" box in every layout that still
-- has the old name. Each rename runs once per PC, in all layout files.

local RENAMES = {
	-- 0.15.0: the menu does much more than the time of day
	{ stateKey = "menuAppRenamed", from = "sharedCareerTime", to = "careerConvoyMenu" },
	-- the mod was called SharedCareer before it became Career-Convoy
	{ stateKey = "menuAppRenamedToCareerConvoy", from = "sharedCareerMenu", to = "careerConvoyMenu" },
	{ stateKey = "phoneAppRenamedToCareerConvoy", from = "sharedCareerPhone", to = "careerConvoyPhone" },
	{ stateKey = "speedLimitAppRenamedToCareerConvoy", from = "sharedCareerSpeedLimit", to = "careerConvoySpeedLimit" },
}

--- Renames apps in a layout (the table is modified). Returns the number of changed apps.
function cleanup.renameInLayout(layout, from, to)
	if type(layout) ~= "table" or type(layout.apps) ~= "table" then
		return 0
	end
	local hasNew = false
	for _, app in ipairs(layout.apps) do
		if type(app) == "table" and app.appName == to then
			hasNew = true
		end
	end
	local changed = 0
	for index = #layout.apps, 1, -1 do
		local app = layout.apps[index]
		if type(app) == "table" and app.appName == from then
			if hasNew then
				table.remove(layout.apps, index) -- the new one is already there: don't show it twice
			else
				app.appName = to
				hasNew = true
			end
			changed = changed + 1
		end
	end
	return changed
end

local function isMileageApp(name)
	return type(name) == "string" and name:lower():sub(1, 7) == "mileage"
end

--- Removes Mileage apps from a layout (the table is modified). Returns the number of
--- removed apps.
function cleanup.cleanLayout(layout)
	if type(layout) ~= "table" or type(layout.apps) ~= "table" then
		return 0
	end
	local hasPlayerList = false
	for _, app in ipairs(layout.apps) do
		if type(app) == "table" and PLAYER_LISTS[app.appName] then
			hasPlayerList = true
		end
	end
	local kept, removed = {}, 0
	for _, app in ipairs(layout.apps) do
		local name = type(app) == "table" and app.appName or nil
		if isMileageApp(name) then
			removed = removed + 1
			-- The Mileage list had replaced the BeamMP list: put that back in the same place.
			if name:lower() == "mileageplayerlist" and not hasPlayerList then
				local replacement = {}
				for key, value in pairs(app) do
					replacement[key] = value
				end
				replacement.appName = REPLACEMENT_LIST
				replacement.settings = nil
				table.insert(kept, replacement)
				hasPlayerList = true
			end
		else
			table.insert(kept, app)
		end
	end
	if removed > 0 then
		layout.apps = kept
	end
	return removed
end

local function layoutFiles()
	local files, seen = {}, {}
	if not FS or type(FS.findFiles) ~= "function" then
		return files
	end
	for _, folder in ipairs(LAYOUT_DIRS) do
		local ok, found = pcall(function()
			return FS:findFiles(folder, "*.uilayout.json", -1, true, false)
		end)
		if ok and type(found) == "table" then
			for _, path in ipairs(found) do
				local key = tostring(path):gsub("^/", "")
				if not seen[key] then
					seen[key] = true
					table.insert(files, path)
				end
			end
		end
		if #files > 0 then
			break
		end
	end
	return files
end

function cleanup.renameAppsOnce()
	local state = util.readState()
	local todo = {}
	for _, rename in ipairs(RENAMES) do
		if not state[rename.stateKey] then
			table.insert(todo, rename)
		end
	end
	if #todo == 0 then
		return 0
	end
	local paths, seen = {}, {}
	for _, path in ipairs(layoutFiles()) do
		paths[#paths + 1] = path
		seen[tostring(path):gsub("^/", "")] = true
	end
	if not seen[CAREER_LAYOUT] then
		paths[#paths + 1] = CAREER_LAYOUT
	end
	local total = 0
	for _, path in ipairs(paths) do
		local ok, layout = pcall(jsonReadFile, path)
		if ok and type(layout) == "table" then
			local changed = 0
			for _, rename in ipairs(todo) do
				changed = changed + cleanup.renameInLayout(layout, rename.from, rename.to)
			end
			if changed > 0 then
				if pcall(jsonWriteFile, path, layout, true) then
					total = total + changed
				else
					util.log("E", "cleanup", "could not write " .. tostring(path))
				end
			end
		end
	end
	for _, rename in ipairs(todo) do
		state[rename.stateKey] = true
	end
	util.writeState(state)
	if total > 0 then
		util.log("I", "cleanup", "renamed " .. total .. " Career-Convoy app(s) in the UI layouts")
	end
	return total
end

local function notifyLayouts()
	local apps = rawget(_G, "ui_apps")
	if type(apps) == "table" then
		for _, functionName in ipairs({ "notifyLayoutsChanged", "requestUIAppsData" }) do
			if type(apps[functionName]) == "function" then
				pcall(apps[functionName])
				return
			end
		end
	end
	if guihooks then
		guihooks.trigger("UiAppLayoutsChanged")
	end
end

--== C) Keys from the time the mod was called SharedCareer =========================

local KEYS_RENAMED_STATE = "keysRenamedToCareerConvoy"
local INPUTMAP_DIR = "/settings/inputmaps/"
-- old action -> the extension whose key it is now (its KEY_ACTION and default KEY)
local KEY_RENAMES = {
	sharedCareerMenu = "careerConvoy_menu",
	sharedCareerPhone = "careerConvoy_phone",
}

--- Renames the old actions in one key bindings file ({bindings = {...}, removed = {...}}; the
--- table is modified). keys: old action -> {action, default}. Returns the number of changes.
function cleanup.renameKeysInBindings(data, keys)
	local changed = 0
	for _, listName in ipairs({ "bindings", "removed" }) do
		local list = data[listName]
		if type(list) == "table" then
			for index = #list, 1, -1 do
				local binding = list[index]
				local key = type(binding) == "table" and keys[binding.action]
				if key then
					if listName == "bindings" and binding.control == key.default then
						table.remove(list, index)
					else
						binding.action = key.action
					end
					changed = changed + 1
				end
			end
		end
	end
	return changed
end

function cleanup.renameKeysOnce()
	local state = util.readState()
	if state[KEYS_RENAMED_STATE] then
		return 0
	end
	local keys = {}
	for oldAction, extensionName in pairs(KEY_RENAMES) do
		local owner = util.extension(extensionName)
		if not owner then
			return 0 -- try again on the next join
		end
		keys[oldAction] = { action = owner.KEY_ACTION, default = owner.KEY }
	end
	local ok, files = pcall(function()
		return FS:findFiles(INPUTMAP_DIR, "*.diff", -1, true, false)
	end)
	local total = 0
	for _, path in ipairs(ok and type(files) == "table" and files or {}) do
		local readOk, data = pcall(jsonReadFile, path)
		local changed = readOk and type(data) == "table" and cleanup.renameKeysInBindings(data, keys) or 0
		if changed > 0 then
			if pcall(jsonWriteFile, path, data, true) then
				total = total + changed
				if core_input_bindings and type(core_input_bindings.onFileChanged) == "function" then
					pcall(core_input_bindings.onFileChanged, "/" .. tostring(path):gsub("^/", ""))
				end
			else
				util.log("E", "cleanup", "could not write " .. tostring(path))
			end
		end
	end
	state[KEYS_RENAMED_STATE] = true
	util.writeState(state)
	if total > 0 then
		util.log("I", "cleanup", "renamed " .. total .. " key binding(s) from the time of SharedCareer")
	end
	return total
end

--- Cleans up all layout files. Returns the number of removed apps.
function cleanup.run()
	local total, files = 0, 0
	for _, path in ipairs(layoutFiles()) do
		local ok, layout = pcall(jsonReadFile, path)
		if ok and type(layout) == "table" then
			local removed = cleanup.cleanLayout(layout)
			if removed > 0 then
				-- Back up only the first time, so the backup stays the original from before Career-Convoy.
				if not FS:fileExists(path .. BACKUP_SUFFIX) then
					local original = jsonReadFile(path)
					jsonWriteFile(path .. BACKUP_SUFFIX, original, true)
				end
				local wrote = pcall(jsonWriteFile, path, layout, true)
				if wrote then
					total = total + removed
					files = files + 1
				else
					util.log("E", "cleanup", "could not write " .. tostring(path))
				end
			end
		end
	end
	if total > 0 then
		util.log("I", "cleanup", string.format("removed %d Mileage app(s) from %d layout(s)", total, files))
		util.toast("info", "Removed Mileage leftovers from your UI layouts (" .. total .. ")", 6)
		notifyLayouts()
	end
	return total
end

--== Hooks =====================================================================

-- After the career start (then the layout files exist and the UI is ready).
function cleanup.onCareerActive(active)
	local config = util.config()
	if not active or done or not config or not util.isMP() then
		return
	end
	done = true
	local changed = false
	if config.cleanupMileageApps ~= false then
		local ok, removed = pcall(cleanup.run)
		if not ok then
			util.log("E", "cleanup", "cleanup failed: " .. tostring(removed))
		end
	end
	local okRename, renamed = pcall(cleanup.renameAppsOnce)
	if not okRename then
		util.log("E", "cleanup", "renaming Career-Convoy apps failed: " .. tostring(renamed))
	elseif renamed > 0 then
		changed = true
	end
	local okMove, moved = pcall(cleanup.moveAppsOnce)
	if not okMove then
		util.log("E", "cleanup", "moving Career-Convoy apps failed: " .. tostring(moved))
	elseif moved > 0 then
		changed = true
	end
	local okKeys, keysError = pcall(cleanup.renameKeysOnce)
	if not okKeys then
		util.log("E", "cleanup", "renaming old keys failed: " .. tostring(keysError))
	end
	if config.addApps ~= false then
		local ok, added = pcall(cleanup.addAppsOnce)
		if not ok then
			util.log("E", "cleanup", "Career-Convoy apps: " .. tostring(added))
		elseif added > 0 then
			changed = true
		end
	end
	if changed then
		notifyLayouts()
	end
end

function cleanup.onBeamMPServerLeave()
	done = false
end

function cleanup.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

cleanup.onInit = function()
	setExtensionUnloadMode(cleanup, "manual")
end

return cleanup
