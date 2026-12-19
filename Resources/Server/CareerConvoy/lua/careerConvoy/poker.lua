-- Career-Convoy :: poker: the casino's Texas Hold'em tables, lobbies of players and AI (server)
--
-- At the poker table (casinoRoom.lua) a player sees the list of lobbies and can open one or join
-- one. Each lobby is its own game at up to SEATS seats; the host (who opened it, after them the
-- next player) sets it up: public or with a password, a cash game or a tournament, the buy-in, the
-- small blind (the big blind is twice that) and how many AI players sit at it. A lobby without
-- players closes.
-- Cash game: the buy-in is your stack; sit down or stand up any time (standing up in a hand folds
-- it), your stack turns back into chips; with nothing left, buy in again. The blinds stay.
-- Tournament: everyone pays the buy-in and gets it as their stack; the host starts it (at least two
-- seated), then nobody sits down. The blinds double every BLINDS_DOUBLE s. Whoever runs out is out;
-- whoever leaves is out too and their stack stays in the prize. The last one left gets the prize:
-- all buy-ins. The casino keeps nothing.
-- AI players buy in with the casino's chips: what players win from them is real, what they win
-- is gone (a tournament an AI wins pays nobody). In a cash game they buy in again when broke.
-- A hand: the button moves on, the two seats after it post the blinds (with two players the button
-- is the small blind), everyone gets two cards (a fresh deck, cards.lua), four betting rounds (no
-- limit) around the flop, the turn and the river, then the best five of seven cards win (side pots
-- for all-ins; a tie splits, the odd chips to the first after the button). A bet nobody called
-- goes back. Each turn has TURN_TIME s: then you check, or fold to a bet. Who lets the time run out
-- SIT_OUT_AFTER times in a row is away: in a cash game they get no cards, in a tournament they
-- check or fold at once, until they come back.
-- Chips: a buy-in is staked (chips.stake) and the seat settled when it is left (chips.settle: the
-- stack back), so a server restart gives every buy-in back (chips.lua).
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_pokerOpen     the lobby list (the player stepped up to the table)
--   in   convoy_pokerCreate   {name, password, mode ("cash", "tournament"), buyIn, smallBlind, bots}
--                             open a lobby and sit down in it
--   in   convoy_pokerJoin     {lobby, password}  join a lobby and watch (Sit takes a seat)
--   in   convoy_pokerSit      sit down in your lobby (pays the buy-in), or buy in again when broke
--   in   convoy_pokerStandUp  leave your seat (a hand going on is folded), keep watching
--   in   convoy_pokerStart    the host starts the tournament
--   in   convoy_pokerBack     you are back after being away
--   in   convoy_pokerAction   {action, amount}  fold, check, call, raise (amount: the bet to raise
--                             to), allIn
--   in   convoy_pokerLeave    back to the lobby list (stands up)
--   in   convoy_pokerClose    the player stepped away from the table (leaves the lobby)
--   out  convoy_poker         the list or your lobby's table (see stateOf)

local util = require("careerConvoy.util")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")
local chips = require("careerConvoy.chips")
local cards = require("careerConvoy.cards")

local poker = {}

