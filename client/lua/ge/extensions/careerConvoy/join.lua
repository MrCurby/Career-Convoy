-- Career-Convoy :: career start on join (client)
--
-- Flow:
--   1. map loaded (onWorldReadyState 2)       -> convoy_hello to the server
--   2. server sends the settings (convoy_config)  -> the player chooses a save (saveChoice.lua;
--      guests, and everyone with client.chooseSave = false, get the default save), then start the
--      career:
--        default save = username from the server (fixed per BeamMP account, see the server's
--        profiles.json) + client.saveSuffix. Without a username: the BeamMP name.
--        Start mode "freshStart" (open world, no single-player tutorial in a shared
--        world); protected by careerConvoy_protect (otherwise remote cars get
--        deleted)
--      Also: apply game settings from the server (simple vehicles) and lock the console /
--      world editor; the player's own values are restored when leaving.
--
--   3. wait until career_career.isActive() and the loading screens are gone, and until the save
--      has its ID (a new one is saved once for that, see saves.lua)
--        -> convoy_careerResult {ok = true, saveName, saveId, isDefault}
--      Loading another save later is not allowed: convoy_saveSwitched, the server drops the player.
--      If the start hangs, the loading screens are released after JOIN_TIMEOUT and the
--      error is reported to the server (instead of being stuck in a loading screen forever).
--
-- Important: createOrLoadCareerAndStart(name, saveFolder, startingOptions) – the third parameter
-- is a table. A boolean is silently ignored.
--
-- Messages: the server's join.lua (convoy_hello, convoy_config, convoy_careerResult,
-- convoy_saveSwitched) and settings.lua
-- (convoy_configUpdate: convoy set client.* or the menu).

local join = {}

local util

local JOIN_TIMEOUT = 60
local CAREER_WAIT_TIMEOUT = 30
local SAVE_ID_TIMEOUT = 30
local SAVE_ID_INTERVAL = 0.5 -- s between looking for the ID of a new save
local CAREER_SCREENS = { "careerActivate", "careerVehicles" }

local config = nil
local helloSent = false
local started = false
local waiting = nil -- {since}: settings received, career_career not loaded yet
local choosing = false -- the save dialog is open
local starting = nil -- {since}: start in progress
local identifying = nil -- {since, lookAt}: the career runs, its save has no ID yet
local reported = false
local readyOk = false -- career start reported as successful (loading screens gone)
local currentSave = nil -- the running save, see saves.current

function join.getConfig()
	return config
end

--- true as soon as the career runs completely and the loading screens are gone.
function join.isReady()
	return readyOk
end

function join.isStarted()
	return started
end

--== Locking input (console / world editor) ===================================

local function applyInputBlocks()
	local filter = extensions.core_input_actionFilter
	if not filter or not config then
		return
	end
	local blocked = {}
	if not config.allowConsole then
		table.insert(blocked, "toggleConsoleNG")
	end
	if not config.allowWorldEditor then
		table.insert(blocked, "editorToggle")
		table.insert(blocked, "editorSafeModeToggle")
		table.insert(blocked, "objectEditorToggle")
	end
	filter.setGroup("careerConvoy", blocked)
	filter.addAction(0, "careerConvoy", #blocked > 0)
end

local function clearInputBlocks()
	local filter = extensions.core_input_actionFilter
	if not filter then
		return
	end
	filter.setGroup("careerConvoy", {})
	filter.addAction(0, "careerConvoy", false)
end

--== Simplified vehicles ("simple vehicles") ===================================
-- Two game settings, set by the server:
--   trafficSimpleVehicles  (BeamNG) our own traffic spawns as the "simple_traffic" model.
--                          BeamMP sends exactly this config to everyone, i.e. the
--                          traffic is then the simple model on EVERY PC.
--   simplifyRemoteVehicles (BeamMP) other players' cars are built locally as a simple
--                          model (only for 17 standard models). Saves performance,
--                          but looks plainer.
--   trafficAllowMods       (BeamNG) mod vehicles in our own traffic. Off: a mod car the
--                          others don't have would be missing on their PCs (they drive
--                          through it, its owner sees them crash into it).
-- The player's own values are remembered and restored when leaving.

local GAME_SETTINGS = { "trafficSimpleVehicles", "simplifyRemoteVehicles", "trafficAllowMods" }
local userSettings = nil

local function applyGameSettings()
	if not config or type(settings) ~= "table" or type(settings.setValue) ~= "function" then
		return
	end
	if not userSettings then
		userSettings = {}
		for _, key in ipairs(GAME_SETTINGS) do
			userSettings[key] = settings.getValue(key)
		end
	end
	for _, key in ipairs(GAME_SETTINGS) do
		if type(config[key]) == "boolean" and settings.getValue(key) ~= config[key] then
			settings.setValue(key, config[key])
		end
	end
