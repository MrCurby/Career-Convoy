-- Career-Convoy :: job licenses: what is for sale and who owns which (server)
--
-- Players buy licenses at the license office (licenses.lua on the client). The server keeps the
-- licenses for sale and their prices (FOR_SALE) and who owns which (config/licenses.json, per
-- profile like progress.json), so a client can't make up a license or pay less.
-- Money lives in the buyer's save, so for a purchase the server asks the buyer's
-- client to debit the price (convoy_licenseCharge); once it answers ok (convoy_licenseChargeResult),
-- the license is theirs. No answer within PURCHASE_TIMEOUT s: the purchase is dropped.
-- A license with a jobType is needed to take jobs of that type (convoy_jobTake, jobs.lua); the Jobs
-- app shows which one is missing.
-- owned[profile][id] = {at (os.time() of the purchase), price}
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_licensesRequest      the shop again
--   in   convoy_licenseBuy           {license}  buy this license
--   out  convoy_licenseCharge        {id, license, name, price}  debit the price from your save
--   in   convoy_licenseChargeResult  {id, ok, reason}  debited (or not)
--   out  convoy_licenses             {list = [{id, name, price, jobType, owned, buying}], message}

local util = require("careerConvoy.util")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")

local licenses = {}

local FILE = "licenses.json"
-- the licenses for sale, in the order of the shop; price in $; jobType: the jobs it allows
local FOR_SALE = {
	{ id = "towing", name = "Towing License", price = 5000, jobType = "tow" },
	{ id = "taxi", name = "Taxi License", price = 5000, jobType = "taxi" },
	{ id = "cashTransport", name = "Cash Transport License", price = 20000, jobType = "cash" },
}
local PURCHASE_TIMEOUT = 30
local owned = {}
local purchases = {} -- purchase id -> {id, player, license, createdAt}
local purchaseCounter = 0

local function forSale(id)
	for _, license in ipairs(FOR_SALE) do
		if license.id == id then
			return license
		end
	end
	return nil
end

local function save()
	util.writeJson(FILE, { version = 1, profiles = owned })
end

local function owns(profile, id)
	return profile ~= nil and owned[profile] ~= nil and owned[profile][id] ~= nil
end

-- The license a player is missing for jobs of this type, or nil (owned, or none needed).
function licenses.missing(player_id, jobType)
	for _, license in ipairs(FOR_SALE) do
		if license.jobType == jobType and not owns(profiles.ofPlayer(player_id), license.id) then
			return license
		end
	end
	return nil
end

local function pendingPurchase(player_id)
	for _, purchase in pairs(purchases) do
		if purchase.player == player_id then
			return purchase
		end
	end
	return nil
end

-- The shop for this player: {list = [{id, name, price, jobType, owned, buying}], message}
function licenses.send(player_id, note)
	local profile, pending = profiles.ofPlayer(player_id), pendingPurchase(player_id)
	local list = {}
	for _, license in ipairs(FOR_SALE) do
		table.insert(list, {
			id = license.id,
			name = license.name,
			price = license.price,
			jobType = license.jobType,
			owned = owns(profile, license.id),
			buying = pending ~= nil and pending.license == license.id,
		})
	end
	util.send(player_id, "convoy_licenses", { list = list, message = note })
end

--== Called by main.lua ========================================================

function licenses.load()
	local value = util.readJson(FILE, "nobody owns a license now", function(loaded)
		return type(loaded.profiles) == "table"
	end)
	if not value then
		return
	end
	owned = {}
	for profile, list in pairs(value.profiles) do
		if type(profile) == "string" and type(list) == "table" then
			for id, license in pairs(list) do
				if type(id) == "string" and type(license) == "table" then
					owned[profile] = owned[profile] or {}
					owned[profile][id] = { at = tonumber(license.at) or 0, price = tonumber(license.price) or 0 }
				end
			end
		end
	end
end

-- Every second: purchases without an answer are dropped (nothing was debited, or the player is gone).
function licenses.tick()
	for id, purchase in pairs(purchases) do
		if util.now() - purchase.createdAt > PURCHASE_TIMEOUT then
			purchases[id] = nil
			if players.isConnected(purchase.player) then
				licenses.send(purchase.player, "Purchase failed. Try again.")
			end
		end
	end
end

function licenses.leave(player_id)
	for id, purchase in pairs(purchases) do
		if purchase.player == player_id then
			purchases[id] = nil
		end
	end
end

licenses.events = {}

function licenses.events.convoy_licensesRequest(player_id)
	if players.byId[player_id] then
		licenses.send(player_id)
	end
end

-- The player wants a license: {license}
function licenses.events.convoy_licenseBuy(player_id, data)
	local entry = players.byId[player_id]
	local message = util.decodeTable(data)
	local license = message and forSale(message.license)
	if not entry or not license then
		return
	end
	if not entry.careerActive then
		licenses.send(player_id, "Your career is not running yet.")
		return
	end
	if owns(profiles.ofPlayer(player_id), license.id) then
		licenses.send(player_id)
		return
	end
	if pendingPurchase(player_id) then
		licenses.send(player_id, "Your last purchase is still going.")
		return
	end
	purchaseCounter = purchaseCounter + 1
	local id = string.format("%d-%d", math.floor(util.now() * 1000), purchaseCounter)
	purchases[id] = { id = id, player = player_id, license = license.id, createdAt = util.now() }
	util.send(
		player_id,
		"convoy_licenseCharge",
		{ id = id, license = license.id, name = license.name, price = license.price }
	)
	licenses.send(player_id)
end

-- The client debited the price (or not): {id, ok, reason}
function licenses.events.convoy_licenseChargeResult(player_id, data)
	local message = util.decodeTable(data)
	local purchase = message and type(message.id) == "string" and purchases[message.id]
	if not purchase or purchase.player ~= player_id then
		return
	end
	purchases[purchase.id] = nil
	local license = forSale(purchase.license)
	if message.ok ~= true then
		licenses.send(player_id, tostring(message.reason or "Not enough money."))
		return
	end
	local profile = profiles.ofPlayer(player_id)
	owned[profile] = owned[profile] or {}
	owned[profile][license.id] = { at = os.time(), price = license.price }
	save()
	util.log(string.format("%s bought the %s for $%d", players.name(player_id), license.name, license.price))
	licenses.send(player_id)
	util.notify(player_id, license.name .. " bought!", "check")
end

return licenses
