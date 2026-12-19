-- Career-Convoy :: poker: the casino's Texas Hold'em tables, lobbies of players and AI (client side)
--
-- The game is an HTML page (ui/careerConvoy/casino/poker/), opened by casinoGames.lua when you
-- stand at the poker table (casinoRoom.lua): first the list of lobbies, then your lobby's table.
-- The server runs every lobby, deals and checks every move (its poker.lua); what it sends goes to
-- the page (casinoGames.receive), and this file sends what the player clicks to the server.
-- Stepping away from the table (closing the page) leaves the lobby: your stack comes back as chips.
-- open(): step up to the table; uiAction, uiClose: what the page asks for (via the menu window).
--
-- Messages: the server's poker.lua.

local poker = {}

local util

local GAME = "poker" -- the page's folder and this extension's name after careerConvoy_
-- page action -> the message to the server (moves go as convoy_pokerAction)
local MESSAGES = {
	sit = "convoy_pokerSit",
	standUp = "convoy_pokerStandUp",
	start = "convoy_pokerStart",
	back = "convoy_pokerBack",
	leave = "convoy_pokerLeave",
}
local MOVES = { fold = true, check = true, call = true, raise = true, allIn = true }

local function games()
	return util.extension("careerConvoy_casinoGames")
end

-- A text from the page, sent percent-encoded (app.js): "a%20b" -> "a b".
local function decodedText(text)
	if type(text) ~= "string" then
		return ""
	end
	return (text:gsub("%%(%x%x)", function(code)
		return string.char(tonumber(code, 16))
	end))
end

--- Step up to the table: the page opens and asks the server for the lobbies.
function poker.open()
	util.send("convoy_pokerOpen", {})
	games().open(GAME)
end

--- From the page: create (`text`: the lobby's settings as JSON), join (`value`: the lobby,
--- `text`: its password), sit, standUp, start, leave, or a move: fold, check, call, raise
--- (`value`: the bet to raise to), allIn.
function poker.uiAction(action, value, text)
	if action == "create" then
		local settings = util.decode(decodedText(text))
		if type(settings) == "table" then
			util.send("convoy_pokerCreate", {
				name = settings.name,
				password = settings.password,
				mode = settings.mode,
				buyIn = tonumber(settings.buyIn),
				smallBlind = tonumber(settings.smallBlind),
				bots = tonumber(settings.bots),
			})
		end
	elseif action == "join" and tonumber(value) then
		util.send("convoy_pokerJoin", { lobby = tonumber(value), password = decodedText(text) })
	elseif MESSAGES[action] then
		util.send(MESSAGES[action], {})
	elseif MOVES[action] then
		util.send("convoy_pokerAction", { action = action, amount = tonumber(value) })
	end
end

--- From the page: step away from the table.
function poker.uiClose()
	util.send("convoy_pokerClose", {})
	games().close(GAME)
end

--== Hooks =====================================================================

function poker.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_poker", function(data)
		games().receive(GAME, data)
	end)
end

poker.onInit = function()
	setExtensionUnloadMode(poker, "manual")
end

return poker
