-- Career-Convoy :: same time of day for everyone, environment locked in the pause menu
--
-- Time of day: the server runs the clock (hour 0–24) and sends it every 30 s (convoy_time).
-- Day and night run at different speeds (server.dayMinutes / nightMinutes, boundaries
-- dayStartHour / nightStartHour). Between syncs the time runs on here by itself; when
-- day <-> night switches, updatePace switches to the other speed immediately.
-- The time is only corrected if the difference is more than MAX_DRIFT_HOURS, so the
-- light doesn't jump on every sync.
-- Can be switched off with client.syncTimeOfDay = false (then everyone has their own time).
--
-- BeamNG counts the time of day from 0 to 1 starting at NOON: 0 = 12:00, 0.25 = 18:00,
-- 0.5 = 0:00, 0.75 = 6:00. Conversion happens only in toGame/fromGame.
--
-- In the Career-Convoy menu every player can change the time and the day/night length for
-- everyone, or switch on real time (the real clock, time zone from the server): see "Time controls" below.
-- Real time needs nothing extra here: the server sends its clock with a day of 24 real hours.
--
-- Pause menu: the environment pages (time, weather, simulation/slow motion, traffic) are
-- shown read-only by letting them read "restrictScenarios" = true during their call.
-- That is the game's built-in lock for scenarios.
-- Can be switched off with client.lockEnvironment = false.
--
-- Messages: the server's environment.lua.

local environment = {}

local util

local MAX_DRIFT_HOURS = 0.05 -- 3 game minutes
-- the hour of the last time change sent from the menu, until the server answers with convoy_time
-- (see "Time controls" below)
local sentHour = nil

--== Time of day ===============================================================

function environment.toGame(hour)
	return ((tonumber(hour) - 12) / 24) % 1
end

function environment.fromGame(gameTime)
	return ((tonumber(gameTime) * 24) + 12) % 24
end

-- Shortest distance between two times in hours (23:50 and 0:10 = 20 min).
local function hourDistance(firstHour, secondHour)
	local difference = math.abs(firstHour - secondHour) % 24
	return math.min(difference, 24 - difference)
end
environment.hourDistance = hourDistance

-- Speed for the current time: day and night have different day lengths (real seconds
-- for a whole day at this speed). Older servers only send dayLength.
local function lengthFor(message, hour)
	local day, night = tonumber(message.dayLengthDay), tonumber(message.dayLengthNight)
	local dayStart, nightStart = tonumber(message.dayStart), tonumber(message.nightStart)
	if day and night and dayStart and nightStart then
		if hour >= dayStart and hour < nightStart then
			return day
		end
		return night
	end
	return tonumber(message.dayLength) or 0
end
environment.lengthFor = lengthFor

local lastMessage = nil

local function setTimeOfDay(timeOfDay, changes)
	local newTimeOfDay = {}
	for key, value in pairs(timeOfDay) do
		newTimeOfDay[key] = value
	end
	for key, value in pairs(changes) do
		newTimeOfDay[key] = value
	end
	local ok, errorMessage = pcall(core_environment.setTimeOfDay, newTimeOfDay)
	if not ok then
		util.log("E", "environment", "setting the time of day failed: " .. tostring(errorMessage))
	end
	return ok
end

local function getTimeOfDay()
	local gameEnvironment = core_environment
	if
		type(gameEnvironment) ~= "table"
		or type(gameEnvironment.getTimeOfDay) ~= "function"
		or type(gameEnvironment.setTimeOfDay) ~= "function"
	then
		return nil
	end
	local ok, timeOfDay = pcall(gameEnvironment.getTimeOfDay)
	if ok and type(timeOfDay) == "table" then
		return timeOfDay
	end
	return nil
end

local function syncEnabled()
	local config = util.config()
	return config ~= nil and config.syncTimeOfDay ~= false and util.isMP()
end

