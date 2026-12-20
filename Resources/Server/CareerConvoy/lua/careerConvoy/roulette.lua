-- Career-Convoy :: roulette: the casino's roulette table, one table for everyone (server)
--
-- Everyone who opens the table sees the same round: every bet on the felt (each player's chips in
-- their own color, `seat`) and the wheel. The server takes the bets, spins and pays; the client
-- only shows the table (an HTML game, roulette.js) and sends what the player clicks.
-- A European wheel: 0 to 36. A bet is on a SPOT, a set of numbers (a single number, a split, a
-- street, a corner, a six line, a dozen, a column, red or black, odd or even, 1-18 or 19-36); if
-- the ball lands on one of them it pays 36 / (numbers) times the bet, the bet included (35 to 1
-- for a single number ... 1 to 1 for red), else the bet is lost. Every spot pays back 36 of 37.
-- A round: the table waits; the first bet starts BET_TIME s for everyone to bet; then the wheel
-- spins (SPIN_TIME s, no more bets), the result shows (RESULT_TIME s) and the table waits again.
-- Bets are staked at once (chips.stake) and settled when the ball lands (chips.settle); closing the
-- table or leaving the server leaves them on the felt. All bets of one player in a round together
-- are at most ROUND_MAX chips.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_rouletteOpen    the table again (the player sat down): they see every change
--   in   convoy_rouletteBet     {spot, chips}  put chips on a spot
--   in   convoy_rouletteAction  {action}  clear (take your bets back), rebet (your last round's bets)
--   in   convoy_rouletteClose   the player got up: no more changes (their bets stay)
--   out  convoy_roulette        the table (see stateOf): chips, betTime, phase, secondsLeft, number, history,
--                               bets, players, ...

local util = require("careerConvoy.util")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")
local chips = require("careerConvoy.chips")

local roulette = {}

local ROUND_MAX = 100000 -- chips all bets of one player in a round may come to
local BET_TIME = 20 -- s from the first bet until the wheel spins
local SPIN_TIME = 8 -- s the wheel turns (the page's animation fits in it)
local RESULT_TIME = 6 -- s the result shows before the next round
local SEATS = 8 -- colors for the players at the table
local HISTORY = 12 -- last numbers shown
local RED = { 1, 3, 5, 7, 9, 12, 14, 16, 18, 19, 21, 23, 25, 27, 30, 32, 34, 36 }

-- spot -> its numbers. Inside bets are named by their numbers ("17", "17-20", "0-1-2"), the
-- others by a word ("red", "dozen1", "column1": 1, 4, ... 34).
local SPOTS = {}

local function addSpot(numbers, name)
	table.sort(numbers)
	SPOTS[name or table.concat(numbers, "-")] = numbers
end

local function buildSpots()
	for number = 0, 36 do
		addSpot({ number })
	end
	for number = 1, 36 do
		if number % 3 ~= 0 then
			addSpot({ number, number + 1 })
		end
		if number <= 33 then
			addSpot({ number, number + 3 })
		end
	end
	for row = 0, 11 do
		local first = row * 3 + 1
		addSpot({ first, first + 1, first + 2 })
		if row <= 10 then
			addSpot({ first, first + 1, first + 2, first + 3, first + 4, first + 5 })
		end
	end
	for number = 1, 32 do
		if number % 3 ~= 0 then
			addSpot({ number, number + 1, number + 3, number + 4 })
		end
	end
	for _, numbers in ipairs({ { 0, 1 }, { 0, 2 }, { 0, 3 }, { 0, 1, 2 }, { 0, 2, 3 }, { 0, 1, 2, 3 } }) do
		addSpot(numbers)
	end
	local isRed = {}
	for _, number in ipairs(RED) do
		isRed[number] = true
	end
	local outside = { red = {}, black = {}, odd = {}, even = {}, low = {}, high = {} }
	for number = 1, 36 do
		table.insert(outside[isRed[number] and "red" or "black"], number)
		table.insert(outside[number % 2 == 1 and "odd" or "even"], number)
		table.insert(outside[number <= 18 and "low" or "high"], number)
	end
	for name, numbers in pairs(outside) do
		addSpot(numbers, name)
	end
	for third = 1, 3 do
		local dozen, column = {}, {}
		for step = 0, 11 do
			table.insert(dozen, (third - 1) * 12 + step + 1)
			table.insert(column, step * 3 + third)
		end
		addSpot(dozen, "dozen" .. third)
		addSpot(column, "column" .. third)
	end
end
buildSpots()

-- The round: phase ("waiting", "betting", "spinning", "result"), endsAt (util.now() the phase
-- ends; not while waiting), spin (counts the spins: the page sees a new one), number (where the
-- ball landed, from the spin on), history (the last numbers, newest first),
-- bets {{profile, spot, chips}} in the order they came, wins (profile -> chips back, the result).
local round = {}
local viewers = {} -- player_id -> true: has the table open
local seats = {} -- profile -> {seat (1..SEATS: the color), name}
local lastBets = {} -- profile -> {{spot, chips}}: the bets of the last round they played (Rebet)

--- What `chips` on `spot` bring back when the ball lands on `number`: the bet and the win, or 0.
function roulette.payout(spot, count, number)
	local numbers = SPOTS[spot]
	for _, covered in ipairs(numbers) do
		if covered == number then
			return math.floor(count * 36 / #numbers)
		end
	end
	return 0
end

--- Every spot a bet can go on (tests go through them).
function roulette.spots()
	return SPOTS
end

--- Where the ball lands: 0..36 at random (tests replace it).
function roulette.randomNumber()
	return math.random(0, 36)
end

local function newRound()
	round.phase, round.endsAt, round.number, round.bets, round.wins = "waiting", nil, nil, {}, {}
end

local function stakedBy(profile)
	local total = 0
	for _, bet in ipairs(round.bets) do
		if bet.profile == profile then
			total = total + bet.chips
		end
	end
	return total
end

-- The seat (color) of a profile at the table: kept while they sit there or have bets.
local function seatOf(profile, name)
	if seats[profile] then
		seats[profile].name = name or seats[profile].name
		return seats[profile].seat
	end
	local taken = {}
	for _, entry in pairs(seats) do
		taken[entry.seat] = true
	end
	for seat = 1, SEATS do
		if not taken[seat] then
			seats[profile] = { seat = seat, name = name }
			return seat
		end
	end
	return nil
end

-- Seats of profiles that left the table and have no bets go free.
local function freeSeats()
	local present = {}
	for player_id in pairs(viewers) do
		local profile = profiles.ofPlayer(player_id)
		if profile then
			present[profile] = true
		end
	end
	for _, bet in ipairs(round.bets) do
		present[bet.profile] = true
	end
	for profile in pairs(seats) do
		if not present[profile] then
			seats[profile] = nil
		end
	end
end

-- The table as player `player_id` sees it.
local function stateOf(player_id)
	local own = profiles.ofPlayer(player_id)
	local totals, list = {}, {}
	for _, bet in ipairs(round.bets) do
		totals[bet.profile] = (totals[bet.profile] or 0) + bet.chips
		table.insert(list, { spot = bet.spot, chips = bet.chips, seat = seats[bet.profile].seat, mine = bet.profile == own or nil })
	end
	local seated = {}
	for profile, entry in pairs(seats) do
		local win = round.phase == "result" and round.wins[profile] or nil
		table.insert(seated, { seat = entry.seat, name = entry.name, bet = totals[profile] or 0, win = win, you = profile == own or nil })
	end
	table.sort(seated, function(first, second)
		return first.seat < second.seat
	end)
	local ownLast = own and lastBets[own]
	return {
		chips = chips.countOf(player_id),
		roundMax = ROUND_MAX,
		betTime = BET_TIME,
		phase = round.phase,
		secondsLeft = round.endsAt and math.max(0, round.endsAt - util.now()) or nil,
		spin = round.spin,
		number = round.number,
		history = round.history,
		bets = list,
		players = seated,
		canRebet = ownLast ~= nil or nil,
	}
end

local function send(player_id, note)
	local state = stateOf(player_id)
	state.message = note
	util.send(player_id, "convoy_roulette", state)
end

local function sendAll()
	for player_id in pairs(viewers) do
		send(player_id)
	end
end

-- Puts bets {{spot, chips}} of the player on the felt, all or none: nil, or why not.
local function placeBets(player_id, wanted)
	if round.phase ~= "waiting" and round.phase ~= "betting" then
		return "No more bets."
	end
	local profile = profiles.ofPlayer(player_id)
	local total = 0
	for _, bet in ipairs(wanted) do
		total = total + bet.chips
	end
	if not profile or stakedBy(profile) + total > ROUND_MAX then
		return "Round limit reached."
	end
	if not seatOf(profile, players.name(player_id)) then
		return "The table is full."
	end
	if not chips.stake(player_id, total) then
		return "Not enough chips."
	end
	for _, bet in ipairs(wanted) do
		table.insert(round.bets, { profile = profile, spot = bet.spot, chips = bet.chips })
	end
	if round.phase == "waiting" then
		round.phase, round.endsAt = "betting", util.now() + BET_TIME
	end
	return nil
end

-- The player takes all their bets of this round back.
local function clearBets(player_id)
	local profile = profiles.ofPlayer(player_id)
	local total = profile and stakedBy(profile) or 0
	if total == 0 or round.phase ~= "betting" then
		return
	end
	local kept = {}
	for _, bet in ipairs(round.bets) do
		if bet.profile ~= profile then
			table.insert(kept, bet)
		end
	end
	round.bets = kept
	chips.settle(profile, total, total)
	if #round.bets == 0 then
		round.phase, round.endsAt = "waiting", nil
	end
end

-- No more bets: the wheel turns and the ball's number is decided.
local function spin()
	round.spin = (round.spin or 0) + 1
	round.number = roulette.randomNumber()
	round.phase, round.endsAt = "spinning", util.now() + SPIN_TIME
	local placed = {}
	for _, bet in ipairs(round.bets) do
		placed[bet.profile] = placed[bet.profile] or {}
		table.insert(placed[bet.profile], { spot = bet.spot, chips = bet.chips })
	end
	for profile, bets in pairs(placed) do
		lastBets[profile] = bets
	end
end

-- The ball landed: every player's bets are settled.
local function payOut()
	local staked, back = {}, {}
	for _, bet in ipairs(round.bets) do
		staked[bet.profile] = (staked[bet.profile] or 0) + bet.chips
		back[bet.profile] = (back[bet.profile] or 0) + roulette.payout(bet.spot, bet.chips, round.number)
	end
	for profile, count in pairs(staked) do
		chips.settle(profile, count, back[profile])
		util.log(string.format("%s played roulette: %d chips in, %d back", seats[profile].name or profile, count, back[profile]))
	end
	round.wins = back
	table.insert(round.history, 1, round.number)
	round.history[HISTORY + 1] = nil
	round.phase, round.endsAt = "result", util.now() + RESULT_TIME
end

--== Called by main.lua ========================================================

function roulette.load()
	math.randomseed(os.time())
	round, viewers, seats, lastBets = { history = {} }, {}, {}, {}
	newRound()
end

-- Every second: the round goes on when its time is up.
function roulette.tick()
	if not round.endsAt or util.now() < round.endsAt then
		return
	end
	if round.phase == "betting" then
		spin()
	elseif round.phase == "spinning" then
		payOut()
	elseif round.phase == "result" then
		newRound()
		freeSeats()
	end
	sendAll()
end

-- A player leaves: they no longer see the table; their bets stay and are settled.
function roulette.leave(player_id)
	if viewers[player_id] then
		viewers[player_id] = nil
		freeSeats()
		sendAll()
	end
end

roulette.events = {}

function roulette.events.convoy_rouletteOpen(player_id, data)
	if not players.readFromPlaying(player_id, data or "{}") then
		return
	end
	viewers[player_id] = true
	local profile = profiles.ofPlayer(player_id)
	if profile then
		seatOf(profile, players.name(player_id))
	end
	sendAll()
end

-- A bet: {spot, chips}
function roulette.events.convoy_rouletteBet(player_id, data)
	local entry, message = players.readFromPlaying(player_id, data)
	local count = message and tonumber(message.chips)
	local spot = message and message.spot
	if not entry or not viewers[player_id] or type(spot) ~= "string" or not SPOTS[spot] then
		return
	end
	if not count or count ~= math.floor(count) or count < 1 or count > ROUND_MAX then
		return
	end
	local refused = placeBets(player_id, { { spot = spot, chips = count } })
	if refused then
		send(player_id, refused)
		return
	end
	sendAll()
end

-- {action}: clear or rebet
function roulette.events.convoy_rouletteAction(player_id, data)
	local entry, message = players.readFromPlaying(player_id, data)
	local action = message and message.action
	if not entry or not viewers[player_id] then
		return
	end
	if action == "clear" then
		clearBets(player_id)
	elseif action == "rebet" then
		local profile = profiles.ofPlayer(player_id)
		local last = profile and lastBets[profile]
		if not last or stakedBy(profile) > 0 then
			return
		end
		local refused = placeBets(player_id, last)
		if refused then
			send(player_id, refused)
			return
		end
	else
		return
	end
	sendAll()
end

function roulette.events.convoy_rouletteClose(player_id)
	viewers[player_id] = nil
	freeSeats()
	sendAll()
end

return roulette
