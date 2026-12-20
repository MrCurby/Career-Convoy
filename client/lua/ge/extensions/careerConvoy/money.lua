-- Career-Convoy :: money transfers between players, and booking money exactly once (client side)
--
-- The server drives /pay and "Send" in the Bank app: it asks whether the money is there, rings the
-- receiver's phone, then has the sender debited and the receiver credited (or the sender refunded).
-- Each transfer id is booked at most once (money.book; the server's other bookings, a loan's
-- money and casino chips, come through money.receiveBooking the same way). What you buy from the
-- server (a license, garage spaces) is paid here too: the server asks for the price
-- (convoy_purchaseCharge, again until answered) and each purchase id is booked once; what is kept
-- in the save (garage spaces: garage.lua, money.sells) is handed out in the same booking, so it is
-- saved with the money. Which ids were booked (or refused) is kept in the career save
-- (BOOKED_FILE), written together with the money, so a message that comes again –
-- also after a reconnect, a crash or a server restart – is only answered. With check the server
-- only asks whether the id was booked: nothing is booked then, and an id not booked yet is
-- refused for good.
--
-- Messages: the server's money.lua and purchases.lua.

local money = {}

local util

local BOOKED_FILE = "/career/careerConvoyPayments.json" -- in the career save
local BOOKED_MAX = 200 -- ids kept per save (the newest)

-- kind -> id -> true (booked) | false (refused)
local function noIds()
	return { debit = {}, credit = {}, loan = {}, chips = {}, purchase = {}, delivery = {} }
end
local booked = noIds()
local order = {} -- {kind, id} in the order they came, oldest first
local sellers = {} -- purchase kind -> handOut(item): what is bought is kept in the save (money.sells)

local function validAmount(amount)
	amount = tonumber(amount)
	return amount and amount >= 1 and amount == math.floor(amount) and amount or nil
end

local function remember(kind, id, value)
	if booked[kind][id] == nil then
		table.insert(order, { kind = kind, id = id })
		if #order > BOOKED_MAX then
			local old = table.remove(order, 1)
			booked[old.kind][old.id] = nil
		end
	end
	booked[kind][id] = value
end

-- A debit or credit that was booked or refused before, or a check: only answered, never booked.
-- Returns true if it was answered.
local function answered(kind, message, event)
	local known = booked[kind][message.id]
	if known == nil and not message.check then
		return false
	end
	if known == nil then
		remember(kind, message.id, false)
	end
	util.send(event, { id = message.id, ok = known == true })
	return true
end

--- Books a change of money (below 0: taken from the save) once per id; `kind` keeps its own ids
--- ("debit", "credit", "loan", "chips", "purchase" from the server; "delivery": a car you called,
--- garage.lua). They are written with the career save, so a message that comes again is only
--- answered. With needsMoney it is refused – for good – without enough money. handOut (optional)
--- runs once, just before the money is booked, so what was bought is saved with it; false refuses
--- – for good.
--- Returns:
---   true, nil, isNew   booked (isNew: just now, not before)
---   false, reason      refused, now or before
---   nil, reason        can't book now (career not running): nothing kept, the server asks again
function money.book(kind, id, amount, label, needsMoney, handOut)
	local known = booked[kind][id]
	if known ~= nil then
		return known, known == false and "refused before" or nil, false
	end
	local current = util.money()
	if not util.careerActive() or not current then
		return nil, "career not active"
	end
	if needsMoney and current < -amount then
		remember(kind, id, false)
		return false, "not enough money"
	end
	if handOut and not handOut() then
		remember(kind, id, false)
		return false, "can't be bought"
	end
	career_modules_playerAttributes.addAttributes({ money = amount }, { tags = { "gameplay" }, label = label })
	remember(kind, id, true)
	util.saveCareer("money")
	return true, nil, true
end

--- A booking of the server's bookings.lua ({id, amount (below 0: taken from the save), label} and
--- the feature's own fields): booked once (money.book with `kind`) and answered with `answerEvent`
--- {id, ok}; one booked just now shows a toast. refusable(message): whether it may be refused
--- without enough money. Returns the message once it is answered, nil if not (the server sends it
--- again).
function money.receiveBooking(kind, answerEvent, data, defaultLabel, refusable)
	local message = util.decode(data)
	local amount = message and tonumber(message.amount)
	if not message or type(message.id) ~= "string" or not amount or amount == 0 or amount ~= math.floor(amount) then
		return nil
	end
	local label = type(message.label) == "string" and message.label:sub(1, 64) or defaultLabel
	local ok, _, isNew = money.book(kind, message.id, amount, label, refusable(message))
	if ok == nil then
		return nil
	end
	util.send(answerEvent, { id = message.id, ok = ok })
	if isNew then
		local sign = amount > 0 and "+" or ""
		util.toast(amount < 0 and "info" or "success", sign .. util.dollars(amount) .. " · " .. label)
	end
	return message
end

local function receiveFunds(data)
	local message = util.decode(data)
	if not message or type(message.id) ~= "string" then
		return
	end
	local amount = validAmount(message.amount)
	local current = util.money()
	util.send("convoy_payFundsResult", {
		id = message.id,
		ok = amount ~= nil and util.careerActive() and current ~= nil and current >= amount,
	})
