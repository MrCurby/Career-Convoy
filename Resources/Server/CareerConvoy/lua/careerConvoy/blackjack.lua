-- Career-Convoy :: blackjack: the casino's blackjack table, one game per player (server)
--
-- Every player plays alone against the dealer, with their chips (chips.lua). The server deals and
-- checks every move; the client only shows the table (an HTML game, blackjack.js) and sends what
-- the player clicks. Each round uses a fresh deck of 52 cards, shuffled, so no card comes twice.
--
-- Rules: blackjack pays 3:2, a win 1:1. The dealer draws to 16 and stands on every 17. On the first
-- two cards the player may double (one card more, twice the bet) and split two cards of the same
-- value once (two hands, each with the bet; split aces get one card each, and 21 there is no
-- blackjack). With the dealer's ace up the player may first buy insurance (half the bet, pays
-- 2:1 if the dealer has blackjack). The dealer then looks for blackjack; with a ten or an ace up and
-- blackjack the round ends at once. Before anything else the player may surrender: half the bet
-- back. Payouts are whole chips, rounded down. All bets of a round together (doubles, the split
-- hand and insurance too) are at most ROUND_MAX chips.
-- A bet is staked at once (chips.stake) and the round settled at its end (chips.settle). Closing
-- the table or leaving the server stands on what is left, so the round still ends.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_blackjackOpen    the table again (the player sat down)
--   in   convoy_blackjackBet     {chips}  start a round with this bet
--   in   convoy_blackjackAction  {action}  hit, stand, double, split, surrender, insurance, noInsurance
--   in   convoy_blackjackClose   the player got up: a round still going ends (stand)
--   out  convoy_blackjack        the table (see stateOf): chips, round, phase, dealer, hands, actions, ...

local util = require("careerConvoy.util")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")
local chips = require("careerConvoy.chips")

local blackjack = {}

local ROUND_MAX = 100000 -- chips all bets of one round may come to
local DEALER_STANDS = 17
local RANKS = { "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K" }
local SUITS = { "S", "H", "D", "C" }
local HIDDEN = "??" -- the dealer's second card before it is shown

-- player_id -> {profile, deck, dealer = {cards}, hands = {{cards, bet, done, doubled, split, result, back}},
--               active (hand), phase ("bet", "insurance", "play"), staked, insurance, holeShown, payout,
--               round (counts the rounds: the page sees when a new one starts)}
local tables = {}

--== Cards =====================================================================

local function rankOf(card)
	return card:sub(1, -2)
end

local function valueOf(card)
	local rank = rankOf(card)
	if rank == "A" then
		return 1
	end
	return tonumber(rank) or 10
end

--- A hand's best total and whether an ace counts 11 in it (soft).
function blackjack.total(cards)
	local total, aces = 0, 0
	for _, card in ipairs(cards) do
		total = total + valueOf(card)
		if rankOf(card) == "A" then
			aces = aces + 1
		end
	end
	if aces > 0 and total + 10 <= 21 then
		return total + 10, true
	end
	return total, false
end

local function isBlackjack(hand)
	return #hand.cards == 2 and not hand.split and blackjack.total(hand.cards) == 21
end

--- The cards of `deck` in a random order (Fisher-Yates); tests put in their own order.
function blackjack.shuffle(deck)
	for index = #deck, 2, -1 do
		local other = math.random(index)
		deck[index], deck[other] = deck[other], deck[index]
	end
	return deck
end

-- A fresh deck of 52 cards, shuffled: every card once.
local function newDeck()
	local deck = {}
	for _, suit in ipairs(SUITS) do
		for _, rank in ipairs(RANKS) do
			table.insert(deck, rank .. suit)
		end
	end
	return blackjack.shuffle(deck)
end

local function draw(game)
	return table.remove(game.deck, 1)
end

--== The round =================================================================

-- What a hand gets back at the end (its stake and the win), and its result.
local function resultOf(game, hand)
	local dealerTotal = blackjack.total(game.dealer.cards)
	local dealerBlackjack = #game.dealer.cards == 2 and dealerTotal == 21
	local total = blackjack.total(hand.cards)
	if hand.result == "surrender" then
		return math.floor(hand.bet / 2), "surrender"
	elseif total > 21 then
		return 0, "bust"
	elseif isBlackjack(hand) then
		if dealerBlackjack then
			return hand.bet, "push"
		end
		return hand.bet + math.floor(hand.bet * 3 / 2), "blackjack"
	elseif dealerBlackjack then
		return 0, "lose"
	elseif dealerTotal > 21 or total > dealerTotal then
		return 2 * hand.bet, "win"
	elseif total == dealerTotal then
		return hand.bet, "push"
	end
	return 0, "lose"
