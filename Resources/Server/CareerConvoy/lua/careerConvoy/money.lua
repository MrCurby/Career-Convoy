-- Career-Convoy :: money transfers between players (server)
--
-- "Send" in the Bank app on the phone (convoy_paySend) or /pay <name> <amount> moves money from one
-- player's save to another's, only while both play.
-- 1. The offer (nothing is booked yet, so it is only kept in memory):
--    the sender's client checks that the money is there (convoy_payFunds -> convoy_payFundsResult), then
--    the receiver's phone rings for PAY_SECONDS.ring (convoy_payOffer -> convoy_payAnswer). Declined, missed,
--    the phone can't ring, or one of them leaves: the offer is over (convoy_payOfferEnd stops the
--    ringing) and nothing happened.
-- 2. The booking, after "Accept" (kept in config/transfers.json by profile, until it is done):
--    debit   the sender's client debits and saves  (convoy_payDebit -> convoy_payDebitResult)
--    credit  the receiver's client credits and saves  (convoy_payCredit -> convoy_payCreditAck)
--    refund  the sender gets the money back  (convoy_payCredit with refund -> convoy_payCreditAck)
--    A client books each transfer id at most once and keeps the ids in its career save. If an
--    answer doesn't come within PAY_SECONDS.booking, the player leaves or the server restarts, the
--    server doesn't guess: it asks that player's client whether it booked the id (check = true;
--    a check never books), every PAY_SECONDS.resend while they play. Debit not booked: the
--    payment is cancelled. Credit not booked, or the receiver is gone after the debit: refund.
--    So money is only credited while both play, and only refunded when the credit surely
--    didn't happen.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_paySend         {to (name), amount}  send money (the Bank app; the same as /pay)
--   out  convoy_payFunds        {id, amount}  is the money there?
--   in   convoy_payFundsResult  {id, ok}
--   out  convoy_payOffer        {id, amount, from, seconds}  ring the receiver's phone
--   in   convoy_payAnswer       {id, accept, missed, busy}
--   out  convoy_payOfferEnd     {id}  stop ringing
--   out  convoy_payDebit        {id, amount, to, check}  debit (check: only say whether it was booked)
--   in   convoy_payDebitResult  {id, ok, reason}
--   out  convoy_payCredit       {id, amount, from, refund, check}  credit (or refund)
--   in   convoy_payCreditAck    {id, ok}

local util = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")

local money = {}

local FILE = "transfers.json"
local PAY_SECONDS = {
	funds = 10, -- for the sender's client to say whether the money is there
	ring = 30, -- the receiver's phone rings
	answer = 5, -- on top of ring, for the answer to arrive
	booking = 30, -- for a debit or credit to be answered, then the server asks (check)
	resend = 10, -- between checks and refunds sent again
}

-- id -> {id, from, to (player ids), fromName, toName, amount, stage = "funds" | "ringing", createdAt}
local offers = {}
-- id -> {id, fromProfile, toProfile, fromName, toName, amount, stage = "debit" | "credit" |
--        "refund", check (only ask whether it was booked), sentAt (nil: not sent to this player yet)}
local transfers = {}
local transferCounter = 0

local function save()
	local stored = {}
	for id, transfer in pairs(transfers) do
		stored[id] = {
			fromProfile = transfer.fromProfile,
			toProfile = transfer.toProfile,
			fromName = transfer.fromName,
			toName = transfer.toName,
			amount = transfer.amount,
			stage = transfer.stage,
		}
	end
	util.writeJson(FILE, stored)
end

local function notifyProfile(profile, message, icon)
	local id = profiles.playerOf(profile)
	if id then
		util.notify(id, message, icon)
	end
end

-- The profile whose client the transfer waits for: the receiver's for the credit, else the sender's.
local function waitsFor(transfer)
	return transfer.stage == "credit" and transfer.toProfile or transfer.fromProfile
end

-- Sends the transfer's step to the player it waits for, if they play.
local function sendStep(transfer)
	local id = profiles.playerOf(waitsFor(transfer))
	if not id then
		return
	end
	transfer.sentAt = util.now()
	if transfer.stage == "debit" then
		util.send(
			id,
			"convoy_payDebit",
			{ id = transfer.id, amount = transfer.amount, to = transfer.toName, check = transfer.check }
		)
	else
		local refund = transfer.stage == "refund"
		util.send(id, "convoy_payCredit", {
			id = transfer.id,
			amount = transfer.amount,
			from = refund and transfer.toName or transfer.fromName,
			refund = refund,
			check = transfer.check,
		})
	end
end

local function setStage(transfer, stage)
	transfer.stage, transfer.check, transfer.sentAt = stage, false, nil
	save()
	sendStep(transfer)
end

local function finishTransfer(transfer)
	transfers[transfer.id] = nil
	save()
end

-- The offer is over without a booking; each side that is still here may get a short note.
local function endOffer(offer, toSender, toReceiver)
	offers[offer.id] = nil
	if offer.stage == "ringing" and players.isConnected(offer.to) then
		util.send(offer.to, "convoy_payOfferEnd", { id = offer.id })
	end
	if toSender and players.isConnected(offer.from) then
		util.notify(offer.from, toSender, "warning")
	end
	if toReceiver and players.isConnected(offer.to) then
		util.notify(offer.to, toReceiver, "warning")
	end