end

local function restoreGameSettings()
	if not userSettings or type(settings) ~= "table" then
		return
	end
	for key, value in pairs(userSettings) do
		if value ~= nil then
			settings.setValue(key, value)
		end
	end
	userSettings = nil
end

--== Loading screen ============================================================

local function loadingOpen(tag)
	return core_gamestate
		and type(core_gamestate.getLoadingStatus) == "function"
		and core_gamestate.getLoadingStatus(tag) == true
end

local function openCareerScreens()
	local open = {}
	for _, tag in ipairs(CAREER_SCREENS) do
		if loadingOpen(tag) then
			table.insert(open, tag)
		end
	end
	return open
end

local function releaseCareerScreens()
	-- The career's own handler also cleans up on the traffic loading screen.
	if
		loadingOpen("careerVehicles")
		and career_modules_playerDriving
		and type(career_modules_playerDriving.onTrafficOrParkingReady) == "function"
	then
		pcall(career_modules_playerDriving.onTrafficOrParkingReady)
	end
	for _, tag in ipairs(openCareerScreens()) do
		core_gamestate.requestExitLoadingScreen(tag)
		util.log("W", "join", "released loading screen '" .. tag .. "'")
	end
	if extensions.ui_router and type(extensions.ui_router.navigate) == "function" then
		pcall(extensions.ui_router.navigate, "play")
	end
end

