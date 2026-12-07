-- Career-Convoy :: money transfers between players (server)
--
-- /pay <name> <amount> moves money from one player's save to another's, only while
-- both play.
-- 1. The offer (nothing is booked yet, so it is only kept in memory):
--    the sender's client checks that the money is there (sc_payFunds -> sc_payFundsResult), then
--    the receiver's phone rings for PAY_SECONDS.ring (sc_payOffer -> sc_payAnswer). Declined, missed,
--    the phone can't ring, or one of them leaves: the offer is over (sc_payOfferEnd stops the
--    ringing) and nothing happened.
-- 2. The booking, after "Accept" (kept in config/transfers.json by profile, until it is done):
--    debit   the sender's client debits and saves  (sc_payDebit -> sc_payDebitResult)
--    credit  the receiver's client credits and saves  (sc_payCredit -> sc_payCreditAck)
--    refund  the sender gets the money back  (sc_payCredit with refund -> sc_payCreditAck)
--    A client books each transfer id at most once and keeps the ids in its career save. If an
--    answer doesn't come within PAY_SECONDS.booking, the player leaves or the server restarts, the
--    server doesn't guess: it asks that player's client whether it booked the id (check = true;
--    a check never books), every PAY_SECONDS.resend while they play. Debit not booked: the
--    payment is cancelled. Credit not booked, or the receiver is gone after the debit: refund.
--    So money is only credited while both play, and only refunded when the credit surely
--    didn't happen.
--
-- MESSAGES  (in: from a client, out: to a client)
--   out  sc_payFunds        {id, amount}  is the money there?
--   in   sc_payFundsResult  {id, ok}
--   out  sc_payOffer        {id, amount, from, seconds}  ring the receiver's phone
--   in   sc_payAnswer       {id, accept, missed, busy}
--   out  sc_payOfferEnd     {id}  stop ringing
--   out  sc_payDebit        {id, amount, to, check}  debit (check: only say whether it was booked)
--   in   sc_payDebitResult  {id, ok, reason}
--   out  sc_payCredit       {id, amount, from, refund, check}  credit (or refund)
--   in   sc_payCreditAck    {id, ok}

local U = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")

local M = {}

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
local transferSeq = 0

local function save()
	local stored = {}
	for id, t in pairs(transfers) do
		stored[id] = {
			fromProfile = t.fromProfile,
			toProfile = t.toProfile,
			fromName = t.fromName,
			toName = t.toName,
			amount = t.amount,
			stage = t.stage,
		}
	end
	U.writeJson(FILE, stored)
end

local function notifyProfile(profile, msg, icon)
	local id = profiles.playerOf(profile)
	if id then
		U.notify(id, msg, icon)
	end
end

-- The profile whose client the transfer waits for: the receiver's for the credit, else the sender's.
local function waitsFor(t)
	return t.stage == "credit" and t.toProfile or t.fromProfile
end

-- Sends the transfer's step to the player it waits for, if they play.
local function sendStep(t)
	local id = profiles.playerOf(waitsFor(t))
	if not id then
		return
	end
	t.sentAt = U.now()
	if t.stage == "debit" then
		U.send(id, "sc_payDebit", { id = t.id, amount = t.amount, to = t.toName, check = t.check })
	else
		local refund = t.stage == "refund"
		U.send(id, "sc_payCredit", {
			id = t.id,
			amount = t.amount,
			from = refund and t.toName or t.fromName,
			refund = refund,
			check = t.check,
		})
	end
end

local function setStage(t, stage)
	t.stage, t.check, t.sentAt = stage, false, nil
	save()
	sendStep(t)
end

local function finishTransfer(t)
	transfers[t.id] = nil
	save()
end

-- The offer is over without a booking; each side that is still here may get a short note.
local function endOffer(o, toSender, toReceiver)
	offers[o.id] = nil
	if o.stage == "ringing" and players.isConnected(o.to) then
		U.send(o.to, "sc_payOfferEnd", { id = o.id })
	end
	if toSender and players.isConnected(o.from) then
		U.notify(o.from, toSender, "warning")
	end
	if toReceiver and players.isConnected(o.to) then
		U.notify(o.to, toReceiver, "warning")
	end
end

