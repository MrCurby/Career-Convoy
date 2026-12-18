-- Career-Convoy :: slots: the casino's slot machines, one game per player (server)
--
-- Every player plays alone, with their chips (chips.lua). The server spins and pays; the client
-- only shows the reels (an HTML game, slots.js) and sends the bet. Three reels, one line (the
-- middle row): each reel is the same strip of REEL symbols and stops on one of them at random.
-- PAYS lists every win, highest first; the first line that matches pays (the bet times `pays`,
-- the bet included). The strip and the wins are set so the machine pays back about 95 % of what
-- goes in over time (tests/server_test.lua checks it over every stop). A bet is one of BETS.
-- The page gets the strip and the wins from here, so it shows exactly what the server plays.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_slotsOpen   the machine again (the player stepped up)
--   in   convoy_slotsSpin   {chips}  spin with this bet
--   out  convoy_slots       the machine (see stateOf): chips, bets, reel, pays, spin, stops, bet, win,
--                           winLine (which of pays won), ...

local util = require("careerConvoy.util")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")
local chips = require("careerConvoy.chips")

local slots = {}

local BETS = { 1, 5, 10, 25, 50, 100 }

-- one reel, top to bottom (all three are the same): 32 stops
local REEL = {
	"redSeven", "lemon", "bar", "cherries", "lemon", "diamond", "star", "lemon",
	"blueSeven", "bar", "lemon", "cherries", "diamond", "lemon", "doubleBar", "star",
	"lemon", "bar", "cherries", "diamond", "lemon", "blueSeven", "star", "bar",
	"lemon", "diamond", "cherries", "lemon", "doubleBar", "star", "bar", "diamond",
}

-- the wins, highest first: three symbols left to right (anySeven, anyBar: one of them; any: anything)
local PAYS = {
	{ line = { "redSeven", "redSeven", "redSeven" }, pays = 1000 },
	{ line = { "blueSeven", "blueSeven", "blueSeven" }, pays = 250 },
	{ line = { "anySeven", "anySeven", "anySeven" }, pays = 75 },
	{ line = { "doubleBar", "doubleBar", "doubleBar" }, pays = 50 },
	{ line = { "bar", "bar", "bar" }, pays = 25 },
	{ line = { "cherries", "cherries", "cherries" }, pays = 20 },
	{ line = { "star", "star", "star" }, pays = 20 },
	{ line = { "diamond", "diamond", "diamond" }, pays = 15 },
	{ line = { "anyBar", "anyBar", "anyBar" }, pays = 10 },
	{ line = { "lemon", "lemon", "lemon" }, pays = 10 },
	{ line = { "cherries", "cherries", "any" }, pays = 5 },
	{ line = { "cherries", "any", "any" }, pays = 2 },
}

local KINDS = {
	anySeven = { redSeven = true, blueSeven = true },
	anyBar = { bar = true, doubleBar = true },
}

-- player_id -> {spin (counts the spins: the page sees a new one), stops, bet, win, winLine}
local machines = {}

local function matches(wanted, symbol)
	return wanted == "any" or wanted == symbol or (KINDS[wanted] ~= nil and KINDS[wanted][symbol] == true)
end

--- What three symbols (left to right) pay: the bet times this, 0 for nothing; and which line of
--- PAYS that is (nil for nothing).
function slots.paysFor(symbols)
	for index, win in ipairs(PAYS) do
		if matches(win.line[1], symbols[1]) and matches(win.line[2], symbols[2]) and matches(win.line[3], symbols[3]) then
			return win.pays, index
		end
	end
	return 0, nil
end

--- Where a reel stops: 1..#REEL at random (tests replace it).
function slots.randomStop()
	return math.random(#REEL)
end

--- The strip of one reel (tests go through every stop).
function slots.reel()
	return REEL
end

local function isBet(count)
	for _, bet in ipairs(BETS) do
		if bet == count then
			return true
		end
	end
	return false
end

local function machineOf(player_id)
	machines[player_id] = machines[player_id] or { spin = 0 }
	return machines[player_id]
end

-- The machine as the player sees it.
local function stateOf(machine, player_id)
	return {
		chips = chips.countOf(player_id),
		bets = BETS,
		reel = REEL,
		pays = PAYS,
		spin = machine.spin,
		stops = machine.stops,
		bet = machine.bet,
		win = machine.win,
		winLine = machine.winLine,
	}
end

local function send(player_id, note)
	local state = stateOf(machineOf(player_id), player_id)
	state.message = note
	util.send(player_id, "convoy_slots", state)
end

--== Called by main.lua ========================================================

function slots.load()
	math.randomseed(os.time())
	machines = {}
end

function slots.leave(player_id)
	machines[player_id] = nil
end

slots.events = {}

function slots.events.convoy_slotsOpen(player_id, data)
	if players.readFromPlaying(player_id, data or "{}") then
		send(player_id)
	end
end

-- A spin: {chips}. The bet is staked and settled at once.
function slots.events.convoy_slotsSpin(player_id, data)
	local entry, message = players.readFromPlaying(player_id, data)
	local bet = message and tonumber(message.chips)
	if not entry or not bet or not isBet(bet) then
		return
	end
	if not chips.stake(player_id, bet) then
		send(player_id, "Not enough chips.")
		return
	end
	local machine = machineOf(player_id)
	local stops = { slots.randomStop(), slots.randomStop(), slots.randomStop() }
	local pays, winLine = slots.paysFor({ REEL[stops[1]], REEL[stops[2]], REEL[stops[3]] })
	local win = bet * pays
	machine.spin, machine.stops, machine.bet, machine.win, machine.winLine = machine.spin + 1, stops, bet, win, winLine
	chips.settle(profiles.ofPlayer(player_id), bet, win)
	if win >= bet * 50 then
		util.log("I", "slots", string.format("%s wins %d chips on a %d chip spin", players.name(player_id), win, bet))
	end
	send(player_id)
end

return slots
