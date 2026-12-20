-- Career-Convoy :: cards: a deck of 52 playing cards for the casino's card games (server)
--
-- blackjack.lua and poker.lua deal from a fresh deck each round or hand: every card once, shuffled.
-- A card is its rank and suit: "AS" (ace of spades), "10H", "QD", "2C".

local cards = {}

cards.RANKS = { "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K" }
cards.SUITS = { "S", "H", "D", "C" }

--- The cards of `deck` in a random order (Fisher-Yates); tests put in their own order.
function cards.shuffle(deck)
	for index = #deck, 2, -1 do
		local other = math.random(index)
		deck[index], deck[other] = deck[other], deck[index]
	end
	return deck
end

--- A fresh deck of 52 cards, shuffled: every card once.
function cards.newDeck()
	local deck = {}
	for _, suit in ipairs(cards.SUITS) do
		for _, rank in ipairs(cards.RANKS) do
			table.insert(deck, rank .. suit)
		end
	end
	return cards.shuffle(deck)
end

--- A card's rank ("A", "10", "K").
function cards.rankOf(card)
	return card:sub(1, -2)
end

--- A card's suit ("S", "H", "D", "C").
function cards.suitOf(card)
	return card:sub(-1)
end

return cards
