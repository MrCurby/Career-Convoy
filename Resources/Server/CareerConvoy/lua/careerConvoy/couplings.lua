-- Career-Convoy :: trailers and dollies stay coupled on every PC (server)
--
-- BeamMP sends a coupling (trailer, dolly) only once; copies that miss it stay uncoupled. Every
-- client reports the couplings of its own vehicles (convoy_couplings, see couplings.lua on the client);
-- the server passes each player's list on and keeps it for players who join later.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_couplings  {list = [{firstVehicle, firstNode, secondVehicle, secondNode}]}
--                          couplings of the sender's vehicles
--   out  convoy_couplings  {playerId, list}  a player's couplings, to everyone else (on join: all)

local util = require("careerConvoy.util")
local players = require("careerConvoy.players")
local vehicles = require("careerConvoy.vehicles")

local couplings = {}

local states = {} -- player_id -> the last convoy_couplings message (JSON, with playerId) of that player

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
		players.sendToOthers(player_id, "convoy_couplings", { playerId = player_id, list = {} })
	end
end

couplings.events = {}

-- {list = {{firstVehicle = "<playerId>-<vehicleId>", firstNode = node, secondVehicle = "<playerId>-<vehicleId>", secondNode = node}, ...}}: every coupling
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
			and tonumber(coupling.firstNode)
			and tonumber(coupling.secondNode)
			and (vehicles.owns(player_id, coupling.firstVehicle) or vehicles.owns(player_id, coupling.secondVehicle))
			and type(coupling.firstVehicle) == "string"
			and type(coupling.secondVehicle) == "string"
		then
			table.insert(list, {
				firstVehicle = coupling.firstVehicle,
				firstNode = tonumber(coupling.firstNode),
				secondVehicle = coupling.secondVehicle,
				secondNode = tonumber(coupling.secondNode),
			})
		end
	end
	local out = util.encode({ playerId = player_id, list = list })
	states[player_id] = out
	players.sendToOthers(player_id, "convoy_couplings", out)
end

return couplings