end

-- The round is over: the dealer shows the card, draws if a hand is still in, and all is paid.
local function finish(game)
	game.holeShown = true
	local stillIn = false
	for _, hand in ipairs(game.hands) do
		if hand.result ~= "surrender" and blackjack.total(hand.cards) <= 21 and not isBlackjack(hand) then
			stillIn = true
		end
	end
	local dealerBlackjack = blackjack.total(game.dealer.cards) == 21
	if stillIn and not dealerBlackjack then
		while blackjack.total(game.dealer.cards) < DEALER_STANDS do
			table.insert(game.dealer.cards, draw(game))
		end
	end
	local back = 0
	for _, hand in ipairs(game.hands) do
		hand.back, hand.result = resultOf(game, hand)
		hand.done = true
		back = back + hand.back
	end
	if game.insurance > 0 and dealerBlackjack then
		back = back + 3 * game.insurance
	end
	chips.settle(game.profile, game.staked, back)
	util.log(string.format("%s played blackjack: %d chips in, %d back", game.name, game.staked, back))
	game.payout, game.staked, game.phase, game.active = back, 0, "bet", nil
end

-- On to the next hand that isn't done, or the end of the round.
local function nextHand(game)
	while game.active and game.hands[game.active] and game.hands[game.active].done do
		game.active = game.active + 1
	end
	if not game.hands[game.active] then
		finish(game)
	end
end

-- A hand at 21 or more is done.
local function checkDone(hand)
	if blackjack.total(hand.cards) >= 21 then
		hand.done = true
	end
end

-- After insurance (or without): the dealer looks for blackjack with an ace or a ten up.
local function peek(game)
	local upValue = valueOf(game.dealer.cards[1])
	if (upValue == 1 or upValue == 10) and blackjack.total(game.dealer.cards) == 21 then
		finish(game)
		return
	end
	if isBlackjack(game.hands[1]) then
		finish(game)
		return
	end
	game.phase = "play"
end

-- Whether the player can stake `count` more chips in this round.
local function canStake(game, player_id, count)
	return count >= 1 and game.staked + count <= ROUND_MAX and chips.countOf(player_id) >= count
end

-- The moves the player can make now.
local function actionsOf(game, player_id)
	local actions = {}
	if game.phase == "insurance" then
		actions.insurance = canStake(game, player_id, math.floor(game.hands[1].bet / 2))
		actions.noInsurance = true
		return actions
	end
	local hand = game.phase == "play" and game.hands[game.active]
	if not hand or hand.done then
		return actions
	end
	local firstMove = #hand.cards == 2
	actions.hit = true
	actions.stand = true
	actions.double = firstMove and canStake(game, player_id, hand.bet)
	actions.split = firstMove
		and #game.hands == 1
		and valueOf(hand.cards[1]) == valueOf(hand.cards[2])
		and canStake(game, player_id, hand.bet)
	actions.surrender = firstMove and #game.hands == 1
	return actions
end

local MOVES = {}

function MOVES.hit(game)
	local hand = game.hands[game.active]
	table.insert(hand.cards, draw(game))
	checkDone(hand)
end

function MOVES.stand(game)
	game.hands[game.active].done = true
end

function MOVES.double(game, player_id)
	local hand = game.hands[game.active]
	if not chips.stake(player_id, hand.bet) then
		return
	end
	game.staked = game.staked + hand.bet
	hand.bet, hand.doubled = 2 * hand.bet, true
	table.insert(hand.cards, draw(game))
	hand.done = true
end

function MOVES.split(game, player_id)
	local hand = game.hands[1]
	if not chips.stake(player_id, hand.bet) then
		return
	end
	game.staked = game.staked + hand.bet
	local second = { cards = { table.remove(hand.cards) }, bet = hand.bet, split = true }
	hand.split = true
	table.insert(game.hands, second)
	local aces = rankOf(hand.cards[1]) == "A"
	for _, splitHand in ipairs(game.hands) do
		table.insert(splitHand.cards, draw(game))
		-- split aces get one card each
		splitHand.done = aces
		checkDone(splitHand)
	end
end

function MOVES.surrender(game)
	local hand = game.hands[game.active]
	hand.result, hand.done = "surrender", true
end

function MOVES.insurance(game, player_id)
	local half = math.floor(game.hands[1].bet / 2)
	if not chips.stake(player_id, half) then
		return
	end
	game.staked = game.staked + half
	game.insurance = half
	peek(game)