end

-- /pay <name> <amount> or "Send" in the Bank app: checks it and asks the sender's client whether the
-- money is there.
local function pay(player_id, targetQuery, amountText)
	if not config.server.allowPayments then
		util.notify(player_id, "Payments are switched off on this server.")
		return
	end
	local sender = players.byId[player_id]
	if not sender or not sender.careerActive then
		util.notify(player_id, "Your career is not running yet.")
		return
	end
	local amount = tonumber(amountText)
	if not amount or amount ~= math.floor(amount) or amount < 1 or amount > config.server.paymentMax then
		util.notify(player_id, "Invalid amount. Allowed: 1 to " .. config.server.paymentMax .. " (whole dollars).")
		return
	end
	local target, findError = players.find(targetQuery)
	if not target then
		util.notify(player_id, findError)
		return
	end
	if target == player_id then
		util.notify(player_id, "You cannot send money to yourself.")
		return
	end
	if not players.byId[target].careerActive then
		util.notify(player_id, players.name(target) .. " has not started their career yet.")
		return
	end
	local now = util.now()
	if sender.lastPaymentAt and now - sender.lastPaymentAt < config.server.paymentCooldownSeconds then
		util.notify(player_id, "Please wait a moment before the next payment.")
		return
	end
	local profile = profiles.ofPlayer(player_id)
	for _, offer in pairs(offers) do
		if offer.from == player_id then
			util.notify(player_id, "Your last payment is still in progress.")
			return
		end
	end
	for _, transfer in pairs(transfers) do
		if transfer.fromProfile == profile and transfer.stage == "debit" then
			util.notify(player_id, "Your last payment is still in progress.")
			return
		end
	end
	sender.lastPaymentAt = now
	transferCounter = transferCounter + 1
	-- unique across server restarts: the clients keep the ids they booked
	local id = string.format("%d-%d", os.time(), transferCounter)
	offers[id] = {
		id = id,
		from = player_id,
		to = target,
		fromName = players.name(player_id),
		toName = players.name(target),
		amount = amount,
		stage = "funds",
		createdAt = now,
	}
	util.send(player_id, "convoy_payFunds", { id = id, amount = amount })
end

--- What is kept for the save `from` belongs to the save `to` from now on (see profiles.lua).
function money.moveSave(from, to)
	local moved = false
	for _, transfer in pairs(transfers) do
		for _, side in ipairs({ "fromProfile", "toProfile" }) do
			if transfer[side] == from then
				transfer[side], moved = to, true
			end
		end
	end
	if moved then
		save()
	end
end

--== Called by main.lua ========================================================

-- After a restart nobody knows what was booked meanwhile: every open debit and credit is asked.
function money.load()
	local value = util.readJson(FILE, "open payments are not finished")
	if not value then
		return
	end
	transfers = {}
	for id, transfer in pairs(value) do
		local amount = type(transfer) == "table" and tonumber(transfer.amount)
		if
			type(id) == "string"
			and amount
			and amount >= 1
			and type(transfer.fromProfile) == "string"
			and type(transfer.toProfile) == "string"
			and (transfer.stage == "debit" or transfer.stage == "credit" or transfer.stage == "refund")
		then
			transfers[id] = {
				id = id,
				fromProfile = transfer.fromProfile,
				toProfile = transfer.toProfile,
				fromName = tostring(transfer.fromName or transfer.fromProfile),
				toName = tostring(transfer.toName or transfer.toProfile),
				amount = amount,
				stage = transfer.stage,
				check = transfer.stage ~= "refund",
			}
		end
	end
end

-- Every second: offers that ran out of time end; transfer steps without an answer are asked
-- (check) or sent again, also to a player who just came back.
function money.tick()
	local now = util.now()
	for _, offer in pairs(offers) do
		if offer.stage == "funds" and now - offer.createdAt > PAY_SECONDS.funds then
			endOffer(offer, "Payment failed. Try again.")
		elseif offer.stage == "ringing" and now - offer.createdAt > PAY_SECONDS.ring + PAY_SECONDS.answer then
			endOffer(offer, offer.toName .. " didn't answer.")
		end
	end
	for _, transfer in pairs(transfers) do
		local waited = transfer.sentAt and now - transfer.sentAt
		if not waited then
			sendStep(transfer)
		elseif transfer.stage ~= "refund" and not transfer.check then
			if waited > PAY_SECONDS.booking then
				transfer.check = true
				sendStep(transfer)
			end
		elseif waited >= PAY_SECONDS.resend then
			sendStep(transfer)
		end
	end
end

