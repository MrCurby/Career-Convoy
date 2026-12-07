-- Career-Convoy :: trailers and dollies stay coupled on every PC (server)
--
-- BeamMP sends a coupling (trailer, dolly) only once; copies that miss it stay uncoupled. Every
-- client reports the couplings of its own vehicles (convoy_couplings, see couplings.lua on the client);
-- the server passes each player's list on and keeps it for players who join later.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_couplings  {list = [{a, an, b, bn}]}  couplings of the sender's vehicles
--   out  convoy_couplings  {pid, list}  a player's couplings, to everyone else (on join: all)

local util = require("careerConvoy.util")
local players = require("careerConvoy.players")
local vehicles = require("careerConvoy.vehicles")

local couplings = {}

local states = {} -- player_id -> the last convoy_couplings message (JSON, with pid) of that player

-- Every player's couplings to one player (on join).
function couplings.sendAllTo(player_id)
	for _, playerCouplings in pairs(states) do
		util.send(player_id, "convoy_couplings", playerCouplings)
	end
end

--== Called by main.lua ========================================================

-- The player's vehicles are gone: nothing of theirs is coupled any more.
function couplings.leave(player_id)
	if states[player_id] then
		states[player_id] = nil
		players.sendToOthers(player_id, "convoy_couplings", { pid = player_id, list = {} })
	end
end

couplings.events = {}

-- {list = {{a = "<pid>-<vid>", an = node, b = "<pid>-<vid>", bn = node}, ...}}: every coupling
-- must involve one of the sender's vehicles
function couplings.events.convoy_couplings(player_id, data)
	local message = util.decodeTable(data)
	if not message or type(message.list) ~= "table" then
		return
	end
	local list = {}
	for _, coupling in ipairs(message.list) do
		if
			type(coupling) == "table"
			and tonumber(coupling.an)
			and tonumber(coupling.bn)
			and (vehicles.owns(player_id, coupling.a) or vehicles.owns(player_id, coupling.b))
			and type(coupling.a) == "string"
			and type(coupling.b) == "string"
		then
			table.insert(
				list,
				{ a = coupling.a, an = tonumber(coupling.an), b = coupling.b, bn = tonumber(coupling.bn) }
			)
		end
	end
	local out = util.encode({ pid = player_id, list = list })
	states[player_id] = out
	players.sendToOthers(player_id, "convoy_couplings", out)
end

return couplings
