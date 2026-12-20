-- Career-Convoy :: the phone (client.phone)
--
-- A phone in the game, the home for Career-Convoy apps. The home screen shows the server time,
-- how long until day or night (with a bar), the number of players and the app grid. Apps so far:
-- Jobs (jobs.lua), Tow (tow.lua), Straps (straps.lua), Fuel (fuel.lua), Bank (bank.lua), Garage
-- (garage.lua), Apps and Settings (the phone's own, registered here: Apps installs and removes
-- apps, Settings picks wallpaper and app icons, kept by the window on this PC, and whether the
-- welcome dialog shows at start, welcome.lua).
--
-- The UI is the app ui/modules/apps/CareerConvoy-Phone/: a small tab with a phone icon at the
-- right screen edge (below the menu); the phone itself opens above it. Key: F4 by default
-- (BeamMP key bindings, rebindable under Options → Controls → BeamMP).
-- Game menus (pause menu, map, garage, ...): the phone is put away when one opens, and the key
-- only puts it away while one is open (the game reports every screen with onUiChangedState).
--
-- Apps: Career-Convoy extensions register themselves here:
--   careerConvoy_phone.registerApp({id = "taxi", title = "Taxi", icon = "T", color = "#f5b800",
--                                   order = 10, onOpen = function() ... end, onClose = ...})
-- The phone shows every registered app on the home screen; a tap calls uiOpenApp(id), which
-- calls the app's onOpen; leaving the app (home, putting the phone away) calls uiCloseApp(id) ->
-- onClose. Apps are only listed while client.phone is on. Jobs, Tow, Straps, Fuel, Bank, Garage, Apps
-- and Settings have their own screens in the phone window (apps/<id>.html).
--
-- icon: the name of an icon in ui/careerConvoy/icons.svg ("jobs", "tow", ...), else a short text (letter).
-- color: the icon's color with the "Colors" app icons (Settings); the other icon themes don't use it.
-- removable: false for an app the player can't remove in the Apps app (Apps, Settings); default true.
-- onRemove: called when the player removes the app (e.g. Jobs: off duty).
--
-- Installed apps: the player removes and installs apps in the Apps app (uiInstall). The ones removed
-- are kept in state.json ("removedApps") and stay off the home screen; the others move up.
--
-- Calls: an extension can ring the phone (ring, e.g. taxiJobs.lua: a ride nearby while you are on
-- duty). The phone comes out and shows the call (title, two lines, Accept / Decline) until it is
-- answered (uiAnswer), the caller hangs up (hangUp) or it rings out (after its seconds, default
-- RING_SECONDS). Its onAnswer(accepted, missed) learns which; "Accept" also opens the app (and
-- page) the call names.
-- One call at a time, only while you drive (no game menu open).
--
-- guihooks: CareerConvoyPhone {enabled, apps = [{id, title, icon, color, removable, installed}],
--           welcomeAtStart} (state; welcomeAtStart: the switch "Show at start" in Settings, welcome.lua),
--           CareerConvoyPhoneToggle (key), CareerConvoyPhoneAway (a game menu is open),
--           CareerConvoyPhoneCall {call = {id, title, text, detail, icon, seconds, open = {app, page}}}
--           (a call rings; without call: it is over).
--           Time and players come with "CareerConvoyState" (menu.lua).

local phone = {}

local util

phone.KEY_ACTION = "careerConvoyPhone"
phone.KEY = "f4"
local RING_SECONDS = 15 -- s a call rings before it counts as missed (unless it names its own)

local apps = {} -- id -> {id, title, icon, color, order, removable, onOpen, onClose, onRemove}
local removed = nil -- id -> true: the apps the player removed (state.json "removedApps"), read once
local keyRegistered = false
local screen = "play" -- the game's current screen (UI route), from onUiChangedState
local call = nil -- the call that rings: {id, title, text, detail, icon, open, onAnswer, seconds, left}

local function enabled()
	local config = util.config()
	return config ~= nil and config.phone ~= false
end

local function trigger(name, data)
	if guihooks and type(guihooks.trigger) == "function" then
		guihooks.trigger(name, data or {})
	end
end

