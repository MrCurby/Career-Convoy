-- Career-Convoy :: money transfers between players (client side)
--
-- The server drives /pay: it asks whether the money is there, rings the receiver's phone, then
-- has the sender debited and the receiver credited (or the sender refunded).
-- Each transfer id is booked at most once. Which ids were booked (or refused) is kept in the
-- career save (BOOKED_FILE), written together with the money, so a message that comes again –
-- also after a reconnect, a crash or a server restart – is only answered. With check the server
-- only asks whether the id was booked: nothing is booked then, and an id not booked yet is
-- refused for good.
--
-- Messages: the server's money.lua.

local money = {}

local util

local BOOKED_FILE = "/career/careerConvoyPayments.json" -- in the career save
local BOOKED_MAX = 200 -- ids kept per save (the newest)

local booked = { debit = {}, credit = {} } -- kind -> id -> true (booked) | false (refused)
local order = {} -- {kind, id} in the order they came, oldest first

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
	local reason = nil
	local current = util.money()
	if not amount then
		reason = "invalid amount"
	elseif not util.careerActive() or not current then
		reason = "career not active"
	elseif current < amount then
		reason = "not enough money"
	end
	if reason then
		util.send("convoy_payDebitResult", { id = message.id, ok = false, reason = reason })
		return
	end
	career_modules_playerAttributes.addAttributes(
		{ money = -amount },
		{ tags = { "gameplay" }, label = "Payment to " .. tostring(message.to) }
	)
	remember("debit", message.id, true)
	util.saveCareer("money")
	util.send("convoy_payDebitResult", { id = message.id, ok = true })
	util.toast("info", string.format("-$%d to %s", amount, tostring(message.to)))
end

local function receiveCredit(data)
	local message = util.decode(data)
	if not message or type(message.id) ~= "string" or answered("credit", message, "convoy_payCreditAck") then
		return
	end
	local amount = validAmount(message.amount)
	if not amount or not util.careerActive() then
		return
	end -- no answer -> the server asks again later
	local label = message.refund and "Refund" or ("Payment from " .. tostring(message.from))
	career_modules_playerAttributes.addAttributes({ money = amount }, { tags = { "gameplay" }, label = label })
	remember("credit", message.id, true)
	util.saveCareer("money")
	util.send("convoy_payCreditAck", { id = message.id, ok = true })
	util.toast("success", string.format("+$%d – %s", amount, label))
end

--== Hooks =====================================================================

-- The game loads a career save: the ids of that save.
function money.onSetProfile(currentSavePath)
	booked, order = { debit = {}, credit = {} }, {}
	if type(currentSavePath) ~= "string" or type(rawget(_G, "jsonReadFile")) ~= "function" then
		return
	end
	local ok, saved = pcall(jsonReadFile, currentSavePath .. BOOKED_FILE)
	if not ok or type(saved) ~= "table" or type(saved.ids) ~= "table" then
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

-- The game saves the career: the ids go with the money (written like the career's own files).
function money.onSaveCurrentProfile(currentSavePath)
	if type(currentSavePath) ~= "string" then
		return
	end
	local saveSystem = rawget(_G, "career_saveSystem")
	local write = saveSystem and type(saveSystem.jsonWriteFileSafe) == "function" and saveSystem.jsonWriteFileSafe
		or rawget(_G, "jsonWriteFile")
	if type(write) ~= "function" then
		return
	end
	local ids = {}
	for _, entry in ipairs(order) do
		table.insert(ids, { kind = entry.kind, id = entry.id, booked = booked[entry.kind][entry.id] })
	end
	local ok, errorMessage = pcall(write, currentSavePath .. BOOKED_FILE, { version = 1, ids = ids }, true)
	if not ok then
		util.log("W", "money", "could not save the booked payments: " .. tostring(errorMessage))
	end
end

function money.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_payFunds", receiveFunds)
	util.on("convoy_payOffer", receiveOffer)
	util.on("convoy_payOfferEnd", receiveOfferEnd)
	util.on("convoy_payDebit", receiveDebit)
	util.on("convoy_payCredit", receiveCredit)
end

money.onInit = function()
	setExtensionUnloadMode(money, "manual")
end

return money
