-- Career-Convoy :: who is on the server, and the player list for the Players tab (server)
--
-- players.byId holds everyone who is connected (join.lua adds them; when they leave, M.leave
-- removes them, after every other module has forgotten them). Every client reports its status; the server sends the list to everyone on join,
-- career start, status change and leave.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   sc_status   {status = driving|walking|mission|loading}
--   out  sc_players  {players = [{id, name, status}]}  (Players tab, name tags)

local U = require("careerConvoy.util")

local M = {}

-- player_id -> {name, counted (has received settings), careerActive, startFailed,
--               account (BeamMP ID or nil), guest, profile, status, jobTypes, lastPaymentAt,
--               lastTimeControl, lastSetting}
local byId = {}
M.byId = byId

local STATUS = { driving = true, walking = true, mission = true, loading = true }

function M.isConnected(player_id)
	return byId[player_id] ~= nil and MP.IsPlayerConnected(player_id)
end

function M.name(player_id)
	local entry = byId[player_id]
	return (entry and entry.name) or MP.GetPlayerName(player_id) or ("#" .. tostring(player_id))
end

-- Players who have already received settings, sorted by ID.
function M.counted()
	local ids = {}
	for id, entry in pairs(byId) do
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
	for id, entry in pairs(byId) do
		if entry.careerActive and MP.IsPlayerConnected(id) then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	return ids
end

-- Reads the message of a player whose career runs: their entry and the message as a table; nil if
-- their career doesn't run or the message is no table.
function M.readFromPlaying(player_id, data)
	local entry = byId[player_id]
	local msg = U.decodeTable(data)
	if not entry or not entry.careerActive or not msg then
		return nil
	end
	return entry, msg
end

-- value: a text, or a table that is sent as JSON.
local function encoded(value)
	return type(value) == "string" and value or U.encode(value)
end

-- To everyone whose career runs.
function M.sendToPlaying(event, value)
	local data = encoded(value)
	for _, id in ipairs(M.playing()) do
		MP.TriggerClientEvent(id, event, data)
	end
end

-- To everyone who is connected.
function M.sendToConnected(event, value)
	M.sendToOthers(nil, event, value)
end

-- To everyone who is connected except player_id (usually the sender).
function M.sendToOthers(player_id, event, value)
	local data = encoded(value)
	for id in pairs(byId) do
		if id ~= player_id and MP.IsPlayerConnected(id) then
			MP.TriggerClientEvent(id, event, data)
		end
	end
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
	if asId and byId[asId] then
		return asId
	end
	local exact, partial = nil, {}
	for id in pairs(byId) do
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
	for id, entry in pairs(byId) do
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
	for id, entry in pairs(byId) do
		if entry.counted and MP.IsPlayerConnected(id) then
			MP.TriggerClientEvent(id, "sc_players", data)
		end
	end
end

--== Called by main.lua ========================================================

-- Off the list; the others get the new list.
function M.leave(player_id)
	byId[player_id] = nil
	M.sendList()
end

M.consoleCommands = {
	{
		name = "players",
		help = { { "sc players", "players and career status" } },
		run = function()
			local lines = {}
			for id, entry in pairs(byId) do
				table.insert(lines, string.format("%d %s career=%s", id, M.name(id), tostring(entry.careerActive)))
			end
			return #lines > 0 and table.concat(lines, "\n") or "No players"
		end,
	},
}

M.chatCommands = {
	{
		name = "players",
		syntax = "/players",
		what = "player list",
		run = function(player_id)
			local parts = {}
			for id, entry in pairs(byId) do
				table.insert(parts, M.name(id) .. (entry.careerActive and "" or " (loading)"))
			end
			U.chat(player_id, "Players: " .. table.concat(parts, ", "))
		end,
	},
}

M.events = {}

function M.events.sc_status(player_id, data)
	local entry = byId[player_id]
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