-- The apps the player removed, from state.json on first use.
local function removedApps()
	if not removed then
		removed = {}
		local list = util.readState().removedApps
		if type(list) == "table" then
			for _, id in ipairs(list) do
				if type(id) == "string" then
					removed[id] = true
				end
			end
		end
	end
	return removed
end

local function saveRemovedApps()
	local list = {}
	for id in pairs(removedApps()) do
		table.insert(list, id)
	end
	table.sort(list)
	local state = util.readState()
	state.removedApps = list
	util.writeState(state)
end

--- State for the phone window: on/off, the registered apps (sorted, without functions), each
--- with whether the player can remove it and whether it is installed, and whether the welcome
--- dialog shows at start (Settings).
function phone.state()
	local gone = removedApps()
	local list = {}
	for _, app in pairs(apps) do
		table.insert(list, {
			id = app.id,
			title = app.title,
			icon = app.icon,
			color = app.color,
			order = app.order,
			removable = app.removable,
			installed = not app.removable or not gone[app.id],
		})
	end
	table.sort(list, function(left, right)
		if left.order ~= right.order then
			return left.order < right.order
		end
		return left.title < right.title
	end)
	local welcome = util.extension("careerConvoy_welcome")
	return { enabled = enabled(), apps = list, welcomeAtStart = welcome and welcome.showsAtStart() }
end

--- Sends the state to the window (also after a change elsewhere, e.g. "Don't show again").
function phone.pushState()
	trigger("CareerConvoyPhone", phone.state())
end

--- Registers an app on the phone. def = {id, title, icon (icon name or short text), color, order,
--- removable (default true), onOpen, onClose, onRemove}.
function phone.registerApp(appDefinition)
	if type(appDefinition) ~= "table" or type(appDefinition.id) ~= "string" or appDefinition.id == "" then
		return false
	end
	apps[appDefinition.id] = {
		id = appDefinition.id,
		title = tostring(appDefinition.title or appDefinition.id),
		icon = tostring(appDefinition.icon or string.upper(appDefinition.id:sub(1, 1))),
		color = type(appDefinition.color) == "string" and appDefinition.color or "#ff6600",
		order = tonumber(appDefinition.order) or 100,
		removable = appDefinition.removable ~= false,
		onOpen = type(appDefinition.onOpen) == "function" and appDefinition.onOpen or nil,
		onClose = type(appDefinition.onClose) == "function" and appDefinition.onClose or nil,
		onRemove = type(appDefinition.onRemove) == "function" and appDefinition.onRemove or nil,
	}
	phone.pushState()
	return true
end

function phone.unregisterApp(id)
	if apps[id] then
		apps[id] = nil
		phone.pushState()
	end
end

--== From the window =============================================================

--- The window asks for the state when it opens.
function phone.uiRequest()
	phone.pushState()
end

--- A tap on an app icon.
function phone.uiOpenApp(id)
	local app = apps[id]
	if not app or not enabled() then
		return false
	end
	if app.onOpen then
		local ok, errorMessage = pcall(app.onOpen)
		if not ok then
			util.log("E", "phone", "app '" .. tostring(id) .. "' failed to open: " .. tostring(errorMessage))
		end
	end
	return true
end

--- The app was left (home screen, phone put away).
function phone.uiCloseApp(id)
	local app = apps[id]
	if not app or not app.onClose then
		return
	end
	local ok, errorMessage = pcall(app.onClose)
	if not ok then
		util.log("E", "phone", "app '" .. tostring(id) .. "' failed to close: " .. tostring(errorMessage))
	end
end

--- From the Apps app: installs (true) or removes (false) an app; removing it calls its onRemove.
--- Apps the player can't remove (Apps, Settings) and unknown ones stay as they are.
function phone.uiInstall(id, install)
	local app = apps[id]
	if not app or not app.removable then
		return false
	end
	local gone = removedApps()
	local removing = install ~= true and not gone[id]
	gone[id] = install ~= true or nil
	saveRemovedApps()
	if removing and app.onRemove then
		local ok, errorMessage = pcall(app.onRemove)
		if not ok then
			util.log("E", "phone", "app '" .. tostring(id) .. "' failed to remove: " .. tostring(errorMessage))
		end
	end
	phone.pushState()
	return true
end

