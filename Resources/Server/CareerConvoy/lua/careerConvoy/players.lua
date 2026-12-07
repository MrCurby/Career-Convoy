-- Career-Convoy :: who is on the server, and the player list for the Players tab (server)
--
-- Every client reports its status (sc_status); the server sends the list to everyone
-- (sc_players) on join, career start, status change and leave.

local U = require("careerConvoy.util")

local M = {}

-- player_id -> {name, counted (has received settings), careerActive, startFailed,
--               account (BeamMP ID or nil), guest, profile, status, jobTypes, lastPaymentAt,
--               lastTimeControl, lastSetting}
local players = {}
M.byId = players

local STATUS = { driving = true, walking = true, mission = true, loading = true }

function M.isConnected(player_id)
	return players[player_id] ~= nil and MP.IsPlayerConnected(player_id)
end

function M.name(player_id)
	local entry = players[player_id]
	return (entry and entry.name) or MP.GetPlayerName(player_id) or ("#" .. tostring(player_id))
end

-- Players who have already received settings, sorted by ID.
function M.counted()
	local ids = {}
	for id, entry in pairs(players) do
		if entry.counted then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	return ids
end

-- Players who are here and whose career runs, sorted by ID.
function M.playing()
	local ids = {}
	for id, entry in pairs(players) do
		if entry.careerActive and MP.IsPlayerConnected(id) then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	return ids
end

-- A note to everyone whose career runs.
function M.notifyAll(msg, icon)
	for _, id in ipairs(M.playing()) do
		U.notify(id, msg, icon)
	end
end

-- A player by name (or the start of it) or ID; nil and why not if there is none or several.
function M.find(query)
	query = tostring(query or ""):lower()
	if query == "" then
		return nil, "No player name given."
	end
	local asId = tonumber(query)
	if asId and players[asId] then
		return asId
	end
	local exact, partial = nil, {}
	for id in pairs(players) do
		local name = M.name(id):lower()
		if name == query then
			exact = id
		end
		if name:sub(1, #query) == query then
			table.insert(partial, id)
		end
	end
	if exact then
		return exact
	end
	if #partial == 1 then
		return partial[1]
	end
	if #partial > 1 then
		return nil, 'Several players match "' .. query .. '".'
	end
	return nil, 'No player "' .. query .. '" found.'
end

function M.sendList()
	local list = {}
	for id, entry in pairs(players) do
		if entry.counted then
			table.insert(list, {
				id = id,
				name = M.name(id),
				status = entry.careerActive and (entry.status or "driving") or "loading",
			})
		end
	end
	table.sort(list, function(a, b)
		return a.id < b.id
	end)
	local data = U.encode({ players = list })
	for id, entry in pairs(players) do
		if entry.counted and MP.IsPlayerConnected(id) then
			MP.TriggerClientEvent(id, "sc_players", data)
		end
	end
end

M.events = {}

function M.events.sc_status(player_id, data)
	local entry = players[player_id]
	local msg = U.decodeTable(data)
	if not entry or not msg or not STATUS[msg.status] then
		return
	end
	if entry.status == msg.status then
		return
	end
	entry.status = msg.status
	M.sendList()
end

return M
