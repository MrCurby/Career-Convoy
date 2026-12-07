-- Career-Convoy :: settings for the players, and changing them live (server)
--
-- What a client gets (sc_config on join, sc_configUpdate on changes): all client.* settings, its
-- traffic share, and under "ui" the server values that the Career-Convoy menu shows.
-- A setting changes with "sc set" on the console or, for the few settings in MENU,
-- from the Career-Convoy menu (sc_setSetting); it is saved and applies to everyone at once.
-- The settings themselves and config.json: config.lua.
--
-- MESSAGES  (in: from a client, out: to a client)
--   out  sc_configUpdate  the settings again (as sc_config, see join.lua) after a change
--   in   sc_setSetting    {key = "client.roadTraffic", value}  from the menu, MENU settings only

local U = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")
local traffic = require("careerConvoy.traffic")
local env = require("careerConvoy.env")
local fuel = require("careerConvoy.fuel")
local jobs = require("careerConvoy.jobs")

local M = {}

-- Only these settings may be changed by a player in the menu (if server.allowPlayerSettings);
-- each applies to everyone immediately. Values are checked and clamped.
local MENU = {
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
function M.forPlayer(player_id)
	local settings = {}
	for key, value in pairs(config.client) do
		settings[key] = value
	end
	settings.trafficShare = traffic.shareFor(player_id)
	settings.serverVersion = U.VERSION
	local entry = players.byId[player_id]
	if entry then
		settings.profileBase = entry.profile
		settings.isGuest = entry.guest
	end
	settings.ui = {
		roadTrafficTotal = config.server.roadTrafficTotal,
		parkedTrafficTotal = config.server.parkedTrafficTotal,
		trafficSignalSync = config.server.trafficSignalSync,
		allowPlayerSettings = config.server.allowPlayerSettings == true,
		allowTeleport = config.server.allowTeleport == true,
		jobs = config.server.jobs == true,
		players = #players.counted(),
	}
	return settings
end

-- New settings to everyone who is already playing.
local function sendToAll()
	traffic.checkCarLimit()
	for _, id in ipairs(players.counted()) do
		if MP.IsPlayerConnected(id) then
			local settings = M.forPlayer(id)
			traffic.shareSent(id, settings.trafficShare)
			U.send(id, "sc_configUpdate", settings)
		end
	end
end

-- Check the value (same type as the default), save it and make it effective.
-- client.*: immediately to all players (sc_configUpdate). Exception: saveSuffix only applies
-- on the next join, because the profile is chosen at the career start.
function M.set(path, valueText)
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
	if section == "server" and env.KEYS[key] then
		env.rebase()
	end
	config[section][key] = value
	config.save()
	if section == "server" and key:sub(1, 4) == "fuel" then
		fuel.sendToAll()
	end
	if section == "server" and key:sub(1, 3) == "job" then
		jobs.sendToAll()
	end
	-- Live update for everyone who is already playing (also contains the new traffic shares).
	-- Start options like saveSuffix only apply on the next join.
	sendToAll()
	return path .. " = " .. tostring(value)
end

local function onOff(v)
	return v and "on" or "off"
end

--== Called by main.lua ========================================================

M.consoleCommands = {
	{
		name = "set",
		help = { { "sc set <server|client>.<name> <value>", "change a setting (live, saved)" } },
		run = function(args)
			return M.set(args[1], args[2])
		end,
	},
}

M.events = {}

-- A setting from the Career-Convoy menu: {key = "client.roadTraffic", value}
function M.events.sc_setSetting(player_id, data)
	local entry = players.byId[player_id]
	local msg = U.decodeTable(data)
	if not entry or not entry.careerActive or not msg or type(msg.key) ~= "string" then
		return
	end
	local def = MENU[msg.key]
	if not def then
		return
	end
	if config.server.allowPlayerSettings ~= true then
		U.notify(player_id, "Only the server owner can change settings on this server.", "warning")
		return
	end
	local t = U.now()
	if entry.lastSetting and t - entry.lastSetting < MENU_COOLDOWN then
		return
	end
	entry.lastSetting = t

	local value = msg.value
	if def.kind == "bool" then
		if type(value) ~= "boolean" then
			return
		end
	else
		value = tonumber(value)
		if not value or value ~= value then
			return
		end
		value = math.max(def.min, math.min(def.max, value))
		if def.kind == "int" then
			value = math.floor(value + 0.5)
		else
			value = math.floor(value * 100 + 0.5) / 100
		end
	end
	local section, key = msg.key:match("^(%a+)%.(%w+)$")
	if config[section][key] == value then
		return
	end
	M.set(msg.key, tostring(value))
	if msg.key:find("Traffic", 1, true) and select(2, traffic.shareFor(player_id)) then
		U.notify(player_id, "Server car limit: less traffic", "warning")
	end
	local shown = def.kind == "bool" and onOff(value) or tostring(value)
	U.log(string.format("%s: %s = %s", players.name(player_id), msg.key, shown))
	players.notifyAll(string.format("%s: %s → %s", players.name(player_id), def.label, shown), "settings")
end

return M
