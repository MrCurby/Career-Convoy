-- Minimal JSON encoder/decoder for the tests (replaces Util.JsonEncode / jsonEncode).
local json = {}

local function isArray(list)
	local count = 0
	for key in pairs(list) do
		if type(key) ~= "number" then
			return false
		end
		count = count + 1
	end
	return count > 0 and count == #list
end

local function quoted(text)
	return '"'
		.. text:gsub('[%c"\\]', function(character)
			return string.format("\\u%04x", character:byte())
		end)
		.. '"'
end

function json.encode(value)
	local valueType = type(value)
	if valueType == "nil" then
		return "null"
	end
	if valueType == "boolean" then
		return tostring(value)
	end
	if valueType == "number" then
		if value == math.floor(value) and math.abs(value) < 2 ^ 53 then
			return string.format("%d", value)
		end
		return string.format("%.14g", value)
	end
	if valueType == "string" then
		return quoted(value)
	end
	if valueType == "table" then
		local out = {}
		if isArray(value) then
			for _, item in ipairs(value) do
				table.insert(out, json.encode(item))
			end
			return "[" .. table.concat(out, ",") .. "]"
		end
		for key, item in pairs(value) do
			table.insert(out, quoted(tostring(key)) .. ":" .. json.encode(item))
		end
		return "{" .. table.concat(out, ",") .. "}"
	end
	error("cannot " .. valueType .. " encode")
end

function json.decode(text)
	local position = 1
	local function skipSpace()
		position = text:find("[^ \t\r\n]", position) or #text + 1
	end
	local readValue
	local function readString()
		local out = {}
		position = position + 1
		while true do
			local character = text:sub(position, position)
			if character == "" then
				error("end inside a string")
			end
			if character == '"' then
				position = position + 1
				break
			end
			if character == "\\" then
				local escaped = text:sub(position + 1, position + 1)
				if escaped == "u" then
					local code = tonumber(text:sub(position + 2, position + 5), 16)
					table.insert(out, utf8 and utf8.char(code) or string.char(code % 256))
					position = position + 6
				else
					local escapes = { n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" }
					table.insert(out, escapes[escaped] or escaped)
					position = position + 2
				end
			else
				table.insert(out, character)
				position = position + 1
			end
		end
		return table.concat(out)
	end
	readValue = function()
		skipSpace()
		local character = text:sub(position, position)
		if character == "{" then
			local object = {}
			position = position + 1
			skipSpace()
			if text:sub(position, position) == "}" then
				position = position + 1
				return object
			end
			while true do
				skipSpace()
				local key = readString()
				skipSpace()
				assert(text:sub(position, position) == ":", "':' expected")
				position = position + 1
				object[key] = readValue()
				skipSpace()
				local separator = text:sub(position, position)
				position = position + 1
				if separator == "}" then
					return object
				end
				assert(separator == ",", "',' expected")
			end
		elseif character == "[" then
			local array = {}
			position = position + 1
			skipSpace()
			if text:sub(position, position) == "]" then
				position = position + 1
				return array
			end
			while true do
				table.insert(array, readValue())
				skipSpace()
				local separator = text:sub(position, position)
				position = position + 1
				if separator == "]" then
					return array
				end
				assert(separator == ",", "',' expected")
			end
		elseif character == '"' then
			return readString()
		elseif text:sub(position, position + 3) == "true" then
			position = position + 4
			return true
		elseif text:sub(position, position + 4) == "false" then
			position = position + 5
			return false
		elseif text:sub(position, position + 3) == "null" then
			position = position + 4
			return nil
		end
		local number = text:match("^-?%d+%.?%d*[eE]?[-+]?%d*", position)
		if not number or number == "" then
			error("invalid JSON at " .. position)
		end
		position = position + #number
		return tonumber(number)
	end
	local result = readValue()
	skipSpace()
	if position <= #text then
		error("data after the end")
	end
	return result
end

return json