-- /pay <name> <amount>: checks it and asks the sender's client whether the money is there.
local function pay(player_id, targetQuery, amountText)
	if not config.server.allowPayments then
		U.notify(player_id, "Payments are switched off on this server.")
		return
	end
	local sender = players.byId[player_id]
	if not sender or not sender.careerActive then
		U.notify(player_id, "Your career is not running yet.")
		return
	end
	local amount = tonumber(amountText)
	if not amount or amount ~= math.floor(amount) or amount < 1 or amount > config.server.paymentMax then
		U.notify(player_id, "Invalid amount. Allowed: 1 to " .. config.server.paymentMax .. " (whole dollars).")
		return
	end
	local target, err = players.find(targetQuery)
	if not target then
		U.notify(player_id, err)
		return
	end
	if target == player_id then
		U.notify(player_id, "You cannot send money to yourself.")
		return
	end
	if not players.byId[target].careerActive then
		U.notify(player_id, players.name(target) .. " has not started their career yet.")
		return
	end
	local t = U.now()
	if sender.lastPaymentAt and t - sender.lastPaymentAt < config.server.paymentCooldownSeconds then
		U.notify(player_id, "Please wait a moment before the next payment.")
		return
	end
	local profile = profiles.ofPlayer(player_id)
	for _, o in pairs(offers) do
		if o.from == player_id then
			U.notify(player_id, "Your last payment is still in progress.")
			return
		end
	end
	for _, transfer in pairs(transfers) do
		if transfer.fromProfile == profile and transfer.stage == "debit" then
			U.notify(player_id, "Your last payment is still in progress.")
			return
		end
	end
	sender.lastPaymentAt = t
	transferSeq = transferSeq + 1
	-- unique across server restarts: the clients keep the ids they booked
	local id = string.format("%d-%d", os.time(), transferSeq)
	offers[id] = {
		id = id,
		from = player_id,
		to = target,
		fromName = players.name(player_id),
		toName = players.name(target),
		amount = amount,
		stage = "funds",
		createdAt = t,
	}
	U.send(player_id, "sc_payFunds", { id = id, amount = amount })
end

--== Called by main.lua ========================================================

-- After a restart nobody knows what was booked meanwhile: every open debit and credit is asked.
function M.load()
	local value = U.readJson(FILE, "open payments are not finished")
	if not value then
		return
	end
	transfers = {}
	for id, t in pairs(value) do
		local amount = type(t) == "table" and tonumber(t.amount)
		if
			type(id) == "string"
			and amount
			and amount >= 1
			and type(t.fromProfile) == "string"
			and type(t.toProfile) == "string"
			and (t.stage == "debit" or t.stage == "credit" or t.stage == "refund")
		then
			transfers[id] = {
				id = id,
				fromProfile = t.fromProfile,
				toProfile = t.toProfile,
				fromName = tostring(t.fromName or t.fromProfile),
				toName = tostring(t.toName or t.toProfile),
				amount = amount,
				stage = t.stage,
				check = t.stage ~= "refund",
			}
		end
	end
end

-- Every second: offers that ran out of time end; transfer steps without an answer are asked
-- (check) or sent again, also to a player who just came back.
function M.tick()
	local t = U.now()
	for _, o in pairs(offers) do
		if o.stage == "funds" and t - o.createdAt > PAY_SECONDS.funds then
			endOffer(o, "Payment failed. Try again.")
		elseif o.stage == "ringing" and t - o.createdAt > PAY_SECONDS.ring + PAY_SECONDS.answer then
			endOffer(o, o.toName .. " didn't answer.")
		end
	end
	for _, transfer in pairs(transfers) do
		local waited = transfer.sentAt and t - transfer.sentAt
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
function M.leave(player_id)
	for _, o in pairs(offers) do
		if o.from == player_id then
			endOffer(o, nil, o.fromName .. " left.")
		elseif o.to == player_id then
			endOffer(o, o.toName .. " left.")
		end
	end
	local profile = profiles.ofPlayer(player_id)
	for _, t in pairs(transfers) do
		if waitsFor(t) == profile then
			t.check = t.stage ~= "refund"
			t.sentAt = nil
		end
	end
end

