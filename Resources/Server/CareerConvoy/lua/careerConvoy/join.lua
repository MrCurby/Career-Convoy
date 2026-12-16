-- Career-Convoy :: a player joins and starts the career (server)
--
--   onPlayerJoin      connection established: the player is on the list, nothing else yet
--   convoy_hello          the client is ready (map loaded): it gets its profile and the settings
--                     (convoy_config), and then starts the career
--   convoy_careerResult   the career started (or not): everything that needs a running career
--                     follows (time, fuel prices, jobs, open payouts, licenses, the loan, the
--                     garage spaces)
-- Leaving: main.lua lets every module forget the player.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_hello         {version}  the client is ready
--   out  convoy_config        the client settings and the traffic share (see settings.lua)
--   in   convoy_careerResult  {ok, reason, profile}  the career started (or not)

local util = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")
local settings = require("careerConvoy.settings")
local traffic = require("careerConvoy.traffic")
local vehicles = require("careerConvoy.vehicles")
local couplings = require("careerConvoy.couplings")
local environment = require("careerConvoy.environment")
local fuel = require("careerConvoy.fuel")
local jobs = require("careerConvoy.jobs")
local payouts = require("careerConvoy.payouts")
local licenses = require("careerConvoy.licenses")
local loans = require("careerConvoy.loans")
local garage = require("careerConvoy.garage")

local join = {}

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
	entry.profile = profiles.assign(player_id, identity)

	entry.joined = true
	local mine = settings.forPlayer(player_id)
	traffic.rememberShareSent(player_id, mine.trafficShare)
	util.send(player_id, "convoy_config", mine)
	vehicles.sendAllTo(player_id)
	couplings.sendAllTo(player_id)
	-- On a full server the others get their smaller share immediately.
	traffic.updateShares()
	players.sendList()
end

-- Result of the career start: {ok = true, profile} or {ok = false, reason = "..."}
function join.events.convoy_careerResult(player_id, data)
	local entry = players.byId[player_id]
	local result = util.decodeTable(data)
	if not entry or not result then
		return
	end
	if result.ok == true then
		entry.careerActive = true
		entry.startFailed = false
		local profile = type(result.profile) == "string" and result.profile:sub(1, 64) or entry.profile
		util.log(
			players.name(player_id)
				.. " started their career (profile "
				.. tostring(profile)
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
			util.notify(player_id, "Career-Convoy: career loaded (save " .. tostring(profile) .. ")", "check")
		end
		environment.send(player_id)
		fuel.send(player_id)
		jobs.send(player_id)
		payouts.deliver(player_id)
		licenses.send(player_id)
		loans.send(player_id)
		garage.send(player_id)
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

return join
