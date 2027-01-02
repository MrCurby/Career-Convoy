-- Career-Convoy :: people on the seats of a vehicle, for everyone to see (server)
--
-- The game shows taxi passengers and the people in a bus only on the driver's PC. So every client reports
-- the seats taken in its own vehicles when they change (see seats.lua on the client); the server passes
-- each player's list on and keeps it for players who join later.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_seats  {vehicles = {["<playerId>-<vehicleId>"] = [seat id, ...]}}  the sender's own vehicles
--   out  convoy_seats  {playerId, vehicles}  a player's taken seats, to everyone else (on join: all)

local util = require("careerConvoy.util")
local players = require("careerConvoy.players")
local vehicles = require("careerConvoy.vehicles")

local seats = {}

local SEATS_MAX = 100 -- seats of one vehicle at most
local SEAT_ID_LENGTH = 32 -- characters of a seat id at most

local states = {} -- player_id -> {seat ids by vehicle}: the last valid report of that player, if anyone sits

-- Every player's taken seats to one player (on join).
function seats.sendAllTo(player_id)
	for owner, taken in pairs(states) do
		util.send(player_id, "convoy_seats", { playerId = owner, vehicles = taken })
	end
end

--== Called by main.lua ========================================================

-- The player's vehicles are gone, and with them everyone in them.
function seats.leave(player_id)
	if states[player_id] then
		states[player_id] = nil
		players.sendToOthers(player_id, "convoy_seats", { playerId = player_id, vehicles = {} })
	end
end

seats.events = {}

-- The valid seat ids of a reported list.
local function seatIdsOf(list)
	local out = {}
	for _, seatId in ipairs(type(list) == "table" and list or {}) do
		if type(seatId) == "string" and #seatId <= SEAT_ID_LENGTH and #out < SEATS_MAX then
			table.insert(out, seatId)
		end
	end
	return out
end

-- The seats taken in the sender's own vehicles; a vehicle that isn't theirs is left out.
function seats.events.convoy_seats(player_id, data)
	local message = util.decodeTable(data)
	if not message or type(message.vehicles) ~= "table" then
		return
	end
	local taken = {}
	for id, list in pairs(message.vehicles) do
		if vehicles.owns(player_id, id) then
			local seatIds = seatIdsOf(list)
			taken[id] = #seatIds > 0 and seatIds or nil
		end
	end
	states[player_id] = next(taken) and taken or nil
	players.sendToOthers(player_id, "convoy_seats", { playerId = player_id, vehicles = taken })
end

return seats
