-- Career-Convoy :: roulette: the casino's roulette table, shared by everyone (client side)
--
-- The game is an HTML page (ui/careerConvoy/casino/roulette/), opened by casinoGames.lua when you
-- sit on a stool at the roulette table (casinoRoom.lua). The server takes the bets of everyone at
-- the table, spins and pays (its roulette.lua); the table it sends goes to the page
-- (casinoGames.receive), and this file sends the player's bets to the server.
-- open(): sit down; uiBet, uiAction (clear, rebet), uiClose: what the page asks for (via the menu
-- window).
--
-- Messages: the server's roulette.lua.

local roulette = {}

local util

local GAME = "roulette" -- the page's folder and this extension's name after careerConvoy_
local ACTIONS = { clear = true, rebet = true }

local function games()
	return util.extension("careerConvoy_casinoGames")
end

--- Sit down: the page opens and asks the server for the table.
function roulette.open()
	util.send("convoy_rouletteOpen", {})
	games().open(GAME)
end

--- From the page: put `count` chips on `spot`.
function roulette.uiBet(count, spot)
	count = tonumber(count)
	if count and count >= 1 and count == math.floor(count) and type(spot) == "string" then
		util.send("convoy_rouletteBet", { chips = count, spot = spot })
	end
end

--- From the page: clear or rebet.
function roulette.uiAction(action)
	if ACTIONS[action] then
		util.send("convoy_rouletteAction", { action = action })
	end
end

--- From the page: get up (your bets stay on the table).
function roulette.uiClose()
	util.send("convoy_rouletteClose", {})
	games().close(GAME)
end

--== Hooks =====================================================================

function roulette.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_roulette", function(data)
		games().receive(GAME, data)
	end)
end

roulette.onInit = function()
	setExtensionUnloadMode(roulette, "manual")
end

return roulette
