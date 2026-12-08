-- Career-Convoy :: physics glitches and resets in the server log (server)
--
-- To find out why vehicles blow up ("Instability detected"), every client reports the glitches
-- that hit its own vehicles, with what happened just before (convoy_glitch), and the server logs them
-- with the player's name. BeamMP resets a vehicle that blew up; that reset (onVehicleReset) is
-- logged too, with where the vehicle ended up, for every vehicle that is not traffic.
-- Only for the log: nothing is changed or sent back.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_glitch  {mine = [{model, kind, speed, spawned, reset, coupled, near, nearOwner,
--                   nearHidden}], others, total, simSpeed}  own vehicles blew up

local util = require("careerConvoy.util")
local players = require("careerConvoy.players")
local vehicles = require("careerConvoy.vehicles")

local instability = {}

local REPORT_EVERY = 1 -- s: at most one glitch report per player within this time
local lastReport = {} -- player id -> time of the last glitch report

local function short(value, length)
	return tostring(value):gsub("[%c]", " "):sub(1, length or 32)
end

local function number(value)
	local parsed = tonumber(value)
	return parsed and parsed == parsed and parsed > -math.huge and parsed < math.huge and parsed or nil
end

-- "pickup: player, speed 12 km/h, reset 0.4 s ago, near Ben 2.1 m (hidden)"
local function describe(vehicle)
	if type(vehicle) ~= "table" then
		return "?"
	end
	local parts = {}
	if vehicle.kind then
		table.insert(parts, short(vehicle.kind, 12))
	end
	if number(vehicle.speed) then
		table.insert(parts, "speed " .. number(vehicle.speed) .. " km/h")
	end
	for _, what in ipairs({ "spawned", "reset" }) do
		if number(vehicle[what]) then
			table.insert(parts, what .. " " .. number(vehicle[what]) .. " s ago")
		end
	end
	if vehicle.coupled == true then
		table.insert(parts, "coupled")
	end
	if number(vehicle.near) then
		table.insert(
			parts,
			"near "
				.. short(vehicle.nearOwner or "unknown")
				.. " "
				.. number(vehicle.near)
				.. " m"
				.. (vehicle.nearHidden == true and " (hidden)" or "")
		)
	end
	return short(vehicle.model or "?") .. ": " .. table.concat(parts, ", ")
end

--== Called by main.lua ========================================================

function instability.leave(player_id)
	lastReport[player_id] = nil
end

instability.events = {}

function instability.events.convoy_glitch(player_id, data)
	local report = util.decodeTable(data)
	if not report or not players.byId[player_id] or type(report.mine) ~= "table" then
		return
	end
	local now = util.now()
	if lastReport[player_id] and now - lastReport[player_id] < REPORT_EVERY then
		return
	end
	lastReport[player_id] = now
	local others = {}
	if type(report.others) == "table" then
		for index = 1, math.min(#report.others, 5) do
			table.insert(others, short(report.others[index]))
		end
	end
	local lines = {}
	for index = 1, math.min(#report.mine, 5) do
		table.insert(lines, describe(report.mine[index]))
	end
	util.log(
		string.format(
			"physics glitch at %s: %s | %d vehicle(s) in all, other players: %s, game speed: %s",
			players.name(player_id),
			table.concat(lines, "; "),
			number(report.total) or 0,
			#others > 0 and table.concat(others, ", ") or "none",
			tostring(number(report.simSpeed) or "unknown")
		)
	)
end

-- data: the vehicle's new position and rotation as JSON, possibly after "<playerId>-<vehicleId>:"
function instability.events.onVehicleReset(player_id, vehicle_id, data)
	local id = player_id .. "-" .. vehicle_id
	local state = vehicles.state(id)
	if not players.byId[player_id] or (state and state.traffic ~= false) then
		return -- traffic and parked cars are reset all the time (respawns); not-yet-reported cars too
	end
	local where = "unknown position"
	local json = type(data) == "string" and data:match("{.*}")
	local ok, reset = pcall(Util.JsonDecode, json or "")
	local position = ok and type(reset) == "table" and type(reset.pos) == "table" and reset.pos
	if position and number(position[1]) and number(position[2]) and number(position[3]) then
		where = string.format("%.0f %.0f %.0f", position[1], position[2], position[3])
	end
	util.log(players.name(player_id) .. ": vehicle " .. id .. " was reset (at " .. where .. ")")
end

return instability