-- Driving (no game menu open): "play", or the screen the game drives on right now (e.g. a mission's).
local function driving()
	if screen == "play" then
		return true
	end
	local menus = util.extension("ui_menuManager")
	return menus ~= nil and type(menus.getGameplayRoute) == "function" and screen == menus.getGameplayRoute()
end

--== Calls =========================================================================

local function pushCall()
	trigger("CareerConvoyPhoneCall", {
		call = call and {
			id = call.id,
			title = call.title,
			text = call.text,
			detail = call.detail,
			icon = call.icon,
			seconds = call.seconds,
			open = call.open,
		} or nil,
	})
end

-- The call is over: the phone stops ringing, the caller learns how it ended.
local function endCall(accepted, missed)
	local answeredCall = call
	call = nil
	pushCall()
	if answeredCall and answeredCall.onAnswer then
		local ok, errorMessage = pcall(answeredCall.onAnswer, accepted, missed)
		if not ok then
			util.log("E", "phone", "call '" .. tostring(answeredCall.id) .. "' failed: " .. tostring(errorMessage))
		end
	end
end

--- Rings the phone: def = {id, title, text, detail, icon, open = {app, page} (opened on Accept),
--- seconds (how long it rings, default RING_SECONDS), onAnswer = function(accepted, missed)}.
--- Returns false (nothing rings) while another call rings, the phone is off or a game menu is open.
function phone.ring(callDefinition)
	if
		call
		or not enabled()
		or not driving()
		or type(callDefinition) ~= "table"
		or type(callDefinition.id) ~= "string"
	then
		return false
	end
	local seconds = tonumber(callDefinition.seconds)
	seconds = seconds and seconds > 0 and seconds or RING_SECONDS
	call = {
		id = callDefinition.id,
		title = tostring(callDefinition.title or "Call"),
		text = callDefinition.text and tostring(callDefinition.text) or nil,
		detail = callDefinition.detail and tostring(callDefinition.detail) or nil,
		icon = callDefinition.icon and tostring(callDefinition.icon) or "phone",
		open = type(callDefinition.open) == "table" and callDefinition.open or nil,
		onAnswer = type(callDefinition.onAnswer) == "function" and callDefinition.onAnswer or nil,
		seconds = seconds,
		left = seconds,
	}
	pushCall()
	return true
end

--- The caller hangs up (e.g. someone else took the ride): the call ends, onAnswer is not called.
function phone.hangUp(id)
	if call and call.id == id then
		call = nil
		pushCall()
	end
end

--- Whether a call rings.
function phone.ringing()
	return call ~= nil
end

--- From the window: "Accept" (true) or "Decline" (false).
function phone.uiAnswer(accept)
	if call then
		endCall(accept == true, false)
	end
end

--== Key and game menus ==========================================================

local function registerKey()
	if keyRegistered then
		return
	end
	keyRegistered = true
	util.addKey("phone", phone.KEY_ACTION, {
		title = "Career-Convoy: phone",
		desc = "Takes the phone out or puts it away",
		default = phone.KEY,
		onDown = function()
			if not enabled() then
				return
			end
			trigger(driving() and "CareerConvoyPhoneToggle" or "CareerConvoyPhoneAway")
		end,
	})
end

--== Hooks =====================================================================

function phone.onUpdate(dtReal)
	if call then
		call.left = call.left - (tonumber(dtReal) or 0)
		if call.left <= 0 then
			endCall(false, true)
		end
	end
end

function phone.onBeamMPServerLeave()
	call = nil
end

function phone.onCareerActive(active)
	if active and util.isMP() then
		registerKey()
		phone.pushState()
	end
end

-- the game switched screens: put the phone away when a game menu opens
function phone.onUiChangedState(toState)
	screen = type(toState) == "string" and toState or "play"
	if not driving() then
		trigger("CareerConvoyPhoneAway")
	end
end

-- settings from the server changed (called by join.lua): phone on/off
function phone.onConfigChanged()
	phone.pushState()
end

function phone.onExtensionLoaded()
	util = extensions.careerConvoy_util
	phone.registerApp({ id = "apps", title = "Apps", icon = "apps", color = "#1597a8", order = 990, removable = false })
	phone.registerApp({
		id = "settings",
		title = "Settings",
		icon = "settings",
		color = "#6e7581",
		order = 1000,
		removable = false,
	})
end

phone.onInit = function()
	setExtensionUnloadMode(phone, "manual")
end

return phone