local SEATS = 9
local TURN_TIME = 20 -- s for a move
local BLINDS_DOUBLE = 300 -- s: a tournament's blinds double this often
local NEXT_HAND = 3 -- s from a hand won by a fold to the next one
local SHOWDOWN_TIME = 7 -- s the cards of a showdown show before the next hand
local THINK = { 3, 5 } -- s an AI player takes for a move (from, to)
local SIT_OUT_AFTER = 2 -- turns in a row run out: the player is away
local LOBBIES_MAX = 10
local BUY_IN_MAX = 100000 -- chips (the casino's limit for one game)
local BUY_IN_BIG_BLINDS = 10 -- the buy-in is at least this many big blinds
local SMALL_BLIND_MAX = 2500
local TEXT_MAX = 24 -- characters of a lobby's name or password
local EQUITY_DEALS = 150 -- hands an AI player plays out in its head to judge its own
local AI_NAMES = { "Ace", "Lucky", "Dutch", "Blaze", "Mira", "Tex", "Vera", "Rook", "Jade" }
local RANK_VALUES = { A = 14, K = 13, Q = 12, J = 11, ["10"] = 10 }
local FACE_NAMES = { [14] = "Ace", [13] = "King", [12] = "Queen", [11] = "Jack" }
local HAND_NAMES = {
	[0] = "High card",
	"Pair",
	"Two pair",
	"Three of a kind",
	"Straight",
	"Flush",
	"Full house",
	"Four of a kind",
	"Straight flush",
}

-- id -> lobby {id, name, password, mode, buyIn, smallBlind, bots, host (player_id), viewers
--   {player_id -> true}, seats [1..SEATS] (seat or nil), started (a tournament), prize (chips left
--   at the table by tournament players who left), entrants (seated at the tournament's start),
--   blindsAt (util.now() of the tournament's start), button (seat), handCount, hand (or nil),
--   nextHandAt, result {text, winners}}
-- seat: {player_id, profile, name, ai, stack, staked (chips taken from the player for it),
--   inHand, folded, allIn, bet (this betting round), committed (this hand), cards, actedAt
--   (fullRaises when it last acted this round), last (its last move: "Call", "Raise 200"), won,
--   handName, madeCards (the cards that made the hand that won at a showdown), timeouts (turns in a row run out), away,
--   leaving}
-- hand: {deck, board, street ("preflop", "flop", "turn", "river", "showdown", "over"), toAct,
--   currentBet, minRaise, fullRaises, turnEndsAt (TURN_TIME after the turn began; everyone sees
--   it run), moveAt (when its seat moves: an AI earlier, after it thought), smallBlind, bigBlind}
local lobbies = {}
local nextLobbyId = 1
local lobbyOf = {} -- player_id -> lobby id they are in
local browsing = {} -- player_id -> true: sees the lobby list

--== Hands: the best five of seven =============================================

local function valueOf(card)
	local rank = cards.rankOf(card)
	return RANK_VALUES[rank] or tonumber(rank)
end

-- A score from a category and up to five card values, the most important first (higher wins).
local function scoreOf(category, values)
	local score = category
	for place = 1, 5 do
		score = score * 15 + (values[place] or 0)
	end
	return score
end

-- The highest card of a straight among `present` (value -> true; the ace also counts low), or nil.
local function straightIn(present)
	for high = 14, 5, -1 do
		local found = true
		for value = high - 4, high do
			if not present[value == 1 and 14 or value] then
				found = false
				break
			end
		end
		if found then
			return high
		end
	end
	return nil
end

--- The best five of `handCards` (five to seven cards): its score (higher wins) and its name.
--- (With seven cards a flush can't come with four of a kind or a full house.)
function poker.evaluate(handCards)
	local counts, bySuit, present = {}, {}, {}
	for _, card in ipairs(handCards) do
		local value, suit = valueOf(card), cards.suitOf(card)
		counts[value] = (counts[value] or 0) + 1
		present[value] = true
		bySuit[suit] = bySuit[suit] or {}
		bySuit[suit][value] = true
	end
	for _, suited in pairs(bySuit) do
		local values = {}
		for value = 14, 2, -1 do
			if suited[value] then
				table.insert(values, value)
			end
		end
		if #values >= 5 then
			local high = straightIn(suited)
			if high then
				-- the ace high straight flush has a name of its own
				return scoreOf(8, { high }), high == 14 and "Royal flush" or HAND_NAMES[8]
			end
			return scoreOf(5, values), HAND_NAMES[5]
		end
	end
	-- the values by how often they come, each the highest first
	local fours, threes, twos = {}, {}, {}
	for value = 14, 2, -1 do
		local count = counts[value]
		if count == 4 then
			table.insert(fours, value)
		elseif count == 3 then
			table.insert(threes, value)
		elseif count == 2 then
			table.insert(twos, value)
		end
	end
	-- the highest `wanted` cards that aren't one of `used`
	local function kickers(used, wanted)
		local result = {}
		for value = 14, 2, -1 do
			if #result == wanted then
				break
			end
			if counts[value] and not used[value] then
				table.insert(result, value)
			end
		end
		return result
	end
	if fours[1] then
		return scoreOf(7, { fours[1], kickers({ [fours[1]] = true }, 1)[1] }), HAND_NAMES[7]
	end
	if threes[1] and (threes[2] or twos[1]) then
		return scoreOf(6, { threes[1], math.max(threes[2] or 0, twos[1] or 0) }), HAND_NAMES[6]
	end
	local high = straightIn(present)
	if high then
		return scoreOf(4, { high }), HAND_NAMES[4]
	end
	if threes[1] then
		local kicker = kickers({ [threes[1]] = true }, 2)
		return scoreOf(3, { threes[1], kicker[1], kicker[2] }), HAND_NAMES[3]
	end
	if twos[2] then
		local kicker = kickers({ [twos[1]] = true, [twos[2]] = true }, 1)
		return scoreOf(2, { twos[1], twos[2], kicker[1] }), HAND_NAMES[2]
	end
	if twos[1] then
		local kicker = kickers({ [twos[1]] = true }, 3)
		return scoreOf(1, { twos[1], kicker[1], kicker[2], kicker[3] }), HAND_NAMES[1]
	end
	return scoreOf(0, kickers({}, 5)), HAND_NAMES[0]
end

-- A card value in words: one ("Ace", "8") or more ("Aces", "8s").
local function valueName(value, many)
	local name = FACE_NAMES[value] or tostring(value)
	return many and name .. "s" or name
end

--- What `handCards` (two to seven) make, said short: "Pair of 8s", "Full house, Kings over 2s",
--- with ", flush draw" when four of a suit lie and a card is still to come.
function poker.describe(handCards)
	local score, name = poker.evaluate(handCards)
	local category = math.floor(score / 15 ^ 5)
	-- the hand's card values, the most important first (see scoreOf)
	local first, second = math.floor(score / 15 ^ 4) % 15, math.floor(score / 15 ^ 3) % 15
	local text = ({
		[0] = valueName(first) .. " high",
		"Pair of " .. valueName(first, true),
		"Two pair, " .. valueName(first, true) .. " and " .. valueName(second, true),
		"Three " .. valueName(first, true),
		"Straight to " .. valueName(first),
		"Flush, " .. valueName(first) .. " high",
		"Full house, " .. valueName(first, true) .. " over " .. valueName(second, true),
		"Four " .. valueName(first, true),
		name == "Royal flush" and name or "Straight flush to " .. valueName(first),
	})[category]
	if category < 5 and #handCards >= 5 and #handCards < 7 then
		local perSuit = {}
		for _, card in ipairs(handCards) do
			local suit = cards.suitOf(card)
			perSuit[suit] = (perSuit[suit] or 0) + 1
			if perSuit[suit] == 4 then
				return text .. ", flush draw"
			end
		end
	end
	return text
end

-- The five of `handCards` (five to seven) that make its best hand.
local function bestFive(handCards)
	local best, bestScore, chosen = nil, -1, {}
	local function pick(from)
		if #chosen == 5 then
			local score = poker.evaluate(chosen)
			if score > bestScore then
				best, bestScore = { table.unpack(chosen) }, score
			end
			return
		end
		for index = from, #handCards - (5 - #chosen) + 1 do
			table.insert(chosen, handCards[index])
			pick(index + 1)
			table.remove(chosen)
		end
	end
	pick(1)
	return best
end

--- The cards of `handCards` (five to seven) that make its hand, without the kickers: a pair's two,
--- three of a kind's three, a straight's five, high card's highest.
function poker.madeOf(handCards)
	local five = bestFive(handCards)
	local category = math.floor(poker.evaluate(five) / 15 ^ 5)
	local sameValueHands = { [1] = true, [2] = true, [3] = true, [7] = true } -- pairs, three or four of a kind
	if category == 0 then
		table.sort(five, function(first, second)
			return valueOf(first) > valueOf(second)
		end)
		return { five[1] }
	elseif not sameValueHands[category] then
		return five
	end
	local counts = {}
	for _, card in ipairs(five) do
		counts[valueOf(card)] = (counts[valueOf(card)] or 0) + 1
	end
	local made = {}
	for _, card in ipairs(five) do
		if counts[valueOf(card)] >= 2 then
			table.insert(made, card)
		end
	end
	return made
end

--== Pots =======================================================================

--- The pots of a hand from what each seat put in: {{amount, seats (who may win it)}}, the main pot
--- first. `entries`: {{seat, committed, folded}}. Chips above what anyone still in put in go to
--- the last pot someone may win; when nobody still in put in anything (the others folded or left
--- before they could act), all of them are one pot for those still in.
function poker.pots(entries)
	local levels, seen = {}, {}
	for _, entry in ipairs(entries) do
		if not entry.folded and entry.committed > 0 and not seen[entry.committed] then
			seen[entry.committed] = true
			table.insert(levels, entry.committed)
		end
	end
	table.sort(levels)
	local pots, below = {}, 0
	for _, level in ipairs(levels) do
		local pot = { amount = 0, seats = {} }
		for _, entry in ipairs(entries) do
			pot.amount = pot.amount + math.max(0, math.min(entry.committed, level) - below)
			if not entry.folded and entry.committed >= level then
				table.insert(pot.seats, entry.seat)
			end
		end
		table.insert(pots, pot)
		below = level
	end
	local above = 0
	for _, entry in ipairs(entries) do
		above = above + math.max(0, entry.committed - below)
	end
	if above > 0 and #pots == 0 then
		local pot = { amount = 0, seats = {} }
		for _, entry in ipairs(entries) do
			if not entry.folded then
				table.insert(pot.seats, entry.seat)
			end
		end
		table.insert(pots, pot)
	end
	if above > 0 then
		pots[#pots].amount = pots[#pots].amount + above
	end
	return pots
end

--== Lobbies and seats ==========================================================

local function lobbyOfPlayer(player_id)
	local id = lobbyOf[player_id]
	return id and lobbies[id]
end

local function seatOfPlayer(lobby, player_id)
	for index = 1, SEATS do
		local seat = lobby.seats[index]
		if seat and seat.player_id == player_id and not seat.leaving then
			return seat, index
		end
	end
	return nil
end

local function humansAt(lobby)
	local count = 0
	for _ in pairs(lobby.viewers) do
		count = count + 1
	end
	return count
end

local function seatedCount(lobby)
	local count = 0
	for index = 1, SEATS do
		if lobby.seats[index] and not lobby.seats[index].leaving then
			count = count + 1
		end
	end
	return count
end

local function freeSeat(lobby)
	for index = 1, SEATS do
		if not lobby.seats[index] then
			return index
		end
	end
	return nil
end

-- The blinds now: a tournament's double every BLINDS_DOUBLE s from its start.
local function blindsOf(lobby)
	local small = lobby.smallBlind
	if lobby.mode == "tournament" and lobby.started then
		local doublings = math.floor((util.now() - lobby.blindsAt) / BLINDS_DOUBLE)
		small = math.floor(small * 2 ^ math.min(doublings, 20))
	end
	return small, 2 * small
end

local function aiName(lobby)
	local used = {}
	for index = 1, SEATS do
		if lobby.seats[index] then
			used[lobby.seats[index].name] = true
		end
	end
	for _, name in ipairs(AI_NAMES) do
		if not used[name] then
			return name
		end
	end
	return "AI"
end

local function addAi(lobby)
	local index = freeSeat(lobby)
	if index then
		lobby.seats[index] = { ai = true, name = aiName(lobby), stack = lobby.buyIn, staked = 0 }
	end
end

-- A seat is left: the player gets its stack back as chips; in a running tournament it stays in
-- the prize.
local function settleSeat(lobby, seat)
	if seat.ai or not seat.profile then
		return
	end
	local back = seat.stack
	if lobby.mode == "tournament" and lobby.started then
		lobby.prize, back = lobby.prize + seat.stack, 0
	end
	chips.settle(seat.profile, seat.staked, back)
	util.log(string.format("%s left a poker table: %d chips in, %d back", seat.name, seat.staked, back))
	seat.staked, seat.stack = 0, 0
end

-- The seat goes: in a hand it folds and stays until the hand ends (its chips are in the pot).
local function removeSeat(lobby, index)
	local seat = lobby.seats[index]
	if not seat then
		return
	end
	settleSeat(lobby, seat)
	if lobby.hand and seat.inHand then
		seat.folded, seat.leaving = true, true
	else
		lobby.seats[index] = nil
	end
end

-- The player sits down (or buys in again when broke in a cash game): nil, or why not.
local function sitDown(lobby, player_id)
	local seat = seatOfPlayer(lobby, player_id)
	if seat and (lobby.mode ~= "cash" or seat.stack > 0 or seat.inHand) then
		return nil
	end
	if not seat and lobby.mode == "tournament" and lobby.started then
		return "The tournament is running."
	end
	local index = not seat and freeSeat(lobby)
	if not seat and not index then
		return "The table is full."
	end
	if not chips.stake(player_id, lobby.buyIn) then
		return "Not enough chips."
	end
	if seat then
		seat.stack, seat.staked = lobby.buyIn, seat.staked + lobby.buyIn
	else
		lobby.seats[index] = {
			player_id = player_id,
			profile = profiles.ofPlayer(player_id),
			name = players.name(player_id),
			stack = lobby.buyIn,
			staked = lobby.buyIn,
		}
	end
	return nil
end

-- The lobby closes: every seat is settled, AI chips are gone.
local function closeLobby(lobby)
	for index = 1, SEATS do
		local seat = lobby.seats[index]
		if seat then
			settleSeat(lobby, seat)
		end
	end
	if lobby.mode == "tournament" and lobby.prize > 0 then
		util.log(string.format("Poker lobby %s closed: %d chips of its prize stay with the casino", lobby.name, lobby.prize))
	end
	lobbies[lobby.id] = nil
end

--== The hand ===================================================================

local function nextSeat(lobby, from, test)
	for step = 1, SEATS do
		local index = (from - 1 + step) % SEATS + 1
		local seat = lobby.seats[index]
		if seat and test(seat) then
			return index
		end
	end
	return nil
end

local function inHand(seat)
	return seat.inHand
end

local function canAct(seat)
	return seat.inHand and not seat.folded and not seat.allIn
end

local function stillIn(seat)
	return seat.inHand and not seat.folded
end

local function countSeats(lobby, test)
	local count = 0
	for index = 1, SEATS do
		if lobby.seats[index] and test(lobby.seats[index]) then
			count = count + 1
		end
	end
	return count
end

-- Puts `amount` (at most the stack) of a seat into this betting round.
local function putIn(seat, amount)
	amount = math.min(amount, seat.stack)
	seat.stack = seat.stack - amount
	seat.bet = seat.bet + amount
	seat.committed = seat.committed + amount
	if seat.stack == 0 then
		seat.allIn = true
	end
end

local function giveTurn(hand, seatIndex, seat)
	hand.toAct = seatIndex
	hand.turnEndsAt = util.now() + TURN_TIME
	if seat.away then
		hand.moveAt = util.now()
	elseif seat.ai then
		hand.moveAt = util.now() + math.random(THINK[1], THINK[2])
	else
		hand.moveAt = hand.turnEndsAt
	end
end

-- The next seat that has to act after `from`, or nil: the betting round is over.
local function nextToAct(lobby, from)
	local hand = lobby.hand
	return nextSeat(lobby, from, function(seat)
		return canAct(seat) and (seat.actedAt == nil or seat.bet < hand.currentBet)
	end)
end

-- A bet nobody called goes back to the one who made it.
local function returnUncalled(lobby)
	local top, topIndex, second = -1, nil, 0
	for index = 1, SEATS do
		local seat = lobby.seats[index]
		if seat and seat.inHand then
			if seat.bet > top then
				second, top, topIndex = math.max(second, top), seat.bet, index
			elseif seat.bet > second then
				second = seat.bet
			end
		end
	end
	-- (a folded seat's bet stays in the pot)
	if topIndex and top > second and not lobby.seats[topIndex].folded then
		local seat = lobby.seats[topIndex]
		local back = top - second
		seat.bet, seat.committed, seat.stack = seat.bet - back, seat.committed - back, seat.stack + back
		if back > 0 then
			seat.allIn = false
		end
	end
end

local function potTotal(lobby)
	local total = 0
	for index = 1, SEATS do
		local seat = lobby.seats[index]
		if seat and seat.inHand then
			total = total + seat.committed
		end
	end
	return total
end

-- The hand is over: the pots go to their winners.
local function finishHand(lobby)
	local hand = lobby.hand
	returnUncalled(lobby)
	local entries, contenders = {}, {}
	for index = 1, SEATS do
		local seat = lobby.seats[index]
		if seat and seat.inHand then
			table.insert(entries, { seat = index, committed = seat.committed, folded = seat.folded })
			if not seat.folded then
				table.insert(contenders, index)
			end
		end
	end
	local showdown = #contenders > 1
	local scores, handCardsOf = {}, {}
	if showdown then
		while #hand.board < 5 do
			table.insert(hand.board, table.remove(hand.deck, 1))
		end
		for _, index in ipairs(contenders) do
			local seat = lobby.seats[index]
			local all = { seat.cards[1], seat.cards[2] }
			for _, card in ipairs(hand.board) do
				table.insert(all, card)
			end
			scores[index], seat.handName = poker.evaluate(all)
			handCardsOf[index] = all
		end
	end
	local winners, potCount, splitEvery = {}, 0, true
	for _, pot in ipairs(poker.pots(entries)) do
		local best, potWinners = -1, {}
		for _, index in ipairs(pot.seats) do
			local score = scores[index] or 0
			if score > best then
				best, potWinners = score, { index }
			elseif score == best then
				table.insert(potWinners, index)
			end
		end
		-- the odd chips go to the first winners after the button
		table.sort(potWinners, function(first, second)
			return (first - lobby.button - 1) % SEATS < (second - lobby.button - 1) % SEATS
		end)
		potCount = potCount + 1
		splitEvery = splitEvery and #potWinners > 1
		local share = math.floor(pot.amount / #potWinners)
		local odd = pot.amount - share * #potWinners
		for place, index in ipairs(potWinners) do
			local seat = lobby.seats[index]
			local won = share + (place <= odd and 1 or 0)
			seat.stack = seat.stack + won
			seat.won = (seat.won or 0) + won
			winners[index] = true
			if showdown and not seat.madeCards then
				seat.madeCards = poker.madeOf(handCardsOf[index])
			end
		end
	end
	-- who won: one, a pot split (the same hand), or different pots (each seat shows its own hand)
	local names, first = {}, nil
	for index = 1, SEATS do
		if winners[index] then
			table.insert(names, lobby.seats[index].name)
			first = first or lobby.seats[index]
		end
	end
	local text
	if #names == 1 then
		text = names[1] .. " wins"
	elseif potCount == 1 and splitEvery then
		text = table.concat(names, ", ") .. " split the pot"
	else
		text = table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names] .. " win"
	end
	if showdown and first.handName and (#names == 1 or (potCount == 1 and splitEvery)) then
		text = text .. " with " .. first.handName:lower()
	end
	lobby.result = { text = text }
	-- the bets went into the pots
	for index = 1, SEATS do
		if lobby.seats[index] then
			lobby.seats[index].bet = 0
		end
	end
	hand.street = "over"
	hand.showdown = showdown
	hand.toAct = nil
	lobby.nextHandAt = util.now() + (showdown and SHOWDOWN_TIME or NEXT_HAND)
end

-- Deals the next street, or ends the hand when the betting is over for good.
local function nextStreet(lobby)
	local hand = lobby.hand
	returnUncalled(lobby)
	if countSeats(lobby, stillIn) <= 1 then
		finishHand(lobby)
		return
	end
	if hand.street == "river" then
		finishHand(lobby)
		return
	end
	local deal = hand.street == "preflop" and 3 or 1
	hand.street = hand.street == "preflop" and "flop" or hand.street == "flop" and "turn" or "river"
	for _ = 1, deal do
		table.insert(hand.board, table.remove(hand.deck, 1))
	end
	for index = 1, SEATS do
		local seat = lobby.seats[index]
		if seat then
			seat.bet, seat.actedAt = 0, nil
			-- a new betting round: last round's moves are gone (a fold or an all in stays)
			if canAct(seat) then
				seat.last = nil
			end
		end
	end
	hand.currentBet, hand.minRaise = 0, hand.bigBlind
	-- nobody left to bet against: the rest of the cards come at once
	if countSeats(lobby, canAct) <= 1 then
		nextStreet(lobby)
		return
	end
	local first = nextToAct(lobby, lobby.button)
	giveTurn(hand, first, lobby.seats[first])
end

-- After a move: the next seat's turn, the next street or the end of the hand.
local function afterMove(lobby, index)
	local hand = lobby.hand
	if countSeats(lobby, stillIn) <= 1 then
		finishHand(lobby)
		return
	end
	local following = nextToAct(lobby, index)
	if not following then
		nextStreet(lobby)
		return
	end
	giveTurn(hand, following, lobby.seats[following])
end

local function startHand(lobby)
	local small, big = blindsOf(lobby)
	local ready = function(seat)
		return not seat.leaving and seat.stack > 0 and not (seat.away and lobby.mode == "cash")
	end
	if countSeats(lobby, ready) < 2 then
		lobby.hand, lobby.nextHandAt = nil, nil
		return
	end
	for index = 1, SEATS do
		local seat = lobby.seats[index]
		if seat then
			seat.inHand = ready(seat)
			seat.folded, seat.allIn, seat.bet, seat.committed, seat.actedAt = false, false, 0, 0, nil
			seat.cards, seat.last, seat.won, seat.handName, seat.madeCards = nil, nil, nil, nil, nil
		end
	end
	lobby.button = nextSeat(lobby, lobby.button or 0, inHand)
	lobby.handCount = lobby.handCount + 1
	lobby.result = nil
	local hand = {
		deck = cards.newDeck(),
		board = {},
		street = "preflop",
		currentBet = big,
		minRaise = big,
		fullRaises = 0,
		smallBlind = small,
		bigBlind = big,
	}
	lobby.hand = hand
	local headsUp = countSeats(lobby, inHand) == 2
	local smallSeat = headsUp and lobby.button or nextSeat(lobby, lobby.button, inHand)
	local bigSeat = nextSeat(lobby, smallSeat, inHand)
	hand.smallSeat, hand.bigSeat = smallSeat, bigSeat
	putIn(lobby.seats[smallSeat], small)
	putIn(lobby.seats[bigSeat], big)
	-- two cards each, one at a time, from the seat after the button
	for _ = 1, 2 do
		local index = lobby.button
		for _ = 1, countSeats(lobby, inHand) do
			index = nextSeat(lobby, index, inHand)
			local seat = lobby.seats[index]
			seat.cards = seat.cards or {}
			table.insert(seat.cards, table.remove(hand.deck, 1))
		end
	end
	local first = nextToAct(lobby, bigSeat)
	if not first then
		nextStreet(lobby)
		return
	end
	giveTurn(hand, first, lobby.seats[first])
end

-- The moves the seat to act may make now: {fold, check, call (chips), raiseMin, raiseMax (the bet
-- to raise to), allIn (chips)}, or nil when it is not its turn.
local function movesOf(lobby, index)
	local hand = lobby.hand
	local seat = lobby.seats[index]
	if not hand or hand.toAct ~= index or not seat or not canAct(seat) then
		return nil
	end
	local toCall = hand.currentBet - seat.bet
	local moves = { fold = true }
	if toCall <= 0 then
		moves.check = true
	else
		moves.call = math.min(toCall, seat.stack)
	end
	local reopened = seat.actedAt == nil or seat.actedAt < hand.fullRaises
	if seat.stack > toCall and reopened then
		local most = seat.bet + seat.stack
		moves.raiseMin = math.min(hand.currentBet + hand.minRaise, most)
		moves.raiseMax = most
	end
	if seat.stack > 0 and (seat.stack <= toCall or reopened) then
		moves.allIn = seat.stack
	end
	return moves
end

-- A seat raises to `raiseTo` (its whole bet this round).
local function raiseTo(lobby, seat, amount)
	local hand = lobby.hand
	local raise = amount - hand.currentBet
	putIn(seat, amount - seat.bet)
	if raise >= hand.minRaise then
		hand.minRaise = raise
		hand.fullRaises = hand.fullRaises + 1
	end
	hand.currentBet = math.max(hand.currentBet, seat.bet)
end

-- Seat `index` makes a move: true when it was allowed.
local function move(lobby, index, action, amount)
	local moves = movesOf(lobby, index)
	if not moves then
		return false
	end
	local hand = lobby.hand
	local seat = lobby.seats[index]
	if action == "fold" then
		seat.folded, seat.last = true, "Fold"
	elseif action == "check" and moves.check then
		seat.last = "Check"
	elseif action == "call" and moves.call then
		putIn(seat, moves.call)
		seat.last = seat.allIn and "All in" or "Call"
	elseif action == "raise" and moves.raiseMin then
		amount = tonumber(amount)
		if not amount or amount ~= math.floor(amount) or amount < moves.raiseMin or amount > moves.raiseMax then
			return false
		end
		local opening = hand.currentBet == 0
		raiseTo(lobby, seat, amount)
		seat.last = seat.allIn and "All in" or ((opening and "Bet " or "Raise ") .. amount)
	elseif action == "allIn" and moves.allIn then
		raiseTo(lobby, seat, seat.bet + seat.stack)
		seat.last = "All in"
	else
		return false
	end
	seat.actedAt = hand.fullRaises
	afterMove(lobby, index)
	return true
end

-- Time is up for the seat to act: check if it can, else fold. Too often in a row: it is away.
local function timeUp(lobby, index)
	local moves = movesOf(lobby, index)
	if not moves then
		return
	end
	local seat = lobby.seats[index]
	seat.timeouts = (seat.timeouts or 0) + 1
	if seat.timeouts >= SIT_OUT_AFTER then
		seat.away = true
	end
	move(lobby, index, moves.check and "check" or "fold")
end

--== The AI =====================================================================

-- How often the AI's two cards win against `opponents` random hands with this board (0 to 1).
local function equityOf(hand, seat, opponents)
	local known = {}
	for _, card in ipairs(seat.cards) do
		known[card] = true
	end
	for _, card in ipairs(hand.board) do
		known[card] = true
	end
	local rest = {}
	for _, suit in ipairs(cards.SUITS) do
		for _, rank in ipairs(cards.RANKS) do
			if not known[rank .. suit] then
				table.insert(rest, rank .. suit)
			end
		end
	end
	local wins = 0
	for _ = 1, EQUITY_DEALS do
		-- a few cards of the rest at random (a partial shuffle)
		local needed = 5 - #hand.board + 2 * opponents
		for pick = 1, needed do
			local other = math.random(pick, #rest)
			rest[pick], rest[other] = rest[other], rest[pick]
		end
		local board = {}
		for _, card in ipairs(hand.board) do
			table.insert(board, card)
		end
		local drawn = 1
		while #board < 5 do
			table.insert(board, rest[drawn])
			drawn = drawn + 1
		end
		local own = { seat.cards[1], seat.cards[2], board[1], board[2], board[3], board[4], board[5] }
		local ownScore = poker.evaluate(own)
		local result = 1
		for _ = 1, opponents do
			local other = { rest[drawn], rest[drawn + 1], board[1], board[2], board[3], board[4], board[5] }
			drawn = drawn + 2
			local otherScore = poker.evaluate(other)
			if otherScore > ownScore then
				result = 0
				break
			elseif otherScore == ownScore then
				result = math.min(result, 0.5)
			end
		end
		wins = wins + result
	end
	return wins / EQUITY_DEALS
end

-- The AI's move: by how often it wins, the pot odds and now and then a bluff.
local function aiMove(lobby, index)
	local moves = movesOf(lobby, index)
	if not moves then
		return
	end
	local hand = lobby.hand
	local seat = lobby.seats[index]
	local opponents = countSeats(lobby, stillIn) - 1
	local equity = equityOf(hand, seat, opponents)
	local strength = equity * (opponents + 1) -- 1: as good as an average hand at this table
	local toCall = moves.call or 0
	local pot = potTotal(lobby)
	local potOdds = toCall / (pot + toCall)
	local function raiseBy(share)
		local wanted = hand.currentBet + math.max(hand.minRaise, math.floor(pot * share))
		return math.max(moves.raiseMin, math.min(wanted, moves.raiseMax))
	end
	local bluff = math.random() < 0.08
	if moves.raiseMin and (strength >= 2 or equity >= 0.75) then
		if equity >= 0.85 and math.random() < 0.3 then
			move(lobby, index, "allIn")
		else
			move(lobby, index, "raise", raiseBy(equity >= 0.75 and 0.9 or 0.6))
		end
	elseif moves.raiseMin and (strength >= 1.4 or (bluff and toCall == 0)) and math.random() < 0.6 then
		move(lobby, index, "raise", raiseBy(0.5))
	elseif moves.check then
		move(lobby, index, "check")
	elseif equity >= potOdds + 0.05 or (toCall <= hand.bigBlind and strength >= 0.8) then
		move(lobby, index, moves.call and "call" or "allIn")
	else
		move(lobby, index, "fold")
	end
end

--== Between hands ==============================================================

-- A count for players to read: 12500 -> "12,500".
local function withCommas(count)
	local text = tostring(math.floor(count))
	local before
	repeat
		before = text
		text = text:gsub("^(%d+)(%d%d%d)", "%1,%2")
	until text == before
	return text
end

-- After a hand: seats that left go, broke players of a tournament are out, AI players of a cash
-- game buy in again, a tournament with one player left is won. Returns notes for players
-- {{player_id, text}}.
local function tidyUp(lobby)
	local notes = {}
	for index = 1, SEATS do
		local seat = lobby.seats[index]
		if seat and seat.leaving then
			lobby.seats[index] = nil
		elseif seat then
			seat.inHand = false
		end
	end
	if lobby.mode == "cash" then
		for index = 1, SEATS do
			local seat = lobby.seats[index]
			if seat and seat.ai and seat.stack == 0 then
				seat.stack = lobby.buyIn
			end
		end
		return notes
	end
	if not lobby.started then
		return notes
	end
	local left = countSeats(lobby, function(seat)
		return seat.stack > 0
	end)
	-- out of chips: who had more before the hand (all of it is in `committed`) places better;
	-- the same count, the same place
	local out = {}
	for index = 1, SEATS do
		local seat = lobby.seats[index]
		if seat and seat.stack == 0 then
			table.insert(out, seat)
			lobby.seats[index] = nil
		end
	end
	for _, seat in ipairs(out) do
		local better = 0
		for _, other in ipairs(out) do
			if other.committed > seat.committed then
				better = better + 1
			end
		end
		settleSeat(lobby, seat)
		if seat.player_id then
			table.insert(notes, { seat.player_id, "You are out: place " .. (left + better + 1) .. "." })
		end
	end
	if left > 1 then
		return notes
	end
	local winnerIndex = nextSeat(lobby, 0, function(seat)
		return seat.stack > 0
	end)
	local winner = winnerIndex and lobby.seats[winnerIndex]
	if winner then
		local prize = winner.stack + lobby.prize
		if not winner.ai then
			chips.settle(winner.profile, winner.staked, prize)
			table.insert(notes, { winner.player_id, "You win " .. withCommas(prize) .. " chips!" })
		end
		util.log(string.format("%s won a poker tournament: %d chips", winner.name, prize))
		lobby.result = { text = winner.name .. " wins the tournament: " .. withCommas(prize) .. " chips" }
		lobby.seats[winnerIndex] = nil
	end
	-- the table is set again: the AI players sit down, the players may buy in for the next one
	lobby.started, lobby.prize, lobby.hand, lobby.nextHandAt = false, 0, nil, nil
	for _ = 1, lobby.bots do
		addAi(lobby)
	end
	return notes
end

--== What the players see =======================================================

local function lobbyEntry(lobby)
	local small, big = blindsOf(lobby)
	return {
		id = lobby.id,
		name = lobby.name,
		locked = lobby.password ~= nil or nil,
		mode = lobby.mode,
		buyIn = lobby.buyIn,
		smallBlind = small,
		bigBlind = big,
		seated = seatedCount(lobby),
		seats = SEATS,
		running = (lobby.mode == "tournament" and lobby.started) or nil,
		host = lobby.host and players.name(lobby.host) or nil,
	}
end

local function listOf()
	local list = {}
	for _, lobby in pairs(lobbies) do
		table.insert(list, lobbyEntry(lobby))
	end
	table.sort(list, function(first, second)
		return first.id < second.id
	end)
	return list
end

-- The table of the player's lobby as they see it.
local function tableOf(lobby, player_id)
	local hand = lobby.hand
	local own, ownIndex = seatOfPlayer(lobby, player_id)
	local reveal = hand and hand.street == "over" and hand.showdown
	local seats = {}
	for index = 1, SEATS do
		local seat = lobby.seats[index]
		if not seat then
			seats[index] = { empty = true }
		else
			local shown = nil
			if seat.cards and (index == ownIndex or (reveal and not seat.folded)) then
				shown = seat.cards
			end
			seats[index] = {
				name = seat.name,
				ai = seat.ai or nil,
				you = index == ownIndex or nil,
				stack = seat.stack,
				bet = (seat.inHand and seat.bet > 0) and seat.bet or nil,
				cards = shown,
				hidden = (seat.cards and not shown and seat.inHand and not seat.folded) or nil,
				folded = (seat.inHand and seat.folded) or nil,
				allIn = (seat.inHand and seat.allIn) or nil,
				last = seat.inHand and seat.last or nil,
				won = seat.won,
				handName = reveal and seat.handName or nil,
				waiting = (hand ~= nil and not seat.inHand) or nil,
				away = seat.away,
			}
		end
	end
	-- the cards that won at a showdown
	local winningCards = nil
	for index = 1, SEATS do
		local seat = lobby.seats[index]
		if reveal and seat and seat.madeCards then
			winningCards = winningCards or {}
			for _, card in ipairs(seat.madeCards) do
				table.insert(winningCards, card)
			end
		end
	end
	-- what your cards make so far
	local myHand = nil
	if own and own.cards and own.inHand and not own.folded and hand.street ~= "over" then
		local all = { own.cards[1], own.cards[2] }
		for _, card in ipairs(hand.board) do
			table.insert(all, card)
		end
		myHand = poker.describe(all)
	end
	local tournamentRuns = lobby.mode == "tournament" and lobby.started
	local small, big = blindsOf(lobby)
	local state = {
		view = "table",
		chips = chips.countOf(player_id),
		lobby = lobbyEntry(lobby),
		isHost = lobby.host == player_id or nil,
		seats = seats,
		mySeat = ownIndex,
		button = hand and lobby.button or nil,
		smallSeat = hand and hand.smallSeat or nil,
		bigSeat = hand and hand.bigSeat or nil,
		board = hand and hand.board or {},
		street = hand and hand.street or nil,
		pot = hand and potTotal(lobby) or 0,
		handCount = lobby.handCount,
		toAct = hand and hand.toAct or nil,
		secondsLeft = (hand and hand.toAct) and math.max(0, hand.turnEndsAt - util.now()) or nil,
		turnTime = TURN_TIME,
		moves = ownIndex and movesOf(lobby, ownIndex) or nil,
		result = lobby.result and lobby.result.text or nil,
		winningCards = winningCards,
		myHand = myHand,
		away = own and own.away,
		prize = tournamentRuns and lobby.buyIn * lobby.entrants or nil,
		-- (one all in is still in until the hand is over)
		playersLeft = tournamentRuns and countSeats(lobby, function(seat)
			return (seat.stack > 0 or stillIn(seat)) and not seat.leaving
		end) or nil,
		blindsUpIn = (lobby.mode == "tournament" and lobby.started)
				and BLINDS_DOUBLE - (util.now() - lobby.blindsAt) % BLINDS_DOUBLE
			or nil,
		nextBlinds = (lobby.mode == "tournament" and lobby.started) and { 2 * small, 2 * big } or nil,
	}
	local seated = seatedCount(lobby)
	state.canSit = (not own and not (lobby.mode == "tournament" and lobby.started) and seated < SEATS) or nil
	state.canRebuy = (own and lobby.mode == "cash" and own.stack == 0 and not own.inHand) or nil
	state.canStart = (lobby.host == player_id and lobby.mode == "tournament" and not lobby.started and seated >= 2)
		or nil
	return state
end

local function stateOf(player_id)
	local lobby = lobbyOfPlayer(player_id)
	if lobby then
		return tableOf(lobby, player_id)
	end
	return {
		view = "list",
		chips = chips.countOf(player_id),
		lobbies = listOf(),
		lobbiesMax = LOBBIES_MAX,
		seatCount = SEATS,
		buyInMax = BUY_IN_MAX,
		buyInBigBlinds = BUY_IN_BIG_BLINDS,
		smallBlindMax = SMALL_BLIND_MAX,
		turnTime = TURN_TIME,
	}
end

local function send(player_id, note)
	local state = stateOf(player_id)
	state.message = note
	util.send(player_id, "convoy_poker", state)
end

local function sendLobby(lobby)
	for player_id in pairs(lobby.viewers) do
		send(player_id)
	end
end

local function sendList()
	for player_id in pairs(browsing) do
		send(player_id)
	end
end

--== Coming and going ===========================================================

-- The player leaves their lobby (their seat too); a lobby without players closes, a new host is
-- picked when the host left.
local function leaveLobby(player_id)
	local lobby = lobbyOfPlayer(player_id)
	lobbyOf[player_id] = nil
	if not lobby then
		return
	end
	local _, index = seatOfPlayer(lobby, player_id)
	if index then
		local seat = lobby.seats[index]
		local wasToAct = lobby.hand and lobby.hand.toAct == index
		removeSeat(lobby, index)
		if wasToAct and lobby.hand.street ~= "over" then
			afterMove(lobby, index)
		elseif lobby.hand and lobby.hand.street ~= "over" and countSeats(lobby, stillIn) <= 1 then
			finishHand(lobby)
		end
		seat.last = "Left"
	end
	lobby.viewers[player_id] = nil
	if humansAt(lobby) == 0 then
		closeLobby(lobby)
	elseif lobby.host == player_id then
		lobby.host = nil
		for other in pairs(lobby.viewers) do
			if not lobby.host or other < lobby.host then
				lobby.host = other
			end
		end
	end
	if lobbies[lobby.id] then
		sendLobby(lobby)
	end
end

-- A whole number from `low` to `high`, else nil.
local function wholeIn(value, low, high)
	value = tonumber(value)
	if not value or value ~= math.floor(value) or value < low or value > high then
		return nil
	end
	return math.floor(value)
end

-- A short text from a message: printable, trimmed, at most TEXT_MAX characters; "" when none.
local function shortText(value)
	if type(value) ~= "string" then
		return ""
	end
	value = value:gsub("[%c]", ""):match("^%s*(.-)%s*$")
	return value:sub(1, TEXT_MAX)
end

--== Called by main.lua ========================================================

function poker.load()
	math.randomseed(os.time())
	for _, lobby in pairs(lobbies) do
		closeLobby(lobby)
	end
	lobbies, lobbyOf, browsing, nextLobbyId = {}, {}, {}, 1
end

-- Every second: turns that ran out, the AI's moves, the next hand.
function poker.tick()
	local now = util.now()
	for _, lobby in pairs(lobbies) do
		local changed, notes = false, {}
		local hand = lobby.hand
		if hand and hand.toAct and now >= hand.moveAt then
			local seat = lobby.seats[hand.toAct]
			if seat and seat.ai then
				aiMove(lobby, hand.toAct)
			else
				timeUp(lobby, hand.toAct)
			end
			changed = true
		elseif hand and hand.street == "over" and now >= lobby.nextHandAt then
			notes = tidyUp(lobby)
			if lobby.mode == "cash" or lobby.started then
				startHand(lobby)
			end
			changed = true
		elseif not hand and (lobby.mode == "cash" or lobby.started) then
			startHand(lobby)
			changed = lobby.hand ~= nil
		end
		if changed then
			sendLobby(lobby)
		end
		for _, note in ipairs(notes) do
			send(note[1], note[2])
		end
	end
end

function poker.leave(player_id)
	browsing[player_id] = nil
	if lobbyOf[player_id] then
		leaveLobby(player_id)
		sendList()
	end
end

poker.events = {}

function poker.events.convoy_pokerOpen(player_id, data)
	if not players.readFromPlaying(player_id, data or "{}") then
		return
	end
	if not lobbyOf[player_id] then
		browsing[player_id] = true
	end
	send(player_id)
end

-- A new lobby: {name, password, mode, buyIn, smallBlind, bots}
function poker.events.convoy_pokerCreate(player_id, data)
	local entry, message = players.readFromPlaying(player_id, data)
	if not entry or lobbyOf[player_id] then
		return
	end
	local smallBlind = wholeIn(message.smallBlind, 1, SMALL_BLIND_MAX)
	local buyIn = smallBlind and wholeIn(message.buyIn, 2 * smallBlind * BUY_IN_BIG_BLINDS, BUY_IN_MAX)
	local bots = wholeIn(message.bots, 0, SEATS - 1)
	local mode = (message.mode == "cash" or message.mode == "tournament") and message.mode
	if not buyIn or not bots or not mode then
		return
	end
	local count = 0
	for _ in pairs(lobbies) do
		count = count + 1
	end
	if count >= LOBBIES_MAX then
		send(player_id, "No room for more tables.")
		return
	end
	if chips.countOf(player_id) < buyIn then
		send(player_id, "Not enough chips.")
		return
	end
	local name = shortText(message.name)
	local password = shortText(message.password)
	local lobby = {
		id = nextLobbyId,
		name = name ~= "" and name or (players.name(player_id) .. "'s table"),
		password = password ~= "" and password or nil,
		mode = mode,
		buyIn = buyIn,
		smallBlind = smallBlind,
		bots = bots,
		host = player_id,
		viewers = { [player_id] = true },
		seats = {},
		started = false,
		prize = 0,
		handCount = 0,
	}
	nextLobbyId = nextLobbyId + 1
	lobbies[lobby.id] = lobby
	sitDown(lobby, player_id)
	for _ = 1, bots do
		addAi(lobby)
	end
	browsing[player_id] = nil
	lobbyOf[player_id] = lobby.id
	util.log(
		string.format("%s opened poker table %s (%s, buy-in %d, blinds %d/%d, %d AI)", players.name(player_id), lobby.name, mode, buyIn, smallBlind, 2 * smallBlind, bots)
	)
	sendLobby(lobby)
	sendList()
end

-- Join a lobby: {lobby, password}
function poker.events.convoy_pokerJoin(player_id, data)
	local entry, message = players.readFromPlaying(player_id, data)
	local lobby = entry and lobbies[tonumber(message.lobby) or -1]
	if not lobby or lobbyOf[player_id] then
		return
	end
	if lobby.password and message.password ~= lobby.password then
		send(player_id, "Wrong password.")
		return
	end
	browsing[player_id] = nil
	lobbyOf[player_id] = lobby.id
	lobby.viewers[player_id] = true
	sendLobby(lobby)
end

function poker.events.convoy_pokerSit(player_id, data)
	local entry = players.readFromPlaying(player_id, data or "{}")
	local lobby = entry and lobbyOfPlayer(player_id)
	if not lobby then
		return
	end
	local refused = sitDown(lobby, player_id)
	if refused then
		send(player_id, refused)
		return
	end
	sendLobby(lobby)
	sendList()
end

function poker.events.convoy_pokerStandUp(player_id, data)
	local entry = players.readFromPlaying(player_id, data or "{}")
	local lobby = entry and lobbyOfPlayer(player_id)
	if not lobby then
		return
	end
	local _, index = seatOfPlayer(lobby, player_id)
	if not index then
		return
	end
	local wasToAct = lobby.hand and lobby.hand.toAct == index
	removeSeat(lobby, index)
	if wasToAct and lobby.hand.street ~= "over" then
		afterMove(lobby, index)
	elseif lobby.hand and lobby.hand.street ~= "over" and countSeats(lobby, stillIn) <= 1 then
		finishHand(lobby)
	end
	sendLobby(lobby)
	sendList()
end

function poker.events.convoy_pokerStart(player_id, data)
	local entry = players.readFromPlaying(player_id, data or "{}")
	local lobby = entry and lobbyOfPlayer(player_id)
	if not lobby or lobby.host ~= player_id or lobby.mode ~= "tournament" or lobby.started then
		return
	end
	if seatedCount(lobby) < 2 then
		return
	end
	lobby.started, lobby.blindsAt, lobby.prize, lobby.result = true, util.now(), 0, nil
	lobby.entrants = seatedCount(lobby)
	util.log(string.format("Poker tournament %s started with %d players", lobby.name, seatedCount(lobby)))
	startHand(lobby)
	sendLobby(lobby)
	sendList()
end

-- A move: {action, amount}
function poker.events.convoy_pokerAction(player_id, data)
	local entry, message = players.readFromPlaying(player_id, data)
	local lobby = entry and lobbyOfPlayer(player_id)
	if not lobby then
		return
	end
	local _, index = seatOfPlayer(lobby, player_id)
	if not index or type(message.action) ~= "string" then
		return
	end
	if move(lobby, index, message.action, message.amount) then
		lobby.seats[index].timeouts = 0
		sendLobby(lobby)
	end
end

-- Back after being away: in a cash game from the next hand on.
function poker.events.convoy_pokerBack(player_id, data)
	local entry = players.readFromPlaying(player_id, data or "{}")
	local lobby = entry and lobbyOfPlayer(player_id)
	local seat = lobby and seatOfPlayer(lobby, player_id)
	if not seat or not seat.away then
		return
	end
	seat.away, seat.timeouts = nil, 0
	sendLobby(lobby)
end

function poker.events.convoy_pokerLeave(player_id, data)
	if not players.readFromPlaying(player_id, data or "{}") or not lobbyOf[player_id] then
		return
	end
	leaveLobby(player_id)
	browsing[player_id] = true
	send(player_id)
	sendList()
end

function poker.events.convoy_pokerClose(player_id)
	browsing[player_id] = nil
	if lobbyOf[player_id] then
		leaveLobby(player_id)
		sendList()
	end
end

return poker