function environment.applyTime(message)
	if not syncEnabled() then
		return false
	end
	local hour = tonumber(message.hour)
	local timeOfDay = getTimeOfDay()
	if not hour or not timeOfDay then
		return false
	end
	lastMessage = message
	local length = lengthFor(message, hour)
	local play = message.play == true and length > 0

	local current = tonumber(timeOfDay.time) and environment.fromGame(timeOfDay.time) or nil
	local needsTime = current == nil or hourDistance(current, hour) > MAX_DRIFT_HOURS
	local needsPace = (timeOfDay.play == true) ~= play or (play and tonumber(timeOfDay.dayLength) ~= length)
	if not needsTime and not needsPace then
		return false
	end

	local changes = { play = play }
	if needsTime then
		changes.time = environment.toGame(hour)
	end
	if play then
		changes.dayLength, changes.dayScale, changes.nightScale = length, 1, 1
	end
	return setTimeOfDay(timeOfDay, changes)
end

-- Every second: if day <-> night switches here, change to the other speed immediately,
-- without touching the time.
function environment.updatePace()
	if not lastMessage or lastMessage.play ~= true or not syncEnabled() then
		return false
	end
	local timeOfDay = getTimeOfDay()
	if not timeOfDay or timeOfDay.play ~= true or not tonumber(timeOfDay.time) then
		return false
	end
	local length = lengthFor(lastMessage, environment.fromGame(timeOfDay.time))
	if length <= 0 or tonumber(timeOfDay.dayLength) == length then
		return false
	end
	return setTimeOfDay(timeOfDay, { dayLength = length, dayScale = 1, nightScale = 1 })
end

local function receiveTime(data)
	local message = util.decode(data)
	if not message or not util.careerActive() then
		return
	end
	environment.applyTime(message)
	lastMessage = message -- even if applyTime had nothing to change (for the menu window)
	sentHour = nil -- the server's time is the current one again
	local menu = util.extension("careerConvoy_menu")
	if menu then
		menu.push()
	end
end

--== Locking the pause menu ====================================================

local PAUSE_ENVIRONMENT = "ui_pause_providers_routeData_environment"
local ENVIRONMENT_PAGES = {
	"getEnvironmentData",
	"getEnvironmentWeatherData",
	"getEnvironmentSimulationData",
	"getEnvironmentTrafficData",
}

local function lockActive()
	local config = util.config()
	return config ~= nil and config.lockEnvironment ~= false and util.isMP() and util.careerActive()
end
environment.lockActive = lockActive

local function makeRestricted(original)
	return function(...)
		local store = settings
		if not lockActive() or type(store) ~= "table" or type(store.getValue) ~= "function" then
			return original(...)
		end
		local getValue = store.getValue
		store.getValue = function(key, ...)
			if key == "restrictScenarios" then
				return true
			end
			return getValue(key, ...)
		end
		local results = util.pack(pcall(original, ...))
		store.getValue = getValue
		if not results[1] then
			error(results[2], 0)
		end
		return util.unpack(results, 2, results.n)
	end
end

local function makeReadOnlyTraffic(original)
	return function(payload, ...)
		if not lockActive() or type(payload) ~= "table" then
			return original(payload, ...)
		end
		local copy = {}
		for key, value in pairs(payload) do
			copy[key] = value
		end
		copy.editable = false
		return original(copy, ...)
	end
end

function environment.ensurePauseLock()
	local pause = rawget(_G, PAUSE_ENVIRONMENT)
	if type(pause) ~= "table" then
		return
	end -- page not loaded yet; next second
	for _, name in ipairs(ENVIRONMENT_PAGES) do
		util.replace(pause, name, makeRestricted)
	end
	util.replace(pause, "requestEnvironmentTrafficPayload", makeReadOnlyTraffic)
end

--== Time controls of the Career-Convoy menu ======================================
-- The menu window (ui/modules/apps/CareerConvoy-Menu/, state from menu.lua) shows the time and
-- day/night; every player can change the time and the day/night length. The window calls the
-- ui* functions below; they go to the server (convoy_timeControl), which applies the change and
-- sends it to everyone.

