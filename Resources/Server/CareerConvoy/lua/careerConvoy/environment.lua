-- Career-Convoy :: the same time of day for everyone (server)
--
-- The client side (environment.lua there) also locks the environment in the pause menu; the server only
-- runs the clock.
-- The server runs the clock: state.hour was valid at time state.at. Day and night run at their
-- own speed (game hours per real second); the clock is computed ahead piece by piece up to the
-- next boundary (day start / night start). Players sync every 30 s (convoy_timeTick) and switch to
-- the other speed themselves when day/night changes.
-- Real time (server.realtimeSync): the clock is the server's local time instead.
--
-- MESSAGES  (in: from a client, out: to a client)
--   out  convoy_time         {hour, play, dayLength, dayLengthDay, dayLengthNight, dayStart, nightStart,
--                        dayMinutes, nightMinutes, canControl, paused, realtime}  on career start,
--                        on changes and every 30 s (timer convoy_timeTick)
--   in   convoy_timeControl  {action = "set", hour} | {action = "lengths", dayMinutes, nightMinutes}
--                        | {action = "pause", paused} | {action = "realtime", on}  from the menu

local util = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")

local environment = {}

local REAL_DAY_SECONDS = 24 * 60 * 60
local CONTROL_COOLDOWN = 1 -- s between two changes from the menu by one player
local LENGTH_MIN, LENGTH_MAX = 1, 600

