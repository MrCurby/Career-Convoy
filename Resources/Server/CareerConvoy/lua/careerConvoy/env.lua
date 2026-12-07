-- Career-Convoy :: the same time of day for everyone (server)
--
-- The client side (env.lua there) also locks the environment in the pause menu; the server only
-- runs the clock.
-- The server runs the clock: state.hour was valid at time state.at. Day and night run at their
-- own speed (game hours per real second); the clock is computed ahead piece by piece up to the
-- next boundary (day start / night start). Players sync every 30 s (sc_timeTick) and switch to
-- the other speed themselves when day/night changes.
-- Real time (server.realtimeSync): the clock is the server's local time instead.
--
-- MESSAGES  (in: from a client, out: to a client)
--   out  sc_time         {hour, play, dayLength, dayLengthDay, dayLengthNight, dayStart, nightStart,
--                        dayMinutes, nightMinutes, canControl, paused, realtime}  on career start,
--                        on changes and every 30 s (timer sc_timeTick)
--   in   sc_timeControl  {action = "set", hour} | {action = "lengths", dayMinutes, nightMinutes}
--                        | {action = "pause", paused} | {action = "realtime", on}  from the menu

local U = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")

local M = {}

local REAL_DAY_SECONDS = 24 * 60 * 60
local CONTROL_COOLDOWN = 1 -- s between two changes from the menu by one player
local LENGTH_MIN, LENGTH_MAX = 1, 600

-- server.* settings of the clock: pin the current time before they change (settings.lua)
M.KEYS = {
	dayMinutes = true,
	nightMinutes = true,
	dayStartHour = true,
	nightStartHour = true,
	timePaused = true,
	realtimeSync = true,
}

local state = nil -- {hour, at}

--== Real time: the server clock in a time zone ================================

-- Time zones for server.realtimeZone: hours from UTC in winter, and the summer time rule.
-- Lua has no time zone database, so the rules are computed here (in UTC):
--   eu  last Sunday of March 01:00 UTC to last Sunday of October 01:00 UTC
--   us  second Sunday of March 2:00 to first Sunday of November 2:00 (local time)
--   au  first Sunday of October 2:00 to first Sunday of April 3:00 (local time, southern half)
local ZONES = {
	["UTC"] = { 0 },
	["Europe/London"] = { 0, "eu" },
	["Europe/Dublin"] = { 0, "eu" },
	["Europe/Lisbon"] = { 0, "eu" },
	["Europe/Berlin"] = { 1, "eu" },
	["Europe/Vienna"] = { 1, "eu" },
	["Europe/Zurich"] = { 1, "eu" },
	["Europe/Paris"] = { 1, "eu" },
	["Europe/Brussels"] = { 1, "eu" },
	["Europe/Amsterdam"] = { 1, "eu" },
	["Europe/Luxembourg"] = { 1, "eu" },
	["Europe/Madrid"] = { 1, "eu" },
	["Europe/Rome"] = { 1, "eu" },
	["Europe/Copenhagen"] = { 1, "eu" },
	["Europe/Oslo"] = { 1, "eu" },
	["Europe/Stockholm"] = { 1, "eu" },
	["Europe/Warsaw"] = { 1, "eu" },
	["Europe/Prague"] = { 1, "eu" },
	["Europe/Budapest"] = { 1, "eu" },
	["Europe/Helsinki"] = { 2, "eu" },
	["Europe/Athens"] = { 2, "eu" },
	["Europe/Bucharest"] = { 2, "eu" },
	["Europe/Kyiv"] = { 2, "eu" },
	["Europe/Istanbul"] = { 3 },
	["Europe/Moscow"] = { 3 },
	["America/New_York"] = { -5, "us" },
	["America/Toronto"] = { -5, "us" },
	["America/Chicago"] = { -6, "us" },
	["America/Denver"] = { -7, "us" },
	["America/Phoenix"] = { -7 },
	["America/Los_Angeles"] = { -8, "us" },
	["America/Vancouver"] = { -8, "us" },
	["America/Anchorage"] = { -9, "us" },
	["Pacific/Honolulu"] = { -10 },
	["America/Sao_Paulo"] = { -3 },
	["Asia/Dubai"] = { 4 },
	["Asia/Kolkata"] = { 5.5 },
	["Asia/Shanghai"] = { 8 },
	["Asia/Singapore"] = { 8 },
	["Asia/Tokyo"] = { 9 },
	["Australia/Brisbane"] = { 10 },
	["Australia/Sydney"] = { 10, "au" },
	["Australia/Melbourne"] = { 10, "au" },
	["Pacific/Auckland"] = { 12 },
}

