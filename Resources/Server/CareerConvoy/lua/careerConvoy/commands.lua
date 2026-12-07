-- Career-Convoy :: chat and console commands (server)
--
-- Every module brings its own commands (see main.lua); this file only passes the input on and
-- builds the help from them.
--   console  everything starting with "convoy": "convoy <name> <words...>"; "convoy" alone or an
--            unknown name shows the help
--   chat     "/<name> <rest>" from a player; not shown in the chat (the handler returns 1).
--            /convoyhelp (or /help) shows the help. Normal chat messages stay untouched.
-- A command is a table in the module's list:
--   consoleCommands  {name, help = {{syntax, what}, ...}, run(words) -> answer}  words: the words
--                    after the name
--   chatCommands     {name, syntax, what, run(player_id, rest)}  rest: the text after the name

local util = require("careerConvoy.util")

local commands = {}

local consoleCommands = {} -- in the order they were added
local chatCommands = {}

local CONSOLE_EXAMPLES = {
	"  examples: convoy set client.trafficAggression 0.15 | convoy set server.nightMinutes 5",
	"            convoy set client.saveSuffix   (no value = empty)",
}

-- The commands of a module (its consoleCommands and chatCommands).
function commands.add(module)
	for _, command in ipairs(module.consoleCommands or {}) do
		table.insert(consoleCommands, command)
	end
	for _, command in ipairs(module.chatCommands or {}) do
		table.insert(chatCommands, command)
	end
end

local function find(list, name)
	for _, command in ipairs(list) do
		if command.name == name then
			return command
		end
	end
	return nil
end

local function consoleHelp()
	local lines = { "Career-Convoy " .. util.VERSION .. " – commands:" }
	for _, command in ipairs(consoleCommands) do
		for _, line in ipairs(command.help) do
			table.insert(lines, string.format("  %-35s %s", line[1], line[2]))
		end
	end
	for _, line in ipairs(CONSOLE_EXAMPLES) do
		table.insert(lines, line)
	end
	return table.concat(lines, "\n")
end

local function chatHelp()
	local parts = {}
	for _, command in ipairs(chatCommands) do
		table.insert(parts, command.syntax .. " – " .. command.what)
	end
	table.insert(parts, "/convoyhelp – this help")
	return "Career-Convoy: " .. table.concat(parts, " | ")
end

commands.events = {}

function commands.events.onChatMessage(player_id, name, message)
	if type(message) ~= "string" then
		return
	end
	local word, rest = message:match("^%s*/(%S+)%s*(.-)%s*$")
	if not word then
		return
	end
	word = word:lower()
	if word == "convoyhelp" or word == "help" then
		util.chat(player_id, chatHelp())
		return 1
	end
	local command = find(chatCommands, word)
	if command then
		command.run(player_id, rest)
		return 1
	end
end

function commands.events.onConsoleInput(input)
	local words = {}
	for word in tostring(input):gmatch("%S+") do
		table.insert(words, word)
	end
	if not words[1] or words[1]:lower() ~= "convoy" then
		return
	end
	local command = find(consoleCommands, (words[2] or "help"):lower())
	if not command then
		return consoleHelp()
	end
	return command.run({ table.unpack(words, 3) })
end

return commands
