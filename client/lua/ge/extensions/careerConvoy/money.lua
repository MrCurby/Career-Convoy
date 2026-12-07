-- Career-Convoy :: money transfers between players (client side)
--
-- The server drives /pay (see main.lua "Money transfers"):
--   sc_payFunds    {id, amount}             is the money there? -> sc_payFundsResult {id, ok}
--   sc_payOffer    {id, amount, from, seconds}
--                                           the phone rings -> sc_payAnswer {id, accept, missed, busy}
--   sc_payOfferEnd {id}                     the offer is over: the phone stops ringing
--   sc_payDebit    {id, amount, to, check}  debit and save -> sc_payDebitResult {id, ok, reason}
--   sc_payCredit   {id, amount, from, refund, check}
--                                           credit and save -> sc_payCreditAck {id, ok}
-- Each transfer id is booked at most once. Which ids were booked (or refused) is kept in the
-- career save (BOOKED_FILE), written together with the money, so a message that comes again –
-- also after a reconnect, a crash or a server restart – is only answered. With check the server
-- only asks whether the id was booked: nothing is booked then, and an id not booked yet is
-- refused for good.

local M = {}

local U

local BOOKED_FILE = "/career/careerConvoyPayments.json" -- in the career save
local BOOKED_MAX = 200 -- ids kept per save (the newest)

local booked = { debit = {}, credit = {} } -- kind -> id -> true (booked) | false (refused)
local order = {} -- {kind, id} in the order they came, oldest first

local function validAmount(n)
	n = tonumber(n)
	return n and n >= 1 and n == math.floor(n) and n or nil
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
local function answered(kind, msg, event)
	local known = booked[kind][msg.id]
	if known == nil and not msg.check then
		return false
	end
	if known == nil then
		remember(kind, msg.id, false)
	end
	U.send(event, { id = msg.id, ok = known == true })
	return true
end

local function rxFunds(data)
	local msg = U.decode(data)
	if not msg or type(msg.id) ~= "string" then
		return
	end
	local amount = validAmount(msg.amount)
	local current = U.money()
	U.send("sc_payFundsResult", {
		id = msg.id,
		ok = amount ~= nil and U.careerActive() and current ~= nil and current >= amount,
	})
end

local function callId(id)
	return "pay-" .. id
end

local function rxOffer(data)
	local msg = U.decode(data)
	local amount = msg and validAmount(msg.amount)
	if not msg or type(msg.id) ~= "string" or not amount then
		return
	end
	local phone = U.ext("careerConvoy_phone")
	local rang = phone
		and phone.ring({
			id = callId(msg.id),
			title = "Payment",
			text = string.format("%s sends $%d", tostring(msg.from), amount),
			icon = "players",
			seconds = msg.seconds,
			onAnswer = function(accepted, missed)
				U.send("sc_payAnswer", { id = msg.id, accept = accepted == true, missed = missed == true })
			end,
		})
	if not rang then
		U.send("sc_payAnswer", { id = msg.id, accept = false, busy = true })
	end
end

local function rxOfferEnd(data)
	local msg = U.decode(data)
	local phone = U.ext("careerConvoy_phone")
	if msg and type(msg.id) == "string" and phone then
		phone.hangUp(callId(msg.id))
	end
end

local function rxDebit(data)
	local msg = U.decode(data)
	if not msg or type(msg.id) ~= "string" or answered("debit", msg, "sc_payDebitResult") then
		return
	end
	local amount = validAmount(msg.amount)
	local reason = nil
	local current = U.money()
	if not amount then
		reason = "invalid amount"
	elseif not U.careerActive() or not current then
		reason = "career not active"
	elseif current < amount then
		reason = "not enough money"
	end
	if reason then
		U.send("sc_payDebitResult", { id = msg.id, ok = false, reason = reason })
		return
	end
	career_modules_playerAttributes.addAttributes(
		{ money = -amount },
		{ tags = { "gameplay" }, label = "Payment to " .. tostring(msg.to) }
	)
	remember("debit", msg.id, true)
	U.saveCareer("money")
	U.send("sc_payDebitResult", { id = msg.id, ok = true })
	U.toast("info", string.format("-$%d to %s", amount, tostring(msg.to)))
end

local function rxCredit(data)
	local msg = U.decode(data)
	if not msg or type(msg.id) ~= "string" or answered("credit", msg, "sc_payCreditAck") then
		return
	end
	local amount = validAmount(msg.amount)
	if not amount or not U.careerActive() then
		return
	end -- no answer -> the server asks again later
	local label = msg.refund and "Refund" or ("Payment from " .. tostring(msg.from))
	career_modules_playerAttributes.addAttributes({ money = amount }, { tags = { "gameplay" }, label = label })
	remember("credit", msg.id, true)
	U.saveCareer("money")
	U.send("sc_payCreditAck", { id = msg.id, ok = true })
	U.toast("success", string.format("+$%d – %s", amount, label))
end

-- The game loads a career save: the ids of that save.
function M.onSetProfile(currentSavePath)
	booked, order = { debit = {}, credit = {} }, {}
	if type(currentSavePath) ~= "string" or type(rawget(_G, "jsonReadFile")) ~= "function" then
		return
	end
	local ok, saved = pcall(jsonReadFile, currentSavePath .. BOOKED_FILE)
	if not ok or type(saved) ~= "table" or type(saved.ids) ~= "table" then
		return
	end
	for _, e in ipairs(saved.ids) do
		if type(e) == "table" and booked[e.kind] and type(e.id) == "string" and type(e.booked) == "boolean" then
			remember(e.kind, e.id, e.booked)
		end
	end
end

-- The game saves the career: the ids go with the money (written like the career's own files).
function M.onSaveCurrentProfile(currentSavePath)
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
	for _, e in ipairs(order) do
		table.insert(ids, { kind = e.kind, id = e.id, booked = booked[e.kind][e.id] })
	end
	local ok, err = pcall(write, currentSavePath .. BOOKED_FILE, { version = 1, ids = ids }, true)
	if not ok then
		U.log("W", "money", "could not save the booked payments: " .. tostring(err))
	end
end

function M.onExtensionLoaded()
	U = extensions.careerConvoy_util
	U.on("sc_payFunds", rxFunds)
	U.on("sc_payOffer", rxOffer)
	U.on("sc_payOfferEnd", rxOfferEnd)
	U.on("sc_payDebit", rxDebit)
	U.on("sc_payCredit", rxCredit)
end

M.onInit = function()
	setExtensionUnloadMode(M, "manual")
end

return M