-- The name of the account's save. The server gives the username per BeamMP account (it stays the
-- same when renamed). Without one (the server doesn't know the player yet): the BeamMP name.
local function username()
	return type(config.username) == "string" and config.username ~= "" and config.username
		or (MPConfig and MPConfig.getNickname and MPConfig.getNickname())
		or "player"
end

-- The folder of the default save.
local function defaultFolder()
	return util.profileName(username(), config.saveSuffix)
end

local function report(ok, reason)
	if reported then
		return
	end
	reported = true
	readyOk = ok == true
	util.send(
		"convoy_careerResult",
		{
			ok = ok,
			reason = reason and tostring(reason):sub(1, 200) or nil,
			saveName = currentSave and currentSave.name,
			saveId = currentSave and currentSave.id,
			isDefault = currentSave ~= nil and currentSave.folder == defaultFolder(),
		}
	)
	if ok then
		util.log("I", "join", "career running")
	else
		util.log("E", "join", "career start failed: " .. tostring(reason))
		util.toast("error", "Career could not start: " .. tostring(reason), 15)
	end
end

--== Starting the career =======================================================

-- save: the folder of a save that exists, or the name of a new one
local function callStart(save)
	return career_career.createOrLoadCareerAndStart(save, false, { startMode = "freshStart" })
end

-- choice: {folder} of a save that exists (the default one is made if it doesn't) or {name} of a new one
local function beginStart(choice)
	choosing = false
	local save = choice.name or choice.folder
	util.log("I", "join", "starting career with " .. (choice.name and "new save '" or "save '") .. save .. "'")
	starting = { since = os.clockhp() }
	started = true

	local traffic = util.extension("careerConvoy_traffic")
	if traffic then
		traffic.arm(config)
	end

	local protect = util.extension("careerConvoy_protect")
	local ok, result = protect.run(callStart, save)
	if not ok then
		starting = nil
		releaseCareerScreens()
		report(false, result)
		return
	end
	if result == false then
		starting = nil
		releaseCareerScreens()
		report(false, "save '" .. save .. "' could not be loaded")
	end
end

-- The save dialog first; without it the career starts right away with the default save.
local function chooseSave()
	waiting = nil
	choosing = true
	local saveChoice = util.extension("careerConvoy_saveChoice")
	local asked = config.chooseSave == true
		and not config.isGuest
		and saveChoice
		and saveChoice.ask(defaultFolder(), username() .. tostring(config.saveSuffix or ""), beginStart)
	if not asked then
		beginStart({ folder = defaultFolder() })
	end
end

-- The career runs: tell the server which save it is, once the save has its ID.
local function identifySave()
	local now = os.clockhp()
	if now < identifying.lookAt then
		return
	end
	identifying.lookAt = now + SAVE_ID_INTERVAL
	currentSave = util.extension("careerConvoy_saves").current()
	if currentSave and currentSave.id then
		identifying = nil
		report(true)
		util.extension("careerConvoy_saveChoice").remember(currentSave.folder)
	elseif now - identifying.since > SAVE_ID_TIMEOUT then
		identifying = nil
		report(false, "the save could not be written")
	elseif not identifying.saved then
		identifying.saved = util.saveCareer("join")
	end
end

local function careerRuns()
	starting = nil
	identifying = { since = os.clockhp(), lookAt = 0 }
	identifySave()
end

local function updateStart()
	if waiting then
		if career_career and type(career_career.createOrLoadCareerAndStart) == "function" then
			chooseSave()
		elseif os.clockhp() - waiting.since > CAREER_WAIT_TIMEOUT then
			waiting = nil
			report(false, "career module not available")
		end
		return
	end
	if identifying then
		identifySave()
		return
	end
	if not starting then
		return
	end
	local open = openCareerScreens()
	if util.careerActive() and #open == 0 then
		careerRuns()
		local garageComputers = util.extension("careerConvoy_garageComputers")
		if garageComputers then
			garageComputers.ensurePatches()
		end
		return
	end
	if os.clockhp() - starting.since > JOIN_TIMEOUT then
		starting = nil
		releaseCareerScreens()
		if util.careerActive() then
			-- The career runs, only the loading screen hung (often: traffic never reports "ready").
			careerRuns()
		else
			report(false, "start did not finish within " .. JOIN_TIMEOUT .. " s")
		end
	end
end

--== Server messages ===========================================================

local function receiveConfig(data)
	local decoded = util.decode(data)
	if not decoded then
		report(false, "server settings could not be read")
		return
	end
	config = decoded
	applyInputBlocks()
	applyGameSettings()
	if started or waiting or choosing then
		return
	end
	if decoded.serverVersion and decoded.serverVersion ~= util.VERSION then
		util.log("W", "join", "server version " .. tostring(decoded.serverVersion) .. ", client " .. util.VERSION)
	end
	if career_career and type(career_career.createOrLoadCareerAndStart) == "function" then
		chooseSave()
	else
		waiting = { since = os.clockhp() }
	end
end

local function receiveConfigUpdate(data)
	local decoded = util.decode(data)
	if not decoded then
		return
	end
	config = decoded
	applyInputBlocks()
	applyGameSettings()
	local vehicles = util.extension("careerConvoy_vehicles")
	if vehicles then
		vehicles.onConfigChanged()
	end
	local traffic = util.extension("careerConvoy_traffic")
	if traffic and started and type(decoded.trafficShare) == "table" then
		traffic.applyLive(decoded.trafficShare.road, decoded.trafficShare.parked)
	end
	local players = util.extension("careerConvoy_players")
	if players and players.onConfigChanged then
		players.onConfigChanged()
	end
	local nodeGrabber = util.extension("careerConvoy_nodeGrabber")
	if nodeGrabber and nodeGrabber.onConfigChanged then
		nodeGrabber.onConfigChanged()
	end
	local phone = util.extension("careerConvoy_phone")
	if phone and phone.onConfigChanged then
		phone.onConfigChanged()
	end
	for _, name in ipairs({ "careerConvoy_rope", "careerConvoy_tow", "careerConvoy_straps" }) do
		local ropes = util.extension(name)
		if ropes and ropes.onConfigChanged then
			ropes.onConfigChanged()
		end
	end
	local jobs = util.extension("careerConvoy_jobs")
	if jobs and jobs.onConfigChanged then
		jobs.onConfigChanged()
	end
	-- Update the menu immediately (for everyone who has it open right now)
	local menu = util.extension("careerConvoy_menu")
	if menu then
		menu.onSettingsChanged()
	end
end

--== Hooks =====================================================================

function join.onWorldReadyState(state)
	if state == 2 and not helloSent and util.isMP() then
		helloSent = true
		util.send("convoy_hello", { version = util.VERSION })
		util.log("I", "join", "map loaded, settings requested")
	end
end

function join.onUpdate()
	if waiting or starting or identifying then
		local ok, errorMessage = pcall(updateStart)
		if not ok then
			waiting, starting, identifying = nil, nil, nil
			report(false, errorMessage)
		end
	end
end

-- A career starts: another save than the one the server knows (loaded from the game's menu)?
function join.onCareerActive(active)
	if not active or not readyOk or not util.isMP() then
		return
	end
	local save = util.extension("careerConvoy_saves").current()
	if save and save.folder ~= currentSave.folder then
		util.send("convoy_saveSwitched", {})
	end
end

function join.onBeamMPServerLeave()
	clearInputBlocks()
	restoreGameSettings()
	config, helloSent, started, waiting, starting, reported, currentSave = nil, false, false, nil, nil, false, nil
	readyOk, choosing, identifying = false, false, nil
end

function join.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_config", receiveConfig)
	util.on("convoy_configUpdate", receiveConfigUpdate)
	util.log("I", "join", "Career-Convoy " .. util.VERSION .. " loaded")
	-- The mod was reloaded while the map was already ready.
	if rawget(_G, "worldReadyState") == 2 then
		join.onWorldReadyState(2)
	end
end

function join.onExtensionUnloaded()
	clearInputBlocks()
	restoreGameSettings()
end

join.onInit = function()
	setExtensionUnloadMode(join, "manual")
end

return join
