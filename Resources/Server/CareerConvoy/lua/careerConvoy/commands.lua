-- Career-Convoy :: chat and console commands (server)
--
-- CONSOLE (everything starting with "sc")
--   sc help                           short help
--   sc get                            show all settings
--   sc set <server|client>.<name> <value>
--                                     change a setting; it is saved and client.* is sent to
--                                     all players immediately. Without <value> = empty text.
--   sc time                           show the current time and the day/night length
--   sc time <HH:MM | hour>            set the time for everyone, e.g. sc time 18:30
--   sc time stop | start              pause the clock (time stands still) / let it run again
--   sc time real                      the time follows the real clock (server.realtimeZone)
--   sc players                        players and whether their career is running
--   sc fuel | sc fuel reset           show station discounts / reset all of them
--   sc jobs | sc jobs reset           show the jobs / drop all of them (new ones follow)
--   sc levels                         show every player's job levels
--   sc levels reset <name>            back to level 1 (a player on the server or a profile name)
--   sc reload                         read config.json again
--
-- CHAT (for players; they are not shown in the chat: the handler returns 1)
--   /pay <name> <amount>              send money to a player (part of the name is enough)
--   /players                          who is here, who is still loading
--   /schelp (or /help)                help
-- Normal chat messages stay untouched.

local U = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")
local settings = require("careerConvoy.settings")
local time = require("careerConvoy.time")
local fuel = require("careerConvoy.fuel")
local jobs = require("careerConvoy.jobs")
local levels = require("careerConvoy.levels")
local payouts = require("careerConvoy.payouts")
local money = require("careerConvoy.money")

local M = {}

local CHAT_HELP =
	"Career-Convoy: /pay <name> <amount> – send money | /players – player list | /schelp – this help"

local CONSOLE_HELP = table.concat({
	"Career-Convoy %s – commands:",
	"  sc get                              show all settings",
	"  sc set <server|client>.<name> <value> change a setting (live, saved)",
	"  sc time                             show time and day/night length",
	"  sc time <HH:MM>                     set the time for everyone, e.g. sc time 18:30",
	"  sc time stop | start                pause / resume the clock",
	"  sc time real                        real time (zone: server.realtimeZone; sc time <HH:MM> ends it)",
	"  sc players                          players and career status",
	"  sc fuel | sc fuel reset             show fuel discounts / reset all to normal",
	"  sc jobs | sc jobs reset             show jobs / drop all of them",
	"  sc levels | sc levels reset <name>  show job levels / back to level 1",
	"  sc reload                           reload config.json",
	"  examples: sc set client.trafficAggression 0.15 | sc set server.nightMinutes 5",
	"            sc set client.saveSuffix   (no value = empty)",
}, "\n")

local function isReset(word)
	return word ~= nil and word:lower() == "reset"
end

-- sc <command> <words...>: the answer for the console
local CONSOLE = {
	set = function(words)
		return settings.set(words[3], words[4])
	end,
	get = function()
		local lines = {}
		for _, section in ipairs(config.SECTIONS) do
			local keys = {}
			for key in pairs(config[section]) do
				table.insert(keys, key)
			end
			table.sort(keys)
			for _, key in ipairs(keys) do
				table.insert(lines, section .. "." .. key .. " = " .. tostring(config[section][key]))
			end
		end
		return table.concat(lines, "\n")
	end,
	time = function(words)
		return time.console(words[3])
	end,
	fuel = function(words)
		if isReset(words[3]) then
			fuel.reset()
			return "Fuel prices reset to normal at all stations"
		end
		return fuel.describe()
	end,
	jobs = function(words)
		if isReset(words[3]) then
			jobs.reset()
			return "Jobs dropped (new ones follow)"
		end
		local lines = jobs.lines()
		for _, line in ipairs(payouts.lines()) do
			table.insert(lines, line)
		end
		table.sort(lines)
		if #lines == 0 then
			return "Jobs: none" .. (jobs.enabled() and "" or " (switched off)")
		end
		return "Jobs:\n" .. table.concat(lines, "\n")
	end,
	levels = function(words)
		if not isReset(words[3]) then
			return levels.describe()
		end
		local name = table.concat(words, " ", 4)
		if name == "" then
			return "Usage: sc levels reset <player or profile>"
		end
		local profile = levels.reset(name)
		if not profile then
			return "No job levels for " .. name
		end
		jobs.sendToAll()
		return "Job levels of " .. profile .. " reset to level 1"
	end,
	reload = function()
		config.load()
		return "Configuration reloaded"
	end,
	players = function()
		local lines = {}
		for id, entry in pairs(players.byId) do
			table.insert(lines, string.format("%d %s career=%s", id, players.name(id), tostring(entry.careerActive)))
		end
		return #lines > 0 and table.concat(lines, "\n") or "No players"
	end,
}

M.events = {}

function M.events.onChatMessage(player_id, name, message)
	if type(message) ~= "string" then
		return
	end
	local cmd, rest = message:match("^%s*/(%S+)%s*(.-)%s*$")
	if not cmd then
		return
	end
	cmd = cmd:lower()
	if cmd == "pay" then
		local target, amount = rest:match("^(.-)%s+(%S+)$")
		if not target then
			U.chat(player_id, "Usage: /pay <name> <amount>")
		else
			money.pay(player_id, target, amount)
		end
		return 1
	elseif cmd == "players" then
		local parts = {}
		for id, entry in pairs(players.byId) do
			table.insert(parts, players.name(id) .. (entry.careerActive and "" or " (loading)"))
		end
		U.chat(player_id, "Players: " .. table.concat(parts, ", "))
		return 1
	elseif cmd == "schelp" or cmd == "help" then
		U.chat(player_id, CHAT_HELP)
		return 1
	end
end

function M.events.onConsoleInput(input)
	local words = {}
	for word in tostring(input):gmatch("%S+") do
		table.insert(words, word)
	end
	if not words[1] or words[1]:lower() ~= "sc" then
		return
	end
	local command = CONSOLE[(words[2] or "help"):lower()]
	if command then
		return command(words)
	end
	return string.format(CONSOLE_HELP, U.VERSION)
end

return M