-- Days since 1970-01-01 for a date (any year, no time zone involved).
local function daysFromCivil(y, m, d)
	if m <= 2 then
		y = y - 1
	end
	local era = (y >= 0 and y or y - 399) // 400
	local yoe = y - era * 400
	local doy = (153 * (m > 2 and m - 3 or m + 9) + 2) // 5 + d - 1
	local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
	return era * 146097 + doe - 719468
end

-- Day of the month of the n-th Sunday (n = -1: the last one).
local function sunday(y, m, n)
	if n > 0 then
		local weekday = (daysFromCivil(y, m, 1) + 4) % 7 -- 0 = Sunday
		return 1 + (7 - weekday) % 7 + 7 * (n - 1)
	end
	local last = daysFromCivil(m == 12 and y + 1 or y, m == 12 and 1 or m + 1, 1) - daysFromCivil(y, m, 1)
	return last - (daysFromCivil(y, m, last) + 4) % 7
end

-- UTC seconds of a day at `hour` UTC.
local function utcAt(y, m, d, hour)
	return daysFromCivil(y, m, d) * 86400 + hour * 3600
end

-- Is summer time on at UTC second `t` for a zone with `offset` hours and `rule`?
local function summerTime(t, offset, rule)
	local y = os.date("!*t", t).year
	if rule == "eu" then
		return t >= utcAt(y, 3, sunday(y, 3, -1), 1) and t < utcAt(y, 10, sunday(y, 10, -1), 1)
	elseif rule == "us" then
		return t >= utcAt(y, 3, sunday(y, 3, 2), 2 - offset) and t < utcAt(y, 11, sunday(y, 11, 1), 2 - offset - 1)
	elseif rule == "au" then
		return t >= utcAt(y, 10, sunday(y, 10, 1), 2 - offset) or t < utcAt(y, 4, sunday(y, 4, 1), 3 - offset - 1)
	end
	return false
end

-- {offset, rule} for server.realtimeZone; nil = the server's own local time.
-- Besides the names above: "UTC+2", "UTC-5", "UTC+5:30" (no summer time).
local warnedZone = nil
local function timeZone()
	local name = tostring(config.server.realtimeZone or "")
	if name == "" then
		return nil
	end
	if ZONES[name] then
		return ZONES[name]
	end
	local sign, h, m = name:match("^UTC([+-])(%d+):?(%d*)$")
	if sign then
		return { (tonumber(h) + (tonumber(m) or 0) / 60) * (sign == "-" and -1 or 1) }
	end
	if warnedZone ~= name then
		warnedZone = name
		U.log('unknown time zone "' .. name .. "\" in server.realtimeZone – using the server's local time")
	end
	return nil
end

-- For messages: the zone that real time uses.
local function zoneLabel()
	return timeZone() and tostring(config.server.realtimeZone) or "server clock"
end

-- The real time as hour 0–24: in server.realtimeZone, otherwise the server's local time
-- (summer/winter time included in both).
local function realHour()
	local zone = timeZone()
	local t
	if zone then
		local utc = os.time()
		local offset = zone[1] + (summerTime(utc, zone[1], zone[2]) and 1 or 0)
		t = os.date("!*t", utc + math.floor(offset * 3600 + 0.5))
	else
		t = os.date("*t")
	end
	return t.hour + t.min / 60 + t.sec / 3600
