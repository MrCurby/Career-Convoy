-- Career-Convoy :: blackjack: the casino's blackjack table (client side)
--
-- The game is an HTML page (ui/careerConvoy/casino/blackjack/), opened by casinoGames.lua when you
-- stand at a stool of the blackjack table (casinoRoom.lua). The server deals and checks every move
-- (its blackjack.lua); the table it sends goes to the page (casinoGames.receive), and this file
-- sends what the player clicks to the server. Closing the page gets you up: a round still going
-- ends (stand).
-- open(): sit down; uiBet, uiAction, uiClose: what the page asks for (via the menu window).
--
-- Messages: the server's blackjack.lua.

local blackjack = {}

local util

local GAME = "blackjack" -- the page's folder and this extension's name after careerConvoy_
local ACTIONS = { hit = true, stand = true, double = true, split = true, surrender = true, insurance = true, noInsurance = true }

local function games()
	return util.extension("careerConvoy_casinoGames")
end

--- Sit down at the table: the page opens and asks the server for the table.
function blackjack.open()
	util.send("convoy_blackjackOpen", {})
	games().open(GAME)
end

--- From the page: start a round with this bet.
function blackjack.uiBet(count)
	count = tonumber(count)
	if count and count >= 1 and count == math.floor(count) then
		util.send("convoy_blackjackBet", { chips = count })
	end
end

--- From the page: a move (hit, stand, double, split, surrender, insurance, noInsurance).
function blackjack.uiAction(action)
	if ACTIONS[action] then
		util.send("convoy_blackjackAction", { action = action })
	end
end

--- From the page: get up.
function blackjack.uiClose()
	util.send("convoy_blackjackClose", {})
	games().close(GAME)
end

--== Hooks =====================================================================

function blackjack.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_blackjack", function(data)
		games().receive(GAME, data)
	end)
end

blackjack.onInit = function()
	setExtensionUnloadMode(blackjack, "manual")
end

return blackjack