--- The time of day for the menu window: hour, day/night, lengths, who may change it.
function environment.timeState()
	local timeOfDay = getTimeOfDay()
	local hour = timeOfDay and tonumber(timeOfDay.time) and environment.fromGame(timeOfDay.time) or nil
	local state = {
		hour = hour,
		synced = syncEnabled() and lastMessage ~= nil,
		canControl = lastMessage ~= nil and lastMessage.canControl == true and syncEnabled(),
	}
	if lastMessage then
		state.dayMinutes = tonumber(lastMessage.dayMinutes)
		state.nightMinutes = tonumber(lastMessage.nightMinutes)
		state.running = lastMessage.play == true
		state.paused = lastMessage.paused == true
		state.realtime = lastMessage.realtime == true
		local dayStart, nightStart = tonumber(lastMessage.dayStart) or 6, tonumber(lastMessage.nightStart) or 20
		state.dayStart, state.nightStart = dayStart, nightStart
		if hour then
			state.isDay = hour >= dayStart and hour < nightStart
			-- real seconds until the next day <-> night switch
			local boundary = state.isDay and nightStart or dayStart
			local hoursLeft = (boundary - hour) % 24
			local length = lengthFor(lastMessage, hour)
			if state.running and length > 0 then
				state.secondsToSwitch = hoursLeft * length / 24
			end
		end
	end
	return state
end

-- The server takes at most one time change per second and player and drops the rest without a
-- word (CONTROL_COOLDOWN in the server's environment.lua). So changes are sent at least CONTROL_GAP apart (a
-- little more than that second, as the network can bring two closer together): a click in
-- between waits in the queue instead of getting lost. A newer click of the same kind replaces
-- the waiting one (Night after Morning: only Night counts).
local CONTROL_GAP = 1.3
local queue = {}
local sinceControl = CONTROL_GAP

local function sendNext()
	if #queue > 0 and sinceControl >= CONTROL_GAP then
		local payload = table.remove(queue, 1)
		util.send("convoy_timeControl", payload)
		sinceControl = 0
		if payload.action == "set" then
			sentHour = payload.hour
		end
	end
end

local function control(payload)
	if not (util.isMP() and util.careerActive()) then
		return
	end
	for index, waiting in ipairs(queue) do
		if waiting.action == payload.action then
			queue[index] = payload
			return
		end
	end
	table.insert(queue, payload)
	sendNext()
end

-- The hour a change starts from: a "set" still waiting in the queue, else one sent that the server
-- hasn't answered yet, else the current time.
local function baseHour()
	for _, waiting in ipairs(queue) do
		if waiting.action == "set" then
			return waiting.hour
		end
	end
	return sentHour or environment.timeState().hour
end

function environment.uiSetHour(hour)
	hour = tonumber(hour)
	if not hour then
		return
	end
	control({ action = "set", hour = hour % 24 })
end

-- Relative to the current time (e.g. +1 / -1 hour); quick clicks add up (+1 h, +1 h = +2 h).
function environment.uiShiftHour(delta)
	local hour = baseHour()
	delta = tonumber(delta)
	if not hour or not delta then
		return
	end
	environment.uiSetHour((hour + delta) % 24)
end

-- Pause the clock (true) or let it run (false) – for everyone. Pausing also ends real time.
function environment.uiSetPaused(paused)
	control({ action = "pause", paused = paused == true })
end

-- Real time (true): the time follows the real clock (server.realtimeZone) – for everyone.
function environment.uiSetRealtime(on)
	control({ action = "realtime", on = on == true })
end

function environment.uiSetLengths(dayMinutes, nightMinutes)
	dayMinutes, nightMinutes = tonumber(dayMinutes), tonumber(nightMinutes)
	if not dayMinutes or not nightMinutes then
		return
	end
	control({ action = "lengths", dayMinutes = dayMinutes, nightMinutes = nightMinutes })
end

--== Hooks =====================================================================

local since = 1

function environment.onUpdate(dtReal)
	sinceControl = sinceControl + (tonumber(dtReal) or 0)
	sendNext()
	since = since + (tonumber(dtReal) or 0)
	if since < 1 then
		return
	end
	since = 0
	if util.isMP() then
		environment.ensurePauseLock()
		if util.careerActive() then
			environment.updatePace()
		end
	end
end

function environment.onBeamMPServerLeave()
	lastMessage = nil
	queue = {}
	sentHour = nil
end

function environment.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_time", receiveTime)
end

environment.onInit = function()
	setExtensionUnloadMode(environment, "manual")
end

return environment