end

local function realtimeOn()
	return config.server.realtimeSync == true
end

--== The game clock: day and night at their own speed ==========================

-- {dayStart, nightStart, daySpeed, nightSpeed} or nil when time stands still.
local function phases()
	local dayStart = tonumber(config.server.dayStartHour) or 6
	local nightStart = tonumber(config.server.nightStartHour) or 20
	if not (dayStart >= 0 and dayStart < nightStart and nightStart < 24) then
		dayStart, nightStart = 6, 20
	end
	local dayMin = tonumber(config.server.dayMinutes) or 0
	local nightMin = tonumber(config.server.nightMinutes) or 0
	if dayMin <= 0 or nightMin <= 0 then
		return nil
	end
	local dayHours, nightHours = nightStart - dayStart, 24 - (nightStart - dayStart)
	return {
		dayStart = dayStart,
		nightStart = nightStart,
		daySpeed = dayHours / (dayMin * 60), -- game hours per real second
		nightSpeed = nightHours / (nightMin * 60),
	}
end

local function isDay(hour, ph)
	return hour >= ph.dayStart and hour < ph.nightStart
end

-- Time after `seconds` real seconds starting at `hour`.
local function advance(hour, seconds, ph)
	hour = hour % 24
	local guard = 0
	while seconds > 0 and guard < 1000 do
		guard = guard + 1
		local day = isDay(hour, ph)
		local speed = day and ph.daySpeed or ph.nightSpeed
		local boundary = day and ph.nightStart or ph.dayStart
		local untilBoundary = (boundary - hour) % 24
		if untilBoundary == 0 then
			untilBoundary = 24
		end
		local needed = untilBoundary / speed
		if seconds < needed then
			return (hour + seconds * speed) % 24
		end
		seconds = seconds - needed
		hour = boundary % 24
	end
	return hour
end

local function currentHour()
	if realtimeOn() then
		return realHour()
	end
	if not state then
		state = { hour = (tonumber(config.server.startHour) or 10) % 24, at = U.now() }
	end
	local ph = phases()
	if not ph or config.server.timePaused == true then
		return state.hour
	end
	return advance(state.hour, U.now() - state.at, ph)
end

local function setHour(hour)
	state = { hour = hour % 24, at = U.now() }
end

-- Before changing the speed: pin the current time, otherwise it jumps.
function M.rebase()
	setHour(currentHour())
end

--== Sending the clock and changing it =========================================

