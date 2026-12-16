-- Career-Convoy :: loans from the bank (server)
--
-- A player borrows money in the Bank app on the phone and pays it back by the hour.
--   steps    STEPS: $5,000, $10,000, $25,000 and $50,000. The first is open to everyone; paying a
--            loan off opens the next one. One loan at a time.
--   fee      server.loanFeePercent on top: with 15 %, $10,000 borrowed is $11,500 to pay back.
--   rates    the player picks how many hours (HOURS): the total in that many rates, one per hour the
--            player plays here (career running; time offline doesn't count). The last rate is what
--            is left. A rate is always taken, also when the money goes below $0.
--   pay off  the rest at once ("Pay off"), only with enough money.
-- Money lives in the player's save, so every change – the loan itself, a rate, paying off – is a
-- booking: kept in config/loans.json together with the loan and sent until the player's client
-- confirms it (convoy_loanBooked; every RESEND s while they play, at once when they are back).
-- The client books each id once and keeps the ids in its career save (money.lua), so a crash, a
-- lost message or a server restart never books twice or loses one. Only paying off can be refused
-- (not enough money); then nothing changes. No rates are taken while it waits for the answer.
-- server.loans = false: nobody can take a new loan; loans already taken are still paid back.
--
-- loans.json: {version = 1, profiles = {[profile] = {unlocked, loan, bookings}}}
--   unlocked  how many steps are open (1 to #STEPS)
--   loan      {step, amount, total, left, rate, played (s of play since the last rate), takenAt}
--   bookings  {[id] = {amount (below 0: taken from the save), label, payOff}}
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_loanRequest  the state again (the Bank app opens)
--   in   convoy_loanTake     {step, hours}  borrow
--   in   convoy_loanPayOff   pay the rest now
--   out  convoy_loan         {enabled, steps = [{amount, total, open}], hours, loan = {amount, total,
--                             left, rate, nextIn (s of play to the next rate)}, payingOff, message}
--   out  convoy_loanBook     {id, amount, label, payOff}  book this (again until convoy_loanBooked)
--   in   convoy_loanBooked   {id, ok}  booked (ok) or refused (only paying off, not enough money)

local util = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")

local loans = {}

local FILE = "loans.json"
local STEPS = { 5000, 10000, 25000, 50000 } -- $ per step
local HOURS = { 5, 10, 20 } -- the player picks in how many rates (one per hour of play)
local RATE_SECONDS = 3600 -- s of play per rate
local RESEND = 10 -- s between sending an open booking again
local SAVE_EVERY = 60 -- s of play between saving the time played (a crash loses at most that)
local LABEL_MAX = 64

local accounts = {} -- profile -> {unlocked, loan, bookings}
local bookingCounter = 0

local function save()
	local stored = {}
	for profile, account in pairs(accounts) do
		local bookings = {}
		for id, booking in pairs(account.bookings) do
			bookings[id] = { amount = booking.amount, label = booking.label, payOff = booking.payOff }
		end
		stored[profile] = { unlocked = account.unlocked, loan = account.loan, bookings = bookings }
	end
	util.writeJson(FILE, { version = 1, profiles = stored })
end

local function accountOf(profile)
	local account = accounts[profile]
	if not account then
		account = { unlocked = 1, loan = nil, bookings = {} }
		accounts[profile] = account
	end
	return account
end

-- What a step's loan costs in all: the amount with the fee.
local function totalOf(amount)
	local feePercent = math.max(0, tonumber(config.server.loanFeePercent) or 0)
	return math.floor(amount * (1 + feePercent / 100) + 0.5)
end

local function payOffPending(account)
	for _, booking in pairs(account.bookings) do
		if booking.payOff then
			return true
		end
	end
	return false
end

-- The loan is paid back: it is gone, and the next step opens.
local function finish(account)
	account.unlocked = math.max(account.unlocked, math.min(#STEPS, account.loan.step + 1))
	account.loan = nil
end

-- The state of the Bank app for this player (with a short note, e.g. why something didn't work).
function loans.send(player_id, note)
	local profile = profiles.ofPlayer(player_id)
	if not profile then
		return
	end
	local account = accounts[profile] or { unlocked = 1, bookings = {} }
	local steps = {}
	for index, amount in ipairs(STEPS) do
		table.insert(steps, { amount = amount, total = totalOf(amount), open = index <= account.unlocked })
	end
	local loan = account.loan
	util.send(player_id, "convoy_loan", {
		enabled = config.server.loans == true,
		steps = steps,
		hours = HOURS,
		loan = loan and {
			amount = loan.amount,
			total = loan.total,
			left = loan.left,
			rate = loan.rate,
			nextIn = math.max(0, RATE_SECONDS - loan.played),
		} or nil,
		payingOff = payOffPending(account),
		message = note,
	})
end

-- Sends a booking to the player of its profile, if their career runs (again until confirmed).
local function sendBooking(profile, id, booking)
	local player_id = profiles.playerOf(profile)
	if not player_id then
		return
	end
	booking.sentAt = util.now()
	util.send(
		player_id,
		"convoy_loanBook",
		{ id = id, amount = booking.amount, label = booking.label, payOff = booking.payOff }
	)
end

-- A new booking for the profile, saved together with the loan as it is now, then sent.
local function book(profile, amount, label, payOff)
	bookingCounter = bookingCounter + 1
	-- unique across server restarts: the clients keep the ids they booked
	local id = string.format("%d-%d", os.time(), bookingCounter)
	local booking = { amount = amount, label = label, payOff = payOff == true }
	accountOf(profile).bookings[id] = booking
	save()
	sendBooking(profile, id, booking)
end

-- An hour of play is over: one rate, the last one is what is left.
local function chargeRate(player_id, profile, account)
	local loan = account.loan
	local due = math.min(loan.rate, loan.left)
	loan.left = loan.left - due
	loan.played = loan.played - RATE_SECONDS
	local paidBack = loan.left <= 0
	if paidBack then
		finish(account)
	end
	book(profile, -due, "Loan rate")
	util.log(string.format("%s paid a loan rate of %s", players.name(player_id), util.dollars(due)))
	if paidBack then
		util.notify(player_id, "Loan paid back!", "check")
	end
	loans.send(player_id)
end

--== Called by main.lua ========================================================

function loans.load()
	local value = util.readJson(FILE, "no loan rates are taken now", function(loaded)
		return type(loaded.profiles) == "table"
	end)
	if not value then
		return
	end
	accounts = {}
	for profile, stored in pairs(value.profiles) do
		if type(profile) == "string" and type(stored) == "table" then
			local account = { unlocked = util.clampInt(stored.unlocked, 1, #STEPS), bookings = {} }
			local loan = stored.loan
			local step = type(loan) == "table" and tonumber(loan.step)
			if step and STEPS[step] and tonumber(loan.left) and tonumber(loan.rate) and tonumber(loan.rate) > 0 then
				account.loan = {
					step = step,
					amount = STEPS[step],
					total = tonumber(loan.total) or totalOf(STEPS[step]),
					left = tonumber(loan.left),
					rate = tonumber(loan.rate),
					played = util.clampInt(loan.played, 0, RATE_SECONDS),
					takenAt = tonumber(loan.takenAt) or 0,
				}
			end
			if type(stored.bookings) == "table" then
				for id, booking in pairs(stored.bookings) do
					local amount = type(booking) == "table" and tonumber(booking.amount)
					if type(id) == "string" and amount and amount ~= 0 then
						account.bookings[id] = {
							amount = amount,
							label = util.checkedText(booking.label, LABEL_MAX) or "Loan",
							payOff = booking.payOff == true,
						}
					end
				end
			end
			accounts[profile] = account
		end
	end
end

-- Every second: an hour of play makes a rate; open bookings go out again.
function loans.tick()
	local now = util.now()
	for _, player_id in ipairs(players.playing()) do
		local profile = profiles.ofPlayer(player_id)
		local account = accounts[profile]
		if account then
			local loan = account.loan
			if loan and not payOffPending(account) then
				loan.played = loan.played + 1
				if loan.played >= RATE_SECONDS then
					chargeRate(player_id, profile, account)
				elseif loan.played % SAVE_EVERY == 0 then
					save()
				end
			end
			for id, booking in pairs(account.bookings) do
				if now - (booking.sentAt or -math.huge) >= RESEND then
					sendBooking(profile, id, booking)
				end
			end
		end
	end
end

-- A player leaves: the time played is kept; open bookings go out at once when they are back.
function loans.leave(player_id)
	local account = accounts[profiles.ofPlayer(player_id)]
	if not account then
		return
	end
	for _, booking in pairs(account.bookings) do
		booking.sentAt = nil
	end
	if account.loan then
		save()
	end
end

loans.events = {}

function loans.events.convoy_loanRequest(player_id)
	if players.byId[player_id] then
		loans.send(player_id)
	end
end

-- The player borrows: {step, hours}
function loans.events.convoy_loanTake(player_id, data)
	local entry, message = players.readFromPlaying(player_id, data)
	if not entry then
		return
	end
	if not config.server.loans then
		loans.send(player_id, "Loans are off on this server.")
		return
	end
	local profile = profiles.ofPlayer(player_id)
	local account = accountOf(profile)
	local step = tonumber(message.step)
	local hours = tonumber(message.hours)
	local hoursAllowed = false
	for _, allowed in ipairs(HOURS) do
		hoursAllowed = hoursAllowed or hours == allowed
	end
	if account.loan then
		loans.send(player_id, "Pay back your loan first.")
		return
	end
	if not step or not STEPS[step] or step > account.unlocked or not hoursAllowed then
		loans.send(player_id)
		return
	end
	local amount = STEPS[step]
	local total = totalOf(amount)
	account.loan = {
		step = step,
		amount = amount,
		total = total,
		left = total,
		rate = math.ceil(total / hours),
		played = 0,
		takenAt = os.time(),
	}
	book(profile, amount, "Bank loan")
	util.log(
		string.format(
			"%s took a loan of %s (%s to pay back in %d hours)",
			players.name(player_id),
			util.dollars(amount),
			util.dollars(total),
			hours
		)
	)
	loans.send(player_id)
end

-- The player pays the rest now (only with enough money: the client may refuse).
function loans.events.convoy_loanPayOff(player_id, data)
	local entry = players.readFromPlaying(player_id, data)
	if not entry then
		return
	end
	local profile = profiles.ofPlayer(player_id)
	local account = accounts[profile]
	if not account or not account.loan or payOffPending(account) then
		loans.send(player_id)
		return
	end
	book(profile, -account.loan.left, "Loan paid off", true)
	loans.send(player_id)
end

-- The client booked (ok) or refused: {id, ok}
function loans.events.convoy_loanBooked(player_id, data)
	local message = util.decodeTable(data)
	local profile = profiles.ofPlayer(player_id)
	local account = profile and accounts[profile]
	local booking = account and message and type(message.id) == "string" and account.bookings[message.id]
	if not booking then
		return
	end
	account.bookings[message.id] = nil
	local note = nil
	if booking.payOff and message.ok == true and account.loan then
		util.log(string.format("%s paid off a loan (%s)", players.name(player_id), util.dollars(-booking.amount)))
		finish(account)
		util.notify(player_id, "Loan paid back!", "check")
	elseif booking.payOff then
		note = "Not enough money."
	elseif message.ok ~= true then
		util.log(
			string.format(
				"%s's client refused a loan booking of %s",
				players.name(player_id),
				util.dollars(booking.amount)
			)
		)
	end
	save()
	loans.send(player_id, note)
end

return loans