end

local function callId(id)
	return "pay-" .. id
end

local function receiveOffer(data)
	local message = util.decode(data)
	local amount = message and validAmount(message.amount)
	if not message or type(message.id) ~= "string" or not amount then
		return
	end
	local phone = util.extension("careerConvoy_phone")
	local rang = phone
		and phone.ring({
			id = callId(message.id),
			title = "Payment",
			text = string.format("%s sends $%d", tostring(message.from), amount),
			icon = "players",
			seconds = message.seconds,
			onAnswer = function(accepted, missed)
				util.send("convoy_payAnswer", { id = message.id, accept = accepted == true, missed = missed == true })
			end,
		})
	if not rang then
		util.send("convoy_payAnswer", { id = message.id, accept = false, busy = true })
	end
end

local function receiveOfferEnd(data)
	local message = util.decode(data)
	local phone = util.extension("careerConvoy_phone")
	if message and type(message.id) == "string" and phone then
		phone.hangUp(callId(message.id))
	end
end

local function receiveDebit(data)
	local message = util.decode(data)
	if not message or type(message.id) ~= "string" or answered("debit", message, "convoy_payDebitResult") then
		return
	end
	local amount = validAmount(message.amount)
	if not amount then
		util.send("convoy_payDebitResult", { id = message.id, ok = false, reason = "invalid amount" })
		return
	end
	local ok, reason = money.book("debit", message.id, -amount, "Payment to " .. tostring(message.to), true)
	util.send("convoy_payDebitResult", { id = message.id, ok = ok == true, reason = reason })
	if ok then
		util.toast("info", string.format("-$%d to %s", amount, tostring(message.to)))
	end
end

local function receiveCredit(data)
	local message = util.decode(data)
	if not message or type(message.id) ~= "string" or answered("credit", message, "convoy_payCreditAck") then
		return
	end
	local amount = validAmount(message.amount)
	local label = message.refund and "Refund" or ("Payment from " .. tostring(message.from))
	-- not booked (career not running): no answer, the server asks again later
	if not amount or not money.book("credit", message.id, amount, label) then
		return
	end
	util.send("convoy_payCreditAck", { id = message.id, ok = true })
	util.toast("success", string.format("+$%d – %s", amount, label))
end

--- What a module sells that is kept in the career save: handOut(item) runs once when a purchase of
--- this kind (the server's purchases.lua) is booked; false refuses it.
function money.sells(kind, handOut)
	sellers[kind] = handOut
end

-- The server asks to pay for a purchase {id, name, price, kind, item}: booked once per id, refused
-- without enough money; a seller (money.sells) hands out the item in the same booking.
local function receivePurchaseCharge(data)
	local message = util.decode(data)
	if not message or type(message.id) ~= "string" then
		return
	end
	local price = tonumber(message.price)
	if not price or price < 0 or price ~= math.floor(price) then
		util.send("convoy_purchaseChargeResult", { id = message.id, ok = false, reason = "Invalid price." })
		return
	end
	local label = type(message.name) == "string" and message.name:sub(1, 64) or "Purchase"
	local balance = util.money()
	local seller = sellers[message.kind]
	local handOut = seller and function()
		return seller(message.item)
	end
	local ok, reason = money.book("purchase", message.id, -price, label, true, handOut)
	if ok == nil then
		return -- career not running: no answer, the server asks again
	end
	if not ok then
		util.log(
			"I",
			"money",
			string.format(
				"%s (%s) refused: %s, price %d, money %s",
				label,
				message.id,
				reason,
				price,
				tostring(balance)
			)
		)
	end
	util.send("convoy_purchaseChargeResult", {
		id = message.id,
		ok = ok,
		reason = reason == "not enough money" and "Not enough money." or reason and "Purchase failed." or nil,
	})
end

--== Hooks =====================================================================

-- The game loads a career save: the ids of that save.
function money.onSetProfile(currentSavePath)
	booked, order = noIds(), {}
	local saved = util.readSaveFile(currentSavePath, BOOKED_FILE)
	if not saved or type(saved.ids) ~= "table" then
		return
	end
	for _, entry in ipairs(saved.ids) do
		if
			type(entry) == "table"
			and booked[entry.kind]
			and type(entry.id) == "string"
			and type(entry.booked) == "boolean"
		then
			remember(entry.kind, entry.id, entry.booked)
		end
	end
end

-- The game saves the career: the ids go with the money.
function money.onSaveCurrentProfile(currentSavePath)
	local ids = {}
	for _, entry in ipairs(order) do
		table.insert(ids, { kind = entry.kind, id = entry.id, booked = booked[entry.kind][entry.id] })
	end
	util.writeSaveFile(currentSavePath, BOOKED_FILE, { version = 1, ids = ids }, "money")
end

function money.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_payFunds", receiveFunds)
	util.on("convoy_payOffer", receiveOffer)
	util.on("convoy_payOfferEnd", receiveOfferEnd)
	util.on("convoy_payDebit", receiveDebit)
	util.on("convoy_payCredit", receiveCredit)
	util.on("convoy_purchaseCharge", receivePurchaseCharge)
end

money.onInit = function()
	setExtensionUnloadMode(money, "manual")
end

return money
