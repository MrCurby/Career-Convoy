-- Career-Convoy :: which save (profile) each player plays (server)
--
-- The saves live locally on every PC; their name comes from the server. So that a rename
-- on BeamMP doesn't "lose" the save, the server remembers the profile name from the first
-- join per BeamMP account (config/profiles.json). Existing profiles simply keep working.
-- Guests have no account: their profile is tied to the guest name.

local U = require("careerConvoy.util")
local players = require("careerConvoy.players")

local M = {}

local FILE = "profiles.json"
local profiles = {} -- BeamMP account ID (string) -> profile name

-- A profile name: lowercase letters and digits only.
function M.sanitize(name)
	local s = string.lower(tostring(name or "")):gsub("[^a-z0-9]", "")
	if s == "" then
		s = "careerconvoy"
	end
	return s
end

local function save()
	U.writeJson(FILE, next(profiles) and profiles or {})
end

-- {account = "<id>"|nil, guest = bool}
function M.identityOf(player_id)
	local guest = false
	if type(MP.IsPlayerGuest) == "function" then
		local ok, value = pcall(MP.IsPlayerGuest, player_id)
		guest = ok and value == true
	end
	local account = nil
	if type(MP.GetPlayerIdentifiers) == "function" then
		local ok, ids = pcall(MP.GetPlayerIdentifiers, player_id)
		if ok and type(ids) == "table" and ids.beammp ~= nil then
			account = tostring(ids.beammp):match("^%d+$")
		end
	end
	if guest then
		account = nil
	end
	return { account = account, guest = guest or account == nil }
end

-- Profile name for this player on join (without the server suffix; the client appends that).
function M.assign(player_id, identity)
	if identity.account then
		local known = profiles[identity.account]
		if known then
			return known
		end
		local name = M.sanitize(players.name(player_id))
		profiles[identity.account] = name
		save()
		return name
	end
	return M.sanitize(players.name(player_id))
end

-- The profile a player plays, or nil if they aren't here.
function M.ofPlayer(player_id)
	local entry = players.byId[player_id]
	return entry and (entry.profile or M.sanitize(players.name(player_id))) or nil
end

-- The player who plays this profile right now (career running), or nil.
function M.playerOf(profile)
	for _, id in ipairs(players.playing()) do
		if M.ofPlayer(id) == profile then
			return id
		end
	end
	return nil
end

--== Called by main.lua ========================================================

function M.load()
	local value = U.readJson(FILE, "it will be rewritten on the next join")
	if not value then
		return
	end
	profiles = {}
	for account, name in pairs(value) do
		if type(name) == "string" then
			profiles[tostring(account)] = M.sanitize(name)
		end
	end
end

return M
