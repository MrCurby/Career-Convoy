-- Career-Convoy :: which cars are visible, hidden or traffic, for everyone (server)
--
-- The career often hides your own cars (garage, dealer, missions, the traffic reserve); BeamMP
-- doesn't sync that. So every client reports its own cars regularly (visible, traffic);
-- the server keeps the list (states) and sends only real changes to everyone else.
-- New players get the whole list on join.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   sc_vehReport         {["<pid>-<vid>"] = {active, traffic}}  the sender's own vehicles
--   in   sc_vehStatesRequest  the whole list again
--   out  sc_vehStates         {["<pid>-<vid>"] = {active, traffic}}  on join: all; then changes

local U = require("careerConvoy.util")
local players = require("careerConvoy.players")

local M = {}

-- "<player_id>-<vehicle_id>" -> {active = bool, traffic = bool|nil}
local states = {}

-- A client may only report its own vehicles ("<its player_id>-<vehicle_id>").
function M.owns(player_id, serverVehicleID)
	if type(serverVehicleID) ~= "string" then
		return false
	end
	local owner = serverVehicleID:match("^(%d+)%-%d+$")
	return owner ~= nil and tonumber(owner) == tonumber(player_id)
end

-- The state of a vehicle ("<pid>-<vid>"), or nil before it spawned.
function M.state(id)
	return states[id]
end

-- Sends states to everyone (except `except`, usually the sender).
local function sendStates(changed, except)
	local data = U.encode(changed)
	for id in pairs(players.byId) do
		if id ~= except and MP.IsPlayerConnected(id) then
			MP.TriggerClientEvent(id, "sc_vehStates", data)
		end
	end
end

-- The whole list to one player (on join).
function M.sendAll(player_id)
	U.send(player_id, "sc_vehStates", states)
end

--== Called by main.lua ========================================================

function M.leave(player_id)
	local prefix = tostring(player_id) .. "-"
	for id in pairs(states) do
		if id:sub(1, #prefix) == prefix then
			states[id] = nil
		end
	end
end

M.events = {}

-- The sender's own vehicles: {["<pid>-<vid>"] = {active = bool, traffic = bool}, ...}
function M.events.sc_vehReport(player_id, data)
	local report = U.decodeTable(data)
	if not report then
		return
	end
	local changed = {}
	for id, reported in pairs(report) do
		local state = states[id]
		if type(reported) == "table" and state and M.owns(player_id, id) then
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
		sendStates(changed, player_id)
	end
end

function M.events.sc_vehStatesRequest(player_id)
	if players.byId[player_id] then
		M.sendAll(player_id)
	end
end

-- New vehicle: visible; the owner reports afterwards whether it is traffic.
function M.events.onVehicleSpawn(player_id, vehicle_id, data)
	local id = player_id .. "-" .. vehicle_id
	states[id] = { active = true }
	sendStates({ [id] = states[id] })
end

-- A newly built car is active again, for everyone.
function M.events.onVehicleEdited(player_id, vehicle_id, data)
	local id = player_id .. "-" .. vehicle_id
	local state = states[id] or {}
	state.active = true
	states[id] = state
	sendStates({ [id] = state })
end

function M.events.onVehicleDeleted(player_id, vehicle_id)
	states[player_id .. "-" .. vehicle_id] = nil
end

return M
