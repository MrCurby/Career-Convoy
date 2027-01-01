-- Career-Convoy :: a player joins and starts the career (server)
--
--   onPlayerJoin      connection established: the player is on the list, nothing else yet
--   convoy_hello          the client is ready (map loaded): it gets its username and the settings
--                     (convoy_config); the player chooses a save, then the career starts
--   convoy_careerResult   the career started (or not): everything that needs a running career
--                     follows (time, fuel prices, jobs, open payouts, licenses, the loan)
-- Leaving: main.lua lets every module forget the player.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_hello         {version}  the client is ready
--   out  convoy_config        the client settings and the traffic share (see settings.lua)
--   in   convoy_careerResult  {ok, reason, saveName, saveId, isDefault (it is the save that was here
--                             before players could choose)}  the career started (or not)
--   in   convoy_saveSwitched  the player loaded another save in the running game

local util = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")
local settings = require("careerConvoy.settings")
local traffic = require("careerConvoy.traffic")
local vehicles = require("careerConvoy.vehicles")
local couplings = require("careerConvoy.couplings")
local seats = require("careerConvoy.seats")
local environment = require("careerConvoy.environment")
local fuel = require("careerConvoy.fuel")
local jobs = require("careerConvoy.jobs")
local payouts = require("careerConvoy.payouts")
local licenses = require("careerConvoy.licenses")
local loans = require("careerConvoy.loans")
local levels = require("careerConvoy.levels")
local chips = require("careerConvoy.chips")
local money = require("careerConvoy.money")
local purchases = require("careerConvoy.purchases")

local join = {}

-- the modules that keep something for a save (moveSave)
local SAVE_KEEPERS = { payouts, licenses, loans, levels, chips, money, purchases }

join.events = {}

function join.events.onPlayerJoin(player_id)
	players.byId[player_id] = { name = MP.GetPlayerName(player_id), careerActive = false }
end

-- The client is ready (map loaded) and wants the settings: {version}
function join.events.convoy_hello(player_id, data)
	local entry = players.byId[player_id]
	if not entry then
		return
	end
	local hello = util.decodeTable(data) or {}
	if hello.version and hello.version ~= util.VERSION then
		util.log(
			string.format(
				"%s uses client version %s, server is %s",
				players.name(player_id),
				tostring(hello.version),
				util.VERSION
			)
		)
		util.dialog(
			player_id,
			"Career-Convoy: version mismatch",
			string.format(
				"Your mod is version %s, the server runs %s. Please fully restart BeamNG "
					.. "and reconnect, otherwise errors may occur.",
				tostring(hello.version),
				util.VERSION
			),
			true
		)
	end

	-- The same account twice at the same time would save into the same profile.
	local identity = profiles.identityOf(player_id)
	if identity.account then
		for id, other in pairs(players.byId) do
			if id ~= player_id and other.account == identity.account and MP.IsPlayerConnected(id) then
				util.log(
					players.name(player_id) .. " refused: this account is already connected as " .. players.name(id)
				)
				MP.DropPlayer(player_id, "Career-Convoy: this BeamMP account is already on the server.")
				return
			end
		end
	end
	entry.account = identity.account
	entry.guest = identity.guest
	entry.username = profiles.usernameOf(player_id, identity)

	entry.joined = true
	local mine = settings.forPlayer(player_id)
	traffic.rememberShareSent(player_id, mine.trafficShare)
	util.send(player_id, "convoy_config", mine)
	vehicles.sendAllTo(player_id)
	couplings.sendAllTo(player_id)
	seats.sendAllTo(player_id)
	-- On a full server the others get their smaller share immediately.
	traffic.updateShares()
	players.sendList()
end

-- The save stays the same until the player leaves: the server's data belongs to one save.
local function refuseSwitch(player_id)
	util.log(players.name(player_id) .. " switched the save while playing: dropped")
	MP.DropPlayer(player_id, "Career-Convoy: join again to change your save.")
end

-- The profile of the save the player started. An older client doesn't send a save ID: then it is the
-- username, as it was before players could choose.
local function startedProfile(entry, result)
	local profile = profiles.ofSave(entry.username, result.saveId)
	if profile and result.isDefault == true then
		for _, module in ipairs(SAVE_KEEPERS) do
			module.moveSave(entry.username, profile)
		end
	end
	return profile or entry.username
end

-- Result of the career start: {ok = true, saveName, saveId, isDefault} or {ok = false, reason = "..."}
function join.events.convoy_careerResult(player_id, data)
	local entry = players.byId[player_id]
	local result = util.decodeTable(data)
	if not entry or not result or (result.ok == true and not entry.joined) then
		return
	end
	if result.ok == true then
		if entry.profile and entry.profile ~= (profiles.ofSave(entry.username, result.saveId) or entry.username) then
			refuseSwitch(player_id)
			return
		end
		entry.profile = entry.profile or startedProfile(entry, result)
		entry.careerActive = true
		entry.startFailed = false
		local saveName = util.checkedText(result.saveName, 64) or entry.username
		util.log(
			players.name(player_id)
				.. " started their career (save "
				.. saveName
				.. ", "
				.. entry.profile
				.. (entry.guest and ", guest" or "")
				.. ")"
		)
		if entry.guest then
			util.dialog(
				player_id,
				"Career-Convoy: you are playing as a guest",
				'Your progress is saved under the guest name "'
					.. players.name(player_id)
					.. '". '
					.. "With a different guest name you start over. For a permanent save, "
					.. "log in with a BeamMP account.",
				false
			)
		else
			util.notify(player_id, "Career-Convoy: career loaded (save " .. saveName .. ")", "check")
		end
		environment.send(player_id)
		fuel.send(player_id)
		jobs.send(player_id)
		payouts.deliver(player_id)
		licenses.send(player_id)
		loans.send(player_id)
		players.sendList()
	else
		entry.careerActive = false
		entry.startFailed = true
		local reason = tostring(result.reason or "unknown"):sub(1, 200)
		util.log(players.name(player_id) .. ": career start failed: " .. reason)
		if config.server.kickOnFailedStart then
			MP.DropPlayer(player_id, "Career-Convoy: career could not start")
		else
			util.dialog(
				player_id,
				"Career-Convoy: career could not start",
				reason
					.. "\n\nPlease disconnect and reconnect. If that does not help, "
					.. "send the server owner your beamng.log.",
				true
			)
		end
	end
end

function join.events.convoy_saveSwitched(player_id)
	local entry = players.byId[player_id]
	if entry and entry.careerActive then
		refuseSwitch(player_id)
	end
end

return join
