-- Career-Convoy :: licenses: what is for sale and who owns which (server)
--
-- Players buy licenses at the license office and in the Garage app (licenses.lua and garage.lua on
-- the client). The server keeps the licenses for sale and their prices (FOR_SALE) and who owns which
-- (config/licenses.json, per profile like progress.json), so a client can't make up a license or
-- pay less.
--   job licenses  a license with a jobType is needed to take jobs of that type (convoy_jobTake,
--                 jobs.lua); the Jobs app shows which one is missing
--   Dealer License  more cars at every dealer (the client's garage.lua)
--   Import License  the import dealer (the client's garage.lua); needs the Dealer License first
-- A purchase is paid like every purchase from the server (purchases.lua): exactly once, from the
-- buyer's save. Answered ok: the license is theirs; refused (not enough money): nothing changes.
--
-- licenses.json: {version = 1, profiles = {[profile] = {[license id] = {at, price}}}}
--   at  os.time() of the purchase
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_licensesRequest  the shop again
--   in   convoy_licenseBuy       {license}  buy this license (paid: purchases.lua)
--   out  convoy_licenses         {list = [{id, name, price, jobType, owned, buying, needs}], message}
--                                needs: the name of the license to buy first (only while missing)

local util = require("careerConvoy.util")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")
local purchases = require("careerConvoy.purchases")

local licenses = {}

local FILE = "licenses.json"
-- the licenses for sale, in the order of the shop; price in $; jobType: the jobs it allows;
-- requires: the id of a license to own first
local FOR_SALE = {
	{ id = "towing", name = "Towing License", price = 5000, jobType = "tow" },
	{ id = "taxi", name = "Taxi License", price = 5000, jobType = "taxi" },
	{ id = "bus", name = "Bus License", price = 10000, jobType = "bus" },
	{ id = "cashTransport", name = "Cash Transport License", price = 20000, jobType = "cash" },
	{ id = "dealer", name = "Dealer License", price = 25000 },
	{ id = "import", name = "Import License", price = 75000, requires = "dealer" },
}
local KIND = "license" -- of its purchases (purchases.lua)
local owned = {} -- profile -> license id -> {at, price}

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

-- The license to buy first for this one, or nil (none needed, or owned).
local function neededFirst(profile, license)
	if license.requires and not owns(profile, license.requires) then
		return forSale(license.requires)
	end
	return nil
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
	local pending = purchases.openOf(profile)
	local list = {}
	for _, license in ipairs(FOR_SALE) do
		local first = neededFirst(profile, license)
		table.insert(list, {
			id = license.id,
			name = license.name,
			price = license.price,
			jobType = license.jobType,
			owned = owns(profile, license.id),
			buying = pending ~= nil and pending.kind == KIND and pending.item == license.id,
			needs = first and first.name or nil,
		})
	end
	util.send(player_id, "convoy_licenses", { list = list, message = note })
end

--- What is kept for the save `from` belongs to the save `to` from now on (see profiles.lua).
function licenses.moveSave(from, to)
	if util.moveKey(owned, from, to) then
		save()
	end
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
	local first = neededFirst(profile, license)
	if first then
		licenses.send(player_id, "Buy the " .. first.name .. " first.")
		return
	end
	if not purchases.start(player_id, KIND, license.id, license.name, license.price) then
		licenses.send(player_id, "Your last purchase is still going.")
		return
	end
	licenses.send(player_id)
end

-- The client paid for a license (or refused): see purchases.lua.
purchases.register(KIND, function(player_id, profile, purchase, ok, reason)
	local license = forSale(purchase.item)
	if ok and license then
		owned[profile] = owned[profile] or {}
		owned[profile][license.id] = { at = os.time(), price = purchase.price }
		save()
		util.notify(player_id, license.name .. " bought!", "check")
	end
	licenses.send(player_id, reason)
end)

return licenses
