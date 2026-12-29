-- Career-Convoy :: choosing the save on join, before the career starts (client)
--
-- Over the whole screen: the saves on this PC (saves.lua), with "New save" and a pencil to rename one.
-- The save played last on this server is picked already (state.json, lastSaves), else the default one.
-- The dialog is part of the Career-Convoy menu, which is only in the career layout. BeamMP shows
-- its own layout until the career starts, so the career layout is switched on early; the career
-- start sets it again anyway. A message of the server (e.g. a wrong version) is shown first.
-- If the menu never shows the dialog, the picked save starts after SHOW_TIMEOUT: nobody is stuck.
-- Server switch: client.chooseSave = false starts the default save (join.lua doesn't ask then).

local saveChoice = {}

local util

local SHOW_TIMEOUT = 60 -- s
local RESEND = 2 -- s between sending the dialog again until the menu shows it
local DIALOG = "saveChoice"

-- {since, onChosen, defaultFolder, wantedName, newName, list, selected, sentAt (to the menu), shown (by the menu)}
local open = nil

local function welcome()
	return util.extension("careerConvoy_welcome")
end

local function saves()
	return util.extension("careerConvoy_saves")
end

-- The server we are on, as the key in lastSaves.
local function serverKey()
	local server = MPCoreNetwork and MPCoreNetwork.getCurrentServer and MPCoreNetwork.getCurrentServer()
	return type(server) == "table" and tostring(server.ip) .. ":" .. tostring(server.port) or "server"
end

local function hasFolder(list, folder)
	for _, save in ipairs(list) do
		if save.folder == folder then
			return true
		end
	end
	return false
end

local function sendDialog(message)
	open.sentAt = os.clockhp()
	welcome().open({
		kind = DIALOG,
		items = {},
		buttons = {},
		saves = { list = open.list, selected = open.selected, newName = open.newName, message = message },
	})
end

-- The game draws its minimap over the UI, so it would cover the dialog.
local function showMinimap(visible)
	local minimapInfo = util.extension("ui_apps_minimap_additionalInfo")
	if minimapInfo and minimapInfo.setVisible then
		minimapInfo.setVisible(visible)
	end
end

-- The save is chosen: {folder} of one that exists or {name} of a new one.
local function choose(choice)
	local onChosen = open.onChosen
	open = nil
	showMinimap(true)
	welcome().close(DIALOG)
	onChosen(choice)
end

local function refresh()
	open.list = saves().list()
	open.newName = saves().freeName(open.wantedName)
	if not hasFolder(open.list, open.selected) then
		open.selected = open.list[1] and open.list[1].folder or nil
	end
end

--- Lets the player choose; onChosen({folder} or {name}) is called once. defaultFolder: the default
--- save, which may not exist yet; wantedName: the name to suggest for a new save. Returns false if
--- the dialog can't be shown.
function saveChoice.ask(defaultFolder, wantedName, onChosen)
	if not welcome() or not saves() or not core_gamestate or type(core_gamestate.setGameState) ~= "function" then
		return false
	end
	local lastSaves = util.readState().lastSaves
	open = {
		since = os.clockhp(),
		onChosen = onChosen,
		defaultFolder = defaultFolder,
		wantedName = wantedName,
		selected = type(lastSaves) == "table" and lastSaves[serverKey()] or defaultFolder,
	}
	local ok, errorMessage = pcall(function()
		open.list = saves().list()
		if not hasFolder(open.list, open.selected) then
			open.selected = defaultFolder
		end
		refresh()
	end)
	if not ok then
		open = nil
		util.log("E", "saveChoice", "could not read the saves: " .. tostring(errorMessage))
		return false
	end
	core_gamestate.setGameState(nil, "career")
	return true
end

--- Remembers the running save for the next join on this server.
function saveChoice.remember(folder)
	local state = util.readState()
	state.lastSaves = type(state.lastSaves) == "table" and state.lastSaves or {}
	state.lastSaves[serverKey()] = folder
	util.writeState(state)
end

--== From the dialog (app.js) ==================================================
-- Names come percent-encoded.

--- The menu shows the dialog now.
function saveChoice.uiShown()
	if open and not open.shown then
		open.shown = true
		util.log("I", "saveChoice", string.format("dialog shown with %d save(s)", #open.list))
	end
end

function saveChoice.uiPlay(folderText)
	local folder = util.decodedText(folderText)
	if open and hasFolder(open.list, folder) then
		choose({ folder = folder })
	end
end

function saveChoice.uiCreate(nameText)
	if not open then
		return
	end
	local name, problem = saves().checkedName(util.decodedText(nameText))
	if name then
		choose({ name = name })
	else
		sendDialog(problem)
	end
end

function saveChoice.uiRename(folderText, nameText)
	local folder = util.decodedText(folderText)
	if not open or not hasFolder(open.list, folder) then
		return
	end
	local name, problem = saves().checkedName(util.decodedText(nameText), folder)
	if name and not saves().rename(folder, name) then
		problem = "Could not rename."
	end
	if not problem then
		open.selected = folder
		refresh()
	end
	sendDialog(problem)
end

--== Hooks =====================================================================

function saveChoice.onUpdate()
	if not open then
		return
	end
	if open.shown then
		showMinimap(false) -- every frame: the minimap may load later
		return
	end
	local now = os.clockhp()
	-- the game rebuilds its UI a few times while joining: a dialog sent meanwhile can get lost
	if now - (open.sentAt or -math.huge) > RESEND and not welcome().isOpen("server") then
		sendDialog()
	end
	if now - open.since > SHOW_TIMEOUT then
		util.log("W", "saveChoice", "the dialog was not shown, starting without it")
		choose({ folder = open.selected or open.defaultFolder })
	end
end

function saveChoice.onBeamMPServerLeave()
	open = nil
	showMinimap(true)
end

function saveChoice.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

saveChoice.onInit = function()
	setExtensionUnloadMode(saveChoice, "manual")
end

return saveChoice
