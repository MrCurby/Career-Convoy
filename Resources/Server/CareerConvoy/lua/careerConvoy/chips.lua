-- Career-Convoy :: casino chips: how many each player has, buying and cashing out (server)
--
-- Players change money into chips and back at the casino's cashier (casinoRoom.lua and chips.lua
-- on the client). A chip costs PRICE $, only whole chips. The server keeps the chips per profile
-- in config/chips.json, apart from the money; they stay until the player cashes them out, and
-- nobody can give chips to someone else. Changing is not limited.
-- Money lives in the player's save, so both ways are a booking (bookings.lua), kept in chips.json
-- together with the chips and sent until the player's client confirms it (convoy_chipBooked):
--   buy       {amount = -chips * PRICE, chips}: may be refused without the money; the chips are
--             the player's once their client booked it. One purchase at a time.
--   cash out  {amount = chips * PRICE}: the chips are taken at once, the money follows.
-- The casino's games (blackjack.lua) stake chips for a round and settle it: a stake leaves the
-- chips at once and is kept as `staked` until the round is settled (what comes back is added).
-- A round the server lost (it restarted in between) is void: its stake comes back on load.
--
-- chips.json: {version = 1, profiles = {[profile] = {chips, staked, bookings}}}
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_chipsRequest   the state again (the cashier opens)
--   in   convoy_chipsBuy       {chips}  buy this many
--   in   convoy_chipsCashOut   {chips}  change this many back into money
--   out  convoy_chips          {chips, price, buying (chips of the purchase still going, or 0), message}
--   out  convoy_chipBook       {id, amount, label, chips}  book this (again until convoy_chipBooked)
--   in   convoy_chipBooked     {id, ok}  booked (ok) or refused (only buying, not enough money)

local util = require("careerConvoy.util")
local bookings = require("careerConvoy.bookings")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")

local chips = {}

