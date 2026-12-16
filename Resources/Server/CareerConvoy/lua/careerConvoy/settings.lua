-- Career-Convoy :: settings for the players, and changing them live (server)
--
-- What a client gets (convoy_config on join, convoy_configUpdate on changes): all client.* settings, its
-- traffic share, the car limit (carLimit, MaxCars), and under "ui" the server values that the
-- Career-Convoy menu shows.
-- A setting changes with "convoy set" on the console or, for the few settings in MENU_SETTINGS,
-- from the Career-Convoy menu (convoy_setSetting); it is saved and applies to everyone at once.
-- The settings themselves and config.json: config.lua.
--
-- MESSAGES  (in: from a client, out: to a client)
--   out  convoy_configUpdate  the settings again (as convoy_config, see join.lua) after a change
--   in   convoy_setSetting    {key = "client.roadTraffic", value}  from the menu, MENU_SETTINGS settings only

local util = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")
local traffic = require("careerConvoy.traffic")
local environment = require("careerConvoy.environment")
local fuel = require("careerConvoy.fuel")
local jobs = require("careerConvoy.jobs")

local settings = {}

-- Only these settings may be changed by a player in the menu (if server.allowPlayerSettings);
-- each applies to everyone immediately. Values are checked and clamped.
local MENU_SETTINGS = {
	["client.roadTraffic"] = { kind = "int", min = 0, max = 50, label = "Driving traffic per player" },
	["client.parkedTraffic"] = { kind = "int", min = 0, max = 50, label = "Parked cars per player" },
	["client.trafficAggression"] = { kind = "num", min = 0.05, max = 1, label = "AI driving style" },
	["client.remoteVehicleGhost"] = {
		kind = "bool",
		label = "Other players' cars without collision (AI traffic always collides)",
	},
	["client.remoteUnicycleGhost"] = { kind = "bool", label = "Players on foot without collision" },
	["server.trafficSignalSync"] = { kind = "bool", label = "Synced traffic lights" },
	["server.roadTrafficTotal"] = { kind = "int", min = 0, max = 400, label = "Server limit driving traffic" },
	["server.parkedTrafficTotal"] = { kind = "int", min = 0, max = 400, label = "Server limit parked cars" },
	["client.showPlayerStatus"] = { kind = "bool", label = "Player status on name tags" },
}
local MENU_COOLDOWN = 0.5

-- The settings for one player.
function settings.forPlayer(player_id)
	local playerSettings = {}
	for key, value in pairs(config.client) do
		playerSettings[key] = value
	end
	playerSettings.trafficShare = traffic.shareFor(player_id)
	playerSettings.carLimit = traffic.carLimit() -- MaxCars: a car called in the Garage app must fit
	playerSettings.serverVersion = util.VERSION
	local entry = players.byId[player_id]
	if entry then
		playerSettings.profileBase = entry.profile
		playerSettings.isGuest = entry.guest
	end
	playerSettings.ui = {
		roadTrafficTotal = config.server.roadTrafficTotal,
		parkedTrafficTotal = config.server.parkedTrafficTotal,
		trafficSignalSync = config.server.trafficSignalSync,
		allowPlayerSettings = config.server.allowPlayerSettings == true,
		allowTeleport = config.server.allowTeleport == true,
		jobs = config.server.jobs == true,
		allowPayments = config.server.allowPayments == true,
		players = #players.joined(),
	}
	return playerSettings
end

-- New settings to everyone who is already playing.
local function sendToJoined()
	traffic.checkCarLimit()
	for _, id in ipairs(players.joined()) do
		if MP.IsPlayerConnected(id) then
			local playerSettings = settings.forPlayer(id)
			traffic.rememberShareSent(id, playerSettings.trafficShare)
			util.send(id, "convoy_configUpdate", playerSettings)
		end
	end
end

-- Check the value (same type as the default), save it and make it effective.
-- client.*: immediately to all players (convoy_configUpdate). Exception: saveSuffix only applies
-- on the next join, because the profile is chosen at the career start.
function settings.set(path, valueText)
	local section, key = tostring(path):match("^(%a+)%.(%w+)$")
	if (section ~= "server" and section ~= "client") or config[section][key] == nil then
		return "Unknown setting: " .. tostring(path)
	end
	local old = config[section][key]
	local value
	if type(old) == "boolean" then
		if valueText == "true" then
			value = true
		elseif valueText == "false" then
			value = false
		end
	elseif type(old) == "number" then
		value = tonumber(valueText)
	else
		value = valueText or ""
	end
	if value == nil then
		return "Invalid value for " .. path .. " (expected " .. type(old) .. ")"
	end
	if section == "server" and environment.CLOCK_SETTINGS[key] then
		environment.pinTime()
	end
	config[section][key] = value
	config.save()
	if section == "server" and key:sub(1, 4) == "fuel" then
		fuel.sendToPlaying()
	end
	if section == "server" and key:sub(1, 3) == "job" then
		jobs.sendToPlaying()
	end
	-- Live update for everyone who is already playing (also contains the new traffic shares).
	-- Start options like saveSuffix only apply on the next join.
	sendToJoined()
	return path .. " = " .. tostring(value)
end

local function onOff(isOn)
	return isOn and "on" or "off"
end

--== Called by main.lua ========================================================

settings.consoleCommands = {
	{
		name = "set",
		help = { { "convoy set <server|client>.<name> <value>", "change a setting (live, saved)" } },
		run = function(words)
			return settings.set(words[1], words[2])
		end,
	},
}

settings.events = {}

-- A setting from the Career-Convoy menu: {key = "client.roadTraffic", value}
function settings.events.convoy_setSetting(player_id, data)
	local entry, message = players.readFromPlaying(player_id, data)
	if not entry or type(message.key) ~= "string" then
		return
	end
	local menuSetting = MENU_SETTINGS[message.key]
	if not menuSetting then
		return
	end
	if config.server.allowPlayerSettings ~= true then
		util.notify(player_id, "Only the server owner can change settings on this server.", "warning")
		return
	end
	local now = util.now()
	if entry.lastSetting and now - entry.lastSetting < MENU_COOLDOWN then
		return
	end
	entry.lastSetting = now

	local value = message.value
	if menuSetting.kind == "bool" then
		if type(value) ~= "boolean" then
			return
		end
	else
		value = tonumber(value)
		if not value or value ~= value then
			return
		end
		value = math.max(menuSetting.min, math.min(menuSetting.max, value))
		if menuSetting.kind == "int" then
			value = math.floor(value + 0.5)
		else
			value = math.floor(value * 100 + 0.5) / 100
		end
	end
	local section, key = message.key:match("^(%a+)%.(%w+)$")
	if config[section][key] == value then
		return
	end
	settings.set(message.key, tostring(value))
	if message.key:find("Traffic", 1, true) and select(2, traffic.shareFor(player_id)) then
		util.notify(player_id, "Server car limit: less traffic", "warning")
	end
	local shown = menuSetting.kind == "bool" and onOff(value) or tostring(value)
	util.log(string.format("%s: %s = %s", players.name(player_id), message.key, shown))
	players.notifyAll(string.format("%s: %s → %s", players.name(player_id), menuSetting.label, shown), "settings")
end

return settings
