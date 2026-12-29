-- Career-Convoy :: which save (profile) each player plays (server)
--
-- The saves live locally on every PC. The server gives each BeamMP account a username: its name on
-- the first join, kept in config/profiles.json, so a rename on BeamMP changes nothing. No two
-- accounts get the same one. Guests have no account: their username is the guest name.
-- The username is also the name of the player's default save.
--
-- What the server keeps for a save (chips, levels, licenses, loans, open payments) is stored under
-- "<username>:<save ID>", called the profile everywhere on the server. The save ID is the time the
-- game created the save: it stays the same when the save is renamed. The client can only choose the
-- save ID, never the username, so nobody gets at someone else's data.
-- Before there were save IDs, all of it was stored under the username alone: it moves to the
-- player's default save when that starts the next time (moveSave of each module, see join.lua).

local util = require("careerConvoy.util")
local players = require("careerConvoy.players")

local profiles = {}

local FILE = "profiles.json"
local usernameByAccount = {} -- BeamMP account ID (string) -> username

-- A username: lowercase letters and digits only.
function profiles.sanitize(name)
	local cleaned = string.lower(tostring(name or "")):gsub("[^a-z0-9]", "")
	if cleaned == "" then
		cleaned = "careerconvoy"
	end
	return cleaned
end

local function save()
	util.writeJson(FILE, usernameByAccount)
end

-- `name`, with a number behind it if another account has it already.
local function freeUsername(name)
	local taken = {}
	for _, username in pairs(usernameByAccount) do
		taken[username] = true
	end
	local username, number = name, 2
	while taken[username] do
		username, number = name .. number, number + 1
	end
	return username
end

-- {account = "<id>"|nil, guest = bool}
function profiles.identityOf(player_id)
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

-- The username of a player on join.
function profiles.usernameOf(player_id, identity)
	if identity.account then
		local known = usernameByAccount[identity.account]
		if known then
			return known
		end
		local name = freeUsername(profiles.sanitize(players.name(player_id)))
		usernameByAccount[identity.account] = name
		save()
		return name
	end
	return profiles.sanitize(players.name(player_id))
end

--- The profile of a save: `saveId` comes from the client, nil if it is no save ID.
function profiles.ofSave(username, saveId)
	if type(saveId) ~= "string" or not saveId:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%dZ$") then
		return nil
	end
	return username .. ":" .. saveId
end

-- The profile a player plays, or nil if they aren't here or their career doesn't run yet.
function profiles.ofPlayer(player_id)
	local entry = players.byId[player_id]
	return entry and entry.profile or nil
end

-- The player who plays this profile right now (career running), or nil.
function profiles.playerOf(profile)
	for _, id in ipairs(players.playing()) do
		if profiles.ofPlayer(id) == profile then
			return id
		end
	end
	return nil
end

--== Called by main.lua ========================================================

function profiles.load()
	local value = util.readJson(FILE, "it will be rewritten on the next join")
	if not value then
		return
	end
	usernameByAccount = {}
	for account, name in pairs(value) do
		if type(name) == "string" then
			usernameByAccount[tostring(account)] = profiles.sanitize(name)
		end
	end
end

return profiles
