-- Career-Convoy :: blackjack: the casino's blackjack table (client side)
--
-- The game is an HTML page (ui/careerConvoy/casino/blackjack/), shown over the screen by the
-- Career-Convoy menu window (guihook CareerConvoyGame) when you stand at a stool of the blackjack
-- table (casinoRoom.lua). The server deals and checks every move (its blackjack.lua); this file
-- only passes messages on: the table the server sends goes to the page, what the player clicks
-- goes to the server. Closing the page gets you up: a round still going ends (stand).
-- The guide opens by itself until the player closed it once (casinoGuidesSeen.blackjack in state.json).
-- open(): sit down; uiBet, uiAction, uiClose, uiRequest, uiGuideSeen: what the page asks for (via
-- the menu window).
--
-- Messages: the server's blackjack.lua.

local blackjack = {}

local util

local GAME = "blackjack" -- the page's folder and this extension's name after careerConvoy_
local ACTIONS = { hit = true, stand = true, double = true, split = true, surrender = true, insurance = true, noInsurance = true }

local seated = false -- the page is open
local current = nil -- the last table the server sent, nil until it came

-- The menu window shows the page with the table, or closes it.
local function show()
	if guihooks and type(guihooks.trigger) == "function" then
		local guidesSeen = util.readState().casinoGuidesSeen
		local guideSeen = type(guidesSeen) == "table" and guidesSeen[GAME] == true
		guihooks.trigger("CareerConvoyGame", seated and { game = GAME, state = current, guideSeen = guideSeen } or nil)
	end
end

--- Sit down at the table: the page opens and asks the server for the table.
function blackjack.open()
	seated = true
	util.send("convoy_blackjackOpen", {})
	show()
end

--- From the menu window (it was rebuilt): show the page again if it is open.
function blackjack.uiRequest()
	if seated then
		show()
	end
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

--- From the page: the player closed the guide; it no longer opens by itself.
function blackjack.uiGuideSeen()
	local state = util.readState()
	state.casinoGuidesSeen = type(state.casinoGuidesSeen) == "table" and state.casinoGuidesSeen or {}
	if not state.casinoGuidesSeen[GAME] then
		state.casinoGuidesSeen[GAME] = true
		util.writeState(state)
	end
end

--- From the page: get up.
function blackjack.uiClose()
	seated = false
	util.send("convoy_blackjackClose", {})
	show()
end

local function receiveTable(data)
	local message = util.decode(data)
	if type(message) ~= "table" then
		return
	end
	current = message
	if type(message.message) == "string" then
		util.toast("warning", message.message)
	end
	if seated then
		show()
	end
end

--== Hooks =====================================================================

function blackjack.onBeamMPServerLeave()
	seated, current = false, nil
	show()
end

function blackjack.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_blackjack", receiveTable)
end

blackjack.onInit = function()
	setExtensionUnloadMode(blackjack, "manual")
end

return blackjack
