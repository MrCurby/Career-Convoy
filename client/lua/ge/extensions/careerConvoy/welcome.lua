-- Career-Convoy :: welcome dialog on join
--
-- A few seconds after the career has finished loading, the Career-Convoy menu window shows
-- a dialog with the most important features (the casino only on a map that has it). Buttons:
--   "Got it"            closes the dialog (it comes back on the next join)
--   "Don't show again"  remembers that in settings/careerConvoy/state.json (welcomeHidden) on
--                       this PC – the dialog no longer shows on join
-- The phone's Settings app shows the same choice as the switch "Show at start" and can turn it
-- back on (showsAtStart, uiShowAtStart; the phone gets it with its state, phone.lua).
-- It also shows messages from the server (convoy_dialog) as a dialog.
-- Clicking the steering-wheel logo in the Career-Convoy menu shows the dialog again at any time (show(true)).
-- Server switch: client.showWelcome = false shows it to nobody.
--
-- Messages: the server's util.lua (convoy_dialog).

local welcome = {}

local util

local DELAY = 3 -- seconds after the career has finished loading

local shownThisJoin = false
local pending = nil -- dialog that is still waiting for a button press (see openDialog)
local buttonHandlers = {} -- dialog kind -> onButton(action) of the extension that opened it (welcome.open)
local waitTime = 0 -- seconds since "career finished loading" while the dialog is pending

welcome.TITLE = "Welcome to Career-Convoy"

--- Content of the welcome dialog (plain text, no HTML – the window builds the layout).
--- The casino line only on a map with the casino (casinoRoom.lua).
function welcome.content()
	local items = {
		{ head = "Your save:", text = "money, cars and progress stay yours." },
		{ head = "One world:", text = "same traffic, time and traffic lights." },
		{ head = "Menu (F7):", text = "time, traffic, options, players." },
		{ head = "Phone (F4):", text = "Jobs, Tow and Fuel apps." },
		{ head = "Chat:", text = "/pay <name> <amount> sends money." },
	}
	local casinoRoom = util.extension("careerConvoy_casinoRoom")
	if casinoRoom and casinoRoom.isPlaced() then
		table.insert(items, { head = "Casino:", text = "cards and slots. Find it on the map." })
	end
	return {
		kind = "welcome",
		title = welcome.TITLE,
		intro = "Play the BeamNG career together.",
		items = items,
		outro = "Click the steering wheel in the menu to see this again.",
		buttons = {
			{ label = "Don't show again", action = "never" },
			{ label = "Got it", action = "ok", primary = true },
		},
	}
end

-- Dialogs are shown by the Career-Convoy menu window itself (guihook "CareerConvoyDialog"), as
-- a card in the middle of the screen. BeamMP's dialog (MPGameNetwork.spawnUiDialog) is
-- deliberately NOT used: it relies on the old Angular UI and in BeamNG 0.40 it opened the
-- main menu instead of showing a dialog (0.8.1).
--
-- The dialog stays in `pending` until a button is pressed: if the window is not visible
-- right now (e.g. main menu open, where BeamNG hides all apps), it rebuilds itself later,
-- asks via uiRequestDialog() and shows it then (bug in 0.8.2).
local function openDialog(dialog)
	pending = dialog
	if guihooks and type(guihooks.trigger) == "function" then
		guihooks.trigger("CareerConvoyDialog", dialog)
		return true
	end
	return false
end

--- Shows the dialog. force = true: even if "Don't show again" was chosen (click on the logo).
function welcome.show(force)
	if not force then
		local config = util.config()
		if not config or config.showWelcome == false or not welcome.showsAtStart() then
			return false
		end
	end
	return openDialog(welcome.content())
end

--- Shows a dialog of another extension (e.g. the license shop, the cash bag). onButton(action):
--- optional, called when a button of it is pressed.
function welcome.open(dialog, onButton)
	buttonHandlers[dialog.kind] = onButton
	return openDialog(dialog)
end

--- Whether a dialog of this kind is open right now.
function welcome.isOpen(kind)
	return pending ~= nil and pending.kind == kind
end

--- Closes the dialog of this kind, if it is open.
function welcome.close(kind)
	if not welcome.isOpen(kind) then
		return
	end
	pending, buttonHandlers[kind] = nil, nil
	if guihooks and type(guihooks.trigger) == "function" then
		guihooks.trigger("CareerConvoyDialog", nil)
	end
end

