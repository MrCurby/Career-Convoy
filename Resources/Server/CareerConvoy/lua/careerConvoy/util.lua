-- Career-Convoy :: shared helpers (server)
--
-- Logging, JSON, messages to players (send, chat, notify, dialog), the clock and the files in the
-- config folder.
--
-- MESSAGES  (in: from a client, out: to a client)
--   out  sc_dialog  {title, body, warning}  a message as a dialog in the menu window

local M = {}

M.TAG = "[Career-Convoy] "
-- "dev" until main.lua sets the version it was packaged with
M.VERSION = "dev"
-- where the server keeps its files (settings, saves of jobs and money); the tests set their own
M.configDir = "Resources/Server/CareerConvoy/config"

local MAX_PAYLOAD = 16384 -- bytes; larger client messages are ignored

local clock = MP.CreateTimer()

-- Seconds since the server started.
function M.now()
	return clock:GetCurrent()
end

function M.log(msg)
	print(M.TAG .. msg)
end

function M.encode(value)
	return Util.JsonEncode(value)
end

-- A client message as a table, or nil if it is no JSON object or too large.
function M.decodeTable(data)
	if type(data) ~= "string" or #data == 0 or #data > MAX_PAYLOAD then
		return nil
	end
	local ok, value = pcall(Util.JsonDecode, data)
	if ok and type(value) == "table" then
		return value
	end
	return nil
end

function M.send(player_id, event, value)
	local data = type(value) == "string" and value or M.encode(value)
	MP.TriggerClientEvent(player_id, event, data)
end

function M.chat(player_id, msg)
	MP.SendChatMessage(player_id, msg)
end

-- Notification in the game (BeamMP notification). Also works when the chat isn't visible
-- in the career. Older servers without MP.SendNotification: chat.
function M.notify(player_id, msg, icon)
	if type(MP.SendNotification) == "function" then
		local ok = pcall(MP.SendNotification, player_id, msg, icon or "info")
		if ok then
			return
		end
	end
	M.chat(player_id, msg)
end

-- Dialog with an OK button, for things the player must not miss. Shown by the
-- Career-Convoy menu window (sc_dialog); plus a notification in case the window isn't
-- there right now (e.g. the career doesn't start). BeamMP's MP.ConfirmationDialog is
-- deliberately NOT used: in BeamNG 0.40 it led to the main menu instead of showing a dialog.
function M.dialog(player_id, title, body, warning)
	M.send(player_id, "sc_dialog", { title = title, body = body, warning = warning == true })
	M.notify(player_id, title .. ": " .. tostring(body):gsub("%s+", " "):sub(1, 200), warning and "warning" or "info")
end

-- A short word from a client (a job type, an id): letters, digits and _, at most 32; nil if it is none.
function M.word(v)
	if type(v) ~= "string" or #v > 32 or not v:match("^%a[%w_]*$") then
		return nil
	end
	return v
end

-- A text from a client, cut to `max` characters; nil if there is none.
function M.text(v, max)
	if type(v) ~= "string" or v == "" then
		return nil
	end
	return v:sub(1, max)
end

function M.clampInt(value, low, high)
	local n = tonumber(value)
	if not n or n ~= n then
		return low
	end
	return math.floor(math.max(low, math.min(high, n)))
end

--== Files in the config folder ================================================

-- The path of a file in the config folder, e.g. "payouts.json".
function M.configFile(name)
	return M.configDir .. "/" .. name
end

-- The text of a file, or nil if there is none. Without the file, its finished copy from
-- writeJson (<file>.tmp) is read: on Windows the file is briefly missing while it is replaced.
function M.readFile(path)
	local f = io.open(path, "r") or io.open(path .. ".tmp", "r")
	if not f then
		return nil
	end
	local text = f:read("*a")
	f:close()
	return text
end

-- A JSON file of the config folder as a table, or nil if there is none. A broken file (no JSON, or
-- `isValid` says no) is not overwritten later: it is kept as <name>.broken, and the console says so
-- and what happens now (`whatNow`, e.g. "job levels start over").
function M.readJson(name, whatNow, isValid)
	local path = M.configFile(name)
	local text = M.readFile(path)
	if not text then
		return nil
	end
	local ok, value = pcall(Util.JsonDecode, text)
	if ok and type(value) == "table" and (not isValid or isValid(value)) then
		return value
	end
	local f = io.open(path .. ".broken", "w")
	if f then
		f:write(text)
		f:close()
	end
	M.log(name .. " is not valid JSON – saved as " .. name .. ".broken, " .. whatNow)
	return nil
end

-- Writes `value` as readable JSON to a file in the config folder. Returns true if it worked.
-- The text goes to <file>.tmp first and only replaces the file once it is written completely,
-- so a crash or a full disk while saving leaves the old file as it was.
function M.writeJson(name, value)
	if FS and FS.CreateDirectory and not FS.Exists(M.configDir) then
		FS.CreateDirectory(M.configDir)
	end
	local path = M.configFile(name)
	local text = M.encode(value)
	if Util.JsonPrettify then
		text = Util.JsonPrettify(text)
	end
	local tmp = path .. ".tmp"
	local f = io.open(tmp, "w")
	if not f then
		M.log("Could not write " .. path)
		return false
	end
	local written = f:write(text) and f:flush()
	local closed = f:close()
	if not written or not closed then
		os.remove(tmp)
		M.log("Could not write " .. path .. " (disk full?), the old file stays")
		return false
	end
	-- on Windows a rename doesn't replace a file that is there: remove it first
	if not os.rename(tmp, path) and not (os.remove(path) and os.rename(tmp, path)) then
		M.log("Could not replace " .. path .. ", the new data is in " .. tmp)
		return false
	end
	return true
end

return M
