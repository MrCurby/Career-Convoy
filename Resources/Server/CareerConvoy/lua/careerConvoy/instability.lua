-- Career-Convoy :: physics glitches and resets in the server log (server)
--
-- To find out why vehicles blow up ("Instability detected"), every client reports the glitches
-- that hit its own vehicles, with what happened just before (sc_glitch), and the server logs them
-- with the player's name. BeamMP resets a vehicle that blew up; that reset (onVehicleReset) is
-- logged too, with where the vehicle ended up, for every vehicle that is not traffic.
-- Only for the log: nothing is changed or sent back.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   sc_glitch  {mine = [{model, kind, speed, spawned, reset, coupled, near, nearOwner,
--                   nearHidden}], others, total, simSpeed}  own vehicles blew up

local U = require("careerConvoy.util")
local players = require("careerConvoy.players")
local vehicles = require("careerConvoy.vehicles")

local M = {}

local REPORT_EVERY = 1 -- s: at most one glitch report per player within this time
local lastReport = {} -- player id -> time of the last glitch report

local function short(value, length)
	return tostring(value):gsub("[%c]", " "):sub(1, length or 32)
end

local function number(value)
	local n = tonumber(value)
	return n and n == n and n > -math.huge and n < math.huge and n or nil
end

-- "pickup: player, speed 12 km/h, reset 0.4 s ago, near Ben 2.1 m (hidden)"
local function describe(c)
	if type(c) ~= "table" then
		return "?"
	end
	local parts = {}
	if c.kind then
		table.insert(parts, short(c.kind, 12))
	end
	if number(c.speed) then
		table.insert(parts, "speed " .. number(c.speed) .. " km/h")
	end
	for _, what in ipairs({ "spawned", "reset" }) do
		if number(c[what]) then
			table.insert(parts, what .. " " .. number(c[what]) .. " s ago")
		end
	end
	if c.coupled == true then
		table.insert(parts, "coupled")
	end
	if number(c.near) then
		table.insert(
			parts,
			"near "
				.. short(c.nearOwner or "unknown")
				.. " "
				.. number(c.near)
				.. " m"
				.. (c.nearHidden == true and " (hidden)" or "")
		)
	end
	return short(c.model or "?") .. ": " .. table.concat(parts, ", ")
end

--== Called by main.lua ========================================================

function M.leave(player_id)
	lastReport[player_id] = nil
end

M.events = {}

function M.events.sc_glitch(player_id, data)
	local report = U.decodeTable(data)
	if not report or not players.byId[player_id] or type(report.mine) ~= "table" then
		return
	end
	local t = U.now()
	if lastReport[player_id] and t - lastReport[player_id] < REPORT_EVERY then
		return
	end
	lastReport[player_id] = t
	local others = {}
	if type(report.others) == "table" then
		for i = 1, math.min(#report.others, 5) do
			table.insert(others, short(report.others[i]))
		end
	end
	local lines = {}
	for i = 1, math.min(#report.mine, 5) do
		table.insert(lines, describe(report.mine[i]))
	end
	U.log(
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

-- data: the vehicle's new position and rotation as JSON, possibly after "<pid>-<vid>:"
function M.events.onVehicleReset(player_id, vehicle_id, data)
	local id = player_id .. "-" .. vehicle_id
	local state = vehicles.state(id)
	if not players.byId[player_id] or (state and state.traffic ~= false) then
		return -- traffic and parked cars are reset all the time (respawns); not-yet-reported cars too
	end
	local where = "unknown position"
	local json = type(data) == "string" and data:match("{.*}")
	local ok, reset = pcall(Util.JsonDecode, json or "")
	local pos = ok and type(reset) == "table" and type(reset.pos) == "table" and reset.pos
	if pos and number(pos[1]) and number(pos[2]) and number(pos[3]) then
		where = string.format("%.0f %.0f %.0f", pos[1], pos[2], pos[3])
	end
	U.log(players.name(player_id) .. ": vehicle " .. id .. " was reset (at " .. where .. ")")
end

return M
