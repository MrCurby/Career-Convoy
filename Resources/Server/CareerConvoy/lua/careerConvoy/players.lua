-- Career-Convoy :: who is on the server, and the player list for the Players tab (server)
--
-- players.byId holds everyone who is connected (join.lua adds them; when they leave, players.leave
-- removes them, after every other module has forgotten them). Every client reports its status; the server sends the list to everyone on join,
-- career start, status change and leave.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_status   {status = driving|walking|mission|loading}
--   out  convoy_players  {players = [{id, name, status}]}  (Players tab, name tags)

local util = require("careerConvoy.util")

local players = {}

-- player_id -> {name, joined (has received settings), careerActive, startFailed,
--               account (BeamMP ID or nil), guest, username, profile (once the career runs), status, jobTypes, lastPaymentAt,
--               lastTimeControl, lastSetting}
local byId = {}
players.byId = byId

local STATUS = { driving = true, walking = true, mission = true, loading = true }

function players.isConnected(player_id)
	return byId[player_id] ~= nil and MP.IsPlayerConnected(player_id)
end

function players.name(player_id)
	local entry = byId[player_id]
	return (entry and entry.name) or MP.GetPlayerName(player_id) or ("#" .. tostring(player_id))
end

-- Players who have already received settings, sorted by ID.
function players.joined()
	local ids = {}
	for id, entry in pairs(byId) do
		if entry.joined then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	return ids
end

-- Players who are here and whose career runs, sorted by ID.
function players.playing()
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
function players.readFromPlaying(player_id, data)
	local entry = byId[player_id]
	local message = util.decodeTable(data)
	if not entry or not entry.careerActive or not message then
		return nil
	end
	return entry, message
end

-- value: a text, or a table that is sent as JSON.
local function encoded(value)
	return type(value) == "string" and value or util.encode(value)
end

-- To everyone whose career runs.
function players.sendToPlaying(event, value)
	local data = encoded(value)
	for _, id in ipairs(players.playing()) do
		MP.TriggerClientEvent(id, event, data)
	end
end

-- To everyone who is connected.
function players.sendToConnected(event, value)
	players.sendToOthers(nil, event, value)
end

-- To everyone who is connected except player_id (usually the sender).
function players.sendToOthers(player_id, event, value)
	local data = encoded(value)
	for id in pairs(byId) do
		if id ~= player_id and MP.IsPlayerConnected(id) then
			MP.TriggerClientEvent(id, event, data)
		end
	end
end

-- A note to everyone whose career runs.
function players.notifyAll(message, icon)
	for _, id in ipairs(players.playing()) do
		util.notify(id, message, icon)
	end
end

-- A player by name (or the start of it) or ID; nil and why not if there is none or several.
function players.find(query)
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
		local name = players.name(id):lower()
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

function players.sendList()
	local list = {}
	for id, entry in pairs(byId) do
		if entry.joined then
			table.insert(list, {
				id = id,
				name = players.name(id),
				status = entry.careerActive and (entry.status or "driving") or "loading",
			})
		end
	end
	table.sort(list, function(left, right)
		return left.id < right.id
	end)
	local data = util.encode({ players = list })
	for id, entry in pairs(byId) do
		if entry.joined and MP.IsPlayerConnected(id) then
			MP.TriggerClientEvent(id, "convoy_players", data)
		end
	end
end

--== Called by main.lua ========================================================

-- Off the list; the others get the new list.
function players.leave(player_id)
	byId[player_id] = nil
	players.sendList()
end

players.consoleCommands = {
	{
		name = "players",
		help = { { "convoy players", "players and career status" } },
		run = function()
			local lines = {}
			for id, entry in pairs(byId) do
				table.insert(
					lines,
					string.format("%d %s career=%s", id, players.name(id), tostring(entry.careerActive))
				)
			end
			return #lines > 0 and table.concat(lines, "\n") or "No players"
		end,
	},
}

players.chatCommands = {
	{
		name = "players",
		syntax = "/players",
		what = "player list",
		run = function(player_id)
			local parts = {}
			for id, entry in pairs(byId) do
				table.insert(parts, players.name(id) .. (entry.careerActive and "" or " (loading)"))
			end
			util.chat(player_id, "Players: " .. table.concat(parts, ", "))
		end,
	},
}

players.events = {}

function players.events.convoy_status(player_id, data)
	local entry = byId[player_id]
	local message = util.decodeTable(data)
	if not entry or not message or not STATUS[message.status] then
		return
	end
	if entry.status == message.status then
		return
	end
	entry.status = message.status
	players.sendList()
end

return players