--- From the window: a button in the dialog was pressed.
function welcome.uiDialogButton(kind, action)
	pending = nil
	if kind == "welcome" and action == "never" then
		welcome.uiShowAtStart(false)
	end
	local onButton = buttonHandlers[kind]
	buttonHandlers[kind] = nil
	if onButton then
		onButton(action)
	end
end

--- From the window while it builds itself: send the open dialog (if any) again.
function welcome.uiRequestDialog()
	if pending and guihooks and type(guihooks.trigger) == "function" then
		guihooks.trigger("CareerConvoyDialog", pending)
	end
end

--== Back into the game if the main menu is open ==============================
-- In BeamNG 0.40 you sometimes land in the main menu on join: the switch to the driving
-- screen from loading the map (BeamMP) and the one from the career start overlap, and
-- the game then goes to "menu" (beamng.log: "routeChangeComplete transition id mismatch",
-- then "Transition started: menu"). Once after the career start, switch back to "play".

local function currentRoute(router)
	for _, name in ipairs({ "getCurrentRoute", "getCurrentRouteName", "getRoute", "getCurrentState" }) do
		if type(router[name]) == "function" then
			local ok, result = pcall(router[name])
			if ok then
				if type(result) == "table" then
					result = result.name or result.path or result.route
				end
				if type(result) == "string" then
					return result
				end
			end
		end
	end
	return nil
end

function welcome.ensurePlayScreen()
	local router = util.extension("ui_router")
	if not router or type(router.navigate) ~= "function" then
		util.log("W", "welcome", "ui_router not available, cannot leave the main menu")
		return false
	end
	local route = currentRoute(router)
	if route and route ~= "menu" and route ~= "menu.mainmenu" then
		util.log("D", "welcome", "screen after career start: " .. route)
		return false
	end
	local ok, errorMessage = pcall(router.navigate, "play")
	util.log(
		ok and "I" or "E",
		"welcome",
		"switched to the driving screen (route was "
			.. tostring(route or "unknown")
			.. ")"
			.. (ok and "" or (": " .. tostring(errorMessage)))
	)
	return ok
end

--- Message from the server (guest notice, version mismatch, career does not start): as a dialog.
local function receiveDialog(data)
	local message = util.decode(data)
	if not message or type(message.title) ~= "string" then
		return
	end
	openDialog({
		kind = "server",
		title = message.title,
		intro = tostring(message.body or ""),
		items = {},
		warning = message.warning == true,
		buttons = { { label = "OK", action = "ok", primary = true } },
	})
end

--- Whether the dialog shows on join on this PC (not after "Don't show again").
function welcome.showsAtStart()
	return not util.readState().welcomeHidden
end

--- "Don't show again" in the dialog (false) and the switch "Show at start" in the phone's
--- Settings app: kept in state.json, then the phone shows the new state.
function welcome.uiShowAtStart(shown)
	local state = util.readState()
	state.welcomeHidden = shown ~= true or nil
	if util.writeState(state) then
		util.log(
			"I",
			"welcome",
			shown == true and "welcome dialog shown at start again" or "welcome dialog will not be shown again"
		)
	end
	local phone = util.extension("careerConvoy_phone")
	if phone then
		phone.pushState()
	end
end

--== Hooks =====================================================================

-- Only once the mod has reported the career as ready (all loading screens gone), then another
-- DELAY seconds. Earlier, the dialog would appear behind the loading screen and be closed
-- again on the switch to the driving screen (as in 0.8.0).
function welcome.onUpdate(dtReal)
	if shownThisJoin or not util.isMP() then
		return
	end
	local join = util.extension("careerConvoy_join")
	if not join or type(join.isReady) ~= "function" or not join.isReady() or not util.careerActive() then
		waitTime = 0
		return
	end
	waitTime = waitTime + (tonumber(dtReal) or 0)
	if waitTime < DELAY then
		return
	end
	shownThisJoin = true
	welcome.ensurePlayScreen()
	local shown = welcome.show(false)
	util.log(
		"I",
		"welcome",
		shown and "welcome dialog shown" or "welcome dialog skipped (don't show again / switched off)"
	)
end

function welcome.onBeamMPServerLeave()
	shownThisJoin, waitTime, pending, buttonHandlers = false, 0, nil, {}
end

function welcome.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_dialog", receiveDialog)
end

welcome.onInit = function()
	setExtensionUnloadMode(welcome, "manual")
end

return welcome
