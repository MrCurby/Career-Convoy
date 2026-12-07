-- Career-Convoy :: a player joins, starts the career and leaves (server)
--
--   onPlayerJoin      connection established: the player is on the list, nothing else yet
--   sc_hello          the client is ready (map loaded): it gets its profile and the settings
--                     (sc_config), and then starts the career
--   sc_careerResult   the career started (or not): everything that needs a running career
--                     follows (time, fuel prices, jobs, open payouts, licenses)
--   onPlayerDisconnect  every module forgets the player, the others get their new traffic share
-- The client side of this: core.lua on the client.

local U = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")
local settings = require("careerConvoy.settings")
local traffic = require("careerConvoy.traffic")
local vehicles = require("careerConvoy.vehicles")
local couplings = require("careerConvoy.couplings")
local instability = require("careerConvoy.instability")
local time = require("careerConvoy.time")
local fuel = require("careerConvoy.fuel")
local jobs = require("careerConvoy.jobs")
local payouts = require("careerConvoy.payouts")
local licenses = require("careerConvoy.licenses")
local money = require("careerConvoy.money")

local M = {}

M.events = {}

function M.events.onPlayerJoin(player_id)
	players.byId[player_id] = { name = MP.GetPlayerName(player_id), careerActive = false }
end

-- The client is ready (map loaded) and wants the settings: {version}
function M.events.sc_hello(player_id, data)
	local entry = players.byId[player_id]
	if not entry then
		return
	end
	local hello = U.decodeTable(data) or {}
	if hello.version and hello.version ~= U.VERSION then
		U.log(
			string.format(
				"%s uses client version %s, server is %s",
				players.name(player_id),
				tostring(hello.version),
				U.VERSION
			)
		)
		U.dialog(
			player_id,
			"Career-Convoy: version mismatch",
			string.format(
				"Your mod is version %s, the server runs %s. Please fully restart BeamNG "
					.. "and reconnect, otherwise errors may occur.",
				tostring(hello.version),
				U.VERSION
			),
			true
		)
	end

	-- The same account twice at the same time would save into the same profile.
	local identity = profiles.identityOf(player_id)
	if identity.account then
		for id, other in pairs(players.byId) do
			if id ~= player_id and other.account == identity.account and MP.IsPlayerConnected(id) then
				U.log(players.name(player_id) .. " refused: this account is already connected as " .. players.name(id))
				MP.DropPlayer(player_id, "Career-Convoy: this BeamMP account is already on the server.")
				return
			end
		end
	end
	entry.account = identity.account
	entry.guest = identity.guest
	entry.profile = profiles.assign(player_id, identity)

	entry.counted = true
	local mine = settings.forPlayer(player_id)
	traffic.shareSent(player_id, mine.trafficShare)
	U.send(player_id, "sc_config", mine)
	vehicles.sendAll(player_id)
	couplings.sendAll(player_id)
	-- On a full server the others get their smaller share immediately.
	traffic.updateShares()
	players.sendList()
end

-- Result of the career start: {ok = true, profile} or {ok = false, reason = "..."}
function M.events.sc_careerResult(player_id, data)
	local entry = players.byId[player_id]
	local result = U.decodeTable(data)
	if not entry or not result then
		return
	end
	if result.ok == true then
		entry.careerActive = true
		entry.startFailed = false
		local profile = type(result.profile) == "string" and result.profile:sub(1, 64) or entry.profile
		U.log(
			players.name(player_id)
				.. " started their career (profile "
				.. tostring(profile)
				.. (entry.guest and ", guest" or "")
				.. ")"
		)
		if entry.guest then
			U.dialog(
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
			U.notify(player_id, "Career-Convoy: career loaded (save " .. tostring(profile) .. ")", "check")
		end
		time.send(player_id)
		fuel.send(player_id)
		jobs.send(player_id)
		payouts.deliver(player_id)
		licenses.send(player_id)
		players.sendList()
	else
		entry.careerActive = false
		entry.startFailed = true
		local reason = tostring(result.reason or "unknown"):sub(1, 200)
		U.log(players.name(player_id) .. ": career start failed: " .. reason)
		if config.server.kickOnFailedStart then
			MP.DropPlayer(player_id, "Career-Convoy: career could not start")
		else
			U.dialog(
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

-- Every module forgets the player (while they are still on the list: money and jobs need their
-- profile and name), then the others get their new traffic share and player list.
function M.events.onPlayerDisconnect(player_id)
	vehicles.leave(player_id)
	money.leave(player_id)
	couplings.leave(player_id)
	jobs.leave(player_id)
	licenses.leave(player_id)
	instability.leave(player_id)
	traffic.leave(player_id)
	players.byId[player_id] = nil
	traffic.updateShares()
	players.sendList()
end

return M
