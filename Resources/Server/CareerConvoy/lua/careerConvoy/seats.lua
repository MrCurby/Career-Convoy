-- Career-Convoy :: people on the seats of a vehicle, for everyone to see (server)
--
-- The game shows taxi passengers and the people in a bus only on the driver's PC. So every client reports
-- who sits in its own vehicles when it changes (see seats.lua on the client); the server passes
-- each player's report on and keeps it for players who join later.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_seats  {vehicles = {["<playerId>-<vehicleId>"] = {[seat id] = person}}}  the sender's own
--                      vehicles; person: the name of a figure (people.json on the client)
--   out  convoy_seats  {playerId, vehicles}  who sits in a player's vehicles, to everyone else (on join: all)

local util = require("careerConvoy.util")
local players = require("careerConvoy.players")
local vehicles = require("careerConvoy.vehicles")

local seats = {}

local SEATS_MAX = 100 -- seats of one vehicle at most
local NAME_LENGTH = 32 -- characters of a seat id or a person's name at most

local states = {} -- player_id -> {people by seat id, by vehicle}: the last valid report of that player, if anyone sits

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

local function isName(value)
	return type(value) == "string" and #value <= NAME_LENGTH
end

-- The valid seats of a report: {seat id -> person}, or nil without any.
local function peopleOf(report)
	local people, count = {}, 0
	for seatId, person in pairs(type(report) == "table" and report or {}) do
		if isName(seatId) and isName(person) and count < SEATS_MAX then
			people[seatId], count = person, count + 1
		end
	end
	return count > 0 and people or nil
end

-- Who sits in the sender's own vehicles; a vehicle that isn't theirs is left out.
function seats.events.convoy_seats(player_id, data)
	local message = util.decodeTable(data)
	if not message or type(message.vehicles) ~= "table" then
		return
	end
	local taken = {}
	for id, report in pairs(message.vehicles) do
		if vehicles.owns(player_id, id) then
			taken[id] = peopleOf(report)
		end
	end
	states[player_id] = next(taken) and taken or nil
	players.sendToOthers(player_id, "convoy_seats", { playerId = player_id, vehicles = taken })
end

return seats