M.chatCommands = {
	{
		name = "pay",
		syntax = "/pay <name> <amount>",
		what = "send money",
		run = function(player_id, rest)
			local target, amount = rest:match("^(.-)%s+(%S+)$")
			if not target then
				U.chat(player_id, "Usage: /pay <name> <amount>")
			else
				pay(player_id, target, amount)
			end
		end,
	},
}

M.events = {}

-- The sender's client: is the money there? {id, ok}
function M.events.sc_payFundsResult(player_id, data)
	local msg = U.decodeTable(data)
	local o = msg and type(msg.id) == "string" and offers[msg.id]
	if not o or o.from ~= player_id or o.stage ~= "funds" then
		return
	end
	if msg.ok ~= true then
		endOffer(o, "Not enough money.")
		return
	end
	if not players.isConnected(o.to) then
		endOffer(o, o.toName .. " left.")
		return
	end
	o.stage, o.createdAt = "ringing", U.now()
	U.send(o.to, "sc_payOffer", { id = o.id, amount = o.amount, from = o.fromName, seconds = PAY_SECONDS.ring })
	U.notify(player_id, "Calling " .. o.toName .. "...", "phone")
end

-- The receiver answers the call: {id, accept, missed, busy (the phone couldn't ring)}
function M.events.sc_payAnswer(player_id, data)
	local msg = U.decodeTable(data)
	local o = msg and type(msg.id) == "string" and offers[msg.id]
	if not o or o.to ~= player_id or o.stage ~= "ringing" then
		return
	end
	if msg.accept ~= true then
		local why = msg.busy and " can't answer now." or msg.missed and " didn't answer." or " declined."
		endOffer(o, o.toName .. why)
		return
	end
	if not players.isConnected(o.from) then
		endOffer(o, nil, o.fromName .. " left.")
		return
	end
	offers[o.id] = nil
	local t = {
		id = o.id,
		fromProfile = profiles.ofPlayer(o.from),
		toProfile = profiles.ofPlayer(o.to),
		fromName = o.fromName,
		toName = o.toName,
		amount = o.amount,
	}
	transfers[t.id] = t
	setStage(t, "debit")
end

-- The sender's client debited (ok) or not: {id, ok, reason}. After a check, ok = it had debited.
function M.events.sc_payDebitResult(player_id, data)
	local msg = U.decodeTable(data)
	local t = msg and type(msg.id) == "string" and transfers[msg.id]
	if not t or t.stage ~= "debit" or profiles.ofPlayer(player_id) ~= t.fromProfile then
		return
	end
	if msg.ok ~= true then
		finishTransfer(t)
		local reason = type(msg.reason) == "string" and (": " .. msg.reason:sub(1, 100)) or "."
		U.notify(player_id, "Payment to " .. t.toName .. " cancelled" .. reason, "warning")
		notifyProfile(t.toProfile, "Payment from " .. t.fromName .. " cancelled.", "warning")
		return
	end
	if profiles.playerOf(t.toProfile) then
		setStage(t, "credit")
	else
		U.notify(player_id, t.toName .. " left. Money comes back.", "warning")
		setStage(t, "refund")
	end
end

-- The receiver credited, or the sender booked the refund: {id, ok}. After a check, ok = false
-- means the credit never happened (and never will).
function M.events.sc_payCreditAck(player_id, data)
	local msg = U.decodeTable(data)
	local t = msg and type(msg.id) == "string" and transfers[msg.id]
	if not t then
		return
	end
	local profile = profiles.ofPlayer(player_id)
	if t.stage == "credit" and profile == t.toProfile then
		if msg.ok == false then
			notifyProfile(t.fromProfile, "Payment to " .. t.toName .. " failed. Money comes back.", "warning")
			setStage(t, "refund")
			return
		end
		finishTransfer(t)
		U.log(string.format("Payment: %s -> %s $%d", t.fromName, t.toName, t.amount))
		notifyProfile(t.fromProfile, string.format("Sent $%d to %s.", t.amount, t.toName), "check")
	elseif t.stage == "refund" and profile == t.fromProfile and msg.ok ~= false then
		finishTransfer(t)
		U.log(string.format("Payment refunded: %s -> %s $%d", t.fromName, t.toName, t.amount))
	end
end

return M
