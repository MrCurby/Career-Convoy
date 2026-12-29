-- Career-Convoy :: purchases: one-off purchases, paid from the buyer's save exactly once (server)
--
-- What players buy from the server (licenses.lua: a license; garage.lua: more garage spaces) is
-- paid here. Money lives in the buyer's save, so a purchase is a booking like a loan's (loans.lua):
-- kept in purchases.json and sent (convoy_purchaseCharge) every RESEND s while the buyer plays,
-- until their client answers (convoy_purchaseChargeResult). The client books each id once and
-- keeps the ids in its career save (money.lua), so a lost answer, a crash or a server restart never
-- charges twice or loses the money. What the client keeps in its save (garage spaces) it hands
-- out in the same booking (kind and item come with the price). One purchase at a time per profile.
--   purchases.register(kind, done)  done(player_id, profile, purchase, ok, reason) once the client
--                                   answered: ok, the module hands out what was bought
--   purchases.start(player_id, kind, item, name, price)  starts one; false while one is open
--   purchases.openOf(profile)       the open purchase {id, kind, item, name, price}, or nil
--
-- purchases.json: {version = 1, profiles = {[profile] = {id, kind, item, name, price}}}
--   kind  the module that sells it ("license", "garage"); item: what it sells (a license id, a step)
--
-- MESSAGES  (in: from a client, out: to a client)
--   out  convoy_purchaseCharge        {id, name, price, kind, item}  debit the price from your
--                                     save (again until answered)
--   in   convoy_purchaseChargeResult  {id, ok, reason}  debited (or refused)

local util = require("careerConvoy.util")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")

local purchases = {}

local FILE = "purchases.json"
local RESEND = 10 -- s between sending an open purchase again
local open = {} -- profile -> {id, kind, item, name, price, sentAt}
local onDone = {} -- kind -> done(player_id, profile, purchase, ok, reason)
local counter = 0

local function save()
	local stored = {}
	for profile, purchase in pairs(open) do
		stored[profile] = {
			id = purchase.id,
			kind = purchase.kind,
			item = purchase.item,
			name = purchase.name,
			price = purchase.price,
		}
	end
	util.writeJson(FILE, { version = 1, profiles = stored })
end

-- Sends an open purchase to the player who plays its profile (again until answered).
local function send(player_id, purchase)
	purchase.sentAt = util.now()
	util.send(player_id, "convoy_purchaseCharge", {
		id = purchase.id,
		name = purchase.name,
		price = purchase.price,
		kind = purchase.kind,
		item = purchase.item,
	})
end

--- A module that sells something: done(player_id, profile, purchase, ok, reason) runs once per answer.
function purchases.register(kind, done)
	onDone[kind] = done
end

--- The open purchase of a profile ({id, kind, item, name, price}), or nil.
function purchases.openOf(profile)
	return profile and open[profile] or nil
end

--- Starts a purchase for the player's profile; false while another one is open.
function purchases.start(player_id, kind, item, name, price)
	local profile = profiles.ofPlayer(player_id)
	if not profile or open[profile] then
		return false
	end
	counter = counter + 1
	-- unique across server restarts: the clients keep the ids they booked
	local purchase = {
		id = string.format("purchase-%d-%d", os.time(), counter),
		kind = kind,
		item = item,
		name = name,
		price = price,
	}
	open[profile] = purchase
	save()
	send(player_id, purchase)
	return true
end

--- What is kept for the save `from` belongs to the save `to` from now on (see profiles.lua).
function purchases.moveSave(from, to)
	if util.moveKey(open, from, to) then
		save()
	end
end

--== Called by main.lua ========================================================

function purchases.load()
	local value = util.readJson(FILE, "no purchase is open now", function(loaded)
		return type(loaded.profiles) == "table"
	end)
	if not value then
		return
	end
	open = {}
	for profile, purchase in pairs(value.profiles) do
		local price = type(purchase) == "table" and tonumber(purchase.price)
		if
			type(profile) == "string"
			and price
			and price >= 0
			and type(purchase.id) == "string"
			and type(purchase.kind) == "string"
			and purchase.item ~= nil
			and type(purchase.name) == "string"
		then
			open[profile] = {
				id = purchase.id,
				kind = purchase.kind,
				item = purchase.item,
				name = purchase.name,
				price = price,
			}
		end
	end
end

-- Every second: open purchases go out again while their buyer plays.
function purchases.tick()
	local now = util.now()
	for _, player_id in ipairs(players.playing()) do
		local purchase = open[profiles.ofPlayer(player_id)]
		if purchase and now - (purchase.sentAt or -math.huge) >= RESEND then
			send(player_id, purchase)
		end
	end
end

-- A player leaves: their open purchase goes out at once when they are back.
function purchases.leave(player_id)
	local purchase = open[profiles.ofPlayer(player_id)]
	if purchase then
		purchase.sentAt = nil
	end
end

purchases.events = {}

-- The client debited the price (or refused): {id, ok, reason}
function purchases.events.convoy_purchaseChargeResult(player_id, data)
	local message = util.decodeTable(data)
	local profile = profiles.ofPlayer(player_id)
	local purchase = profile and open[profile]
	if not message or not purchase or message.id ~= purchase.id then
		return
	end
	open[profile] = nil
	save()
	local ok = message.ok == true
	if ok then
		util.log(
			string.format("%s bought %s for %s", players.name(player_id), purchase.name, util.dollars(purchase.price))
		)
	end
	local reason = nil -- why it was refused, for the buyer
	if not ok then
		reason = util.checkedText(message.reason, 64) or "Not enough money."
	end
	local done = onDone[purchase.kind]
	if done then
		done(player_id, profile, purchase, ok, reason)
	end
end

return purchases
