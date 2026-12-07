-- Career-Convoy :: job licenses: what is for sale and who owns which (server)
--
-- Players buy licenses at the license office (licenses.lua on the client). The server keeps the
-- licenses for sale and their prices (FOR_SALE) and who owns which (config/licenses.json, per
-- profile like progress.json), so a client can't make up a license or pay less.
-- Money lives in the buyer's save, so for a purchase the server asks the buyer's
-- client to debit the price (sc_licenseCharge); once it answers ok (sc_licenseChargeResult),
-- the license is theirs. No answer within PURCHASE_TIMEOUT s: the purchase is dropped.
-- A license with a jobType is needed to take jobs of that type (sc_jobTake, jobs.lua); the Jobs
-- app shows which one is missing.
-- owned[profile][id] = {at (os.time() of the purchase), price}
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   sc_licensesRequest      the shop again
--   in   sc_licenseBuy           {license}  buy this license
--   out  sc_licenseCharge        {id, license, name, price}  debit the price from your save
--   in   sc_licenseChargeResult  {id, ok, reason}  debited (or not)
--   out  sc_licenses             {list = [{id, name, price, jobType, owned, buying}], message}

local U = require("careerConvoy.util")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")

local M = {}

local FILE = "licenses.json"
-- the licenses for sale, in the order of the shop; price in $; jobType: the jobs it allows
local FOR_SALE = {
	{ id = "towing", name = "Towing License", price = 5000, jobType = "tow" },
	{ id = "taxi", name = "Taxi License", price = 5000, jobType = "taxi" },
}
local PURCHASE_TIMEOUT = 30
local owned = {}
local purchases = {} -- purchase id -> {id, player, license, createdAt}
local purchaseSeq = 0

local function byId(id)
	for _, l in ipairs(FOR_SALE) do
		if l.id == id then
			return l
		end
	end
	return nil
end

local function save()
	U.writeJson(FILE, { version = 1, profiles = owned })
end

local function owns(profile, id)
	return profile ~= nil and owned[profile] ~= nil and owned[profile][id] ~= nil
end

-- The license a player is missing for jobs of this type, or nil (owned, or none needed).
function M.missing(player_id, jobType)
	for _, l in ipairs(FOR_SALE) do
		if l.jobType == jobType and not owns(profiles.ofPlayer(player_id), l.id) then
			return l
		end
	end
	return nil
end

local function pendingPurchase(player_id)
	for _, p in pairs(purchases) do
		if p.player == player_id then
			return p
		end
	end
	return nil
end

-- The shop for this player: {list = [{id, name, price, jobType, owned, buying}], message}
function M.send(player_id, message)
	local profile, pending = profiles.ofPlayer(player_id), pendingPurchase(player_id)
	local list = {}
	for _, l in ipairs(FOR_SALE) do
		table.insert(list, {
			id = l.id,
			name = l.name,
			price = l.price,
			jobType = l.jobType,
			owned = owns(profile, l.id),
			buying = pending ~= nil and pending.license == l.id,
		})
	end
	U.send(player_id, "sc_licenses", { list = list, message = message })
end

--== Called by main.lua ========================================================

function M.load()
	local value = U.readJson(FILE, "nobody owns a license now", function(v)
		return type(v.profiles) == "table"
	end)
	if not value then
		return
	end
	owned = {}
	for profile, list in pairs(value.profiles) do
		if type(profile) == "string" and type(list) == "table" then
			for id, l in pairs(list) do
				if type(id) == "string" and type(l) == "table" then
					owned[profile] = owned[profile] or {}
					owned[profile][id] = { at = tonumber(l.at) or 0, price = tonumber(l.price) or 0 }
				end
			end
		end
	end
end

-- Every second: purchases without an answer are dropped (nothing was debited, or the player is gone).
function M.tick()
	for id, p in pairs(purchases) do
		if U.now() - p.createdAt > PURCHASE_TIMEOUT then
			purchases[id] = nil
			if players.isConnected(p.player) then
				M.send(p.player, "Purchase failed. Try again.")
			end
		end
	end
end

function M.leave(player_id)
	for id, p in pairs(purchases) do
		if p.player == player_id then
			purchases[id] = nil
		end
	end
end

M.events = {}

function M.events.sc_licensesRequest(player_id)
	if players.byId[player_id] then
		M.send(player_id)
	end
end

-- The player wants a license: {license}
function M.events.sc_licenseBuy(player_id, data)
	local entry = players.byId[player_id]
	local msg = U.decodeTable(data)
	local l = msg and byId(msg.license)
	if not entry or not l then
		return
	end
	if not entry.careerActive then
		M.send(player_id, "Your career is not running yet.")
		return
	end
	if owns(profiles.ofPlayer(player_id), l.id) then
		M.send(player_id)
		return
	end
	if pendingPurchase(player_id) then
		M.send(player_id, "Your last purchase is still going.")
		return
	end
	purchaseSeq = purchaseSeq + 1
	local id = string.format("%d-%d", math.floor(U.now() * 1000), purchaseSeq)
	purchases[id] = { id = id, player = player_id, license = l.id, createdAt = U.now() }
	U.send(player_id, "sc_licenseCharge", { id = id, license = l.id, name = l.name, price = l.price })
	M.send(player_id)
end

-- The client debited the price (or not): {id, ok, reason}
function M.events.sc_licenseChargeResult(player_id, data)
	local msg = U.decodeTable(data)
	local p = msg and type(msg.id) == "string" and purchases[msg.id]
	if not p or p.player ~= player_id then
		return
	end
	purchases[p.id] = nil
	local l = byId(p.license)
	if msg.ok ~= true then
		M.send(player_id, tostring(msg.reason or "Not enough money."))
		return
	end
	local profile = profiles.ofPlayer(player_id)
	owned[profile] = owned[profile] or {}
	owned[profile][l.id] = { at = os.time(), price = l.price }
	save()
	U.log(string.format("%s bought the %s for $%d", players.name(player_id), l.name, l.price))
	M.send(player_id)
	U.notify(player_id, l.name .. " bought!", "check")
end

return M
