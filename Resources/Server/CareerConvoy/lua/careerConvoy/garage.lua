-- Career-Convoy :: garage: the garage spaces players bought (server)
--
-- The career has room for 20 cars. In the Garage app (the client's garage.lua) players buy more,
-- SPACES_PER_STEP at a time, as often as they like. Each step costs server.garageSpacesPriceRise
-- more than the one before, from server.garageSpacesPrice up to server.garageSpacesPriceMax; from
-- then on every step costs that much (config.lua). The server keeps the prices and how many steps each profile bought (config/garage.json), so a client
-- can't make up spaces or pay less; the client adds the spaces to the career's inventory. Paid like every purchase from the
-- server (purchases.lua): exactly once, from the buyer's save.
--
-- garage.json: {version = 1, profiles = {[profile] = {steps}}}
--   steps  how many steps the profile bought
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_garageRequest     the spaces again
--   in   convoy_garageSpacesBuy   {step}  buy this step (the next one; paid: purchases.lua)
--   out  convoy_garage            {extraSpaces, next = {step, spaces, price}, buying, message}

local util = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")
local purchases = require("careerConvoy.purchases")

local garage = {}

local FILE = "garage.json"
local KIND = "garage" -- of its purchases (purchases.lua)
local SPACES_PER_STEP = 5 -- spaces one purchase adds
local MOST_STEPS = 10000 -- steps a profile can have (only against broken files)
local bought = {} -- profile -> steps bought

local function save()
	local stored = {}
	for profile, steps in pairs(bought) do
		stored[profile] = { steps = steps }
	end
	util.writeJson(FILE, { version = 1, profiles = stored })
end

local function stepsOf(profile)
	return profile and bought[profile] or 0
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

-- The spaces of this player: {extraSpaces, next = {step, spaces, price} (nil only at MOST_STEPS),
-- buying, message}
function garage.send(player_id, note)
	local profile = profiles.ofPlayer(player_id)
	local steps = stepsOf(profile)
	local nextStep = steps < MOST_STEPS and steps + 1 or nil
	local pending = purchases.openOf(profile)
	util.send(player_id, "convoy_garage", {
		extraSpaces = steps * SPACES_PER_STEP,
		next = nextStep and { step = nextStep, spaces = SPACES_PER_STEP, price = priceOf(nextStep) } or nil,
		buying = pending ~= nil and pending.kind == KIND,
		message = note,
	})
end

--== Called by main.lua ========================================================

function garage.load()
	local value = util.readJson(FILE, "nobody has bought garage spaces now", function(loaded)
		return type(loaded.profiles) == "table"
	end)
	if not value then
		return
	end
	bought = {}
	for profile, entry in pairs(value.profiles) do
		local steps = type(entry) == "table" and tonumber(entry.steps)
		if type(profile) == "string" and steps then
			bought[profile] = util.clampInt(steps, 0, MOST_STEPS)
		end
	end
end

garage.events = {}

function garage.events.convoy_garageRequest(player_id)
	if players.byId[player_id] then
		garage.send(player_id)
	end
end

-- The player wants more spaces: {step}, the step the app showed (a second click buys nothing more)
function garage.events.convoy_garageSpacesBuy(player_id, data)
	local entry = players.byId[player_id]
	local message = util.decodeTable(data)
	if not entry or not message then
		return
	end
	if not entry.careerActive then
		garage.send(player_id, "Your career is not running yet.")
		return
	end
	local step = stepsOf(profiles.ofPlayer(player_id)) + 1
	if message.step ~= step or step > MOST_STEPS then
		garage.send(player_id)
		return
	end
	local name = string.format("%d garage spaces", SPACES_PER_STEP)
	if not purchases.start(player_id, KIND, step, name, priceOf(step)) then
		garage.send(player_id, "Your last purchase is still going.")
		return
	end
	garage.send(player_id)
end

-- The client paid for a step (or refused): see purchases.lua.
purchases.register(KIND, function(player_id, profile, purchase, ok, reason)
	if ok and purchase.item == stepsOf(profile) + 1 and purchase.item <= MOST_STEPS then
		bought[profile] = purchase.item
		save()
		util.notify(player_id, string.format("+%d garage spaces!", SPACES_PER_STEP), "check")
	end
	garage.send(player_id, reason)
end)

return garage
