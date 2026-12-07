-- Career-Convoy :: traffic share per player, BeamMP's car limit, traffic lights (server)
--
-- Every player spawns their own traffic, and BeamMP shows it to everyone. So it doesn't get
-- too crowded with many players, there is a limit for the whole server
-- (server.roadTrafficTotal / parkedTrafficTotal). Up to the limit everyone gets the full
-- amount (client.roadTraffic / parkedTraffic); above it the limit is split evenly;
-- leftover cars go to the lowest player IDs. When the number of players changes, everyone
-- gets their new share immediately (sc_traffic).
--
-- On top of that, every share fits BeamMP's car limit (MaxCars in ServerConfig.toml, per
-- player). BeamMP refuses a player's car once they have that many (their first unicycle doesn't
-- count) and deletes it on their PC at once: a refused traffic car is gone from the game's
-- traffic, a refused car from the garage simply vanishes. Traffic counts as the player's cars,
-- all of the pool spawned at the career start (driving and parked share, plus the hidden reserve
-- for each), also the hidden part. So the pool stays OWN_CARS below the limit, which keeps room
-- for the player's own cars (the car they drive, more out of the garage, trailers, job and
-- mission vehicles). The visible traffic comes first; the reserve gets what is left.
--
-- Traffic lights: sc_signalTick sends everyone the same cycle every 10 s (server.trafficSignalSync).
--
-- MESSAGES  (in: from a client, out: to a client)
--   out  sc_traffic  {road, parked, reserve}  new traffic share when the number of players changes
--                    (the first share comes with the settings, see settings.lua)
--   out  sc_signals  traffic light cycle (seconds; timer sc_signalTick)

local U = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")

local M = {}

local OWN_CARS = 10 -- cars per player kept free from traffic under BeamMP's car limit
local REFUSED_NOTE_EVERY = 30 -- s: a player hears that a car was refused at most this often

local sharesSent = {} -- player_id -> {road, parked} traffic share sent last
local refusedNoted = {} -- player id -> time of the last note
local carLimitNote = nil -- the last log line about the car limit

-- BeamMP's car limit per player (MaxCars), or nil if this server can't tell.
local function maxCars()
	if type(MP.Get) ~= "function" or type(MP.Settings) ~= "table" or MP.Settings.MaxCars == nil then
		return nil
	end
	local ok, n = pcall(MP.Get, MP.Settings.MaxCars)
	if not ok or type(n) ~= "number" or n ~= n or n < 1 then
		return nil
	end
	return math.floor(n)
end

-- Driving, parked and reserve traffic of one player, fitted under the car limit. The fourth
-- value is true if the visible traffic had to shrink.
local function fitToCarLimit(road, parked, reserve)
	local limit = maxCars()
	if not limit then
		return road, parked, reserve, false
	end
	local room = math.max(0, limit - OWN_CARS)
	local shrunk = false
	if road + parked > room then
		-- both kinds shrink by the same factor
		local fitRoad = math.floor(room * road / (road + parked))
		road, parked, shrunk = fitRoad, room - fitRoad, true
	end
	-- the pool has the reserve twice (driving and parked)
	reserve = math.min(reserve, math.floor((room - road - parked) / 2))
	return road, parked, reserve, shrunk
end

-- A player's share: perPlayer each, until all together exceed `total`.
local function shareOf(perPlayer, total, ids, player_id)
	perPlayer = U.clampInt(perPlayer, 0, 50)
	total = U.clampInt(total, 0, 400)
	local n = #ids
	if total == 0 or n == 0 or perPlayer * n <= total then
		return perPlayer
	end
	local each = math.floor(total / n)
	local spare = total - each * n
	for i, id in ipairs(ids) do
		if id == player_id then
			return math.min(perPlayer, each + (i <= spare and 1 or 0))
		end
	end
	return math.min(perPlayer, each)
end

