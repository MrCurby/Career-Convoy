-- Career-Convoy :: licenses: what is for sale and who owns which (server)
--
-- Players buy licenses at the license office and in the Garage app (licenses.lua and garage.lua on
-- the client). The server keeps the licenses for sale and their prices (FOR_SALE) and who owns which
-- (config/licenses.json, per profile like progress.json), so a client can't make up a license or
-- pay less.
--   job licenses  a license with a jobType is needed to take jobs of that type (convoy_jobTake,
--                 jobs.lua); the Jobs app shows which one is missing
--   Dealer License  more cars at every dealer (the client's garage.lua)
-- Money lives in the buyer's save, so a purchase is a booking like a loan's (loans.lua): kept in
-- licenses.json and sent (convoy_licenseCharge) every RESEND s while the buyer plays, until their
-- client answers (convoy_licenseChargeResult). The client books each id once and keeps the ids in
-- its career save (money.lua), so a lost answer, a crash or a server restart never charges twice or
-- loses the money. Answered ok: the license is theirs; refused (not enough money): nothing changes.
-- One purchase at a time per profile.
--
-- licenses.json: {version = 1, profiles = {[profile] = {[license id] = {at, price}}},
--                 purchases = {[profile] = {id, license, price}}}
--   at        os.time() of the purchase
--   purchases the purchase that waits for the client's answer
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_licensesRequest      the shop again
--   in   convoy_licenseBuy           {license}  buy this license
--   out  convoy_licenseCharge        {id, license, name, price}  debit the price from your save
--                                    (again until answered)
--   in   convoy_licenseChargeResult  {id, ok, reason}  debited (or refused)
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
	{ id = "dealer", name = "Dealer License", price = 25000 },
}
local RESEND = 10 -- s between sending an open purchase again
local owned = {} -- profile -> license id -> {at, price}
local purchases = {} -- profile -> {id, license, price, sentAt}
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
	local stored = {}
	for profile, purchase in pairs(purchases) do
		stored[profile] = { id = purchase.id, license = purchase.license, price = purchase.price }
	end
	util.writeJson(FILE, { version = 1, profiles = owned, purchases = stored })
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

-- The shop for this player: {list = [{id, name, price, jobType, owned, buying}], message}
function licenses.send(player_id, note)
	local profile = profiles.ofPlayer(player_id)
	local pending = profile and purchases[profile]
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

-- Sends the open purchase of a profile to the player who plays it (again until answered).
local function sendPurchase(player_id, purchase)
	local license = forSale(purchase.license)
	purchase.sentAt = util.now()
	util.send(
		player_id,
		"convoy_licenseCharge",
		{ id = purchase.id, license = purchase.license, name = license.name, price = purchase.price }
	)
end

--== Called by main.lua ========================================================

function licenses.load()
	local value = util.readJson(FILE, "nobody owns a license now", function(loaded)
		return type(loaded.profiles) == "table"
	end)
	if not value then
		return
	end
	owned, purchases = {}, {}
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
	for profile, purchase in pairs(type(value.purchases) == "table" and value.purchases or {}) do
		local license = type(purchase) == "table" and forSale(purchase.license)
		local price = license and tonumber(purchase.price)
		if type(profile) == "string" and license and type(purchase.id) == "string" and price and price >= 0 then
			purchases[profile] = { id = purchase.id, license = license.id, price = price }
		end
	end
end

-- Every second: open purchases go out again while their buyer plays.
function licenses.tick()
	local now = util.now()
	for _, player_id in ipairs(players.playing()) do
		local purchase = purchases[profiles.ofPlayer(player_id)]
		if purchase and now - (purchase.sentAt or -math.huge) >= RESEND then
			sendPurchase(player_id, purchase)
		end
	end
end

-- A player leaves: their open purchase goes out at once when they are back.
function licenses.leave(player_id)
	local purchase = purchases[profiles.ofPlayer(player_id)]
	if purchase then
		purchase.sentAt = nil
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
	local profile = profiles.ofPlayer(player_id)
	if owns(profile, license.id) then
		licenses.send(player_id)
		return
	end
	if purchases[profile] then
		licenses.send(player_id, "Your last purchase is still going.")
		return
	end
	purchaseCounter = purchaseCounter + 1
	-- unique across server restarts: the clients keep the ids they booked
	local purchase = {
		id = string.format("license-%d-%d", os.time(), purchaseCounter),
		license = license.id,
		price = license.price,
	}
	purchases[profile] = purchase
	save()
	sendPurchase(player_id, purchase)
	licenses.send(player_id)
end

-- The client debited the price (or refused): {id, ok, reason}
function licenses.events.convoy_licenseChargeResult(player_id, data)
	local message = util.decodeTable(data)
	local profile = profiles.ofPlayer(player_id)
	local purchase = profile and purchases[profile]
	if not message or not purchase or message.id ~= purchase.id then
		return
	end
	purchases[profile] = nil
	local license = forSale(purchase.license)
	if message.ok ~= true then
		save()
		licenses.send(player_id, util.checkedText(message.reason, 64) or "Not enough money.")
		return
	end
	owned[profile] = owned[profile] or {}
	owned[profile][license.id] = { at = os.time(), price = purchase.price }
	save()
	util.log(
		string.format("%s bought the %s for %s", players.name(player_id), license.name, util.dollars(purchase.price))
	)
	licenses.send(player_id)
	util.notify(player_id, license.name .. " bought!", "check")
end

return licenses
