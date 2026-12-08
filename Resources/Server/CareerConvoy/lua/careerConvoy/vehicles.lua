-- Career-Convoy :: which cars are visible, hidden or traffic, for everyone (server)
--
-- The career often hides your own cars (garage, dealer, missions, the traffic reserve); BeamMP
-- doesn't sync that. So every client reports its own cars regularly (visible, traffic);
-- the server keeps the list (states) and sends only real changes to everyone else.
-- New players get the whole list on join.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_vehicleReport         {["<playerId>-<vehicleId>"] = {active, traffic}}  the sender's own vehicles
--   in   convoy_vehicleStatesRequest  the whole list again
--   out  convoy_vehicleStates         {["<playerId>-<vehicleId>"] = {active, traffic}}  on join: all; then changes

local util = require("careerConvoy.util")
local players = require("careerConvoy.players")

local vehicles = {}

-- "<player_id>-<vehicle_id>" -> {active = bool, traffic = bool|nil}
local states = {}

-- A client may only report its own vehicles ("<its player_id>-<vehicle_id>").
function vehicles.owns(player_id, serverVehicleID)
	if type(serverVehicleID) ~= "string" then
		return false
	end
	local owner = serverVehicleID:match("^(%d+)%-%d+$")
	return owner ~= nil and tonumber(owner) == tonumber(player_id)
end

-- The state of a vehicle ("<playerId>-<vehicleId>"), or nil before it spawned.
function vehicles.state(id)
	return states[id]
end

-- The whole list to one player (on join).
function vehicles.sendAllTo(player_id)
	util.send(player_id, "convoy_vehicleStates", states)
end

--== Called by main.lua ========================================================

function vehicles.leave(player_id)
	local prefix = tostring(player_id) .. "-"
	for id in pairs(states) do
		if id:sub(1, #prefix) == prefix then
			states[id] = nil
		end
	end
end

vehicles.events = {}

-- The sender's own vehicles: {["<playerId>-<vehicleId>"] = {active = bool, traffic = bool}, ...}
function vehicles.events.convoy_vehicleReport(player_id, data)
	local report = util.decodeTable(data)
	if not report then
		return
	end
	local changed = {}
	for id, reported in pairs(report) do
		local state = states[id]
		if type(reported) == "table" and state and vehicles.owns(player_id, id) then
			local differs = false
			if type(reported.active) == "boolean" and state.active ~= reported.active then
				state.active, differs = reported.active, true
			end
			if type(reported.traffic) == "boolean" and state.traffic ~= reported.traffic then
				state.traffic, differs = reported.traffic, true
			end
			if differs then
				changed[id] = state
			end
		end
	end
	if next(changed) then
		players.sendToOthers(player_id, "convoy_vehicleStates", changed)
	end
end

function vehicles.events.convoy_vehicleStatesRequest(player_id)
	if players.byId[player_id] then
		vehicles.sendAllTo(player_id)
	end
end

-- New vehicle: visible; the owner reports afterwards whether it is traffic.
function vehicles.events.onVehicleSpawn(player_id, vehicle_id, data)
	local id = player_id .. "-" .. vehicle_id
	states[id] = { active = true }
	players.sendToConnected("convoy_vehicleStates", { [id] = states[id] })
end

-- A newly built car is active again, for everyone.
function vehicles.events.onVehicleEdited(player_id, vehicle_id, data)
	local id = player_id .. "-" .. vehicle_id
	local state = states[id] or {}
	state.active = true
	states[id] = state
	players.sendToConnected("convoy_vehicleStates", { [id] = state })
end

function vehicles.events.onVehicleDeleted(player_id, vehicle_id)
	states[player_id .. "-" .. vehicle_id] = nil
end

return vehicles