-- server.* settings of the clock: pin the current time before they change (settings.lua)
environment.CLOCK_SETTINGS = {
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
local function daysFromCivil(year, month, day)
	if month <= 2 then
		year = year - 1
	end
	local era = (year >= 0 and year or year - 399) // 400
	local yearOfEra = year - era * 400
	local dayOfYear = (153 * (month > 2 and month - 3 or month + 9) + 2) // 5 + day - 1
	local dayOfEra = yearOfEra * 365 + yearOfEra // 4 - yearOfEra // 100 + dayOfYear
	return era * 146097 + dayOfEra - 719468
end

-- Day of the month of the nth Sunday of the month (nthSunday = -1: the last one).
local function sunday(year, month, nthSunday)
	if nthSunday > 0 then
		local weekday = (daysFromCivil(year, month, 1) + 4) % 7 -- 0 = Sunday
		return 1 + (7 - weekday) % 7 + 7 * (nthSunday - 1)
	end
	local last = daysFromCivil(month == 12 and year + 1 or year, month == 12 and 1 or month + 1, 1)
		- daysFromCivil(year, month, 1)
	return last - (daysFromCivil(year, month, last) + 4) % 7
end

-- UTC seconds of a day at `hour` UTC.
local function utcAt(year, month, day, hour)
	return daysFromCivil(year, month, day) * 86400 + hour * 3600
end

-- Is summer time on at UTC second `t` for a zone with `offset` hours and `rule`?
local function summerTime(utcSeconds, offset, rule)
	local year = os.date("!*t", utcSeconds).year
	if rule == "eu" then
		return utcSeconds >= utcAt(year, 3, sunday(year, 3, -1), 1)
			and utcSeconds < utcAt(year, 10, sunday(year, 10, -1), 1)
	elseif rule == "us" then
		return utcSeconds >= utcAt(year, 3, sunday(year, 3, 2), 2 - offset)
			and utcSeconds < utcAt(year, 11, sunday(year, 11, 1), 2 - offset - 1)
	elseif rule == "au" then
		return utcSeconds >= utcAt(year, 10, sunday(year, 10, 1), 2 - offset)
			or utcSeconds < utcAt(year, 4, sunday(year, 4, 1), 3 - offset - 1)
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
	local sign, hours, minutes = name:match("^UTC([+-])(%d+):?(%d*)$")
	if sign then
		return { (tonumber(hours) + (tonumber(minutes) or 0) / 60) * (sign == "-" and -1 or 1) }
	end
	if warnedZone ~= name then
		warnedZone = name
		util.log('unknown time zone "' .. name .. "\" in server.realtimeZone – using the server's local time")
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
	local date
	if zone then
		local utc = os.time()
		local offset = zone[1] + (summerTime(utc, zone[1], zone[2]) and 1 or 0)
		date = os.date("!*t", utc + math.floor(offset * 3600 + 0.5))
	else
		date = os.date("*t")
	end
	return date.hour + date.min / 60 + date.sec / 3600
end

local function realtimeOn()
	return config.server.realtimeSync == true
end

--== The game clock: day and night at their own speed ==========================

-- {dayStart, nightStart, daySpeed, nightSpeed} or nil when time stands still.
local function currentPhases()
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

local function isDay(hour, phases)
	return hour >= phases.dayStart and hour < phases.nightStart
end

-- Time after `seconds` real seconds starting at `hour`.
local function advance(hour, seconds, phases)
	hour = hour % 24
	local guard = 0
	while seconds > 0 and guard < 1000 do
		guard = guard + 1
		local day = isDay(hour, phases)
		local speed = day and phases.daySpeed or phases.nightSpeed
		local boundary = day and phases.nightStart or phases.dayStart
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
		state = { hour = (tonumber(config.server.startHour) or 10) % 24, at = util.now() }
	end
	local phases = currentPhases()
	if not phases or config.server.timePaused == true then
		return state.hour
	end
	return advance(state.hour, util.now() - state.at, phases)
end

local function setHour(hour)
	state = { hour = hour % 24, at = util.now() }
end

-- Before changing the speed: pin the current time, otherwise it jumps.
function environment.pinTime()
	setHour(currentHour())
end

--== Sending the clock and changing it =========================================

-- dayLength = length of a whole day in real seconds at the respective speed
-- (that's how BeamNG calculates); depending on the time, the client uses dayLengthDay or -Night.
local function payload()
	local phases = currentPhases()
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
		if phases then
			dayStart, nightStart = phases.dayStart, phases.nightStart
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
	elseif not phases or paused then
		out = {
			hour = hour,
			play = false,
			dayLength = 0,
			dayStart = tonumber(config.server.dayStartHour) or 6,
			nightStart = tonumber(config.server.nightStartHour) or 20,
		}
	else
		local dayLengthAtDay, dayLengthAtNight = 24 / phases.daySpeed, 24 / phases.nightSpeed
		out = {
			hour = hour,
			play = true,
			dayLength = isDay(hour, phases) and dayLengthAtDay or dayLengthAtNight,
			dayLengthDay = dayLengthAtDay,
			dayLengthNight = dayLengthAtNight,
			dayStart = phases.dayStart,
			nightStart = phases.nightStart,
		}
	end
	for key, value in pairs(extra) do
		out[key] = value
	end
	return out
end

function environment.send(player_id)
	if config.client.syncTimeOfDay ~= true then
		return
	end
	util.send(player_id, "convoy_time", payload())
end

-- The clock to all players with a running career (on changes and every 30 s).
local function sendToPlaying()
	if config.client.syncTimeOfDay == true then
		players.sendToPlaying("convoy_time", payload())
	end
end

local function formatHour(hour)
	local hours = math.floor(hour)
	local minutes = math.floor((hour - hours) * 60 + 0.5)
	if minutes == 60 then
		hours, minutes = (hours + 1) % 24, 0
	end
	return string.format("%02d:%02d", hours, minutes)
end

-- Real time on/off. Off: pin the real time first, so the clock runs on from there without
-- a jump. On: a pause no longer applies, so it is lifted.
local function setRealtime(on)
	if realtimeOn() == on then
		return false
	end
	environment.pinTime()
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
	environment.pinTime()
	config.server.timePaused = paused
	config.save()
	return true
end

--== Called by main.lua ========================================================

-- convoy time [<HH:MM> | <hour> | stop | start | real]
local function console(argument)
	local lower = argument and argument:lower()
	if lower == "real" then
		setRealtime(true)
		sendToPlaying()
		return "Real time: " .. formatHour(currentHour()) .. " (" .. zoneLabel() .. ")"
	end
	if lower == "stop" or lower == "start" then
		setRealtime(false)
		setPaused(lower == "stop")
		sendToPlaying()
		return lower == "stop" and ("Clock paused at " .. formatHour(currentHour()))
			or ("Clock running again from " .. formatHour(currentHour()))
	end
	if argument then
		local hour = tonumber((argument:gsub(",", ".")))
		local hours, minutes = argument:match("^(%d+):(%d+)$")
		if hours then
			hour = tonumber(hours) + tonumber(minutes) / 60
		end
		if not hour or hour < 0 or hour >= 24 then
			return "Time must be 0 to 23.99 or HH:MM, e.g. convoy time 18:30"
		end
		setRealtime(false)
		setHour(hour)
		sendToPlaying()
		return "Time for everyone: " .. formatHour(hour)
	end
	local phases = currentPhases()
	if realtimeOn() then
		return "Time: "
			.. formatHour(currentHour())
			.. " (real time, "
			.. zoneLabel()
			.. " – convoy time <HH:MM> ends it)"
	end
	if config.server.timePaused == true then
		return "Time: " .. formatHour(currentHour()) .. " (paused – convoy time start)"
	end
	if not phases then
		return "Time: " .. formatHour(currentHour()) .. " (stopped)"
	end
	return string.format(
		"Time: %s (day %s–%s: %s min, night: %s min)",
		formatHour(currentHour()),
		formatHour(phases.dayStart),
		formatHour(phases.nightStart),
		tostring(config.server.dayMinutes),
		tostring(config.server.nightMinutes)
	)
end

environment.consoleCommands = {
	{
		name = "time",
		help = {
			{ "convoy time", "show time and day/night length" },
			{ "convoy time <HH:MM>", "set the time for everyone, e.g. convoy time 18:30" },
			{ "convoy time stop | start", "pause / resume the clock" },
			{ "convoy time real", "real time (zone: server.realtimeZone; convoy time <HH:MM> ends it)" },
		},
		run = function(words)
			return console(words[1])
		end,
	},
}

-- event -> every so many seconds
environment.timers = { convoy_timeTick = 30 } -- every player gets the clock again

environment.events = {}

-- Control from the Career-Convoy menu window (every player, if allowed):
--   {action = "set", hour = 0..24}                               set the time for everyone
--   {action = "lengths", dayMinutes = 1..600, nightMinutes = 1..600}  day/night length
--   {action = "pause", paused = true|false}                       pause / resume the clock
--   {action = "realtime", on = true|false}                        follow the real clock
-- While real time is on, "set" and "lengths" are ignored (the window hides them); "pause"
-- ends real time and stops the clock at the real time.
-- At most one change per second and player; everyone gets a notification.
function environment.events.convoy_timeControl(player_id, data)
	local entry, message = players.readFromPlaying(player_id, data)
	if not entry then
		return
	end
	if config.server.allowPlayerTimeControl ~= true then
		util.notify(player_id, "Only the server owner can change the time of day on this server.", "warning")
		environment.send(player_id)
		return
	end
	local now = util.now()
	if entry.lastTimeControl and now - entry.lastTimeControl < CONTROL_COOLDOWN then
		return
	end
	entry.lastTimeControl = now

	local name = players.name(player_id)
	if message.action == "realtime" then
		local on = message.on == true
		if not setRealtime(on) then
			environment.send(player_id)
			return
		end
		util.log(name .. (on and " turns real time on" or (" turns real time off at " .. formatHour(currentHour()))))
		sendToPlaying()
		players.notifyAll(name .. (on and " turned on real time" or " turned off real time"), "schedule")
	elseif message.action == "pause" then
		local paused = message.paused == true
		local wasReal = paused and setRealtime(false)
		if not setPaused(paused) and not wasReal then
			environment.send(player_id)
			return
		end
		util.log(name .. (paused and " pauses the clock at " or " resumes the clock at ") .. formatHour(currentHour()))
		sendToPlaying()
		players.notifyAll(
			name .. (paused and " paused the clock (" or " resumed the clock (") .. formatHour(currentHour()) .. ")",
			"schedule"
		)
	elseif realtimeOn() then
		environment.send(player_id)
	elseif message.action == "set" then
		local hour = tonumber(message.hour)
		if not hour or hour ~= hour or hour < 0 or hour > 24 then
			return
		end
		setHour(hour % 24)
		util.log(name .. " sets the time to " .. formatHour(hour % 24))
		sendToPlaying()
		players.notifyAll(name .. " set the time to " .. formatHour(hour % 24), "schedule")
	elseif message.action == "lengths" then
		local day, night = tonumber(message.dayMinutes), tonumber(message.nightMinutes)
		if not day or not night or day ~= day or night ~= night then
			return
		end
		day = math.floor(math.max(LENGTH_MIN, math.min(LENGTH_MAX, day)) + 0.5)
		night = math.floor(math.max(LENGTH_MIN, math.min(LENGTH_MAX, night)) + 0.5)
		if day == config.server.dayMinutes and night == config.server.nightMinutes then
			return
		end
		environment.pinTime() -- pin the time, only the speed changes
		config.server.dayMinutes, config.server.nightMinutes = day, night
		config.save()
		util.log(string.format("%s sets day/night to %d/%d min", name, day, night))
		sendToPlaying()
		players.notifyAll(string.format("%s: day %d min, night %d min", name, day, night), "schedule")
	end
end

-- Time sync every 30 s; in between, the day runs on by itself on every player's PC.
environment.events.convoy_timeTick = sendToPlaying

return environment