end

function MOVES.noInsurance(game)
	peek(game)
end

--== Messages ==================================================================

local function gameOf(player_id)
	local game = tables[player_id]
	if not game then
		game = { phase = "bet", hands = {}, dealer = { cards = {} }, staked = 0, insurance = 0, deck = {}, round = 0 }
		tables[player_id] = game
	end
	game.profile = game.profile or profiles.ofPlayer(player_id)
	game.name = players.name(player_id)
	return game
end

-- The table as the player sees it.
local function stateOf(game, player_id)
	local dealerCards = {}
	for index, card in ipairs(game.dealer.cards) do
		dealerCards[index] = (index == 2 and not game.holeShown) and HIDDEN or card
	end
	local hands = {}
	for index, hand in ipairs(game.hands) do
		local total, soft = blackjack.total(hand.cards)
		hands[index] = {
			cards = hand.cards,
			bet = hand.bet,
			total = total,
			soft = soft,
			doubled = hand.doubled == true,
			result = game.phase == "bet" and hand.result or nil,
			back = game.phase == "bet" and hand.back or nil,
		}
	end
	local dealerTotal = game.holeShown and blackjack.total(game.dealer.cards)
		or (#game.dealer.cards > 0 and blackjack.total({ game.dealer.cards[1] }) or 0)
	return {
		chips = chips.countOf(player_id),
		roundMax = ROUND_MAX,
		round = game.round,
		phase = game.phase,
		dealer = { cards = dealerCards, total = dealerTotal },
		hands = hands,
		active = game.active,
		insurance = game.insurance,
		payout = game.phase == "bet" and game.payout or nil,
		actions = actionsOf(game, player_id),
	}
end

local function send(player_id, note)
	local game = gameOf(player_id)
	local state = stateOf(game, player_id)
	state.message = note
	util.send(player_id, "convoy_blackjack", state)
end

-- A round still going ends: no insurance, stand on every hand that is left.
local function endRound(game)
	if game.phase == "insurance" then
		peek(game)
	end
	if game.phase == "play" then
		for _, hand in ipairs(game.hands) do
			hand.done = true
		end
		finish(game)
	end
end

--== Called by main.lua ========================================================

function blackjack.load()
	math.randomseed(os.time())
	tables = {}
end

-- A player leaves: their round ends (stand), so the stake is settled.
function blackjack.leave(player_id)
	local game = tables[player_id]
	if game then
		endRound(game)
		tables[player_id] = nil
	end
end

blackjack.events = {}

function blackjack.events.convoy_blackjackOpen(player_id, data)
	if players.readFromPlaying(player_id, data or "{}") then
		send(player_id)
	end
end

-- A new round: {chips}
function blackjack.events.convoy_blackjackBet(player_id, data)
	local entry, message = players.readFromPlaying(player_id, data)
	local bet = message and tonumber(message.chips)
	if not entry or not bet or bet ~= math.floor(bet) or bet < 1 or bet > ROUND_MAX then
		return
	end
	local game = gameOf(player_id)
	if game.phase ~= "bet" then
		return
	end
	if not chips.stake(player_id, bet) then
		send(player_id, "Not enough chips.")
		return
	end
	game.deck = newDeck()
	game.round = game.round + 1
	game.staked, game.insurance, game.payout, game.holeShown = bet, 0, nil, false
	game.hands = { { cards = {}, bet = bet } }
	game.dealer = { cards = {} }
	game.active = 1
	-- you, the dealer, you, the dealer (face down)
	for _ = 1, 2 do
		table.insert(game.hands[1].cards, draw(game))
		table.insert(game.dealer.cards, draw(game))
	end
	if valueOf(game.dealer.cards[1]) == 1 then
		game.phase = "insurance"
	else
		peek(game)
	end
	send(player_id)
end

-- A move: {action}
function blackjack.events.convoy_blackjackAction(player_id, data)
	local entry, message = players.readFromPlaying(player_id, data)
	local action = message and message.action
	local game = entry and tables[player_id]
	if not game or type(action) ~= "string" or not MOVES[action] or not actionsOf(game, player_id)[action] then
		return
	end
	MOVES[action](game, player_id)
	if game.phase == "play" then
		nextHand(game)
	end
	send(player_id)
end

function blackjack.events.convoy_blackjackClose(player_id)
	local game = tables[player_id]
	if game then
		endRound(game)
		send(player_id)
	end
end

return blackjack
