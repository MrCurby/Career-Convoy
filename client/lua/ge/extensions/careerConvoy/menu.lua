-- Career-Convoy :: the Career-Convoy menu (the window with the steering wheel)
--
-- The window is ui/modules/apps/CareerConvoy-Menu/. This extension gives it its state: every
-- second and right after a change, guihook "CareerConvoyState" with
--   time of day        environment.lua (timeState; the time controls are there too)
--   "Traffic", "Options" tabs   the settings below (settingsState)
--   "Players" tab      players.lua
--   fuel prices        fuel.lua (only while the Fuel app is open; the phone reads the same guihook)
-- The phone's home screen uses the same state (time, players, connection).
--
-- Only while someone looks: the windows report what is visible with uiVisible(view, on) –
--   "menu"   the menu is expanded
--   "phone"  the phone is out
--   "fuel"   the Fuel app is open on the phone
-- They report on every change and again every 2 s while visible; a view counts as visible for
-- VIEW_LEASE seconds after its last report. So a lost report or a reloaded extension fixes itself
-- within 2 s, and a window that vanished without saying so stops the updates after VIEW_LEASE.
-- Nothing visible: no state is built or sent. A view that becomes visible gets the state at once.
-- The prices at the pumps and on the signs don't depend on this (fuel.lua applies them itself).
--
-- Settings ("Traffic" and "Options" tabs): every player may change them; the server checks
-- the value, saves it and sends it to EVERYONE (convoy_configUpdate) – so it applies everywhere
-- the same way.
--
-- What applies live:
--   Driving / parked cars per player        immediately (shows/hides cars from the pool,
--                                           see traffic.lua); more than the pool only on
--                                           the next join
--   AI driving style                        within 3 s (traffic.lua)
--   Collision with cars / players on foot   within 1 s (vehicles.lua)
--   Synced traffic lights, server limits    immediately (server)
--
-- Messages: the server's settings.lua (convoy_setSetting).
--
-- Menu key (default F7, rebindable under Options → Controls → BeamMP): collapses/expands the
-- window (guihook "CareerConvoyToggle").

local menu = {}

local util

-- Keys the menu may change (must match the MENU list in the server's settings.lua).
local KEYS = {
	["client.roadTraffic"] = true,
	["client.parkedTraffic"] = true,
	["client.trafficAggression"] = true,
	["client.remoteVehicleGhost"] = true,
	["client.remoteUnicycleGhost"] = true,
	["server.trafficSignalSync"] = true,
	["server.roadTrafficTotal"] = true,
	["server.parkedTrafficTotal"] = true,
	["client.showPlayerStatus"] = true,
}

menu.KEY_ACTION = "careerConvoyMenu"
menu.KEY = "f7"
local keyRegistered = false

--- State for the window, or nil without server settings.
function menu.settingsState()
	local config = util.config()
	if type(config) ~= "table" then
		return nil
	end
	local ui = type(config.ui) == "table" and config.ui or {}
	local traffic = util.extension("careerConvoy_traffic")
	local share = type(config.trafficShare) == "table" and config.trafficShare or {}
	return {
		canEdit = ui.allowPlayerSettings == true,
		roadTraffic = config.roadTraffic,
		parkedTraffic = config.parkedTraffic,
		trafficAggression = config.trafficAggression,
		remoteVehicleGhost = config.remoteVehicleGhost == true,
		remoteUnicycleGhost = config.remoteUnicycleGhost == true,
		showPlayerStatus = config.showPlayerStatus ~= false,
		trafficSignalSync = ui.trafficSignalSync ~= false,
		roadTrafficTotal = ui.roadTrafficTotal,
		parkedTrafficTotal = ui.parkedTrafficTotal,
		players = ui.players,
		-- what this player gets right now (server limit shared) and how far it goes live
		shareRoad = share.road,
		shareParked = share.parked,
		poolRoad = traffic and traffic.pool and traffic.pool.road or nil,
		poolParked = traffic and traffic.pool and traffic.pool.parked or nil,
	}
end

--- From the window: change a setting for everyone.
function menu.uiSetSetting(key, value)
	if not KEYS[key] or not util.isMP() then
		return
	end
	util.send("convoy_setSetting", { key = key, value = value })
end

--== Window state ================================================================

--- Everything the menu window (and the phone) shows.
function menu.state()
	local environment = util.extension("careerConvoy_environment")
	local state = environment and environment.timeState() or {}
	state.connected = util.isMP() and util.careerActive()
	state.settings = menu.settingsState()
	local players = util.extension("careerConvoy_players")
	if players then
		state.players = players.state()
	end
	-- fuel: the station list while the Fuel app is open (nil = no stations on this map);
	-- false while it is closed, so the phone keeps its last list instead of an empty one
	if menu.isVisible("fuel") then
		local fuel = util.extension("careerConvoy_fuel")
		if fuel then
			local ok, overview = pcall(fuel.overview)
			if ok then
				state.fuel = overview
			end
		end
	else
		state.fuel = false
	end
	return state
end

local function send()
	if guihooks and type(guihooks.trigger) == "function" then
		guihooks.trigger("CareerConvoyState", menu.state())
	end
end

--== Who looks =================================================================

local VIEW_LEASE = 5 -- s a view counts as visible after its last report (windows: every 2 s)
local VIEWS = { menu = true, phone = true, fuel = true }
local views = {} -- view -> seconds since its last report (only visible views)

function menu.isVisible(view)
	return views[view] ~= nil
end

function menu.anyVisible()
	return next(views) ~= nil
end

--- Sends the state if a window shows it right now.
function menu.push()
	if menu.anyVisible() then
		send()
	end
end

--- From the windows: view ("menu", "phone", "fuel") is visible (true) or not (false).
--- A view that becomes visible gets the state right away.
function menu.uiVisible(view, on)
	if not VIEWS[view] then
		return
	end
	if on == true then
		local wasVisible = views[view] ~= nil
		views[view] = 0
		if not wasVisible then
			send()
		end
	else
		views[view] = nil
	end
end

-- Called by a window when it is (re)built, so it isn't empty until the next second.
function menu.uiRequest()
	send()
end

-- New settings from the server (someone changed something in the menu): show them right
-- away, not only on the next one-second tick. Called by join.lua (convoy_configUpdate) and
-- players.lua.
function menu.onSettingsChanged()
	menu.push()
end

local since = 1

function menu.onUpdate(dtReal)
	local seconds = tonumber(dtReal) or 0
	for view, age in pairs(views) do
		age = age + seconds
		views[view] = age <= VIEW_LEASE and age or nil
	end
	since = since + seconds
	if since < 1 then
		return
	end
	since = 0
	if util.isMP() then
		menu.push()
	end
end

--== Key =======================================================================

local function registerKey()
	if keyRegistered then
		return
	end
	keyRegistered = true
	util.addKey("menu", menu.KEY_ACTION, {
		title = "Career-Convoy: show/hide menu",
		desc = "Expands or collapses the Career-Convoy menu",
		default = menu.KEY,
		onDown = function()
			if guihooks then
				guihooks.trigger("CareerConvoyToggle", {})
			end
		end,
	})
end

--== Hooks =====================================================================

function menu.onCareerActive(active)
	if active and util.isMP() and util.config() then
		registerKey()
	end
end

function menu.onBeamMPServerLeave()
	keyRegistered = false
	views = {}
end

function menu.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

menu.onInit = function()
	setExtensionUnloadMode(menu, "manual")
end

return menu