-- A player leaves: their offers end; a step that waits for them is asked again when they are back.
function money.leave(player_id)
	for _, offer in pairs(offers) do
		if offer.from == player_id then
			endOffer(offer, nil, offer.fromName .. " left.")
		elseif offer.to == player_id then
			endOffer(offer, offer.toName .. " left.")
		end
	end
	local profile = profiles.ofPlayer(player_id)
	for _, transfer in pairs(transfers) do
		if waitsFor(transfer) == profile then
			transfer.check = transfer.stage ~= "refund"
			transfer.sentAt = nil
		end
	end
end

money.chatCommands = {
	{
		name = "pay",
		syntax = "/pay <name> <amount>",
		what = "send money",
		run = function(player_id, rest)
			local target, amount = rest:match("^(.-)%s+(%S+)$")
			if not target then
				util.chat(player_id, "Usage: /pay <name> <amount>")
			else
				pay(player_id, target, amount)
			end
		end,
	},
}

money.events = {}

-- "Send" in the Bank app: {to (a player's name), amount}
function money.events.convoy_paySend(player_id, data)
	local message = util.decodeTable(data)
	if message and type(message.to) == "string" then
		pay(player_id, message.to, message.amount)
	end
end

-- The sender's client: is the money there? {id, ok}
function money.events.convoy_payFundsResult(player_id, data)
	local message = util.decodeTable(data)
	local offer = message and type(message.id) == "string" and offers[message.id]
	if not offer or offer.from ~= player_id or offer.stage ~= "funds" then
		return
	end
	if message.ok ~= true then
		endOffer(offer, "Not enough money.")
		return
	end
	if not players.isConnected(offer.to) then
		endOffer(offer, offer.toName .. " left.")
		return
	end
	offer.stage, offer.createdAt = "ringing", util.now()
	util.send(
		offer.to,
		"convoy_payOffer",
		{ id = offer.id, amount = offer.amount, from = offer.fromName, seconds = PAY_SECONDS.ring }
	)
	util.notify(player_id, "Calling " .. offer.toName .. "...", "phone")
end

-- The receiver answers the call: {id, accept, missed, busy (the phone couldn't ring)}
function money.events.convoy_payAnswer(player_id, data)
	local message = util.decodeTable(data)
	local offer = message and type(message.id) == "string" and offers[message.id]
	if not offer or offer.to ~= player_id or offer.stage ~= "ringing" then
		return
	end
	if message.accept ~= true then
		local why = message.busy and " can't answer now." or message.missed and " didn't answer." or " declined."
		endOffer(offer, offer.toName .. why)
		return
	end
	if not players.isConnected(offer.from) then
		endOffer(offer, nil, offer.fromName .. " left.")
		return
	end
	offers[offer.id] = nil
	local transfer = {
		id = offer.id,
		fromProfile = profiles.ofPlayer(offer.from),
		toProfile = profiles.ofPlayer(offer.to),
		fromName = offer.fromName,
		toName = offer.toName,
		amount = offer.amount,
	}
	transfers[transfer.id] = transfer
	setStage(transfer, "debit")
end

-- The sender's client debited (ok) or not: {id, ok, reason}. After a check, ok = it had debited.
function money.events.convoy_payDebitResult(player_id, data)
	local message = util.decodeTable(data)
	local transfer = message and type(message.id) == "string" and transfers[message.id]
	if not transfer or transfer.stage ~= "debit" or profiles.ofPlayer(player_id) ~= transfer.fromProfile then
		return
	end
	if message.ok ~= true then
		finishTransfer(transfer)
		local reason = type(message.reason) == "string" and (": " .. message.reason:sub(1, 100)) or "."
		util.notify(player_id, "Payment to " .. transfer.toName .. " cancelled" .. reason, "warning")
		notifyProfile(transfer.toProfile, "Payment from " .. transfer.fromName .. " cancelled.", "warning")
		return
	end
	if profiles.playerOf(transfer.toProfile) then
		setStage(transfer, "credit")
	else
		util.notify(player_id, transfer.toName .. " left. Money comes back.", "warning")
		setStage(transfer, "refund")
	end
end

-- The receiver credited, or the sender booked the refund: {id, ok}. After a check, ok = false
-- means the credit never happened (and never will).
function money.events.convoy_payCreditAck(player_id, data)
	local message = util.decodeTable(data)
	local transfer = message and type(message.id) == "string" and transfers[message.id]
	if not transfer then
		return
	end
	local profile = profiles.ofPlayer(player_id)
	if transfer.stage == "credit" and profile == transfer.toProfile then
		if message.ok == false then
			notifyProfile(
				transfer.fromProfile,
				"Payment to " .. transfer.toName .. " failed. Money comes back.",
				"warning"
			)
			setStage(transfer, "refund")
			return
		end
		finishTransfer(transfer)
		util.log(string.format("Payment: %s -> %s $%d", transfer.fromName, transfer.toName, transfer.amount))
		notifyProfile(transfer.fromProfile, string.format("Sent $%d to %s.", transfer.amount, transfer.toName), "check")
	elseif transfer.stage == "refund" and profile == transfer.fromProfile and message.ok ~= false then
		finishTransfer(transfer)
		util.log(string.format("Payment refunded: %s -> %s $%d", transfer.fromName, transfer.toName, transfer.amount))
	end
end

return money