-- dayLength = length of a whole day in real seconds at the respective speed
-- (that's how BeamNG calculates); depending on the time, the client uses dayLengthDay or -Night.
local function payload()
	local ph = phases()
	local hour = currentHour()
	-- For the UI window: configured lengths and whether players may control them.
	local paused = config.server.timePaused == true
	local extra = {
		dayMinutes = tonumber(config.server.dayMinutes) or 0,
		nightMinutes = tonumber(config.server.nightMinutes) or 0,
		canControl = config.server.allowPlayerTimeControl == true,
		paused = paused,
		realtime = false,
	}
	local out
	if realtimeOn() then
		local dayStart = tonumber(config.server.dayStartHour) or 6
		local nightStart = tonumber(config.server.nightStartHour) or 20
		if ph then
			dayStart, nightStart = ph.dayStart, ph.nightStart
		end
		out = {
			hour = hour,
			play = true,
			dayLength = REAL_DAY_SECONDS,
			dayLengthDay = REAL_DAY_SECONDS,
			dayLengthNight = REAL_DAY_SECONDS,
			dayStart = dayStart,
			nightStart = nightStart,
		}
		extra.paused, extra.realtime = false, true
	elseif not ph or paused then
		out = {
			hour = hour,
			play = false,
			dayLength = 0,
			dayStart = tonumber(config.server.dayStartHour) or 6,
			nightStart = tonumber(config.server.nightStartHour) or 20,
		}
	else
		local lenDay, lenNight = 24 / ph.daySpeed, 24 / ph.nightSpeed
		out = {
			hour = hour,
			play = true,
			dayLength = isDay(hour, ph) and lenDay or lenNight,
			dayLengthDay = lenDay,
			dayLengthNight = lenNight,
			dayStart = ph.dayStart,
			nightStart = ph.nightStart,
		}
	end
	for k, v in pairs(extra) do
		out[k] = v
	end
	return out
end

function M.send(player_id)
	if config.client.syncTimeOfDay ~= true then
		return
	end
	U.send(player_id, "sc_time", payload())
end

-- The clock to all players with a running career (on changes and every 30 s).
local function sendToAll()
	if config.client.syncTimeOfDay == true then
		players.sendToPlaying("sc_time", payload())
	end
end

local function formatHour(hour)
	local h = math.floor(hour)
	local m = math.floor((hour - h) * 60 + 0.5)
	if m == 60 then
		h, m = (h + 1) % 24, 0
	end
	return string.format("%02d:%02d", h, m)
end

-- Real time on/off. Off: pin the real time first, so the clock runs on from there without
-- a jump. On: a pause no longer applies, so it is lifted.
local function setRealtime(on)
	if realtimeOn() == on then
		return false
	end
	M.rebase()
	config.server.realtimeSync = on
	if on then
		config.server.timePaused = false
	end
	config.save()
	return true
end

-- Pause/resume the clock. Pin the current time first, so it stops exactly there
-- or runs on from there.
local function setPaused(paused)
	if (config.server.timePaused == true) == paused then
		return false
	end
	M.rebase()
	config.server.timePaused = paused
	config.save()
	return true
end

--== Called by main.lua ========================================================

-- sc time [<HH:MM> | <hour> | stop | start | real]
local function console(arg)
	local lower = arg and arg:lower()
	if lower == "real" then
		setRealtime(true)
		sendToAll()
		return "Real time: " .. formatHour(currentHour()) .. " (" .. zoneLabel() .. ")"
	end
	if lower == "stop" or lower == "start" then
		setRealtime(false)
		setPaused(lower == "stop")
		sendToAll()
		return lower == "stop" and ("Clock paused at " .. formatHour(currentHour()))
			or ("Clock running again from " .. formatHour(currentHour()))
	end
	if arg then
		local hour = tonumber((arg:gsub(",", ".")))
		local hh, mm = arg:match("^(%d+):(%d+)$")
		if hh then
			hour = tonumber(hh) + tonumber(mm) / 60
		end
		if not hour or hour < 0 or hour >= 24 then
			return "Time must be 0 to 23.99 or HH:MM, e.g. sc time 18:30"
		end
		setRealtime(false)
		setHour(hour)
		sendToAll()
		return "Time for everyone: " .. formatHour(hour)
	end
	local ph = phases()
	if realtimeOn() then
		return "Time: "
			.. formatHour(currentHour())
			.. " (real time, "
			.. zoneLabel()
			.. " – sc time <HH:MM> ends it)"
	end
	if config.server.timePaused == true then
		return "Time: " .. formatHour(currentHour()) .. " (paused – sc time start)"
	end
	if not ph then
		return "Time: " .. formatHour(currentHour()) .. " (stopped)"
	end
	return string.format(
		"Time: %s (day %s–%s: %s min, night: %s min)",
		formatHour(currentHour()),
		formatHour(ph.dayStart),
		formatHour(ph.nightStart),
		tostring(config.server.dayMinutes),
		tostring(config.server.nightMinutes)
	)
end

M.consoleCommands = {
	{
		name = "time",
		help = {
			{ "sc time", "show time and day/night length" },
			{ "sc time <HH:MM>", "set the time for everyone, e.g. sc time 18:30" },
			{ "sc time stop | start", "pause / resume the clock" },
			{ "sc time real", "real time (zone: server.realtimeZone; sc time <HH:MM> ends it)" },
		},
		run = function(args)
			return console(args[1])
		end,
	},
}

-- event -> every so many seconds
M.timers = { sc_timeTick = 30 } -- every player gets the clock again

M.events = {}

-- Control from the Career-Convoy menu window (every player, if allowed):
--   {action = "set", hour = 0..24}                               set the time for everyone
--   {action = "lengths", dayMinutes = 1..600, nightMinutes = 1..600}  day/night length
--   {action = "pause", paused = true|false}                       pause / resume the clock
--   {action = "realtime", on = true|false}                        follow the real clock
-- While real time is on, "set" and "lengths" are ignored (the window hides them); "pause"
-- ends real time and stops the clock at the real time.
-- At most one change per second and player; everyone gets a notification.
function M.events.sc_timeControl(player_id, data)
	local entry, msg = players.messageWhilePlaying(player_id, data)
	if not entry then
		return
	end
	if config.server.allowPlayerTimeControl ~= true then
		U.notify(player_id, "Only the server owner can change the time of day on this server.", "warning")
		M.send(player_id)
		return
	end
	local t = U.now()
	if entry.lastTimeControl and t - entry.lastTimeControl < CONTROL_COOLDOWN then
		return
	end
	entry.lastTimeControl = t

	local name = players.name(player_id)
	if msg.action == "realtime" then
		local on = msg.on == true
		if not setRealtime(on) then
			M.send(player_id)
			return
		end
		U.log(name .. (on and " turns real time on" or (" turns real time off at " .. formatHour(currentHour()))))
		sendToAll()
		players.notifyAll(name .. (on and " turned on real time" or " turned off real time"), "schedule")
	elseif msg.action == "pause" then
		local paused = msg.paused == true
		local wasReal = paused and setRealtime(false)
		if not setPaused(paused) and not wasReal then
			M.send(player_id)
			return
		end
		U.log(name .. (paused and " pauses the clock at " or " resumes the clock at ") .. formatHour(currentHour()))
		sendToAll()
		players.notifyAll(
			name .. (paused and " paused the clock (" or " resumed the clock (") .. formatHour(currentHour()) .. ")",
			"schedule"
		)
	elseif realtimeOn() then
		M.send(player_id)
	elseif msg.action == "set" then
		local hour = tonumber(msg.hour)
		if not hour or hour ~= hour or hour < 0 or hour > 24 then
			return
		end
		setHour(hour % 24)
		U.log(name .. " sets the time to " .. formatHour(hour % 24))
		sendToAll()
		players.notifyAll(name .. " set the time to " .. formatHour(hour % 24), "schedule")
	elseif msg.action == "lengths" then
		local day, night = tonumber(msg.dayMinutes), tonumber(msg.nightMinutes)
		if not day or not night or day ~= day or night ~= night then
			return
		end
		day = math.floor(math.max(LENGTH_MIN, math.min(LENGTH_MAX, day)) + 0.5)
		night = math.floor(math.max(LENGTH_MIN, math.min(LENGTH_MAX, night)) + 0.5)
		if day == config.server.dayMinutes and night == config.server.nightMinutes then
			return
		end
		M.rebase() -- pin the time, only the speed changes
		config.server.dayMinutes, config.server.nightMinutes = day, night
		config.save()
		U.log(string.format("%s sets day/night to %d/%d min", name, day, night))
		sendToAll()
		players.notifyAll(string.format("%s: day %d min, night %d min", name, day, night), "schedule")
	end
end

-- Time sync every 30 s; in between, the day runs on by itself on every player's PC.
M.events.sc_timeTick = sendToAll

return M
