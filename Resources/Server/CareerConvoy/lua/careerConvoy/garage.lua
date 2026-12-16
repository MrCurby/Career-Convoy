-- Career-Convoy :: garage: selling garage spaces (server)
--
-- The career has room for 20 cars. In the Garage app (the client's garage.lua) players buy more,
-- one step (5 spaces) at a time, as often as they like. Each step costs server.garageSpacesPriceRise
-- more than the one before, from server.garageSpacesPrice up to server.garageSpacesPriceMax; from
-- then on every step costs that much (config.lua). How many steps a player bought is kept in their
-- career save, like their money and cars (the client's garage.lua): the client says which step is
-- next, the server only knows the prices. Paid like every purchase from the server (purchases.lua):
-- exactly once, from the buyer's save, and the client adds the step in the same booking.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_garageRequest     {steps}  the price of the next step (steps: how many you bought)
--   in   convoy_garageSpacesBuy   {step}   buy this step (paid: purchases.lua)
--   out  convoy_garage            {next = {step, price}, buying, message}

local util = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")
local purchases = require("careerConvoy.purchases")

local garage = {}

local KIND = "garage" -- of its purchases (purchases.lua)
local MOST_STEPS = 10000 -- steps anyone can buy (the client has the same limit)

-- A number of steps as a client may send it: a whole number from `lowest` to MOST_STEPS.
local function validSteps(value, lowest)
	return type(value) == "number" and value >= lowest and value <= MOST_STEPS and value == math.floor(value)
end

-- A price setting in whole $, never below 0.
local function priceSetting(key)
	return math.max(0, math.floor(tonumber(config.server[key]) or 0))
end

-- The price of step `step` (1 = the first one bought): rising from the first price to the highest
-- (a highest price below the first: every step costs the highest).
local function priceOf(step)
	local highest = priceSetting("garageSpacesPriceMax")
	return math.min(priceSetting("garageSpacesPrice") + (step - 1) * priceSetting("garageSpacesPriceRise"), highest)
end

-- The next step for a player who bought `steps`: {next = {step, price} (nil at MOST_STEPS), buying,
-- message}
local function send(player_id, steps, note)
	local nextStep = steps < MOST_STEPS and steps + 1 or nil
	local pending = purchases.openOf(profiles.ofPlayer(player_id))
	util.send(player_id, "convoy_garage", {
		next = nextStep and { step = nextStep, price = priceOf(nextStep) } or nil,
		buying = pending ~= nil and pending.kind == KIND,
		message = note,
	})
end

garage.events = {}

-- The price of the next step: {steps}, how many the player bought (from their save)
function garage.events.convoy_garageRequest(player_id, data)
	local message = util.decodeTable(data)
	if players.byId[player_id] and message and validSteps(message.steps, 0) then
		send(player_id, message.steps)
	end
end

-- The player wants more spaces: {step}, the step the app showed (the client refuses to pay for any
-- other step, so a second click buys nothing more)
function garage.events.convoy_garageSpacesBuy(player_id, data)
	local entry = players.byId[player_id]
	local message = util.decodeTable(data)
	if not entry or not message or not validSteps(message.step, 1) then
		return
	end
	local step = message.step
	if not entry.careerActive then
		send(player_id, step - 1, "Your career is not running yet.")
		return
	end
	if not purchases.start(player_id, KIND, step, "Garage spaces", priceOf(step)) then
		send(player_id, step - 1, "Your last purchase is still going.")
		return
	end
	send(player_id, step - 1)
end

-- The client paid for a step (and added it to its save) or refused: see purchases.lua.
purchases.register(KIND, function(player_id, _, purchase, ok, reason)
	send(player_id, ok and purchase.item or purchase.item - 1, reason)
end)

return garage
