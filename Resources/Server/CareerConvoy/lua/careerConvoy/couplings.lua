-- Career-Convoy :: trailers and dollies stay coupled on every PC (server)
--
-- BeamMP sends a coupling (trailer, dolly) only once; copies that miss it stay uncoupled. Every
-- client reports the couplings of its own vehicles (sc_couplings, see couplings.lua on the client);
-- the server passes each player's list on and keeps it for players who join later.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   sc_couplings  {list = [{a, an, b, bn}]}  couplings of the sender's vehicles
--   out  sc_couplings  {pid, list}  a player's couplings, to everyone else (on join: all)

local U = require("careerConvoy.util")
local players = require("careerConvoy.players")
local vehicles = require("careerConvoy.vehicles")

local M = {}

local states = {} -- player_id -> the last sc_couplings message (JSON, with pid) of that player

local function sendToOthers(player_id, data)
	for id in pairs(players.byId) do
		if id ~= player_id and MP.IsPlayerConnected(id) then
			MP.TriggerClientEvent(id, "sc_couplings", data)
		end
	end
end

-- Every player's couplings to one player (on join).
function M.sendAll(player_id)
	for _, couplings in pairs(states) do
		MP.TriggerClientEvent(player_id, "sc_couplings", couplings)
	end
end

--== Called by main.lua ========================================================

-- The player's vehicles are gone: nothing of theirs is coupled any more.
function M.leave(player_id)
	if states[player_id] then
		states[player_id] = nil
		sendToOthers(player_id, U.encode({ pid = player_id, list = {} }))
	end
end

M.events = {}

-- {list = {{a = "<pid>-<vid>", an = node, b = "<pid>-<vid>", bn = node}, ...}}: every coupling
-- must involve one of the sender's vehicles
function M.events.sc_couplings(player_id, data)
	local msg = U.decodeTable(data)
	if not msg or type(msg.list) ~= "table" then
		return
	end
	local list = {}
	for _, p in ipairs(msg.list) do
		if
			type(p) == "table"
			and tonumber(p.an)
			and tonumber(p.bn)
			and (vehicles.owns(player_id, p.a) or vehicles.owns(player_id, p.b))
			and type(p.a) == "string"
			and type(p.b) == "string"
		then
			table.insert(list, { a = p.a, an = tonumber(p.an), b = p.b, bn = tonumber(p.bn) })
		end
	end
	local out = U.encode({ pid = player_id, list = list })
	states[player_id] = out
	sendToOthers(player_id, out)
end

return M
