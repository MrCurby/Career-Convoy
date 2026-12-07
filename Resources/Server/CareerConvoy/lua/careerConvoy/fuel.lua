-- Career-Convoy :: shared fuel prices (server)
--
-- discounts[station][fuel] = discount in percent (0..fuelMaxDiscount). Station = ID of the
-- gas station as in the game (freeroam_facilities gasStations), fuel = "gasoline" | "diesel".
-- A fuel delivery to a station makes that fuel cheaper there for everyone; the discount drops
-- slowly back to the normal price.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   sc_fuelDelivered  {station, fuel, amount, stationName}  own fuel delivery to a station
--   out  sc_fuelPrices     {enabled, factors = {[station] = {gasoline = 0.9, ...}}}  on career
--                          start and whenever a discount changes

local U = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")

local M = {}

local FILE = "fuelprices.json"
local TYPES = { gasoline = true, diesel = true }
local MAX_AMOUNT = 100000 -- liters of one delivery
local discounts = {}
local recoveryElapsed = 0

local function save()
	U.writeJson(FILE, next(discounts) and discounts or {})
end

local function payload()
	local factors = {}
	for station, fuels in pairs(discounts) do
		factors[station] = {}
		for fuel, d in pairs(fuels) do
			factors[station][fuel] = 1 - d / 100
		end
	end
	return { enabled = config.server.fuelEconomy == true, factors = factors }
end

function M.send(player_id)
	U.send(player_id, "sc_fuelPrices", payload())
end

function M.sendToAll()
	local data = U.encode(payload())
	for _, id in ipairs(players.playing()) do
		MP.TriggerClientEvent(id, "sc_fuelPrices", data)
	end
end

--== Called by main.lua ========================================================

function M.load()
	local value = U.readJson(FILE, "starting with normal prices")
	if not value then
		return
	end
	discounts = {}
	for station, fuels in pairs(value) do
		if type(fuels) == "table" then
			for fuel, d in pairs(fuels) do
				if TYPES[fuel] and tonumber(d) and tonumber(d) > 0 then
					discounts[station] = discounts[station] or {}
					discounts[station][fuel] = tonumber(d)
				end
			end
		end
	end
end

-- Every second: discounts drop slowly (prices return to the normal price).
function M.tick()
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
		for fuel, d in pairs(fuels) do
			fuels[fuel] = d - step > 0.01 and d - step or nil
		end
		if not next(fuels) then
			discounts[station] = nil
		end
	end
	save()
	M.sendToAll()
end

-- sc fuel: the discounts
local function describe()
	local lines = {}
	for station, fuels in pairs(discounts) do
		for fuel, d in pairs(fuels) do
			table.insert(lines, string.format("  %s %s: -%.1f%%", station, fuel, d))
		end
	end
	table.sort(lines)
	if #lines == 0 then
		return "Fuel prices: normal everywhere" .. (config.server.fuelEconomy and "" or " (fuel economy off)")
	end
	return "Fuel discounts:\n" .. table.concat(lines, "\n")
end

M.consoleCommands = {
	{
		name = "fuel",
		help = { { "sc fuel | sc fuel reset", "show fuel discounts / reset all to normal" } },
		run = function(args)
			if args[1] and args[1]:lower() == "reset" then
				discounts = {}
				save()
				M.sendToAll()
				return "Fuel prices reset to normal at all stations"
			end
			return describe()
		end,
	},
}

M.events = {}

-- A client reports its own fuel delivery: {station, fuel, amount, stationName?}
function M.events.sc_fuelDelivered(player_id, data)
	local entry = players.byId[player_id]
	local msg = U.decodeTable(data)
	if not entry or not entry.careerActive or not msg or config.server.fuelEconomy ~= true then
		return
	end
	local station, fuel, amount = msg.station, msg.fuel, tonumber(msg.amount)
	if type(station) ~= "string" or #station == 0 or #station > 64 or not TYPES[fuel] then
		return
	end
	if not amount or amount ~= amount or amount <= 0 then
		return
	end
	amount = math.min(amount, MAX_AMOUNT)
	local perStep = math.max(1, tonumber(config.server.fuelLitersPerStep) or 1000)
	local maxD = math.max(0, math.min(90, tonumber(config.server.fuelMaxDiscount) or 30))
	local add = amount / perStep * (tonumber(config.server.fuelDiscountPerStep) or 5)
	discounts[station] = discounts[station] or {}
	local before = discounts[station][fuel] or 0
	local after = math.min(maxD, before + add)
	discounts[station][fuel] = after
	save()
	M.sendToAll()
	local name = type(msg.stationName) == "string" and msg.stationName ~= "" and msg.stationName:sub(1, 64) or station
	U.log(
		string.format(
			"%s delivered %d l %s to %s: discount %.1f%% -> %.1f%%",
			players.name(player_id),
			amount,
			fuel,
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
			fuel,
			name,
			fuel,
			math.floor(after + 0.5)
		),
		"local_gas_station"
	)
end

return M
