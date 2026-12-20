-- Career-Convoy :: bookings: money the server has a player's client book, exactly once (server)
--
-- Money lives in each player's save, so the server can't change it itself: it sends a booking
-- (an id, the amount in $, below 0 taken from the save, a label, and fields of its feature) to the
-- player of its profile, again every RESEND s while their career runs and at once when they are
-- back, until their client answers. The client books each id once (money.book on the client: it
-- keeps the ids in its career save), so a crash, a lost message or a server restart never books
-- twice or loses one. A booking the feature marks as refusable may be refused without the money.
-- Each feature keeps its open bookings in its own file next to its own state, so both are always
-- saved together (loans.lua, chips.lua): these are the steps they share. A feature's bookings are
-- a table id -> booking ({amount, label, ...its own fields}).

local util = require("careerConvoy.util")
local profiles = require("careerConvoy.profiles")

local bookings = {}

local RESEND = 10 -- s between sending an open booking again
local LABEL_MAX = 64

local counter = 0

-- Sends a booking to the player of `profile`, if they are here (again until answered).
local function send(profile, event, id, booking)
	local player_id = profiles.playerOf(profile)
	if not player_id then
		return
	end
	booking.sentAt = util.now()
	local message = { id = id }
	for key, value in pairs(booking) do
		if key ~= "sentAt" then
			message[key] = value
		end
	end
	util.send(player_id, event, message)
end

--- A new booking in `list`: {amount, label} and the feature's `fields`. Returns its id and the
--- booking; save the feature's file, then send it.
function bookings.add(list, amount, label, fields)
	counter = counter + 1
	-- unique across server restarts: the clients keep the ids they booked
	local id = string.format("%d-%d", os.time(), counter)
	local booking = { amount = amount, label = label }
	for key, value in pairs(fields or {}) do
		booking[key] = value
	end
	list[id] = booking
	return id, booking
end

--- Sends a booking now (right after add, once the feature's file is saved).
bookings.send = send

--- Every second, for a player whose career runs: the open bookings that are due go out again.
function bookings.resend(profile, event, list)
	local now = util.now()
	for id, booking in pairs(list) do
		if now - (booking.sentAt or -math.huge) >= RESEND then
			send(profile, event, id, booking)
		end
	end
end

--- The player left: their open bookings go out at once when they are back.
function bookings.sendWhenBack(list)
	for _, booking in pairs(list) do
		booking.sentAt = nil
	end
end

--- The answer of a client {id, ok}: the booking it answers, taken out of `list`, and whether it
--- was booked; nil if it is no open booking of this list.
function bookings.answer(list, data)
	local message = util.decodeTable(data)
	local id = message and message.id
	local booking = type(id) == "string" and list[id]
	if not booking then
		return nil
	end
	list[id] = nil
	return booking, message.ok == true
end

--- The bookings as they are written to the feature's file.
function bookings.stored(list)
	local stored = {}
	for id, booking in pairs(list) do
		stored[id] = {}
		for key, value in pairs(booking) do
			if key ~= "sentAt" then
				stored[id][key] = value
			end
		end
	end
	return stored
end

--- The bookings read from the feature's file: only whole amounts other than 0; the feature's own
--- fields are kept as they are (numbers, texts, true/false).
function bookings.loaded(stored, defaultLabel)
	local list = {}
	if type(stored) ~= "table" then
		return list
	end
	for id, booking in pairs(stored) do
		local amount = type(booking) == "table" and tonumber(booking.amount)
		if type(id) == "string" and amount and amount ~= 0 and amount == math.floor(amount) then
			local loaded = {}
			for key, value in pairs(booking) do
				local kind = type(value)
				if type(key) == "string" and (kind == "number" or kind == "string" or kind == "boolean") then
					loaded[key] = value
				end
			end
			loaded.amount = amount
			loaded.label = util.checkedText(booking.label, LABEL_MAX) or defaultLabel
			list[id] = loaded
		end
	end
	return list
end

return bookings
