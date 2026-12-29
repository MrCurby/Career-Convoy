-- Career-Convoy :: shared helpers (server)
--
-- Logging, JSON, messages to players (send, chat, notify, dialog), the clock and the files in the
-- config folder.
--
-- MESSAGES  (in: from a client, out: to a client)
--   out  convoy_dialog  {title, body, warning}  a message as a dialog in the menu window

local util = {}

util.TAG = "[Career-Convoy] "
-- "dev" until main.lua sets the version it was packaged with
util.VERSION = "dev"
-- where the server keeps its files (settings, saves of jobs and money); the tests set their own
util.configDir = "Resources/Server/CareerConvoy/config"

local MAX_PAYLOAD = 16384 -- bytes; larger client messages are ignored

local clock = MP.CreateTimer()

-- Seconds since the server started.
function util.now()
	return clock:GetCurrent()
end

function util.log(message)
	print(util.TAG .. message)
end

function util.encode(value)
	return Util.JsonEncode(value)
end

-- A client message as a table, or nil if it is no JSON object or too large.
function util.decodeTable(data)
	if type(data) ~= "string" or #data == 0 or #data > MAX_PAYLOAD then
		return nil
	end
	local ok, value = pcall(Util.JsonDecode, data)
	if ok and type(value) == "table" then
		return value
	end
	return nil
end

function util.send(player_id, event, value)
	local data = type(value) == "string" and value or util.encode(value)
	MP.TriggerClientEvent(player_id, event, data)
end

function util.chat(player_id, message)
	MP.SendChatMessage(player_id, message)
end

-- Notification in the game (BeamMP notification). Also works when the chat isn't visible
-- in the career. Older servers without MP.SendNotification: chat.
function util.notify(player_id, message, icon)
	if type(MP.SendNotification) == "function" then
		local ok = pcall(MP.SendNotification, player_id, message, icon or "info")
		if ok then
			return
		end
	end
	util.chat(player_id, message)
end

-- Dialog with an OK button, for things the player must not miss. Shown by the
-- Career-Convoy menu window (convoy_dialog); plus a notification in case the window isn't
-- there right now (e.g. the career doesn't start). BeamMP's MP.ConfirmationDialog is
-- deliberately NOT used: in BeamNG 0.40 it led to the main menu instead of showing a dialog.
function util.dialog(player_id, title, body, warning)
	util.send(player_id, "convoy_dialog", { title = title, body = body, warning = warning == true })
	util.notify(
		player_id,
		title .. ": " .. tostring(body):gsub("%s+", " "):sub(1, 200),
		warning and "warning" or "info"
	)
end

-- A short word from a client (a job type, an id): letters, digits and _, at most 32; nil if it is none.
function util.checkedWord(value)
	if type(value) ~= "string" or #value > 32 or not value:match("^%a[%w_]*$") then
		return nil
	end
	return value
end

-- A text from a client, cut to `maxLength` characters; nil if there is none.
function util.checkedText(value, maxLength)
	if type(value) ~= "string" or value == "" then
		return nil
	end
	return value:sub(1, maxLength)
end

--- Moves an entry of a table to another key, unless there is one already. Returns true if it moved.
function util.moveKey(entries, from, to)
	if entries[from] == nil or entries[to] ~= nil then
		return false
	end
	entries[to], entries[from] = entries[from], nil
	return true
end

-- A number from a client between `low` and `high`, or `default` when it is none.
function util.checkedNumber(value, low, high, default)
	local number = tonumber(value)
	if not number or number ~= number then
		return default
	end
	return math.max(low, math.min(high, number))
end

-- An amount of money for the log: "$500", "-$500".
function util.dollars(amount)
	return (amount < 0 and "-$" or "$") .. string.format("%d", math.abs(amount))
end

function util.clampInt(value, low, high)
	local number = tonumber(value)
	if not number or number ~= number then
		return low
	end
	return math.floor(math.max(low, math.min(high, number)))
end

--== Files in the config folder ================================================

-- The path of a file in the config folder, e.g. "payouts.json".
function util.configFile(name)
	return util.configDir .. "/" .. name
end

-- The text of a file, or nil if there is none. Without the file, its finished copy from
-- writeJson (<file>.tmp) is read: on Windows the file is briefly missing while it is replaced.
function util.readFile(path)
	local file = io.open(path, "r") or io.open(path .. ".tmp", "r")
	if not file then
		return nil
	end
	local text = file:read("*a")
	file:close()
	return text
end

-- A JSON file of the config folder as a table, or nil if there is none. A broken file (no JSON, or
-- `isValid` says no) is not overwritten later: it is kept as <name>.broken, and the console says so
-- and what happens now (`whatNow`, e.g. "job levels start over").
function util.readJson(name, whatNow, isValid)
	local path = util.configFile(name)
	local text = util.readFile(path)
	if not text then
		return nil
	end
	local ok, value = pcall(Util.JsonDecode, text)
	if ok and type(value) == "table" and (not isValid or isValid(value)) then
		return value
	end
	local file = io.open(path .. ".broken", "w")
	if file then
		file:write(text)
		file:close()
	end
	util.log(name .. " is not valid JSON – saved as " .. name .. ".broken, " .. whatNow)
	return nil
end

-- Writes `value` as readable JSON to a file in the config folder. Returns true if it worked.
-- The text goes to <file>.tmp first and only replaces the file once it is written completely,
-- so a crash or a full disk while saving leaves the old file as it was.
function util.writeJson(name, value)
	if FS and FS.CreateDirectory and not FS.Exists(util.configDir) then
		FS.CreateDirectory(util.configDir)
	end
	local path = util.configFile(name)
	local text = util.encode(value)
	if Util.JsonPrettify then
		text = Util.JsonPrettify(text)
	end
	local tempPath = path .. ".tmp"
	local file = io.open(tempPath, "w")
	if not file then
		util.log("Could not write " .. path)
		return false
	end
	local written = file:write(text) and file:flush()
	local closed = file:close()
	if not written or not closed then
		os.remove(tempPath)
		util.log("Could not write " .. path .. " (disk full?), the old file stays")
		return false
	end
	-- on Windows a rename doesn't replace a file that is there: remove it first
	if not os.rename(tempPath, path) and not (os.remove(path) and os.rename(tempPath, path)) then
		util.log("Could not replace " .. path .. ", the new data is in " .. tempPath)
		return false
	end
	return true
end

return util
