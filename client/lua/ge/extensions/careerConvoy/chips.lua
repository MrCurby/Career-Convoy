-- Career-Convoy :: chips: the casino's cashier (client side)
--
-- The server keeps every player's chips (5 $ each, whole chips only) and sends them for the cashier
-- (convoy_chips). The cashier is a dialog of the Career-Convoy menu window (shown by welcome.lua),
-- opened at the cashier's window in the casino (casinoRoom.lua): how many chips you have, an amount
-- to pick, "Buy" and "Cash out". Buying and cashing out are bookings of the server, booked once
-- (money.receiveBooking) and confirmed (convoy_chipBooked); buying is refused without the money.
-- openCashier(): show the cashier; uiBuy, uiCashOut: what the window asks for.
--
-- Messages: the server's chips.lua.

local chips = {}

local util, money

local CASHIER = "cashier" -- the dialog's kind

local current = nil -- the last convoy_chips: {chips, price, buying}, nil until it came

local function welcome()
	return util.extension("careerConvoy_welcome")
end

--- The cashier as a dialog of the menu window.
function chips.cashierDialog()
	return {
		kind = CASHIER,
		title = "Cashier",
		intro = current == nil and "Loading…" or nil,
		cashier = current and {
			chips = current.chips,
			price = current.price,
			buying = current.buying,
			cash = util.money(),
		} or nil,
		buttons = { { label = "Close", action = "ok", primary = true } },
	}
end

local function showCashier()
	local welcomeApp = welcome()
	if welcomeApp then
		welcomeApp.open(chips.cashierDialog())
	end
end

-- The cashier shows the change at once, if it is open.
local function refreshCashier()
	local welcomeApp = welcome()
	if welcomeApp and welcomeApp.isOpen(CASHIER) then
		showCashier()
	end
end

function chips.openCashier()
	util.send("convoy_chipsRequest", {})
	showCashier()
end

--- Whether the cashier is open right now.
function chips.cashierOpen()
	local welcomeApp = welcome()
	return welcomeApp ~= nil and welcomeApp.isOpen(CASHIER)
end

local function wholeChips(count)
	count = tonumber(count)
	return count and count >= 1 and count == math.floor(count) and count or nil
end

--- From the window: buy this many chips.
function chips.uiBuy(count)
	count = wholeChips(count)
	if count then
		util.send("convoy_chipsBuy", { chips = count })
	end
end

--- From the window: change this many chips back into money.
function chips.uiCashOut(count)
	count = wholeChips(count)
	if count then
		util.send("convoy_chipsCashOut", { chips = count })
	end
end

local function receiveChips(data)
	local message = util.decode(data)
	if not message or not tonumber(message.chips) then
		return
	end
	current = {
		chips = tonumber(message.chips),
		price = tonumber(message.price) or 0,
		buying = tonumber(message.buying) or 0,
	}
	if type(message.message) == "string" then
		util.toast("warning", message.message)
	end
	refreshCashier()
end

-- A booking: {id, amount (below 0: a purchase, may be refused), label, chips}
local function receiveBooking(data)
	local answered = money.receiveBooking("chips", "convoy_chipBooked", data, "Casino chips", function(message)
		return tonumber(message.amount) < 0
	end)
	if answered then
		refreshCashier()
	end
end

--== Hooks =====================================================================

function chips.onBeamMPServerLeave()
	current = nil
end

function chips.onExtensionLoaded()
	util = extensions.careerConvoy_util
	money = extensions.careerConvoy_money
	util.on("convoy_chips", receiveChips)
	util.on("convoy_chipBook", receiveBooking)
end

chips.onInit = function()
	setExtensionUnloadMode(chips, "manual")
end

return chips