-- {road, parked, reserve} for this player, and true if the car limit made it smaller.
function M.shareFor(player_id)
	local ids = players.counted()
	local road, parked, reserve, limited = fitToCarLimit(
		shareOf(config.client.roadTraffic, config.server.roadTrafficTotal, ids, player_id),
		shareOf(config.client.parkedTraffic, config.server.parkedTrafficTotal, ids, player_id),
		U.clampInt(config.client.trafficReserve, 0, 50)
	)
	return { road = road, parked = parked, reserve = reserve }, limited
end

-- The player got this share with their settings (sc_config / sc_configUpdate).
function M.shareSent(player_id, share)
	sharesSent[player_id] = share
end

-- One log line whenever the car limit starts or stops making the traffic smaller than set.
function M.checkCarLimit()
	local limit = maxCars()
	local road = U.clampInt(config.client.roadTraffic, 0, 50)
	local parked = U.clampInt(config.client.parkedTraffic, 0, 50)
	local reserve = U.clampInt(config.client.trafficReserve, 0, 50)
	local fitRoad, fitParked, fitReserve = fitToCarLimit(road, parked, reserve)
	local note
	if not limit then
		note = "car limit: unknown on this server version, traffic is not checked against MaxCars"
	elseif fitRoad + fitParked + 2 * fitReserve < road + parked + 2 * reserve then
		note = string.format(
			"car limit: MaxCars = %d leaves room for %d traffic cars per player, so traffic is reduced "
				.. "to %d driving + %d parked (reserve %d). For the full amount set MaxCars to at least %d.",
			limit,
			math.max(0, limit - OWN_CARS),
			fitRoad,
			fitParked,
			fitReserve,
			road + parked + 2 * reserve + OWN_CARS
		)
	else
		note = string.format("car limit: MaxCars = %d, traffic fits", limit)
	end
	if note ~= carLimitNote then
		carLimitNote = note
		U.log(note)
	end
end

-- Sends every player with a running career their new share if it changed.
function M.updateShares()
	M.checkCarLimit()
	for _, id in ipairs(players.counted()) do
		local share = M.shareFor(id)
		local last = sharesSent[id]
		if players.isConnected(id) and last and (last.road ~= share.road or last.parked ~= share.parked) then
			sharesSent[id] = share
			U.send(id, "sc_traffic", share)
		end
	end
end

--== Called by main.lua ========================================================

-- At start: one log line about the car limit.
function M.load()
	M.checkCarLimit()
end

function M.leave(player_id)
	sharesSent[player_id] = nil
	refusedNoted[player_id] = nil
end

-- event -> every so many seconds
M.timers = { sc_signalTick = 10 } -- the traffic light cycle

M.events = {}

-- BeamMP refused a car (car limit, or another plugin cancelled it) and deleted it on the
-- player's PC. Logged every time; the player hears about it at most every REFUSED_NOTE_EVERY s.
function M.events.postVehicleSpawn(confirmed, player_id, vehicle_id, data)
	if confirmed ~= false or not players.byId[player_id] then
		return
	end
	local model = type(data) == "string" and data:match('"jbm"%s*:%s*"([%w_%-]+)"') or "?"
	local count = 0
	local ok, list = pcall(MP.GetPlayerVehicles, player_id)
	if ok and type(list) == "table" then
		for _ in pairs(list) do
			count = count + 1
		end
	end
	local limit = maxCars()
	local atLimit = limit ~= nil and count >= limit
	U.log(
		string.format(
			"%s: the server refused a car (%s, %s)",
			players.name(player_id),
			model,
			atLimit and ("car limit: " .. count .. " of MaxCars " .. limit)
				or ("has " .. count .. " cars; refused by another plugin?")
		)
	)
	local t = U.now()
	if atLimit and (not refusedNoted[player_id] or t - refusedNoted[player_id] >= REFUSED_NOTE_EVERY) then
		refusedNoted[player_id] = t
		U.notify(player_id, "Server car limit reached", "warning")
	end
end

-- every 10 s: the traffic light cycle for everyone
function M.events.sc_signalTick()
	if not config.server.trafficSignalSync then
		return
	end
	local data = tostring(U.now())
	for _, id in ipairs(players.playing()) do
		MP.TriggerClientEvent(id, "sc_signals", data)
	end
end

return M
