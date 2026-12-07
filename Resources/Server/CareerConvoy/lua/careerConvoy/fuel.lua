-- Career-Convoy :: shared fuel prices (server)
--
-- discounts[station][fuel] = discount in percent (0..fuelMaxDiscount). Station = ID of the
-- gas station as in the game (freeroam_facilities gasStations), fuel = "gasoline" | "diesel".
-- A fuel delivery to a station makes that fuel cheaper there for everyone; the discount drops
-- slowly back to the normal price.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_fuelDelivered  {station, fuel, amount, stationName}  own fuel delivery to a station
--   out  convoy_fuelPrices     {enabled, factors = {[station] = {gasoline = 0.9, ...}}}  on career
--                          start and whenever a discount changes

local util = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")

local fuel = {}

local FILE = "fuelprices.json"
local TYPES = { gasoline = true, diesel = true }
local MAX_AMOUNT = 100000 -- liters of one delivery
local discounts = {}
local recoveryElapsed = 0

local function save()
	util.writeJson(FILE, next(discounts) and discounts or {})
end

local function payload()
	local factors = {}
	for station, fuels in pairs(discounts) do
		factors[station] = {}
		for fuelType, discount in pairs(fuels) do
			factors[station][fuelType] = 1 - discount / 100
		end
	end
	return { enabled = config.server.fuelEconomy == true, factors = factors }
end

function fuel.send(player_id)
	util.send(player_id, "convoy_fuelPrices", payload())
end

function fuel.sendToPlaying()
	players.sendToPlaying("convoy_fuelPrices", payload())
end

--== Called by main.lua ========================================================

function fuel.load()
	local value = util.readJson(FILE, "starting with normal prices")
	if not value then
		return
	end
	discounts = {}
	for station, fuels in pairs(value) do
		if type(fuels) == "table" then
			for fuelType, discount in pairs(fuels) do
				if TYPES[fuelType] and tonumber(discount) and tonumber(discount) > 0 then
					discounts[station] = discounts[station] or {}
					discounts[station][fuelType] = tonumber(discount)
				end
			end
		end
	end
end

-- Every second: discounts drop slowly (prices return to the normal price).
function fuel.tick()
	if config.server.fuelEconomy ~= true or not next(discounts) then
		return
	end
	recoveryElapsed = recoveryElapsed + 1
	local every = math.max(0.1, tonumber(config.server.fuelRecoveryMinutes) or 5) * 60
	if recoveryElapsed < every then
		return
	end
	recoveryElapsed = 0
	local step = math.max(0, tonumber(config.server.fuelRecoveryPercent) or 1)
	if step == 0 then
		return
	end
	for station, fuels in pairs(discounts) do
		for fuelType, discount in pairs(fuels) do
			fuels[fuelType] = discount - step > 0.01 and discount - step or nil
		end
		if not next(fuels) then
			discounts[station] = nil
		end
	end
	save()
	fuel.sendToPlaying()
end

-- convoy fuel: the discounts
local function describe()
	local lines = {}
	for station, fuels in pairs(discounts) do
		for fuelType, discount in pairs(fuels) do
			table.insert(lines, string.format("  %s %s: -%.1f%%", station, fuelType, discount))
		end
	end
	table.sort(lines)
	if #lines == 0 then
		return "Fuel prices: normal everywhere" .. (config.server.fuelEconomy and "" or " (fuel economy off)")
	end
	return "Fuel discounts:\n" .. table.concat(lines, "\n")
end

fuel.consoleCommands = {
	{
		name = "fuel",
		help = { { "convoy fuel | convoy fuel reset", "show fuel discounts / reset all to normal" } },
		run = function(words)
			if words[1] and words[1]:lower() == "reset" then
				discounts = {}
				save()
				fuel.sendToPlaying()
				return "Fuel prices reset to normal at all stations"
			end
			return describe()
		end,
	},
}

fuel.events = {}

-- A client reports its own fuel delivery: {station, fuel, amount, stationName?}
function fuel.events.convoy_fuelDelivered(player_id, data)
	local _, message = players.readFromPlaying(player_id, data)
	if not message or config.server.fuelEconomy ~= true then
		return
	end
	local station, fuelType, amount = message.station, message.fuel, tonumber(message.amount)
	if type(station) ~= "string" or #station == 0 or #station > 64 or not TYPES[fuelType] then
		return
	end
	if not amount or amount ~= amount or amount <= 0 then
		return
	end
	amount = math.min(amount, MAX_AMOUNT)
	local perStep = math.max(1, tonumber(config.server.fuelLitersPerStep) or 1000)
	local maxDiscount = math.max(0, math.min(90, tonumber(config.server.fuelMaxDiscount) or 30))
	local add = amount / perStep * (tonumber(config.server.fuelDiscountPerStep) or 5)
	discounts[station] = discounts[station] or {}
	local before = discounts[station][fuelType] or 0
	local after = math.min(maxDiscount, before + add)
	discounts[station][fuelType] = after
	save()
	fuel.sendToPlaying()
	local name = type(message.stationName) == "string" and message.stationName ~= "" and message.stationName:sub(1, 64)
		or station
	util.log(
		string.format(
			"%s delivered %d l %s to %s: discount %.1f%% -> %.1f%%",
			players.name(player_id),
			amount,
			fuelType,
			station,
			before,
			after
		)
	)
	players.notifyAll(
		string.format(
			"%s delivered %d l of %s to %s – %s there is now %d%% cheaper",
			players.name(player_id),
			math.floor(amount + 0.5),
			fuelType,
			name,
			fuelType,
			math.floor(after + 0.5)
		),
		"local_gas_station"
	)
end

return fuel