local FILE = "chips.json"
local PRICE = 5 -- $ per chip
local CHANGE_MAX = 10000000 -- chips in one go (a sane limit for a message, not a game rule)
local CHIPS_MAX = 1e15 -- chips read from the file (so a broken file can't make them endless)
local BOOK = "convoy_chipBook"

local accounts = {} -- profile -> {chips, staked (in a game round now), bookings}

local function save()
	local stored = {}
	for profile, account in pairs(accounts) do
		stored[profile] = { chips = account.chips, staked = account.staked, bookings = bookings.stored(account.bookings) }
	end
	util.writeJson(FILE, { version = 1, profiles = stored })
end

local function accountOf(profile)
	local account = accounts[profile]
	if not account then
		account = { chips = 0, staked = 0, bookings = {} }
		accounts[profile] = account
	end
	return account
end

-- The chips of the purchase still going, or 0.
local function buying(account)
	for _, booking in pairs(account.bookings) do
		if booking.amount < 0 then
			return booking.chips
		end
	end
	return 0
end

-- How many chips a message asks for: a whole number from 1 to CHANGE_MAX, else nil.
local function chipsOf(message)
	local count = tonumber(message.chips)
	if not count or count < 1 or count > CHANGE_MAX or count ~= math.floor(count) then
		return nil
	end
	return math.floor(count)
end

--- The cashier for this player (with a short note, e.g. why something didn't work).
function chips.send(player_id, note)
	local account = accounts[profiles.ofPlayer(player_id)] or { chips = 0, staked = 0, bookings = {} }
	util.send(
		player_id,
		"convoy_chips",
		{ chips = account.chips, price = PRICE, buying = buying(account), message = note }
	)
end

--- The chips the player has now (not counting a stake in a game round).
function chips.countOf(player_id)
	local account = accounts[profiles.ofPlayer(player_id)]
	return account and account.chips or 0
end

--- A game takes `count` chips (whole, at least 1) of the player for its round: true, or false
--- when the player hasn't that many. Saved at once.
function chips.stake(player_id, count)
	local profile = profiles.ofPlayer(player_id)
	local account = profile and accountOf(profile)
	if not account or count < 1 or count ~= math.floor(count) or count > account.chips then
		return false
	end
	account.chips = account.chips - count
	account.staked = account.staked + count
	save()
	return true
end

--- The player pays `count` chips for something that gives none back (the jukebox's queue): true,
--- or false when they haven't that many. Saved at once.
function chips.spend(player_id, count)
	if not chips.stake(player_id, count) then
		return false
	end
	chips.settle(profiles.ofPlayer(player_id), count, 0)
	return true
end

--- A game's round is over: its `staked` chips leave the stake and `back` chips (the stake that
--- came back and the win) go to the profile. Saved at once.
function chips.settle(profile, staked, back)
	local account = accountOf(profile)
	account.staked = math.max(0, account.staked - staked)
	account.chips = account.chips + back
	save()
	local player_id = profiles.playerOf(profile)
	if player_id then
		chips.send(player_id)
	end
end

-- A new booking for the profile, saved together with the chips as they are now, then sent.
local function book(profile, amount, label, count)
	local id, booking = bookings.add(accountOf(profile).bookings, amount, label, { chips = count })
	save()
	bookings.send(profile, BOOK, id, booking)
end

--- What is kept for the save `from` belongs to the save `to` from now on (see profiles.lua).
function chips.moveSave(from, to)
	if util.moveKey(accounts, from, to) then
		save()
	end
end

--== Called by main.lua ========================================================

function chips.load()
	local value = util.readJson(FILE, "nobody has chips now", function(loaded)
		return type(loaded.profiles) == "table"
	end)
	if not value then
		return
	end
	accounts = {}
	local refunded = false
	for profile, stored in pairs(value.profiles) do
		if type(profile) == "string" and type(stored) == "table" then
			local list = bookings.loaded(stored.bookings, "Casino chips")
			for id, booking in pairs(list) do
				local count = tonumber(booking.chips)
				if not count or count < 1 then
					list[id] = nil
				end
			end
			local account = { chips = util.clampInt(stored.chips, 0, CHIPS_MAX), staked = 0, bookings = list }
			-- a round that was still going is void: its stake comes back
			local staked = util.clampInt(stored.staked, 0, CHIPS_MAX)
			if staked > 0 then
				account.chips = account.chips + staked
				util.log(string.format("%s gets %d chips back from a game round that didn't end", profile, staked))
				refunded = true
			end
			accounts[profile] = account
		end
	end
	if refunded then
		save()
	end
end

-- Every second: open bookings go out again.
function chips.tick()
	for _, player_id in ipairs(players.playing()) do
		local profile = profiles.ofPlayer(player_id)
		local account = accounts[profile]
		if account then
			bookings.resend(profile, BOOK, account.bookings)
		end
	end
end

-- A player leaves: their open bookings go out at once when they are back.
function chips.leave(player_id)
	local account = accounts[profiles.ofPlayer(player_id)]
	if account then
		bookings.sendWhenBack(account.bookings)
	end
end

chips.events = {}

function chips.events.convoy_chipsRequest(player_id)
	if players.byId[player_id] then
		chips.send(player_id)
	end
end

-- The player buys chips: {chips}
function chips.events.convoy_chipsBuy(player_id, data)
	local entry, message = players.readFromPlaying(player_id, data)
	local count = message and chipsOf(message)
	if not entry or not count then
		return
	end
	local profile = profiles.ofPlayer(player_id)
	if buying(accountOf(profile)) > 0 then
		chips.send(player_id, "Your last purchase is still going.")
		return
	end
	book(profile, -count * PRICE, "Casino chips", count)
	chips.send(player_id)
end

-- The player changes chips back into money: {chips}
function chips.events.convoy_chipsCashOut(player_id, data)
	local entry, message = players.readFromPlaying(player_id, data)
	local count = message and chipsOf(message)
	if not entry or not count then
		return
	end
	local profile = profiles.ofPlayer(player_id)
	local account = accountOf(profile)
	if count > account.chips then
		chips.send(player_id, "Not enough chips.")
		return
	end
	account.chips = account.chips - count
	book(profile, count * PRICE, "Casino chips cashed out", count)
	util.log(string.format("%s cashed out %d chips (%s)", players.name(player_id), count, util.dollars(count * PRICE)))
	chips.send(player_id)
end

-- The client booked (ok) or refused: {id, ok}
function chips.events.convoy_chipBooked(player_id, data)
	local profile = profiles.ofPlayer(player_id)
	local account = profile and accounts[profile]
	local booking, ok = nil, false
	if account then
		booking, ok = bookings.answer(account.bookings, data)
	end
	if not booking then
		return
	end
	local note = nil
	if booking.amount < 0 and ok then
		account.chips = account.chips + booking.chips
		util.log(
			string.format("%s bought %d chips (%s)", players.name(player_id), booking.chips, util.dollars(-booking.amount))
		)
	elseif booking.amount < 0 then
		note = "Not enough money."
	elseif not ok then
		util.log(
			string.format(
				"%s's client refused a chip cash-out of %s",
				players.name(player_id),
				util.dollars(booking.amount)
			)
		)
	end
	save()
	chips.send(player_id, note)
end

return chips
