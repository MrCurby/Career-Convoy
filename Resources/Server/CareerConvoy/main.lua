-- Career-Convoy :: BeamMP server plugin
--
-- The BeamNG career together on BeamMP: everyone plays the normal career in a shared
-- world, each with their own save on their own PC.
--
-- The server is the go-between and referee:
--   * sends every player the settings on join; then the client starts the career
--   * assigns a fixed profile name per BeamMP account (config/profiles.json)
--   * keeps the list of which vehicles are visible/hidden or traffic, and distributes it
--   * splits the traffic amount fairly across all players
--   * runs the clock (time of day, day and night at different speeds) and the traffic light cycle
--   * handles money transfers between players: the receiver accepts on the phone, then the
--     sender is debited and the receiver credited, each exactly once
--   * keeps the shared list of jobs: every job goes to one player, is paid once; and
--     every player's job levels (XP per job type), which unlock harder and better-paid jobs
--
-- Only the BeamMP server API (MP.*, Util.*, FS.*), no game code.
--
-- FILES (Resources/Server/CareerConvoy/config/)
--   config.json    settings (see DEFAULTS below) + the defaults the file was written
--                  with (_defaults; for automatic updates)
--   profiles.json  BeamMP account ID -> profile name
--   fuelprices.json station discounts from fuel deliveries (station -> fuel -> %)
--   payouts.json   pay of finished jobs the player's client hasn't confirmed yet
--   transfers.json money transfers between players that aren't finished yet
--   progress.json  job levels: XP per profile and job type (see "Job levels")
--
-- SERVER CONSOLE COMMANDS
--   sc help                           short help
--   sc get                            show all settings
--   sc set <server|client>.<name> <value>
--                                     change a setting; it is saved and client.* is sent to
--                                     all players immediately. Without <value> = empty text.
--   sc time                           show the current time and the day/night length
--   sc time <HH:MM | hour>            set the time for everyone, e.g. sc time 18:30
--   sc time stop | start              pause the clock (time stands still) / let it run again
--   sc time real                      the time follows the real clock (server.realtimeZone)
--   sc players                        players and whether their career is running
--   sc fuel | sc fuel reset           show station discounts / reset all of them
--   sc jobs | sc jobs reset           show the jobs / drop all of them (new ones follow)
--   sc levels                         show every player's job levels
--   sc levels reset <name>            back to level 1 (a player on the server or a profile name)
--   sc reload                         read config.json again
--
-- CHAT COMMANDS (for players; they are not shown in the chat)
--   /pay <name> <amount>              send money to a player (part of the name is enough)
--   /players                          who is here, who is still loading
--   /schelp                           help
--
-- MESSAGES BETWEEN CLIENT AND SERVER (all JSON)
--   Client -> Server                  Server -> Client
--   sc_hello            {version}     sc_config / sc_configUpdate   client settings
--   sc_careerResult     {ok, reason,  sc_vehStates   {"<pid>-<vid>": {active, traffic}}
--                        profile}     sc_traffic     {road, parked,  new traffic share
--                                                     reserve}
--   sc_vehReport        {id: {active, sc_time        {hour, play, dayLength, dayLengthDay,
--                        traffic}}                    dayLengthNight, dayStart, nightStart,
--                                                     dayMinutes, nightMinutes, canControl,
--                                                     paused, realtime}
--   sc_vehStatesRequest               sc_signals     traffic light cycle (seconds)
--   sc_glitch           {mine = [{model, kind, speed, spawned, reset, coupled, near, nearOwner,
--                        nearHidden}], others, total, simSpeed}  own vehicles blew up (only logged)
--   sc_couplings        {list = [{a, an, b, bn}]}   sc_couplings {pid, list}  a player's couplings
--   Money transfers (see "Money transfers" below):
--   sc_payFundsResult {id, ok}        sc_payFunds    {id, amount}  is the money there?
--   sc_payAnswer  {id, accept,        sc_payOffer    {id, amount, from, seconds}  ring the phone
--                  missed, busy}      sc_payOfferEnd {id}  stop ringing
--   sc_payDebitResult {id, ok,        sc_payDebit    {id, amount, to, check}
--                      reason}
--   sc_payCreditAck {id, ok}          sc_payCredit   {id, amount, from, refund, check}
--   sc_timeControl      {action = "set", hour} | {action = "lengths", dayMinutes, nightMinutes}
--                       | {action = "pause", paused = true|false} | {action = "realtime", on = true|false}
--   sc_setSetting       {key = "client.roadTraffic", value}  (menu, allowed settings only)
--   sc_status           {status = driving|walking|mission|loading}
--   Server -> Client: sc_dialog {title, body, warning}  message as a dialog in the menu window
--   Server -> Client: sc_players {players = [{id, name, status}]}  (Players tab, name tags)
--   sc_fuelDelivered    {station, fuel, amount, stationName}  own fuel delivery to a station
--   Server -> Client: sc_fuelPrices {enabled, factors = {[station] = {gasoline = 0.9, ...}}}
--   Jobs (see "Jobs" below):
--   sc_jobsRequest {types}            sc_jobs        {enabled, jobs = [job, with state "open" |
--   sc_jobOffer   {a new job}                         "taken" | "mine", takenBy (name), minLevel,
--   sc_jobTake    {id}                                locked, pay and xp (yours)], levels = {type: level}}
--   sc_jobDone    {id, share, tip}    sc_jobGenerate {type, tier}  please make up a new job
--   sc_jobGiveUp  {id}                sc_jobPaid     {payout, job, type, title, pay, deduction, tip, xp}
--   sc_jobPaidAck {payout}                           credit this (again until sc_jobPaidAck)
--                       (from the Career-Convoy menu window)

-- "dev" here; a release stamps its version in when packaging (tools/package.sh)
local VERSION = "dev"
local TAG = "[Career-Convoy] "

local CONFIG_DIR = "Resources/Server/CareerConvoy/config"
local CONFIG_FILE = CONFIG_DIR .. "/config.json"

local MAX_PAYLOAD = 16384 -- bytes; larger client messages are ignored

local DEFAULTS = {
	server = {
		-- money transfers between players via chat: /pay <name> <amount>
		allowPayments = true,
		paymentMax = 1000000,
		paymentCooldownSeconds = 5,
		-- kick a player whose career doesn't start (otherwise a notice dialog)
		kickOnFailedStart = false,
		-- same traffic light cycle for everyone (synced every 10 s)
		trafficSignalSync = true,
		-- Time of day: start time after a server start (hour 0–24, e.g. 10.5 = 10:30).
		-- Day (dayStartHour to nightStartHour) and night run at different speeds:
		-- dayMinutes / nightMinutes = real minutes for the whole day or night part.
		-- Either one at 0 = time stands still. While running: sc time 18:30
		startHour = 10,
		dayMinutes = 50,
		nightMinutes = 5,
		dayStartHour = 6,
		nightStartHour = 20,
		-- Every player may change the time and the day/night length in the Career-Convoy menu;
		-- it applies to everyone immediately. false = console only (sc time).
		allowPlayerTimeControl = true,
		-- Every player may change the settings offered in the Career-Convoy menu (Traffic /
		-- Options tabs) for everyone. false = console only.
		allowPlayerSettings = true,
		-- "Teleport" in the Players tab: jump with your own car to another player.
		-- Off by default, because in a career it skips driving and fuel costs.
		allowTeleport = false,
		-- Shared fuel prices: everyone pays the same price at a station (no random part),
		-- and whoever delivers gasoline/diesel there makes that fuel cheaper there for everyone.
		fuelEconomy = true,
		fuelLitersPerStep = 1000, -- this many liters ...
		fuelDiscountPerStep = 5, -- ... make the fuel at that station this many % cheaper
		fuelMaxDiscount = 30, -- at most this many % cheaper
		fuelRecoveryPercent = 1, -- the discount drops by this many percentage points ...
		fuelRecoveryMinutes = 5, -- ... every this many minutes (the price slowly returns)
		-- Clock paused: the time stands still until someone presses "Run" (window) or types
		-- sc time start. Pause: window or sc time stop.
		timePaused = false,
		-- Real time: the time of day follows the real clock at real speed; the start time,
		-- day/night length and pause don't apply then. Switch in the menu ("Real time") or
		-- sc time real; "Run" / "Pause" in the menu, setting a time or sc time stop | start
		-- switch it off.
		realtimeSync = false,
		-- Time zone for real time, with summer/winter time, e.g. "Europe/Berlin",
		-- "America/New_York" or "UTC+2" (no summer time). Empty = the server's own local time
		-- (right only if the server's system has the right time zone; many servers run on UTC).
		realtimeZone = "",
		-- Traffic for the whole server (0 = no limit). Every player gets
		-- client.roadTraffic / client.parkedTraffic until the sum exceeds the limit;
		-- then the limit is split evenly.
		roadTrafficTotal = 20,
		parkedTrafficTotal = 24,
		-- Jobs in the Jobs app on the phone: towing jobs (broken-down cars at the roadside, towed to a
		-- repair shop) and taxi jobs. One list for everyone, every job goes to one player.
		jobs = true,
		jobsOpen = 3, -- open jobs per level group that players on the server have reached
		jobTimeoutMinutes = 30, -- a taken job is open again after this many minutes
		jobPayMax = 5000, -- the highest pay of one job, in $
	},
	client = {
		-- Appended to the profile name, e.g. "_myserver", so that every server gets its own
		-- save. Empty = the same save on every Career-Convoy server.
		saveSuffix = "",
		-- Traffic that EVERY player spawns (driving / parked, 0–50 each). BeamMP shows it to
		-- everyone; the server limits roadTrafficTotal / parkedTrafficTotal apply on top, and
		-- with the reserve it must fit 10 cars below MaxCars (see "Traffic shares").
		roadTraffic = 6,
		parkedTraffic = 8,
		-- Reserve: every player spawns this many extra cars (driving and parked) hidden on
		-- join. Up to that, the traffic amount can be raised LIVE in the menu; more only
		-- applies on the next join. Less always works live.
		-- Costs some loading time, because BeamMP builds hidden cars on every PC too. Hidden
		-- cars count towards MaxCars too; the reserve shrinks first where traffic doesn't fit.
		trafficReserve = 4,
		-- Other PLAYERS' cars without collision (true) or with (false). Does not apply to AI traffic:
		-- traffic/parked cars always collide, no matter who owns them.
		remoteVehicleGhost = false,
		-- Other players on foot (unicycle) without collision – so nobody can run anyone
		-- over by accident
		remoteUnicycleGhost = true,
		-- Spawn traffic as simplified vehicles ("simple_traffic"). Because BeamMP sends the
		-- owner's config to everyone, the traffic is then simple everywhere.
		trafficSimpleVehicles = true,
		-- Mod vehicles in the traffic. Off: a mod car other players don't have is missing on
		-- their PCs, so they drive through it while its owner sees them crash into it.
		trafficAllowMods = false,
		-- Aggression of the traffic AI, 0.05 (very careful) to 1 (very aggressive).
		-- Lower = brakes earlier, keeps more distance. 0 = game default, don't change.
		-- The police are excluded. Can be changed live: sc set client.trafficAggression 0.15
		trafficAggression = 0.2,
		-- How much grip the traffic AI thinks its tires have (game default 0.95, range 0.5–0.95).
		-- Lower = brakes earlier and more gently at intersections and traffic lights, and takes
		-- corners more slowly. 0 = leave the game's value alone. Police are excluded.
		trafficGrip = 0.85,
		-- Traffic AI reacts earlier to vehicles on its path, without driving slower:
		-- safety gap in seconds (game 0.3, range 0.3–3) and how far ahead it looks:
		-- (speed + 10) * factor meters (game factor 3, range 3–8). 0 = game value.
		trafficReactionGap = 1.0,
		trafficSightRange = 5,
		-- Use garage computers from a distance: "Use computer" already appears at this
		-- distance (meters, half edge length of the zone). 0 = game default (right in front). Max 30.
		computerAccessRange = 6,
		-- same time of day from the server for everyone (otherwise everyone has their own)
		syncTimeOfDay = true,
		-- time, weather, slow motion and traffic in the pause menu are display-only
		lockEnvironment = true,
		-- On join, remove Mileage leftovers (red "Unknown app" boxes) from the players' UI
		-- layouts and bring back the BeamMP player list. Files are backed up first.
		cleanupMileageApps = true,
		-- Add the Career-Convoy menu, the phone tab and the speed limit sign to the career layout
		-- automatically on the first join (once; players who remove them don't get them back).
		addApps = true,
		-- status after the players' names: [Mission], [On foot], [Loading]
		showPlayerStatus = true,
		-- welcome dialog on join with the most important features (everyone can choose "Don't show
		-- again"; a click on the steering-wheel logo in the menu shows it again)
		showWelcome = true,
		-- Additionally build the OTHER players' cars as simplified models locally (BeamMP feature,
		-- 17 standard models). For weak PCs; cars then look plainer.
		simplifyRemoteVehicles = false,
		-- Allow the Lua console (key ^ or ~) and the world editor in the game. Off = protection
		-- against cheating and against accidentally breaking the shared world.
		allowConsole = false,
		allowWorldEditor = false,
		-- Node grabber (grab and pull vehicles with the mouse) also in a vehicle and in the free
		-- camera. The normal career only allows it while walking. Makes cheating easy (flip cars,
		-- push cargo), but handy among friends. false = the career's own rule.
		allowNodeGrabber = true,
		-- Ropes with physics on the phone: the Tow app (rope and winch: move your own vehicles slowly,
		-- e.g. onto a tow truck) and the Straps app (hold a car on a trailer or truck). Own vehicles only.
		allowRopes = true,
		-- The phone (key F4, tab at the right screen edge) with the Jobs, Tow, Straps and Fuel apps.
		phone = true,
		-- How fast the winch in the Tow app hauls in at most, in m/s (0.2–5).
		winchSpeed = 1,
		-- Highest pull strength a player may pick in the Tow app, in % of the vehicle's weight
		-- (10–150). Below 100 you can lift one end and drag or push the vehicle, but not float it.
		winchStrength = 150,
		-- "Tow to the road" in the Tow app: the game's own recovery (puts the vehicle on the last
		-- road it drove on, the damage stays), free instead of the career's $75.
		allowTowToRoad = true,
		-- Pay of jobs: factor on the base pay (1 = normal, 2 = double).
		jobPay = 1,
	},
}

local Config
local Retired = {} -- "section.name" -> value of settings this version doesn't use (see mergeConfig)

-- player_id -> {name, counted (has received settings), careerActive, startFailed,
--               account (BeamMP ID or nil), guest, profile, lastPaymentAt}
local players = {}
-- "<player_id>-<vehicle_id>" -> {active = bool, traffic = bool|nil}
local vehicleStates = {}
-- player_id -> the last sc_couplings message (JSON, with pid) of that player
local couplingStates = {}
-- player_id -> {road, parked} traffic share sent last
local sharesSent = {}
-- jobs: id -> job (see "Jobs")
local jobs = {}
local jobSeq = 0
-- job levels: profile -> job type -> progress (see "Job levels")
local progress = {}

local clock = MP.CreateTimer()

local function now()
	return clock:GetCurrent()
end

--== Helpers ===================================================================

local function log(msg)
	print(TAG .. msg)
end

local function encode(value)
	return Util.JsonEncode(value)
end

local function decodeTable(data)
	if type(data) ~= "string" or #data == 0 or #data > MAX_PAYLOAD then
		return nil
	end
	local ok, value = pcall(Util.JsonDecode, data)
	if ok and type(value) == "table" then
		return value
	end
	return nil
end

local function send(player_id, event, value)
	local data = type(value) == "string" and value or encode(value)
	MP.TriggerClientEvent(player_id, event, data)
end

local function chat(player_id, msg)
	MP.SendChatMessage(player_id, msg)
end

-- Notification in the game (BeamMP notification). Also works when the chat isn't visible
-- in the career. Older servers without MP.SendNotification: chat.
local function notify(player_id, msg, icon)
	if type(MP.SendNotification) == "function" then
		local ok = pcall(MP.SendNotification, player_id, msg, icon or "info")
		if ok then
			return
		end
	end
	chat(player_id, msg)
end

-- Dialog with an OK button, for things the player must not miss. Shown by the
-- Career-Convoy menu window (sc_dialog); plus a notification in case the window isn't
-- there right now (e.g. the career doesn't start). BeamMP's MP.ConfirmationDialog is
-- deliberately NOT used: in BeamNG 0.40 it led to the main menu instead of showing a dialog.
local function dialog(player_id, title, body, warning)
	send(player_id, "sc_dialog", { title = title, body = body, warning = warning == true })
	notify(player_id, title .. ": " .. tostring(body):gsub("%s+", " "):sub(1, 200), warning and "warning" or "info")
end

local function isConnected(player_id)
	return players[player_id] ~= nil and MP.IsPlayerConnected(player_id)
end

local function playerName(player_id)
	local entry = players[player_id]
	return (entry and entry.name) or MP.GetPlayerName(player_id) or ("#" .. tostring(player_id))
end

local function clampInt(value, low, high)
	local n = tonumber(value)
	if not n or n ~= n then
		return low
	end
	return math.floor(math.max(low, math.min(high, n)))
end

--== Configuration =============================================================

-- The text of a file, or nil if there is none. Without the file, its finished copy from
-- writeJson (<file>.tmp) is read: on Windows the file is briefly missing while it is replaced.
local function readFile(path)
	local f = io.open(path, "r") or io.open(path .. ".tmp", "r")
	if not f then
		return nil
	end
	local text = f:read("*a")
	f:close()
	return text
end

-- Writes `value` as readable JSON to a file in the config folder. Returns true if it worked.
-- The text goes to <file>.tmp first and only replaces the file once it is written completely,
-- so a crash or a full disk while saving leaves the old file as it was.
local function writeJson(path, value)
	if FS and FS.CreateDirectory and not FS.Exists(CONFIG_DIR) then
		FS.CreateDirectory(CONFIG_DIR)
	end
	local text = encode(value)
	if Util.JsonPrettify then
		text = Util.JsonPrettify(text)
	end
	local tmp = path .. ".tmp"
	local f = io.open(tmp, "w")
	if not f then
		log("Could not write " .. path)
		return false
	end
	local written = f:write(text) and f:flush()
	local closed = f:close()
	if not written or not closed then
		os.remove(tmp)
		log("Could not write " .. path .. " (disk full?), the old file stays")
		return false
	end
	-- on Windows a rename doesn't replace a file that is there: remove it first
	if not os.rename(tmp, path) and not (os.remove(path) and os.rename(tmp, path)) then
		log("Could not replace " .. path .. ", the new data is in " .. tmp)
		return false
	end
	return true
end

-- Besides the settings, the file contains the defaults it was last written with
-- (_defaults). From that, loadConfig recognizes after an update which values are still
-- on the old default (-> they get the new one) and which someone changed (-> they stay).
-- That way simply installing an update is enough.
local function saveConfig()
	return writeJson(CONFIG_FILE, {
		server = Config.server,
		client = Config.client,
		_retired = next(Retired) and Retired or nil,
		_defaults = DEFAULTS,
		_version = VERSION,
	})
end

--== Settings across versions ===================================================
-- On every start the loaded config.json is merged with DEFAULTS:
--   * a new setting gets its default
--   * a value still on the default of the version that wrote the file (_defaults) moves to the
--     new default; a value someone changed stays
--   * nothing is thrown away: a setting this version doesn't know (removed or renamed), or a
--     value of the wrong type, is kept in config.json under _retired ("section.name" -> value)
--     and reported on the console. A rename (RENAMED) takes its value from there too, even
--     several versions later, and so does a setting that comes back under its old name.
-- tests/config_update_test.lua compares DEFAULTS with the last release: a setting that is gone
-- must be listed in RENAMED (new name -> old name) or REMOVED, so no value is lost by accident.

-- settings that were renamed: new name -> old name (the old value is taken over once)
local RENAMED = {
	client = {
		addApps = "addTimeApp", -- 0.15.0
		allowRopes = "allowGrab",
		winchSpeed = "grabSpeed",
		winchStrength = "grabStrength", -- 0.22.0
	},
}

-- settings that were dropped on purpose: name -> why (their values stay under _retired)
local REMOVED = {
	server = {},
	client = {
		syncDamage = "damage is left to BeamMP", -- 0.29.0
	},
}

local function wasDefault(section, key, value, recorded)
	local rec = type(recorded) == "table" and type(recorded[section]) == "table" and recorded[section] or nil
	return rec ~= nil and rec[key] ~= nil and rec[key] == value
end

-- Merges the loaded file with DEFAULTS (see above). Returns the settings, the retired values,
-- the list of settings that moved to a new default and the list of newly retired ones.
local function mergeConfig(loaded)
	loaded = type(loaded) == "table" and loaded or {}
	local retired = {}
	if type(loaded._retired) == "table" then
		for name, value in pairs(loaded._retired) do
			retired[name] = value
		end
	end
	local result, updated, newlyRetired = {}, {}, {}
	local function retire(name, value, why)
		retired[name] = value
		table.insert(newlyRetired, string.format("%s = %s (%s)", name, tostring(value), why))
	end
	for section, defaults in pairs(DEFAULTS) do
		result[section] = {}
		local values = type(loaded[section]) == "table" and loaded[section] or {}
		local renamedFrom = {}
		for key, default in pairs(defaults) do
			local value = values[key]
			local oldKey = (RENAMED[section] or {})[key]
			if oldKey then
				renamedFrom[oldKey] = true
				local oldName = section .. "." .. oldKey
				if value == nil then
					value = values[oldKey]
				end
				if value == nil then
					value = retired[oldName]
				end
				retired[oldName] = nil
			end
			-- a setting that comes back gets its old value
			local name = section .. "." .. key
			if value == nil and retired[name] ~= nil and type(retired[name]) == type(default) then
				value = retired[name]
			end
			if value ~= nil and type(value) ~= type(default) then
				retire(name, value, "expected a " .. type(default))
				value = nil
			end
			if value == nil then
				result[section][key] = default
			elseif value ~= default and wasDefault(section, key, value, loaded._defaults) then
				result[section][key] = default
				table.insert(
					updated,
					string.format("%s.%s: %s -> %s", section, key, tostring(value), tostring(default))
				)
			else
				result[section][key] = value
			end
			if value ~= nil then
				retired[name] = nil
			end
		end
		for key, value in pairs(values) do
			if defaults[key] == nil and not renamedFrom[key] then
				retire(section .. "." .. key, value, "not used by this version")
			end
		end
	end
	table.sort(updated)
	table.sort(newlyRetired)
	return result, retired, updated, newlyRetired
end

local function loadConfig()
	local loaded = nil
	local text = readFile(CONFIG_FILE)
	if text then
		local ok, value = pcall(Util.JsonDecode, text)
		if ok and type(value) == "table" then
			loaded = value
		else
			-- Don't just overwrite a broken file: back it up so nothing gets lost.
			local backup = CONFIG_FILE .. ".broken"
			local f = io.open(backup, "w")
			if f then
				f:write(text)
				f:close()
			end
			log("config.json is not valid JSON – saved as config.json.broken, using default settings")
		end
	end
	local updated, newlyRetired
	Config, Retired, updated, newlyRetired = mergeConfig(loaded)
	if #updated > 0 then
		log("Update: " .. #updated .. " setting(s) moved to the new default (values you changed are kept):")
		for _, line in ipairs(updated) do
			log("  " .. line)
		end
	end
	if #newlyRetired > 0 then
		log("Update: " .. #newlyRetired .. " setting(s) this version doesn't use, kept in config.json under _retired:")
		for _, line in ipairs(newlyRetired) do
			log("  " .. line)
		end
	end
	saveConfig() -- new settings and defaults show up in the file automatically this way
end

--== Save game mapping =========================================================
-- The saves live locally on every PC; their name comes from the server. So that a rename
-- on BeamMP doesn't "lose" the save, the server remembers the profile name from the first
-- join per BeamMP account (config/profiles.json). Existing profiles simply keep working.
-- Guests have no account: their profile is tied to the guest name.
--

local PROFILES_FILE = CONFIG_DIR .. "/profiles.json"
local profiles = {} -- BeamMP account ID (string) -> profile name

local function sanitizeProfile(name)
	local s = string.lower(tostring(name or "")):gsub("[^a-z0-9]", "")
	if s == "" then
		s = "careerconvoy"
	end
	return s
end

local function loadProfiles()
	local text = readFile(PROFILES_FILE)
	if not text then
		return
	end
	local ok, value = pcall(Util.JsonDecode, text)
	if ok and type(value) == "table" then
		profiles = {}
		for account, name in pairs(value) do
			if type(name) == "string" then
				profiles[tostring(account)] = sanitizeProfile(name)
			end
		end
	else
		log("profiles.json is not valid JSON – it will be rewritten on the next join")
	end
end

local function saveProfiles()
	writeJson(PROFILES_FILE, next(profiles) and profiles or {})
end

-- {account = "<id>"|nil, guest = bool}
local function identityOf(player_id)
	local guest = false
	if type(MP.IsPlayerGuest) == "function" then
		local ok, value = pcall(MP.IsPlayerGuest, player_id)
		guest = ok and value == true
	end
	local account = nil
	if type(MP.GetPlayerIdentifiers) == "function" then
		local ok, ids = pcall(MP.GetPlayerIdentifiers, player_id)
		if ok and type(ids) == "table" and ids.beammp ~= nil then
			account = tostring(ids.beammp):match("^%d+$")
		end
	end
	if guest then
		account = nil
	end
	return { account = account, guest = guest or account == nil }
end

-- Profile name for this player (without the server suffix; the client appends that).
local function profileFor(player_id, identity)
	if identity.account then
		local known = profiles[identity.account]
		if known then
			return known
		end
		local name = sanitizeProfile(playerName(player_id))
		profiles[identity.account] = name
		saveProfiles()
		return name
	end
	return sanitizeProfile(playerName(player_id))
end

--== Traffic shares ============================================================
-- Every player spawns their own traffic, and BeamMP shows it to everyone. So it doesn't get
-- too crowded with many players, there is a limit for the whole server
-- (server.roadTrafficTotal / parkedTrafficTotal). Up to the limit everyone gets the full
-- amount (client.roadTraffic / parkedTraffic); above it the limit is split evenly;
-- leftover cars go to the lowest player IDs. When the number of players changes, everyone
-- gets their new share immediately (sc_traffic).
--
-- On top of that, every share fits BeamMP's car limit (MaxCars in ServerConfig.toml, per
-- player). BeamMP refuses a player's car once they have that many (their first unicycle doesn't
-- count) and deletes it on their PC at once: a refused traffic car is gone from the game's
-- traffic, a refused car from the garage simply vanishes. Traffic counts as the player's cars,
-- all of the pool spawned at the career start (driving and parked share, plus the hidden reserve
-- for each), also the hidden part. So the pool stays OWN_CARS below the limit, which keeps room
-- for the player's own cars (the car they drive, more out of the garage, trailers, job and
-- mission vehicles). The visible traffic comes first; the reserve gets what is left.

-- Players who have already received settings, sorted by ID.
local function careerPlayerIds()
	local ids = {}
	for id, entry in pairs(players) do
		if entry.counted then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	return ids
end

local OWN_CARS = 10 -- cars per player kept free from traffic under BeamMP's car limit

-- BeamMP's car limit per player (MaxCars), or nil if this server can't tell.
local function maxCars()
	if type(MP.Get) ~= "function" or type(MP.Settings) ~= "table" or MP.Settings.MaxCars == nil then
		return nil
	end
	local ok, n = pcall(MP.Get, MP.Settings.MaxCars)
	if not ok or type(n) ~= "number" or n ~= n or n < 1 then
		return nil
	end
	return math.floor(n)
end

-- Driving, parked and reserve traffic of one player, fitted under the car limit. The fourth
-- value is true if the visible traffic had to shrink.
local function fitToCarLimit(road, parked, reserve)
	local limit = maxCars()
	if not limit then
		return road, parked, reserve, false
	end
	local room = math.max(0, limit - OWN_CARS)
	local shrunk = false
	if road + parked > room then
		-- both kinds shrink by the same factor
		local fitRoad = math.floor(room * road / (road + parked))
		road, parked, shrunk = fitRoad, room - fitRoad, true
	end
	-- the pool has the reserve twice (driving and parked)
	reserve = math.min(reserve, math.floor((room - road - parked) / 2))
	return road, parked, reserve, shrunk
end

-- A player's share: perPlayer each, until all together exceed `total`.
local function shareOf(perPlayer, total, ids, player_id)
	perPlayer = clampInt(perPlayer, 0, 50)
	total = clampInt(total, 0, 400)
	local n = #ids
	if total == 0 or n == 0 or perPlayer * n <= total then
		return perPlayer
	end
	local each = math.floor(total / n)
	local spare = total - each * n
	for i, id in ipairs(ids) do
		if id == player_id then
			return math.min(perPlayer, each + (i <= spare and 1 or 0))
		end
	end
	return math.min(perPlayer, each)
end

-- {road, parked, reserve} for this player, and true if the car limit made it smaller.
local function trafficShareFor(player_id)
	local ids = careerPlayerIds()
	local road, parked, reserve, limited = fitToCarLimit(
		shareOf(Config.client.roadTraffic, Config.server.roadTrafficTotal, ids, player_id),
		shareOf(Config.client.parkedTraffic, Config.server.parkedTrafficTotal, ids, player_id),
		clampInt(Config.client.trafficReserve, 0, 50)
	)
	return { road = road, parked = parked, reserve = reserve }, limited
end

-- One log line whenever the car limit starts or stops making the traffic smaller than set.
local carLimitNote = nil

local function checkCarLimit()
	local limit = maxCars()
	local road = clampInt(Config.client.roadTraffic, 0, 50)
	local parked = clampInt(Config.client.parkedTraffic, 0, 50)
	local reserve = clampInt(Config.client.trafficReserve, 0, 50)
	local fitRoad, fitParked, fitReserve = fitToCarLimit(road, parked, reserve)
	local note
	if not limit then
		note = "car limit: unknown on this server version, traffic is not checked against MaxCars"
	elseif fitRoad + fitParked + 2 * fitReserve < road + parked + 2 * reserve then
		note = string.format(
			"car limit: MaxCars = %d leaves room for %d traffic cars per player, so traffic is reduced "
				.. "to %d driving + %d parked (reserve %d). For the full amount set MaxCars to at least %d.",
			limit,
			math.max(0, limit - OWN_CARS),
			fitRoad,
			fitParked,
			fitReserve,
			road + parked + 2 * reserve + OWN_CARS
		)
	else
		note = string.format("car limit: MaxCars = %d, traffic fits", limit)
	end
	if note ~= carLimitNote then
		carLimitNote = note
		log(note)
	end
end

-- Sends every player with a running career their new share if it changed.
local function updateTrafficShares()
	checkCarLimit()
	for _, id in ipairs(careerPlayerIds()) do
		local share = trafficShareFor(id)
		local last = sharesSent[id]
		if isConnected(id) and last and (last.road ~= share.road or last.parked ~= share.parked) then
			sharesSent[id] = share
			send(id, "sc_traffic", share)
		end
	end
end

--== Vehicle states ============================================================
-- The career often hides your own cars (garage, dealer, missions, the traffic reserve); BeamMP
-- doesn't sync that. So every client reports its own cars regularly (visible, traffic);
-- the server keeps the list (vehicleStates) and sends only real changes to everyone else.
-- New players get the whole list on join.

-- A client may only report its own vehicles ("<its player_id>-<vehicle_id>").
local function ownsVehicle(player_id, serverVehicleID)
	if type(serverVehicleID) ~= "string" then
		return false
	end
	local owner = serverVehicleID:match("^(%d+)%-%d+$")
	return owner ~= nil and tonumber(owner) == tonumber(player_id)
end

-- Sends states to everyone (except `except`, usually the sender).
local function broadcastStates(states, except)
	local data = encode(states)
	for id in pairs(players) do
		if id ~= except and MP.IsPlayerConnected(id) then
			MP.TriggerClientEvent(id, "sc_vehStates", data)
		end
	end
end

--== Time of day ===============================================================
-- The server runs the clock: timeState.hour was valid at time timeState.at. Day and night
-- run at their own speed (game hours per real second); the clock is computed ahead piece by
-- piece up to the next boundary (day start / night start). Players sync every 30 s and
-- switch to the other speed themselves when day/night changes.
-- Real time (server.realtimeSync): the clock is the server's local time instead.

local timeState = nil
local REAL_DAY_SECONDS = 24 * 60 * 60

-- Time zones for server.realtimeZone: hours from UTC in winter, and the summer time rule.
-- Lua has no time zone database, so the rules are computed here (in UTC):
--   eu  last Sunday of March 01:00 UTC to last Sunday of October 01:00 UTC
--   us  second Sunday of March 2:00 to first Sunday of November 2:00 (local time)
--   au  first Sunday of October 2:00 to first Sunday of April 3:00 (local time, southern half)
local TIME_ZONES = {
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
	local name = tostring(Config.server.realtimeZone or "")
	if name == "" then
		return nil
	end
	if TIME_ZONES[name] then
		return TIME_ZONES[name]
	end
	local sign, h, m = name:match("^UTC([+-])(%d+):?(%d*)$")
	if sign then
		return { (tonumber(h) + (tonumber(m) or 0) / 60) * (sign == "-" and -1 or 1) }
	end
	if warnedZone ~= name then
		warnedZone = name
		log('unknown time zone "' .. name .. "\" in server.realtimeZone – using the server's local time")
	end
	return nil
end

-- For messages: the zone that real time uses.
local function zoneLabel()
	return timeZone() and tostring(Config.server.realtimeZone) or "server clock"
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
	return Config.server.realtimeSync == true
end

-- {dayStart, nightStart, daySpeed, nightSpeed} or nil when time stands still.
local function timePhases()
	local dayStart = tonumber(Config.server.dayStartHour) or 6
	local nightStart = tonumber(Config.server.nightStartHour) or 20
	if not (dayStart >= 0 and dayStart < nightStart and nightStart < 24) then
		dayStart, nightStart = 6, 20
	end
	local dayMin = tonumber(Config.server.dayMinutes) or 0
	local nightMin = tonumber(Config.server.nightMinutes) or 0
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
	if not timeState then
		timeState = { hour = (tonumber(Config.server.startHour) or 10) % 24, at = now() }
	end
	local ph = timePhases()
	if not ph or Config.server.timePaused == true then
		return timeState.hour
	end
	return advance(timeState.hour, now() - timeState.at, ph)
end

local function setHour(hour)
	timeState = { hour = hour % 24, at = now() }
end

-- Before changing the speed: pin the current time, otherwise it jumps.
local function rebaseTime()
	setHour(currentHour())
end

-- dayLength = length of a whole day in real seconds at the respective speed
-- (that's how BeamNG calculates); depending on the time, the client uses dayLengthDay or -Night.
local function timePayload()
	local ph = timePhases()
	local hour = currentHour()
	-- For the UI window: configured lengths and whether players may control them.
	local paused = Config.server.timePaused == true
	local extra = {
		dayMinutes = tonumber(Config.server.dayMinutes) or 0,
		nightMinutes = tonumber(Config.server.nightMinutes) or 0,
		canControl = Config.server.allowPlayerTimeControl == true,
		paused = paused,
		realtime = false,
	}
	local payload
	if realtimeOn() then
		local dayStart = tonumber(Config.server.dayStartHour) or 6
		local nightStart = tonumber(Config.server.nightStartHour) or 20
		if ph then
			dayStart, nightStart = ph.dayStart, ph.nightStart
		end
		payload = {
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
		payload = {
			hour = hour,
			play = false,
			dayLength = 0,
			dayStart = tonumber(Config.server.dayStartHour) or 6,
			nightStart = tonumber(Config.server.nightStartHour) or 20,
		}
	else
		local lenDay, lenNight = 24 / ph.daySpeed, 24 / ph.nightSpeed
		payload = {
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
		payload[k] = v
	end
	return payload
end

local function sendTime(player_id)
	if Config.client.syncTimeOfDay ~= true then
		return
	end
	send(player_id, "sc_time", timePayload())
end

local function formatHour(hour)
	local h = math.floor(hour)
	local m = math.floor((hour - h) * 60 + 0.5)
	if m == 60 then
		h, m = (h + 1) % 24, 0
	end
	return string.format("%02d:%02d", h, m)
end

local TIME_KEYS = {
	dayMinutes = true,
	nightMinutes = true,
	dayStartHour = true,
	nightStartHour = true,
	timePaused = true,
	realtimeSync = true,
}

-- Real time on/off. Off: pin the real time first, so the clock runs on from there without
-- a jump. On: a pause no longer applies, so it is lifted.
local function setRealtime(on)
	if realtimeOn() == on then
		return false
	end
	rebaseTime()
	Config.server.realtimeSync = on
	if on then
		Config.server.timePaused = false
	end
	saveConfig()
	return true
end

-- Pause/resume the clock. Pin the current time first, so it stops exactly there
-- or runs on from there.
local function setPaused(paused)
	if (Config.server.timePaused == true) == paused then
		return false
	end
	rebaseTime()
	Config.server.timePaused = paused
	saveConfig()
	return true
end

-- New time/lengths immediately to all players with a running career.
local function sendTimeToAll()
	for id, entry in pairs(players) do
		if entry.careerActive and MP.IsPlayerConnected(id) then
			sendTime(id)
		end
	end
end

--== Settings for one player ===================================================
-- What the client gets (sc_config on join, sc_configUpdate on changes): all client.*
-- settings, its traffic share, and under "ui" the server values that the Career-Convoy
-- menu shows.

local function settingsFor(player_id)
	local settings = {}
	for key, value in pairs(Config.client) do
		settings[key] = value
	end
	settings.trafficShare = trafficShareFor(player_id)
	settings.serverVersion = VERSION
	local entry = players[player_id]
	if entry then
		settings.profileBase = entry.profile
		settings.isGuest = entry.guest
	end
	local count = 0
	for _, e in pairs(players) do
		if e.counted then
			count = count + 1
		end
	end
	settings.ui = {
		roadTrafficTotal = Config.server.roadTrafficTotal,
		parkedTrafficTotal = Config.server.parkedTrafficTotal,
		trafficSignalSync = Config.server.trafficSignalSync,
		allowPlayerSettings = Config.server.allowPlayerSettings == true,
		allowTeleport = Config.server.allowTeleport == true,
		jobs = Config.server.jobs == true,
		players = count,
	}
	return settings
end

-- New settings to everyone who is already playing.
local function sendSettingsToAll()
	checkCarLimit()
	for id, entry in pairs(players) do
		if entry.counted and MP.IsPlayerConnected(id) then
			local settings = settingsFor(id)
			sharesSent[id] = settings.trafficShare
			send(id, "sc_configUpdate", settings)
		end
	end
end

--== Fuel prices (shared economy) ==============================================
-- discounts[station][fuel] = discount in percent (0..fuelMaxDiscount). Station = ID of the
-- gas station as in the game (freeroam_facilities gasStations), fuel = "gasoline" | "diesel".
-- Saved in config/fuelprices.json, sent to everyone as sc_fuelPrices {enabled, factors}.
local FUEL_FILE = CONFIG_DIR .. "/fuelprices.json"
local FUEL_TYPES = { gasoline = true, diesel = true }
local fuelDiscounts = {}
local fuelRecoveryElapsed = 0

local function loadFuel()
	local text = readFile(FUEL_FILE)
	if not text then
		return
	end
	local ok, value = pcall(Util.JsonDecode, text)
	if not ok or type(value) ~= "table" then
		log("fuelprices.json is not valid JSON – starting with normal prices")
		return
	end
	fuelDiscounts = {}
	for station, fuels in pairs(value) do
		if type(fuels) == "table" then
			for fuel, d in pairs(fuels) do
				if FUEL_TYPES[fuel] and tonumber(d) and tonumber(d) > 0 then
					fuelDiscounts[station] = fuelDiscounts[station] or {}
					fuelDiscounts[station][fuel] = tonumber(d)
				end
			end
		end
	end
end

local function saveFuel()
	writeJson(FUEL_FILE, next(fuelDiscounts) and fuelDiscounts or {})
end

local function fuelPayload()
	local factors = {}
	for station, fuels in pairs(fuelDiscounts) do
		factors[station] = {}
		for fuel, d in pairs(fuels) do
			factors[station][fuel] = 1 - d / 100
		end
	end
	return { enabled = Config.server.fuelEconomy == true, factors = factors }
end

local function sendFuel(player_id)
	send(player_id, "sc_fuelPrices", fuelPayload())
end

local function sendFuelToAll()
	local data = encode(fuelPayload())
	for id, entry in pairs(players) do
		if entry.careerActive and MP.IsPlayerConnected(id) then
			MP.TriggerClientEvent(id, "sc_fuelPrices", data)
		end
	end
end

-- A client reports its own fuel delivery: {station, fuel, amount, stationName?}
local FUEL_MAX_AMOUNT = 100000
function sc_fuelDelivered(player_id, data)
	local entry = players[player_id]
	local msg = decodeTable(data)
	if not entry or not entry.careerActive or not msg or Config.server.fuelEconomy ~= true then
		return
	end
	local station, fuel, amount = msg.station, msg.fuel, tonumber(msg.amount)
	if type(station) ~= "string" or #station == 0 or #station > 64 or not FUEL_TYPES[fuel] then
		return
	end
	if not amount or amount ~= amount or amount <= 0 then
		return
	end
	amount = math.min(amount, FUEL_MAX_AMOUNT)
	local perStep = math.max(1, tonumber(Config.server.fuelLitersPerStep) or 1000)
	local maxD = math.max(0, math.min(90, tonumber(Config.server.fuelMaxDiscount) or 30))
	local add = amount / perStep * (tonumber(Config.server.fuelDiscountPerStep) or 5)
	fuelDiscounts[station] = fuelDiscounts[station] or {}
	local before = fuelDiscounts[station][fuel] or 0
	local after = math.min(maxD, before + add)
	fuelDiscounts[station][fuel] = after
	saveFuel()
	sendFuelToAll()
	local name = type(msg.stationName) == "string" and msg.stationName ~= "" and msg.stationName:sub(1, 64) or station
	log(
		string.format(
			"%s delivered %d l %s to %s: discount %.1f%% -> %.1f%%",
			playerName(player_id),
			amount,
			fuel,
			station,
			before,
			after
		)
	)
	for id, e in pairs(players) do
		if e.careerActive and MP.IsPlayerConnected(id) then
			notify(
				id,
				string.format(
					"%s delivered %d l of %s to %s – %s there is now %d%% cheaper",
					playerName(player_id),
					math.floor(amount + 0.5),
					fuel,
					name,
					fuel,
					math.floor(after + 0.5)
				),
				"local_gas_station"
			)
		end
	end
end

-- Every second: discounts drop slowly (prices return to the normal price).
local function fuelRecoveryTick(dt)
	if Config.server.fuelEconomy ~= true or not next(fuelDiscounts) then
		return
	end
	fuelRecoveryElapsed = fuelRecoveryElapsed + dt
	local every = math.max(0.1, tonumber(Config.server.fuelRecoveryMinutes) or 5) * 60
	if fuelRecoveryElapsed < every then
		return
	end
	fuelRecoveryElapsed = 0
	local step = math.max(0, tonumber(Config.server.fuelRecoveryPercent) or 1)
	if step == 0 then
		return
	end
	for station, fuels in pairs(fuelDiscounts) do
		for fuel, d in pairs(fuels) do
			fuels[fuel] = d - step > 0.01 and d - step or nil
		end
		if not next(fuels) then
			fuelDiscounts[station] = nil
		end
	end
	saveFuel()
	sendFuelToAll()
end

--== Jobs ======================================================================
-- The server keeps one list for everyone; the clients make the jobs up (they know the map: road
-- network, repair shops, vehicles) when the server asks one of them (sc_jobGenerate) – one whose
-- client has that job type (it tells its job types in sc_jobsRequest). A job goes
-- to the first player who takes it, is paid once (a payout, see "Payouts of jobs") and is open
-- again if that player leaves, gives up or runs out of time.
-- What a job is about is up to its job type on the client (jobs.lua, towJobs.lua, taxiJobs.lua); the server only
-- knows what every job has:
-- job = {id, type ("tow"), tier (1.., see "Job levels"), title (e.g. the vehicle),
--        pos = {x, y, z} (where it starts), dest = {name, pos = {x, y, z}}, length (m), pay (at
--        level 1), data (the type's own fields, passed on as they are, at most JOB_DATA_MAX bytes
--        as JSON), takenBy (player id), takenAt}
-- Enough jobs for everyone: per job type, the open jobs are kept at server.jobsOpen for tier 1 and
-- for the highest tier each player on the server can take (wantedTiers). A job type and tier that
-- got no job after it was asked for (no place for it on this map) waits JOB_RETRY s, so the others
-- don't wait for it.
local JOB_ASK_EVERY = 5 -- s between two requests for a new job
local JOB_RETRY = 30 -- s before a job type and tier is asked for again when no job of it came
local JOB_TEXT_MAX = 128
local JOB_DATA_MAX = 2048
local JOB_TYPES_MAX = 16 -- job types one client may tell
local jobAskedAt = -math.huge
local jobAsks = {} -- "type|tier" -> when it was asked for, until a job of it comes

local function jobsEnabled()
	return Config.server.jobs == true
end

local function jobsOpen()
	return math.max(0, tonumber(Config.server.jobsOpen) or 3)
end

--== Job levels ==================================================================
-- Every player has a level per job type. The server keeps it (config/progress.json, per profile
-- like payouts.json) and is the referee: the shared job list decides who gets which job, so a
-- level must not come from a client. A client's save only keeps a copy to show (jobs.lua).
-- The rules come from LEVEL_RULES: the same for every job type, unless a job type has its own
-- (LEVEL_RULES_BY_TYPE, only the values that differ):
--   tierLevel  every job has a tier; tier t can be taken from level tierLevel[t]
--   bonus      the job's pay + bonus per level above 1: everyone sees their own pay
--   tierXp     tierXp[tier] x the share of the pay that was earned (new damage costs XP too);
--              lowTierXp of it for a job two or more tiers below the highest one you can take
--   level      follows from the XP (levelXp: xpBase x (level - 1)^1.5), at most maxLevel
-- progress[profile][type] = {xp, level, stats = {done, givenUp, earned, deducted, bestTier},
--                            history = {{at, job, tier, pay, deduction, xp, levelAfter}, ...}}
--                            (the last HISTORY_MAX jobs, newest first)
local PROGRESS_FILE = CONFIG_DIR .. "/progress.json"
local LEVEL_RULES = {
	tierLevel = { 1, 3, 5, 8 },
	tierXp = { 40, 70, 110, 160 },
	maxLevel = 10,
	xpBase = 100,
	bonus = 0.05,
	lowTierXp = 0.5,
}
-- job type -> the rules that differ from LEVEL_RULES, e.g. delivery = {tierLevel = {1, 4, 7}, tierXp = {50, 90, 140}}
local LEVEL_RULES_BY_TYPE = {
	-- a taxi ride is easier than a tow, and a smooth one earns a tip: a smaller level bonus
	taxi = { bonus = 0.03 },
}
local HISTORY_MAX = 20
-- job types seen (in progress.json, from a client or in an offer): everyone sees their level in them
local knownTypes = {}

-- The level rules of a job type: LEVEL_RULES with the type's own values over them.
local function rulesOf(kind)
	local own = LEVEL_RULES_BY_TYPE[kind]
	if not own then
		return LEVEL_RULES
	end
	local rules = {}
	for k, v in pairs(LEVEL_RULES) do
		rules[k] = own[k] ~= nil and own[k] or v
	end
	return rules
end

-- The XP a level needs.
local function levelXp(rules, level)
	return math.floor(rules.xpBase * (level - 1) ^ 1.5 + 0.5)
end

local function levelOf(rules, xp)
	local level = 1
	while level < rules.maxLevel and xp >= levelXp(rules, level + 1) do
		level = level + 1
	end
	return level
end

-- The highest tier this level can take.
local function topTier(rules, level)
	local tier = 1
	for t, needed in ipairs(rules.tierLevel) do
		if level >= needed then
			tier = t
		end
	end
	return tier
end

-- The level a tier needs, or nil for a tier the job type doesn't have.
local function tierLevel(kind, tier)
	return rulesOf(kind).tierLevel[tier]
end

local function profileOf(player_id)
	local entry = players[player_id]
	return entry and (entry.profile or sanitizeProfile(playerName(player_id))) or nil
end

-- A player's progress in a job type; with create, it is added to progress (a new player: level 1).
local function progressOf(profile, kind, create)
	local mine = profile and progress[profile]
	local p = mine and mine[kind]
	if p then
		return p
	end
	p = { xp = 0, level = 1, stats = { done = 0, givenUp = 0, earned = 0, deducted = 0, bestTier = 0 }, history = {} }
	if create and profile then
		progress[profile] = mine or {}
		progress[profile][kind] = p
	end
	return p
end

local function levelFor(player_id, kind)
	return progressOf(profileOf(player_id), kind).level
end

-- The pay of a job for a player of this level.
local function payAt(job, level)
	local pay = job.pay * (1 + rulesOf(job.type).bonus * (level - 1))
	return math.floor(math.min(tonumber(Config.server.jobPayMax) or 5000, pay) + 0.5)
end

-- The XP a job gives a player of this level when all of its pay is earned (not rounded).
local function xpAt(job, level)
	local rules = rulesOf(job.type)
	local xp = rules.tierXp[job.tier] or rules.tierXp[1]
	if topTier(rules, level) - job.tier >= 2 then
		xp = xp * rules.lowTierXp
	end
	return xp
end

local function saveProgress()
	writeJson(PROGRESS_FILE, { version = 1, profiles = progress })
end

local function loadProgress()
	local raw = readFile(PROGRESS_FILE)
	if not raw then
		return
	end
	local ok, value = pcall(Util.JsonDecode, raw)
	if not ok or type(value) ~= "table" or type(value.profiles) ~= "table" then
		local f = io.open(PROGRESS_FILE .. ".broken", "w")
		if f then
			f:write(raw)
			f:close()
		end
		log("progress.json is not valid JSON – saved as progress.json.broken, job levels start over")
		return
	end
	progress = {}
	for profile, kinds in pairs(value.profiles) do
		if type(profile) == "string" and type(kinds) == "table" then
			for kind, p in pairs(kinds) do
				local xp = type(p) == "table" and tonumber(p.xp)
				if type(kind) == "string" and xp and xp >= 0 then
					local entry = progressOf(profile, kind, true)
					entry.xp, entry.level = xp, levelOf(rulesOf(kind), xp)
					local stats = type(p.stats) == "table" and p.stats or {}
					for k in pairs(entry.stats) do
						entry.stats[k] = tonumber(stats[k]) or 0
					end
					entry.history = type(p.history) == "table" and p.history or {}
					knownTypes[kind] = true
				end
			end
		end
	end
end

-- A player's levels for the Jobs app: type -> {level, xp, from, to} (from/to: the XP of this level
-- and the next one; to = nil at the top level). Every known job type, level 1 without progress.
local function levelsFor(player_id)
	local out = {}
	for kind in pairs(knownTypes) do
		local p, rules = progressOf(profileOf(player_id), kind), rulesOf(kind)
		out[kind] = {
			level = p.level,
			xp = p.xp,
			from = levelXp(rules, p.level),
			to = p.level < rules.maxLevel and levelXp(rules, p.level + 1) or nil,
		}
	end
	return out
end

-- A finished job (share: of the pay earned, 0..1): XP and stats for the taker. Returns the XP, the level, whether it rose and
-- whether a new tier opened.
local function addJobXp(player_id, job, share, pay, deduction)
	local kind = job.type
	local p = progressOf(profileOf(player_id), kind, true)
	local rules = rulesOf(kind)
	local before, levelBefore = topTier(rules, p.level), p.level
	local xp = math.floor(xpAt(job, p.level) * share + 0.5)
	p.xp = p.xp + xp
	p.level = levelOf(rules, p.xp)
	p.stats.done = p.stats.done + 1
	p.stats.earned = p.stats.earned + pay
	p.stats.deducted = p.stats.deducted + deduction
	p.stats.bestTier = math.max(p.stats.bestTier, job.tier)
	table.insert(p.history, 1, {
		at = os.time(),
		job = job.id,
		tier = job.tier,
		pay = pay,
		deduction = deduction,
		xp = xp,
		levelAfter = p.level,
	})
	while #p.history > HISTORY_MAX do
		table.remove(p.history)
	end
	saveProgress()
	return xp, p.level, p.level > levelBefore, topTier(rules, p.level) > before
end

local function addGivenUp(player_id, kind)
	if not player_id or not kind then
		return
	end
	local p = progressOf(profileOf(player_id), kind, true)
	p.stats.givenUp = p.stats.givenUp + 1
	saveProgress()
end

--== Licenses ====================================================================
-- Players buy licenses at the license office (licenses.lua on the client). The server keeps the
-- licenses for sale and their prices (LICENSES) and who owns which (config/licenses.json, per
-- profile like progress.json), so a client can't make up a license or pay less.
-- Money lives in the buyer's save, so for a purchase the server asks the buyer's
-- client to debit the price (sc_licenseCharge); once it answers ok (sc_licenseChargeResult),
-- the license is theirs. No answer within PURCHASE_TIMEOUT s: the purchase is dropped.
-- A license with a jobType is needed to take jobs of that type (sc_jobTake); the Jobs app shows
-- which one is missing.
-- licenses[profile][id] = {at (os.time() of the purchase), price}
local LICENSES_FILE = CONFIG_DIR .. "/licenses.json"
-- the licenses for sale, in the order of the shop; price in $; jobType: the jobs it allows
local LICENSES = {
	{ id = "towing", name = "Towing License", price = 5000, jobType = "tow" },
	{ id = "taxi", name = "Taxi License", price = 5000, jobType = "taxi" },
}
local PURCHASE_TIMEOUT = 30
local licenses = {}
local purchases = {} -- purchase id -> {id, player, license, createdAt}
local purchaseSeq = 0

local function licenseById(id)
	for _, l in ipairs(LICENSES) do
		if l.id == id then
			return l
		end
	end
	return nil
end

local function saveLicenses()
	writeJson(LICENSES_FILE, { version = 1, profiles = licenses })
end

local function loadLicenses()
	local raw = readFile(LICENSES_FILE)
	if not raw then
		return
	end
	local ok, value = pcall(Util.JsonDecode, raw)
	if not ok or type(value) ~= "table" or type(value.profiles) ~= "table" then
		local f = io.open(LICENSES_FILE .. ".broken", "w")
		if f then
			f:write(raw)
			f:close()
		end
		log("licenses.json is not valid JSON – saved as licenses.json.broken, nobody owns a license now")
		return
	end
	licenses = {}
	for profile, owned in pairs(value.profiles) do
		if type(profile) == "string" and type(owned) == "table" then
			for id, l in pairs(owned) do
				if type(id) == "string" and type(l) == "table" then
					licenses[profile] = licenses[profile] or {}
					licenses[profile][id] = { at = tonumber(l.at) or 0, price = tonumber(l.price) or 0 }
				end
			end
		end
	end
end

local function owns(profile, id)
	return profile ~= nil and licenses[profile] ~= nil and licenses[profile][id] ~= nil
end

-- The license a player is missing for jobs of this type, or nil (owned, or none needed).
local function missingLicense(player_id, jobType)
	for _, l in ipairs(LICENSES) do
		if l.jobType == jobType and not owns(profileOf(player_id), l.id) then
			return l
		end
	end
	return nil
end

local function pendingPurchase(player_id)
	for _, p in pairs(purchases) do
		if p.player == player_id then
			return p
		end
	end
	return nil
end

-- The shop for this player: {list = [{id, name, price, jobType, owned, buying}], message}
local function sendLicenses(player_id, message)
	local profile, pending = profileOf(player_id), pendingPurchase(player_id)
	local list = {}
	for _, l in ipairs(LICENSES) do
		table.insert(list, {
			id = l.id,
			name = l.name,
			price = l.price,
			jobType = l.jobType,
			owned = owns(profile, l.id),
			buying = pending ~= nil and pending.license == l.id,
		})
	end
	send(player_id, "sc_licenses", { list = list, message = message })
end

function sc_licensesRequest(player_id)
	if players[player_id] then
		sendLicenses(player_id)
	end
end

-- The player wants a license: {license}
function sc_licenseBuy(player_id, data)
	local entry = players[player_id]
	local msg = decodeTable(data)
	local l = msg and licenseById(msg.license)
	if not entry or not l then
		return
	end
	if not entry.careerActive then
		sendLicenses(player_id, "Your career is not running yet.")
		return
	end
	if owns(profileOf(player_id), l.id) then
		sendLicenses(player_id)
		return
	end
	if pendingPurchase(player_id) then
		sendLicenses(player_id, "Your last purchase is still going.")
		return
	end
	purchaseSeq = purchaseSeq + 1
	local id = string.format("%d-%d", math.floor(now() * 1000), purchaseSeq)
	purchases[id] = { id = id, player = player_id, license = l.id, createdAt = now() }
	send(player_id, "sc_licenseCharge", { id = id, license = l.id, name = l.name, price = l.price })
	sendLicenses(player_id)
end

-- The client debited the price (or not): {id, ok, reason}
function sc_licenseChargeResult(player_id, data)
	local msg = decodeTable(data)
	local p = msg and type(msg.id) == "string" and purchases[msg.id]
	if not p or p.player ~= player_id then
		return
	end
	purchases[p.id] = nil
	local l = licenseById(p.license)
	if msg.ok ~= true then
		sendLicenses(player_id, tostring(msg.reason or "Not enough money."))
		return
	end
	local profile = profileOf(player_id)
	licenses[profile] = licenses[profile] or {}
	licenses[profile][l.id] = { at = os.time(), price = l.price }
	saveLicenses()
	log(string.format("%s bought the %s for $%d", playerName(player_id), l.name, l.price))
	sendLicenses(player_id)
	notify(player_id, l.name .. " bought!", "check")
end

-- Every second: purchases without an answer are dropped (nothing was debited, or the player is gone).
local function licensesTick()
	for id, p in pairs(purchases) do
		if now() - p.createdAt > PURCHASE_TIMEOUT then
			purchases[id] = nil
			if isConnected(p.player) then
				sendLicenses(p.player, "Purchase failed. Try again.")
			end
		end
	end
end

local function licensesLeave(player_id)
	for id, p in pairs(purchases) do
		if p.player == player_id then
			purchases[id] = nil
		end
	end
end

--== Jobs (continued) ==============================================================

local function vecOf(v, withZ)
	if type(v) ~= "table" then
		return nil
	end
	local x, y, z = tonumber(v.x), tonumber(v.y), tonumber(v.z)
	if not x or not y or x ~= x or y ~= y or (withZ and (not z or z ~= z)) then
		return nil
	end
	if math.abs(x) > 1e6 or math.abs(y) > 1e6 or (z and math.abs(z) > 1e6) then
		return nil
	end
	return { x = x, y = y, z = z }
end

local function text(v)
	if type(v) ~= "string" or v == "" then
		return nil
	end
	return v:sub(1, JOB_TEXT_MAX)
end

-- A job type's id: a short word.
local function jobType(v)
	if type(v) ~= "string" or #v > 32 or not v:match("^%a[%w_]*$") then
		return nil
	end
	return v
end

-- A job type's own fields: a table, small enough.
local function jobData(v)
	if v == nil then
		return {}
	end
	if type(v) ~= "table" then
		return nil
	end
	local ok, json = pcall(encode, v)
	if not ok or type(json) ~= "string" or #json > JOB_DATA_MAX then
		return nil
	end
	return v
end

-- open jobs of a job type and tier
local function openJobCount(kind, tier)
	local n = 0
	for _, job in pairs(jobs) do
		if not job.takenBy and job.type == kind and job.tier == tier then
			n = n + 1
		end
	end
	return n
end

-- The players whose client can make up jobs of this type (sorted).
local function jobMakers(kind)
	local ids = {}
	for id, entry in pairs(players) do
		if entry.careerActive and entry.jobTypes and entry.jobTypes[kind] and MP.IsPlayerConnected(id) then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	return ids
end

-- The tiers to keep stocked: per job type a player's client can make up, tier 1 and the highest
-- tier of every player on the server. {{type, tier, open}}, the emptiest first.
local function wantedTiers()
	local wanted, seen = {}, {}
	local function want(kind, tier)
		local key = kind .. "|" .. tier
		if seen[key] then
			return
		end
		seen[key] = true
		table.insert(wanted, { type = kind, tier = tier, open = openJobCount(kind, tier) })
	end
	for kind in pairs(knownTypes) do
		if #jobMakers(kind) > 0 then
			want(kind, 1)
			for id, entry in pairs(players) do
				if entry.careerActive and MP.IsPlayerConnected(id) then
					want(kind, topTier(rulesOf(kind), levelFor(id, kind)))
				end
			end
		end
	end
	table.sort(wanted, function(a, b)
		if a.open ~= b.open then
			return a.open < b.open
		end
		if a.type ~= b.type then
			return a.type < b.type
		end
		return a.tier < b.tier
	end)
	return wanted
end

local function jobFor(job, player_id)
	local level = levelFor(player_id, job.type)
	local minLevel = tierLevel(job.type, job.tier) or 1
	return {
		id = job.id,
		type = job.type,
		tier = job.tier,
		minLevel = minLevel,
		locked = level < minLevel,
		title = job.title,
		pos = job.pos,
		dest = job.dest,
		length = job.length,
		pay = payAt(job, level),
		xp = math.floor(xpAt(job, level) + 0.5),
		data = job.data,
		state = job.takenBy == nil and "open" or (job.takenBy == player_id and "mine" or "taken"),
		takenBy = job.takenBy and playerName(job.takenBy) or nil,
	}
end

local function jobsPayload(player_id)
	local list = {}
	if jobsEnabled() then
		for _, job in pairs(jobs) do
			table.insert(list, jobFor(job, player_id))
		end
		table.sort(list, function(a, b)
			return a.id < b.id
		end)
	end
	return { enabled = jobsEnabled(), jobs = list, levels = levelsFor(player_id) }
end

local function sendJobs(player_id)
	send(player_id, "sc_jobs", jobsPayload(player_id))
end

local function sendJobsToAll()
	for id, entry in pairs(players) do
		if entry.careerActive and MP.IsPlayerConnected(id) then
			sendJobs(id)
		end
	end
end

local function reopenJob(job, why)
	local taker = job.takenBy
	addGivenUp(taker, job.type)
	job.takenBy, job.takenAt = nil, nil
	log(string.format("job %d is open again (%s)", job.id, why))
	if taker and MP.IsPlayerConnected(taker) then
		notify(taker, "Job cancelled: " .. why, "warning")
	end
end

-- The Jobs app wants the list: {types = the job types this client can make up}. The client sends
-- it when its career starts, before it reports the start (sc_careerResult): the types are kept
-- even then, the list follows with the report.
function sc_jobsRequest(player_id, data)
	local entry = players[player_id]
	if not entry then
		return
	end
	local msg = decodeTable(data)
	if msg and type(msg.types) == "table" then
		entry.jobTypes = {}
		local count = 0
		for _, v in pairs(msg.types) do -- pairs: whatever the decoder numbers the list from
			local kind = jobType(v)
			if kind and count < JOB_TYPES_MAX then
				count = count + 1
				entry.jobTypes[kind] = true
				knownTypes[kind] = true
			end
		end
	end
	if entry.careerActive then
		sendJobs(player_id)
	end
end

-- A client made up a job (after sc_jobGenerate).
function sc_jobOffer(player_id, data)
	local entry = players[player_id]
	local msg = decodeTable(data)
	if not entry or not entry.careerActive or not msg or not jobsEnabled() then
		return
	end
	local dest = msg.dest
	local kind, title, data = jobType(msg.type), text(msg.title), jobData(msg.data)
	local tier = tonumber(msg.tier)
	local pos = vecOf(msg.pos, true)
	local destPos = type(dest) == "table" and vecOf(dest.pos, true)
	local length, pay = tonumber(msg.length), tonumber(msg.pay)
	if
		not (kind and title and data and tier and tierLevel(kind, tier) and pos and destPos and length and pay)
		or length ~= length
		or pay ~= pay
	then
		return
	end
	jobAsks[kind .. "|" .. tier] = nil
	if openJobCount(kind, tier) >= jobsOpen() then
		return
	end
	knownTypes[kind] = true
	jobSeq = jobSeq + 1
	local job = {
		id = jobSeq,
		type = kind,
		tier = tier,
		title = title,
		data = data,
		pos = pos,
		dest = { name = text(dest.name) or "Destination", pos = destPos },
		length = math.max(0, math.min(1e5, length)),
		pay = math.floor(math.max(0, math.min(tonumber(Config.server.jobPayMax) or 5000, pay)) + 0.5),
	}
	jobs[job.id] = job
	log(
		string.format(
			"new job %d (%s, tier %d): %s to %s, $%d",
			job.id,
			job.type,
			job.tier,
			job.title,
			job.dest.name,
			job.pay
		)
	)
	sendJobsToAll()
end

function sc_jobTake(player_id, data)
	local entry = players[player_id]
	local msg = decodeTable(data)
	local job = msg and jobs[tonumber(msg.id)]
	if not entry or not entry.careerActive or not job or not jobsEnabled() then
		return
	end
	if job.takenBy then
		if job.takenBy ~= player_id then
			notify(player_id, playerName(job.takenBy) .. " took that job first")
		end
		sendJobs(player_id)
		return
	end
	for _, other in pairs(jobs) do
		if other.takenBy == player_id then
			notify(player_id, "Finish your job first", "warning")
			sendJobs(player_id)
			return
		end
	end
	local license = missingLicense(player_id, job.type)
	if license then
		notify(player_id, "Needs the " .. license.name, "warning")
		sendJobs(player_id)
		return
	end
	local minLevel = tierLevel(job.type, job.tier) or 1
	if levelFor(player_id, job.type) < minLevel then
		notify(player_id, "Needs level " .. minLevel, "warning")
		sendJobs(player_id)
		return
	end
	job.takenBy, job.takenAt = player_id, now()
	log(string.format("%s took job %d", playerName(player_id), job.id))
	sendJobsToAll()
end

function sc_jobGiveUp(player_id, data)
	local msg = decodeTable(data)
	local job = msg and jobs[tonumber(msg.id)]
	if not job or job.takenBy ~= player_id then
		return
	end
	addGivenUp(player_id, job.type)
	job.takenBy, job.takenAt = nil, nil
	log(string.format("%s gave up job %d", playerName(player_id), job.id))
	sendJobsToAll()
end

--== Payouts of jobs ==========================================================
-- A finished job becomes a payout for the taker's save (profile). It is kept in
-- config/payouts.json and sent (sc_jobPaid) until that player's client confirms that it credited
-- and saved it (sc_jobPaidAck): every PAYOUT_RESEND s while they play, and at once on their next
-- career start. So a crash, a lost connection or a loading screen never costs the pay; the
-- client credits each payout id only once.
-- payout = {id (string, unique across server restarts), job (job id), type, title, pay (with the tip),
--           deduction, tip, xp, profile, sentAt}
local PAYOUTS_FILE = CONFIG_DIR .. "/payouts.json"
local PAYOUT_RESEND = 10
local TIP_MAX = 0.25 -- share of the pay a tip may be at most
local payouts = {}
local payoutSeq = 0

local function savePayouts()
	local stored = {}
	for id, p in pairs(payouts) do
		stored[id] = {
			job = p.job,
			type = p.type,
			title = p.title,
			pay = p.pay,
			deduction = p.deduction,
			tip = p.tip,
			xp = p.xp,
			profile = p.profile,
		}
	end
	writeJson(PAYOUTS_FILE, stored)
end

local function loadPayouts()
	local raw = readFile(PAYOUTS_FILE)
	if not raw then
		return
	end
	local ok, value = pcall(Util.JsonDecode, raw)
	if not ok or type(value) ~= "table" then
		local f = io.open(PAYOUTS_FILE .. ".broken", "w")
		if f then
			f:write(raw)
			f:close()
		end
		log("payouts.json is not valid JSON – saved as payouts.json.broken, open job payouts are not sent")
		return
	end
	payouts = {}
	for id, p in pairs(value) do
		local pay = type(p) == "table" and tonumber(p.pay)
		if type(id) == "string" and pay and pay >= 0 and type(p.profile) == "string" then
			-- older versions only had towing jobs and called the title "vehicle"
			payouts[id] = {
				id = id,
				job = tonumber(p.job),
				type = jobType(p.type) or "tow",
				title = text(p.title) or text(p.vehicle),
				pay = pay,
				deduction = tonumber(p.deduction) or 0,
				tip = tonumber(p.tip) or 0,
				xp = tonumber(p.xp) or 0,
				profile = p.profile,
			}
		end
	end
end

local function sendPayout(player_id, p)
	p.sentAt = now()
	send(player_id, "sc_jobPaid", {
		payout = p.id,
		job = p.job,
		type = p.type,
		title = p.title,
		pay = p.pay,
		deduction = p.deduction,
		tip = p.tip,
		xp = p.xp,
	})
end

-- Sends this player every payout of their save that is still open.
local function deliverPayouts(player_id)
	local entry = players[player_id]
	if not entry or not entry.careerActive or not entry.profile then
		return
	end
	for _, p in pairs(payouts) do
		if p.profile == entry.profile then
			sendPayout(player_id, p)
		end
	end
end

-- Every second: payouts without confirmation go out again.
local function payoutsTick()
	if not next(payouts) then
		return
	end
	local byProfile = {}
	for id, entry in pairs(players) do
		if entry.careerActive and entry.profile and MP.IsPlayerConnected(id) then
			byProfile[entry.profile] = id
		end
	end
	for _, p in pairs(payouts) do
		local id = byProfile[p.profile]
		if id and now() - (p.sentAt or -math.huge) >= PAYOUT_RESEND then
			sendPayout(id, p)
		end
	end
end

-- The client credited and saved a payout: {payout}
function sc_jobPaidAck(player_id, data)
	local entry = players[player_id]
	local msg = decodeTable(data)
	local p = msg and type(msg.payout) == "string" and payouts[msg.payout]
	if not entry or not p or p.profile ~= entry.profile then
		return
	end
	payouts[p.id] = nil
	savePayouts()
	log(string.format("%s received $%d for job %s", playerName(player_id), p.pay, tostring(p.job)))
end

-- The job is done: {id, share, tip} (share: how much of the pay was earned, 0..1 – less after new
-- damage; tip: a tip on top, as a share of the pay, at most TIP_MAX). Paid once: that share of the
-- taker's pay (with the level bonus) and the tip; the taker gets the XP of the share.
function sc_jobDone(player_id, data)
	local entry = players[player_id]
	local msg = decodeTable(data)
	local job = msg and jobs[tonumber(msg.id)]
	if not entry or not job or job.takenBy ~= player_id then
		return
	end
	local share = tonumber(msg.share)
	share = share and share == share and math.max(0, math.min(1, share)) or 1
	local tip = tonumber(msg.tip)
	tip = tip and tip == tip and math.max(0, math.min(TIP_MAX, tip)) or 0
	local full = payAt(job, levelFor(player_id, job.type))
	local earned = math.floor(full * share + 0.5)
	local deduction = full - earned
	tip = math.floor(full * tip + 0.5)
	local pay = earned + tip
	jobs[job.id] = nil
	local xp, level, levelUp, newTier = addJobXp(player_id, job, share, pay, deduction)
	payoutSeq = payoutSeq + 1
	local p = {
		id = string.format("%d-%d-%d", os.time(), job.id, payoutSeq),
		job = job.id,
		type = job.type,
		title = job.title,
		pay = pay,
		deduction = deduction,
		tip = tip,
		xp = xp,
		profile = profileOf(player_id),
	}
	payouts[p.id] = p
	savePayouts()
	log(string.format("%s finished job %d: $%d, %d XP (level %d)", playerName(player_id), job.id, pay, xp, level))
	sendJobsToAll() -- the new level first, so the client's save copy has it when the pay is saved
	sendPayout(player_id, p)
	if newTier then
		notify(player_id, string.format("Level %d – new jobs!", level), "star")
	elseif levelUp then
		notify(player_id, string.format("Level %d – more pay!", level), "star")
	end
	for id, e in pairs(players) do
		if e.careerActive and MP.IsPlayerConnected(id) and id ~= player_id then
			notify(
				id,
				string.format("%s brought the %s to %s", playerName(player_id), job.title, job.dest.name),
				"local_shipping"
			)
		end
	end
end

-- Every second: taken jobs that ran out of time are open again; if a wanted tier is missing jobs
-- (wantedTiers), one player (in turn) is asked to make one up for it.
local function jobsTick()
	if not jobsEnabled() then
		return
	end
	local timeout = math.max(1, tonumber(Config.server.jobTimeoutMinutes) or 30) * 60
	local changed = false
	for _, job in pairs(jobs) do
		if job.takenBy and now() - job.takenAt > timeout then
			reopenJob(job, "out of time")
			changed = true
		end
	end
	if changed then
		sendJobsToAll()
	end
	if now() - jobAskedAt < JOB_ASK_EVERY then
		return
	end
	local need
	for _, w in ipairs(wantedTiers()) do
		if w.open < jobsOpen() and now() - (jobAsks[w.type .. "|" .. w.tier] or -math.huge) >= JOB_RETRY then
			need = w
			break
		end
	end
	if not need then
		return
	end
	local ids = jobMakers(need.type)
	jobAskedAt = now()
	jobAsks[need.type .. "|" .. need.tier] = now()
	send(ids[(jobSeq + math.floor(now())) % #ids + 1], "sc_jobGenerate", { type = need.type, tier = need.tier })
end

local function jobsLeave(player_id)
	local changed = false
	for _, job in pairs(jobs) do
		if job.takenBy == player_id then
			reopenJob(job, playerName(player_id) .. " left")
			changed = true
		end
	end
	if changed then
		sendJobsToAll()
	end
end

--== Player list (Players tab, status on name tags) ============================
-- Every client reports its status (sc_status); the server sends the list to everyone
-- (sc_players) on join, career start, status change and leave.
local PLAYER_STATUS = { driving = true, walking = true, mission = true, loading = true }

local function broadcastPlayers()
	local list = {}
	for id, entry in pairs(players) do
		if entry.counted then
			table.insert(list, {
				id = id,
				name = playerName(id),
				status = entry.careerActive and (entry.status or "driving") or "loading",
			})
		end
	end
	table.sort(list, function(a, b)
		return a.id < b.id
	end)
	local data = encode({ players = list })
	for id, entry in pairs(players) do
		if entry.counted and MP.IsPlayerConnected(id) then
			MP.TriggerClientEvent(id, "sc_players", data)
		end
	end
end

function sc_status(player_id, data)
	local entry = players[player_id]
	local msg = decodeTable(data)
	if not entry or not msg or not PLAYER_STATUS[msg.status] then
		return
	end
	if entry.status == msg.status then
		return
	end
	entry.status = msg.status
	broadcastPlayers()
end

--== Events from the client ====================================================

-- The client is ready (map loaded) and wants the settings.
function sc_hello(player_id, data)
	local entry = players[player_id]
	if not entry then
		return
	end
	local hello = decodeTable(data) or {}
	if hello.version and hello.version ~= VERSION then
		log(
			string.format(
				"%s uses client version %s, server is %s",
				playerName(player_id),
				tostring(hello.version),
				VERSION
			)
		)
		dialog(
			player_id,
			"Career-Convoy: version mismatch",
			string.format(
				"Your mod is version %s, the server runs %s. Please fully restart BeamNG "
					.. "and reconnect, otherwise errors may occur.",
				tostring(hello.version),
				VERSION
			),
			true
		)
	end

	-- The same account twice at the same time would save into the same profile.
	local identity = identityOf(player_id)
	if identity.account then
		for id, other in pairs(players) do
			if id ~= player_id and other.account == identity.account and MP.IsPlayerConnected(id) then
				log(playerName(player_id) .. " refused: this account is already connected as " .. playerName(id))
				MP.DropPlayer(player_id, "Career-Convoy: this BeamMP account is already on the server.")
				return
			end
		end
	end
	entry.account = identity.account
	entry.guest = identity.guest
	entry.profile = profileFor(player_id, identity)

	entry.counted = true
	local settings = settingsFor(player_id)
	sharesSent[player_id] = settings.trafficShare
	send(player_id, "sc_config", settings)
	send(player_id, "sc_vehStates", vehicleStates)
	for _, couplings in pairs(couplingStates) do
		MP.TriggerClientEvent(player_id, "sc_couplings", couplings)
	end
	-- On a full server the others get their smaller share immediately.
	updateTrafficShares()
	broadcastPlayers()
end

-- Result of the career start: {ok = true} or {ok = false, reason = "..."}
function sc_careerResult(player_id, data)
	local entry = players[player_id]
	local result = decodeTable(data)
	if not entry or not result then
		return
	end
	if result.ok == true then
		entry.careerActive = true
		entry.startFailed = false
		local profile = type(result.profile) == "string" and result.profile:sub(1, 64) or entry.profile
		log(
			playerName(player_id)
				.. " started their career (profile "
				.. tostring(profile)
				.. (entry.guest and ", guest" or "")
				.. ")"
		)
		if entry.guest then
			dialog(
				player_id,
				"Career-Convoy: you are playing as a guest",
				'Your progress is saved under the guest name "'
					.. playerName(player_id)
					.. '". '
					.. "With a different guest name you start over. For a permanent save, "
					.. "log in with a BeamMP account.",
				false
			)
		else
			notify(player_id, "Career-Convoy: career loaded (save " .. tostring(profile) .. ")", "check")
		end
		sendTime(player_id)
		sendFuel(player_id)
		sendJobs(player_id)
		deliverPayouts(player_id)
		sendLicenses(player_id)
		broadcastPlayers()
	else
		entry.careerActive = false
		entry.startFailed = true
		local reason = tostring(result.reason or "unknown"):sub(1, 200)
		log(playerName(player_id) .. ": career start failed: " .. reason)
		if Config.server.kickOnFailedStart then
			MP.DropPlayer(player_id, "Career-Convoy: career could not start")
		else
			dialog(
				player_id,
				"Career-Convoy: career could not start",
				reason
					.. "\n\nPlease disconnect and reconnect. If that does not help, "
					.. "send the server owner your beamng.log.",
				true
			)
		end
	end
end

-- The sender's own vehicles: {["<pid>-<vid>"] = {active = bool, traffic = bool}, ...}
function sc_vehReport(player_id, data)
	local report = decodeTable(data)
	if not report then
		return
	end
	local changed = {}
	for id, reported in pairs(report) do
		local state = vehicleStates[id]
		if type(reported) == "table" and state and ownsVehicle(player_id, id) then
			local differs = false
			if type(reported.active) == "boolean" and state.active ~= reported.active then
				state.active, differs = reported.active, true
			end
			if type(reported.traffic) == "boolean" and state.traffic ~= reported.traffic then
				state.traffic, differs = reported.traffic, true
			end
			if differs then
				changed[id] = state
			end
		end
	end
	if next(changed) then
		broadcastStates(changed, player_id)
	end
end

function sc_vehStatesRequest(player_id)
	if players[player_id] then
		send(player_id, "sc_vehStates", vehicleStates)
	end
end

--== Physics glitches ==========================================================
-- To find out why vehicles blow up ("Instability detected"), every client reports the glitches
-- that hit its own vehicles, with what happened just before (sc_glitch), and the server logs them
-- with the player's name. BeamMP resets a vehicle that blew up; that reset (onVehicleReset) is
-- logged too, with where the vehicle ended up, for every vehicle that is not traffic.
-- Only for the log: nothing is changed or sent back.

local GLITCH_EVERY = 1 -- s: at most one glitch report per player within this time
local lastGlitch = {} -- player id -> time of the last glitch report

local function short(value, length)
	return tostring(value):gsub("[%c]", " "):sub(1, length or 32)
end

local function number(value)
	local n = tonumber(value)
	return n and n == n and n > -math.huge and n < math.huge and n or nil
end

-- "pickup: player, speed 12 km/h, reset 0.4 s ago, near Ben 2.1 m (hidden)"
local function describeGlitch(c)
	if type(c) ~= "table" then
		return "?"
	end
	local parts = {}
	if c.kind then
		table.insert(parts, short(c.kind, 12))
	end
	if number(c.speed) then
		table.insert(parts, "speed " .. number(c.speed) .. " km/h")
	end
	for _, what in ipairs({ "spawned", "reset" }) do
		if number(c[what]) then
			table.insert(parts, what .. " " .. number(c[what]) .. " s ago")
		end
	end
	if c.coupled == true then
		table.insert(parts, "coupled")
	end
	if number(c.near) then
		table.insert(
			parts,
			"near "
				.. short(c.nearOwner or "unknown")
				.. " "
				.. number(c.near)
				.. " m"
				.. (c.nearHidden == true and " (hidden)" or "")
		)
	end
	return short(c.model or "?") .. ": " .. table.concat(parts, ", ")
end

function sc_glitch(player_id, data)
	local report = decodeTable(data)
	if not report or not players[player_id] or type(report.mine) ~= "table" then
		return
	end
	local t = now()
	if lastGlitch[player_id] and t - lastGlitch[player_id] < GLITCH_EVERY then
		return
	end
	lastGlitch[player_id] = t
	local others = {}
	if type(report.others) == "table" then
		for i = 1, math.min(#report.others, 5) do
			table.insert(others, short(report.others[i]))
		end
	end
	local lines = {}
	for i = 1, math.min(#report.mine, 5) do
		table.insert(lines, describeGlitch(report.mine[i]))
	end
	log(
		string.format(
			"physics glitch at %s: %s | %d vehicle(s) in all, other players: %s, game speed: %s",
			playerName(player_id),
			table.concat(lines, "; "),
			number(report.total) or 0,
			#others > 0 and table.concat(others, ", ") or "none",
			tostring(number(report.simSpeed) or "unknown")
		)
	)
end

-- data: the vehicle's new position and rotation as JSON, possibly after "<pid>-<vid>:"
function onVehicleReset(player_id, vehicle_id, data)
	local id = player_id .. "-" .. vehicle_id
	local state = vehicleStates[id]
	if not players[player_id] or (state and state.traffic ~= false) then
		return -- traffic and parked cars are reset all the time (respawns); not-yet-reported cars too
	end
	local where = "unknown position"
	local json = type(data) == "string" and data:match("{.*}")
	local ok, reset = pcall(Util.JsonDecode, json or "")
	local pos = ok and type(reset) == "table" and type(reset.pos) == "table" and reset.pos
	if pos and number(pos[1]) and number(pos[2]) and number(pos[3]) then
		where = string.format("%.0f %.0f %.0f", pos[1], pos[2], pos[3])
	end
	log(playerName(player_id) .. ": vehicle " .. id .. " was reset (at " .. where .. ")")
end

--== Couplings ===================================================================
-- BeamMP sends a coupling (trailer, dolly) only once; copies that miss it stay uncoupled. Every
-- client reports the couplings of its own vehicles (sc_couplings, see couplings.lua); the server
-- passes each player's list on and keeps it for players who join later.

local function broadcastCouplings(player_id, data)
	for id in pairs(players) do
		if id ~= player_id and MP.IsPlayerConnected(id) then
			MP.TriggerClientEvent(id, "sc_couplings", data)
		end
	end
end

-- {list = {{a = "<pid>-<vid>", an = node, b = "<pid>-<vid>", bn = node}, ...}}: every coupling
-- must involve one of the sender's vehicles
function sc_couplings(player_id, data)
	local msg = decodeTable(data)
	if not msg or type(msg.list) ~= "table" then
		return
	end
	local list = {}
	for _, p in ipairs(msg.list) do
		if
			type(p) == "table"
			and tonumber(p.an)
			and tonumber(p.bn)
			and (ownsVehicle(player_id, p.a) or ownsVehicle(player_id, p.b))
			and type(p.a) == "string"
			and type(p.b) == "string"
		then
			table.insert(list, { a = p.a, an = tonumber(p.an), b = p.b, bn = tonumber(p.bn) })
		end
	end
	local out = encode({ pid = player_id, list = list })
	couplingStates[player_id] = out
	broadcastCouplings(player_id, out)
end

-- Control from the Career-Convoy menu window (every player, if allowed):
--   {action = "set", hour = 0..24}                               set the time for everyone
--   {action = "lengths", dayMinutes = 1..600, nightMinutes = 1..600}  day/night length
--   {action = "pause", paused = true|false}                       pause / resume the clock
--   {action = "realtime", on = true|false}                        follow the real clock
-- While real time is on, "set" and "lengths" are ignored (the window hides them); "pause"
-- ends real time and stops the clock at the real time.
-- At most one change per second and player; everyone gets a notification.
local TIME_CONTROL_COOLDOWN = 1
local LENGTH_MIN, LENGTH_MAX = 1, 600

local function notifyAll(msg, icon)
	for id, entry in pairs(players) do
		if entry.careerActive and MP.IsPlayerConnected(id) then
			notify(id, msg, icon)
		end
	end
end

function sc_timeControl(player_id, data)
	local entry = players[player_id]
	local msg = decodeTable(data)
	if not entry or not entry.careerActive or not msg then
		return
	end
	if Config.server.allowPlayerTimeControl ~= true then
		notify(player_id, "Only the server owner can change the time of day on this server.", "warning")
		sendTime(player_id)
		return
	end
	local t = now()
	if entry.lastTimeControl and t - entry.lastTimeControl < TIME_CONTROL_COOLDOWN then
		return
	end
	entry.lastTimeControl = t

	if msg.action == "realtime" then
		local on = msg.on == true
		if not setRealtime(on) then
			sendTime(player_id)
			return
		end
		log(
			playerName(player_id)
				.. (on and " turns real time on" or (" turns real time off at " .. formatHour(currentHour())))
		)
		sendTimeToAll()
		notifyAll(playerName(player_id) .. (on and " turned on real time" or " turned off real time"), "schedule")
	elseif msg.action == "pause" then
		local paused = msg.paused == true
		local wasReal = paused and setRealtime(false)
		if not setPaused(paused) and not wasReal then
			sendTime(player_id)
			return
		end
		log(
			playerName(player_id)
				.. (paused and " pauses the clock at " or " resumes the clock at ")
				.. formatHour(currentHour())
		)
		sendTimeToAll()
		notifyAll(
			playerName(player_id)
				.. (paused and " paused the clock (" or " resumed the clock (")
				.. formatHour(currentHour())
				.. ")",
			"schedule"
		)
	elseif realtimeOn() then
		sendTime(player_id)
	elseif msg.action == "set" then
		local hour = tonumber(msg.hour)
		if not hour or hour ~= hour or hour < 0 or hour > 24 then
			return
		end
		setHour(hour % 24)
		log(playerName(player_id) .. " sets the time to " .. formatHour(hour % 24))
		sendTimeToAll()
		notifyAll(playerName(player_id) .. " set the time to " .. formatHour(hour % 24), "schedule")
	elseif msg.action == "lengths" then
		local day, night = tonumber(msg.dayMinutes), tonumber(msg.nightMinutes)
		if not day or not night or day ~= day or night ~= night then
			return
		end
		day = math.floor(math.max(LENGTH_MIN, math.min(LENGTH_MAX, day)) + 0.5)
		night = math.floor(math.max(LENGTH_MIN, math.min(LENGTH_MAX, night)) + 0.5)
		if day == Config.server.dayMinutes and night == Config.server.nightMinutes then
			return
		end
		rebaseTime() -- pin the time, only the speed changes
		Config.server.dayMinutes, Config.server.nightMinutes = day, night
		saveConfig()
		log(string.format("%s sets day/night to %d/%d min", playerName(player_id), day, night))
		sendTimeToAll()
		notifyAll(string.format("%s: day %d min, night %d min", playerName(player_id), day, night), "schedule")
	end
end

--== Money transfers ===========================================================
-- /pay <name> <amount> moves money from one player's save to another's, only while both play.
-- 1. The offer (nothing is booked yet, so it is only kept in memory):
--    the sender's client checks that the money is there (sc_payFunds -> sc_payFundsResult), then
--    the receiver's phone rings for PAY_SECONDS.ring (sc_payOffer -> sc_payAnswer). Declined, missed,
--    the phone can't ring, or one of them leaves: the offer is over (sc_payOfferEnd stops the
--    ringing) and nothing happened.
-- 2. The booking, after "Accept" (kept in config/transfers.json by profile, until it is done):
--    debit   the sender's client debits and saves  (sc_payDebit -> sc_payDebitResult)
--    credit  the receiver's client credits and saves  (sc_payCredit -> sc_payCreditAck)
--    refund  the sender gets the money back  (sc_payCredit with refund -> sc_payCreditAck)
--    A client books each transfer id at most once and keeps the ids in its career save. If an
--    answer doesn't come within PAY_SECONDS.booking, the player leaves or the server restarts, the
--    server doesn't guess: it asks that player's client whether it booked the id (check = true;
--    a check never books), every PAY_SECONDS.resend while they play. Debit not booked: the
--    payment is cancelled. Credit not booked, or the receiver is gone after the debit: refund.
--    So money is only credited while both play, and only refunded when the credit surely
--    didn't happen.

local TRANSFERS_FILE = CONFIG_DIR .. "/transfers.json"
local PAY_SECONDS = {
	funds = 10, -- for the sender's client to say whether the money is there
	ring = 30, -- the receiver's phone rings
	answer = 5, -- on top of ring, for the answer to arrive
	booking = 30, -- for a debit or credit to be answered, then the server asks (check)
	resend = 10, -- between checks and refunds sent again
}

-- id -> {id, from, to (player ids), fromName, toName, amount, stage = "funds" | "ringing", createdAt}
local offers = {}
-- id -> {id, fromProfile, toProfile, fromName, toName, amount, stage = "debit" | "credit" |
--        "refund", check (only ask whether it was booked), sentAt (nil: not sent to this player yet)}
local transfers = {}
local transferSeq = 0

local function saveTransfers()
	local stored = {}
	for id, t in pairs(transfers) do
		stored[id] = {
			fromProfile = t.fromProfile,
			toProfile = t.toProfile,
			fromName = t.fromName,
			toName = t.toName,
			amount = t.amount,
			stage = t.stage,
		}
	end
	writeJson(TRANSFERS_FILE, stored)
end

-- After a restart nobody knows what was booked meanwhile: every open debit and credit is asked.
local function loadTransfers()
	local raw = readFile(TRANSFERS_FILE)
	if not raw then
		return
	end
	local ok, value = pcall(Util.JsonDecode, raw)
	if not ok or type(value) ~= "table" then
		local f = io.open(TRANSFERS_FILE .. ".broken", "w")
		if f then
			f:write(raw)
			f:close()
		end
		log("transfers.json is not valid JSON – saved as transfers.json.broken, open payments are not finished")
		return
	end
	transfers = {}
	for id, t in pairs(value) do
		local amount = type(t) == "table" and tonumber(t.amount)
		if
			type(id) == "string"
			and amount
			and amount >= 1
			and type(t.fromProfile) == "string"
			and type(t.toProfile) == "string"
			and (t.stage == "debit" or t.stage == "credit" or t.stage == "refund")
		then
			transfers[id] = {
				id = id,
				fromProfile = t.fromProfile,
				toProfile = t.toProfile,
				fromName = tostring(t.fromName or t.fromProfile),
				toName = tostring(t.toName or t.toProfile),
				amount = amount,
				stage = t.stage,
				check = t.stage ~= "refund",
			}
		end
	end
end

local function findPlayer(query)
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
		local name = playerName(id):lower()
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

-- The player who plays this profile right now (career running), or nil.
local function playerOfProfile(profile)
	for id, entry in pairs(players) do
		if entry.careerActive and profileOf(id) == profile and MP.IsPlayerConnected(id) then
			return id
		end
	end
	return nil
end

local function notifyProfile(profile, msg, icon)
	local id = playerOfProfile(profile)
	if id then
		notify(id, msg, icon)
	end
end

-- The profile whose client the transfer waits for: the receiver's for the credit, else the sender's.
local function waitsFor(t)
	return t.stage == "credit" and t.toProfile or t.fromProfile
end

-- Sends the transfer's step to the player it waits for, if they play.
local function sendStep(t)
	local id = playerOfProfile(waitsFor(t))
	if not id then
		return
	end
	t.sentAt = now()
	if t.stage == "debit" then
		send(id, "sc_payDebit", { id = t.id, amount = t.amount, to = t.toName, check = t.check })
	else
		local refund = t.stage == "refund"
		send(id, "sc_payCredit", {
			id = t.id,
			amount = t.amount,
			from = refund and t.toName or t.fromName,
			refund = refund,
			check = t.check,
		})
	end
end

local function setStage(t, stage)
	t.stage, t.check, t.sentAt = stage, false, nil
	saveTransfers()
	sendStep(t)
end

local function finishTransfer(t)
	transfers[t.id] = nil
	saveTransfers()
end

-- The offer is over without a booking; each side that is still here may get a short note.
local function endOffer(o, toSender, toReceiver)
	offers[o.id] = nil
	if o.stage == "ringing" and isConnected(o.to) then
		send(o.to, "sc_payOfferEnd", { id = o.id })
	end
	if toSender and isConnected(o.from) then
		notify(o.from, toSender, "warning")
	end
	if toReceiver and isConnected(o.to) then
		notify(o.to, toReceiver, "warning")
	end
end

local function startPayment(player_id, targetQuery, amountText)
	if not Config.server.allowPayments then
		notify(player_id, "Payments are switched off on this server.")
		return
	end
	local sender = players[player_id]
	if not sender or not sender.careerActive then
		notify(player_id, "Your career is not running yet.")
		return
	end
	local amount = tonumber(amountText)
	if not amount or amount ~= math.floor(amount) or amount < 1 or amount > Config.server.paymentMax then
		notify(player_id, "Invalid amount. Allowed: 1 to " .. Config.server.paymentMax .. " (whole dollars).")
		return
	end
	local target, err = findPlayer(targetQuery)
	if not target then
		notify(player_id, err)
		return
	end
	if target == player_id then
		notify(player_id, "You cannot send money to yourself.")
		return
	end
	if not players[target].careerActive then
		notify(player_id, playerName(target) .. " has not started their career yet.")
		return
	end
	local t = now()
	if sender.lastPaymentAt and t - sender.lastPaymentAt < Config.server.paymentCooldownSeconds then
		notify(player_id, "Please wait a moment before the next payment.")
		return
	end
	local profile = profileOf(player_id)
	for _, o in pairs(offers) do
		if o.from == player_id then
			notify(player_id, "Your last payment is still in progress.")
			return
		end
	end
	for _, transfer in pairs(transfers) do
		if transfer.fromProfile == profile and transfer.stage == "debit" then
			notify(player_id, "Your last payment is still in progress.")
			return
		end
	end
	sender.lastPaymentAt = t
	transferSeq = transferSeq + 1
	-- unique across server restarts: the clients keep the ids they booked
	local id = string.format("%d-%d", os.time(), transferSeq)
	offers[id] = {
		id = id,
		from = player_id,
		to = target,
		fromName = playerName(player_id),
		toName = playerName(target),
		amount = amount,
		stage = "funds",
		createdAt = t,
	}
	send(player_id, "sc_payFunds", { id = id, amount = amount })
end

-- The sender's client: is the money there? {id, ok}
function sc_payFundsResult(player_id, data)
	local msg = decodeTable(data)
	local o = msg and type(msg.id) == "string" and offers[msg.id]
	if not o or o.from ~= player_id or o.stage ~= "funds" then
		return
	end
	if msg.ok ~= true then
		endOffer(o, "Not enough money.")
		return
	end
	if not isConnected(o.to) then
		endOffer(o, o.toName .. " left.")
		return
	end
	o.stage, o.createdAt = "ringing", now()
	send(o.to, "sc_payOffer", { id = o.id, amount = o.amount, from = o.fromName, seconds = PAY_SECONDS.ring })
	notify(player_id, "Calling " .. o.toName .. "...", "phone")
end

-- The receiver answers the call: {id, accept, missed, busy (the phone couldn't ring)}
function sc_payAnswer(player_id, data)
	local msg = decodeTable(data)
	local o = msg and type(msg.id) == "string" and offers[msg.id]
	if not o or o.to ~= player_id or o.stage ~= "ringing" then
		return
	end
	if msg.accept ~= true then
		local why = msg.busy and " can't answer now." or msg.missed and " didn't answer." or " declined."
		endOffer(o, o.toName .. why)
		return
	end
	if not isConnected(o.from) then
		endOffer(o, nil, o.fromName .. " left.")
		return
	end
	offers[o.id] = nil
	local t = {
		id = o.id,
		fromProfile = profileOf(o.from),
		toProfile = profileOf(o.to),
		fromName = o.fromName,
		toName = o.toName,
		amount = o.amount,
	}
	transfers[t.id] = t
	setStage(t, "debit")
end

-- The sender's client debited (ok) or not: {id, ok, reason}. After a check, ok = it had debited.
function sc_payDebitResult(player_id, data)
	local msg = decodeTable(data)
	local t = msg and type(msg.id) == "string" and transfers[msg.id]
	if not t or t.stage ~= "debit" or profileOf(player_id) ~= t.fromProfile then
		return
	end
	if msg.ok ~= true then
		finishTransfer(t)
		local reason = type(msg.reason) == "string" and (": " .. msg.reason:sub(1, 100)) or "."
		notify(player_id, "Payment to " .. t.toName .. " cancelled" .. reason, "warning")
		notifyProfile(t.toProfile, "Payment from " .. t.fromName .. " cancelled.", "warning")
		return
	end
	if playerOfProfile(t.toProfile) then
		setStage(t, "credit")
	else
		notify(player_id, t.toName .. " left. Money comes back.", "warning")
		setStage(t, "refund")
	end
end

-- The receiver credited, or the sender booked the refund: {id, ok}. After a check, ok = false
-- means the credit never happened (and never will).
function sc_payCreditAck(player_id, data)
	local msg = decodeTable(data)
	local t = msg and type(msg.id) == "string" and transfers[msg.id]
	if not t then
		return
	end
	local profile = profileOf(player_id)
	if t.stage == "credit" and profile == t.toProfile then
		if msg.ok == false then
			notifyProfile(t.fromProfile, "Payment to " .. t.toName .. " failed. Money comes back.", "warning")
			setStage(t, "refund")
			return
		end
		finishTransfer(t)
		log(string.format("Payment: %s -> %s $%d", t.fromName, t.toName, t.amount))
		notifyProfile(t.fromProfile, string.format("Sent $%d to %s.", t.amount, t.toName), "check")
	elseif t.stage == "refund" and profile == t.fromProfile and msg.ok ~= false then
		finishTransfer(t)
		log(string.format("Payment refunded: %s -> %s $%d", t.fromName, t.toName, t.amount))
	end
end

-- Every second: offers that ran out of time end; transfer steps without an answer are asked
-- (check) or sent again, also to a player who just came back.
local function transfersTick()
	local t = now()
	for _, o in pairs(offers) do
		if o.stage == "funds" and t - o.createdAt > PAY_SECONDS.funds then
			endOffer(o, "Payment failed. Try again.")
		elseif o.stage == "ringing" and t - o.createdAt > PAY_SECONDS.ring + PAY_SECONDS.answer then
			endOffer(o, o.toName .. " didn't answer.")
		end
	end
	for _, transfer in pairs(transfers) do
		local waited = transfer.sentAt and t - transfer.sentAt
		if not waited then
			sendStep(transfer)
		elseif transfer.stage ~= "refund" and not transfer.check then
			if waited > PAY_SECONDS.booking then
				transfer.check = true
				sendStep(transfer)
			end
		elseif waited >= PAY_SECONDS.resend then
			sendStep(transfer)
		end
	end
end

-- A player leaves: their offers end; a step that waits for them is asked again when they are back.
local function transfersLeave(player_id)
	for _, o in pairs(offers) do
		if o.from == player_id then
			endOffer(o, nil, o.fromName .. " left.")
		elseif o.to == player_id then
			endOffer(o, o.toName .. " left.")
		end
	end
	local profile = profileOf(player_id)
	for _, t in pairs(transfers) do
		if waitsFor(t) == profile then
			t.check = t.stage ~= "refund"
			t.sentAt = nil
		end
	end
end

--== Chat and console commands =================================================
-- Chat: /pay, /players, /schelp (or /help). If the function returns 1, BeamMP doesn't show
-- the message in the chat. Normal chat messages stay untouched.
-- Console: everything starting with "sc" (see the overview at the top of the file).

local CHAT_HELP =
	"Career-Convoy: /pay <name> <amount> – send money | /players – player list | /schelp – this help"

local CONSOLE_HELP = table.concat({
	"Career-Convoy %s – commands:",
	"  sc get                              show all settings",
	"  sc set <server|client>.<name> <value> change a setting (live, saved)",
	"  sc time                             show time and day/night length",
	"  sc time <HH:MM>                     set the time for everyone, e.g. sc time 18:30",
	"  sc time stop | start                pause / resume the clock",
	"  sc time real                        real time (zone: server.realtimeZone; sc time <HH:MM> ends it)",
	"  sc players                          players and career status",
	"  sc fuel | sc fuel reset             show fuel discounts / reset all to normal",
	"  sc jobs | sc jobs reset             show jobs / drop all of them",
	"  sc levels | sc levels reset <name>  show job levels / back to level 1",
	"  sc reload                           reload config.json",
	"  examples: sc set client.trafficAggression 0.15 | sc set server.nightMinutes 5",
	"            sc set client.saveSuffix   (no value = empty)",
}, "\n")

function onChatMessage(player_id, name, message)
	if type(message) ~= "string" then
		return
	end
	local cmd, rest = message:match("^%s*/(%S+)%s*(.-)%s*$")
	if not cmd then
		return
	end
	cmd = cmd:lower()
	if cmd == "pay" then
		local target, amount = rest:match("^(.-)%s+(%S+)$")
		if not target then
			chat(player_id, "Usage: /pay <name> <amount>")
		else
			startPayment(player_id, target, amount)
		end
		return 1
	elseif cmd == "players" then
		local parts = {}
		for id in pairs(players) do
			local entry = players[id]
			table.insert(parts, playerName(id) .. (entry.careerActive and "" or " (loading)"))
		end
		chat(player_id, "Players: " .. table.concat(parts, ", "))
		return 1
	elseif cmd == "schelp" or cmd == "help" then
		chat(player_id, CHAT_HELP)
		return 1
	end
end

-- "sc set": check the value (same type as the default), save it and make it effective.
-- client.*: immediately to all players (sc_configUpdate). Exception: saveSuffix only applies
-- on the next join, because the profile is chosen at the career start.
local function setSetting(path, valueText)
	local section, key = tostring(path):match("^(%a+)%.(%w+)$")
	if not section or not Config[section] or Config[section][key] == nil then
		return "Unknown setting: " .. tostring(path)
	end
	local old = Config[section][key]
	local value
	if type(old) == "boolean" then
		if valueText == "true" then
			value = true
		elseif valueText == "false" then
			value = false
		end
	elseif type(old) == "number" then
		value = tonumber(valueText)
	else
		value = valueText or ""
	end
	if value == nil then
		return "Invalid value for " .. path .. " (expected " .. type(old) .. ")"
	end
	if section == "server" and TIME_KEYS[key] then
		rebaseTime()
	end
	Config[section][key] = value
	saveConfig()
	if section == "server" and key:sub(1, 4) == "fuel" then
		sendFuelToAll()
	end
	if section == "server" and key:sub(1, 3) == "job" then
		sendJobsToAll()
	end
	-- Live update for everyone who is already playing (also contains the new traffic shares).
	-- Start options like saveSuffix only apply on the next join.
	sendSettingsToAll()
	return path .. " = " .. tostring(value)
end

--== Settings from the Career-Convoy menu =======================================
-- Only these settings may be changed by a player in the menu (if server.allowPlayerSettings);
-- each applies to everyone immediately. Values are checked and clamped.
local MENU_SETTINGS = {
	["client.roadTraffic"] = { kind = "int", min = 0, max = 50, label = "Driving traffic per player" },
	["client.parkedTraffic"] = { kind = "int", min = 0, max = 50, label = "Parked cars per player" },
	["client.trafficAggression"] = { kind = "num", min = 0.05, max = 1, label = "AI driving style" },
	["client.remoteVehicleGhost"] = {
		kind = "bool",
		label = "Other players' cars without collision (AI traffic always collides)",
	},
	["client.remoteUnicycleGhost"] = { kind = "bool", label = "Players on foot without collision" },
	["server.trafficSignalSync"] = { kind = "bool", label = "Synced traffic lights" },
	["server.roadTrafficTotal"] = { kind = "int", min = 0, max = 400, label = "Server limit driving traffic" },
	["server.parkedTrafficTotal"] = { kind = "int", min = 0, max = 400, label = "Server limit parked cars" },
	["client.showPlayerStatus"] = { kind = "bool", label = "Player status on name tags" },
}
local MENU_COOLDOWN = 0.5

local function onOff(v)
	return v and "on" or "off"
end

function sc_setSetting(player_id, data)
	local entry = players[player_id]
	local msg = decodeTable(data)
	if not entry or not entry.careerActive or not msg or type(msg.key) ~= "string" then
		return
	end
	local def = MENU_SETTINGS[msg.key]
	if not def then
		return
	end
	if Config.server.allowPlayerSettings ~= true then
		notify(player_id, "Only the server owner can change settings on this server.", "warning")
		return
	end
	local t = now()
	if entry.lastSetting and t - entry.lastSetting < MENU_COOLDOWN then
		return
	end
	entry.lastSetting = t

	local value = msg.value
	if def.kind == "bool" then
		if type(value) ~= "boolean" then
			return
		end
	else
		value = tonumber(value)
		if not value or value ~= value then
			return
		end
		value = math.max(def.min, math.min(def.max, value))
		if def.kind == "int" then
			value = math.floor(value + 0.5)
		else
			value = math.floor(value * 100 + 0.5) / 100
		end
	end
	local section, key = msg.key:match("^(%a+)%.(%w+)$")
	if Config[section][key] == value then
		return
	end
	setSetting(msg.key, tostring(value))
	if msg.key:find("Traffic", 1, true) and select(2, trafficShareFor(player_id)) then
		notify(player_id, "Server car limit: less traffic", "warning")
	end
	local shown = def.kind == "bool" and onOff(value) or tostring(value)
	log(string.format("%s: %s = %s", playerName(player_id), msg.key, shown))
	for id, e in pairs(players) do
		if e.careerActive and MP.IsPlayerConnected(id) then
			notify(id, string.format("%s: %s → %s", playerName(player_id), def.label, shown), "settings")
		end
	end
end

function onConsoleInput(input)
	local words = {}
	for word in tostring(input):gmatch("%S+") do
		table.insert(words, word)
	end
	if not words[1] or words[1]:lower() ~= "sc" then
		return
	end
	local sub = (words[2] or "help"):lower()
	if sub == "set" then
		return setSetting(words[3], words[4])
	elseif sub == "get" then
		local lines = {}
		for _, section in ipairs({ "server", "client" }) do
			local keys = {}
			for key in pairs(Config[section]) do
				table.insert(keys, key)
			end
			table.sort(keys)
			for _, key in ipairs(keys) do
				table.insert(lines, section .. "." .. key .. " = " .. tostring(Config[section][key]))
			end
		end
		return table.concat(lines, "\n")
	elseif sub == "time" then
		local arg = words[3] and words[3]:lower()
		if arg == "real" then
			setRealtime(true)
			sendTimeToAll()
			return "Real time: " .. formatHour(currentHour()) .. " (" .. zoneLabel() .. ")"
		end
		if arg == "stop" or arg == "start" then
			setRealtime(false)
			setPaused(arg == "stop")
			sendTimeToAll()
			return arg == "stop" and ("Clock paused at " .. formatHour(currentHour()))
				or ("Clock running again from " .. formatHour(currentHour()))
		end
		if words[3] then
			local hour = tonumber((words[3]:gsub(",", ".")))
			local hh, mm = words[3]:match("^(%d+):(%d+)$")
			if hh then
				hour = tonumber(hh) + tonumber(mm) / 60
			end
			if not hour or hour < 0 or hour >= 24 then
				return "Time must be 0 to 23.99 or HH:MM, e.g. sc time 18:30"
			end
			setRealtime(false)
			setHour(hour)
			sendTimeToAll()
			return "Time for everyone: " .. formatHour(hour)
		end
		local ph = timePhases()
		if realtimeOn() then
			return "Time: "
				.. formatHour(currentHour())
				.. " (real time, "
				.. zoneLabel()
				.. " – sc time <HH:MM> ends it)"
		end
		if Config.server.timePaused == true then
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
			tostring(Config.server.dayMinutes),
			tostring(Config.server.nightMinutes)
		)
	elseif sub == "fuel" then
		if words[3] and words[3]:lower() == "reset" then
			fuelDiscounts = {}
			saveFuel()
			sendFuelToAll()
			return "Fuel prices reset to normal at all stations"
		end
		local lines = {}
		for station, fuels in pairs(fuelDiscounts) do
			for fuel, d in pairs(fuels) do
				table.insert(lines, string.format("  %s %s: -%.1f%%", station, fuel, d))
			end
		end
		table.sort(lines)
		if #lines == 0 then
			return "Fuel prices: normal everywhere" .. (Config.server.fuelEconomy and "" or " (fuel economy off)")
		end
		return "Fuel discounts:\n" .. table.concat(lines, "\n")
	elseif sub == "jobs" then
		if words[3] and words[3]:lower() == "reset" then
			jobs = {}
			sendJobsToAll()
			return "Jobs dropped (new ones follow)"
		end
		local lines = {}
		for _, job in pairs(jobs) do
			table.insert(
				lines,
				string.format(
					"  #%d %s tier %d: %s to %s, %.1f km, $%d%s",
					job.id,
					job.type,
					job.tier,
					job.title,
					job.dest.name,
					job.length / 1000,
					job.pay,
					job.takenBy and (" – taken by " .. playerName(job.takenBy)) or " – open"
				)
			)
		end
		for _, p in pairs(payouts) do
			table.insert(
				lines,
				string.format(
					"  payout $%d for %s to save %s – not confirmed yet",
					p.pay,
					tostring(p.title),
					p.profile
				)
			)
		end
		table.sort(lines)
		if #lines == 0 then
			return "Jobs: none" .. (jobsEnabled() and "" or " (switched off)")
		end
		return "Jobs:\n" .. table.concat(lines, "\n")
	elseif sub == "levels" then
		if words[3] and words[3]:lower() == "reset" then
			local name = table.concat(words, " ", 4)
			if name == "" then
				return "Usage: sc levels reset <player or profile>"
			end
			local profile = progress[name] and name or nil
			if not profile then
				for id in pairs(players) do
					if playerName(id):lower():find(name:lower(), 1, true) then
						profile = profileOf(id)
						break
					end
				end
			end
			if not profile or not progress[profile] then
				return "No job levels for " .. name
			end
			progress[profile] = nil
			saveProgress()
			sendJobsToAll()
			return "Job levels of " .. profile .. " reset to level 1"
		end
		local lines = {}
		for profile, kinds in pairs(progress) do
			for kind, p in pairs(kinds) do
				table.insert(
					lines,
					string.format("  %s %s: level %d, %d XP, %d done", profile, kind, p.level, p.xp, p.stats.done)
				)
			end
		end
		table.sort(lines)
		if #lines == 0 then
			return "Job levels: nobody has any yet"
		end
		return "Job levels:\n" .. table.concat(lines, "\n")
	elseif sub == "reload" then
		loadConfig()
		return "Configuration reloaded"
	elseif sub == "players" then
		local lines = {}
		for id, entry in pairs(players) do
			table.insert(lines, string.format("%d %s career=%s", id, playerName(id), tostring(entry.careerActive)))
		end
		return #lines > 0 and table.concat(lines, "\n") or "No players"
	end
	return string.format(CONSOLE_HELP, VERSION)
end

--== BeamMP events =============================================================
-- Triggered by BeamMP itself (join, leave, vehicles).

local REFUSED_NOTE_EVERY = 30 -- s: a player hears that a car was refused at most this often
local refusedNoted = {} -- player id -> time of the last note

-- Connection established; the career only starts after sc_hello / sc_careerResult.
function onPlayerJoin(player_id)
	players[player_id] = { name = MP.GetPlayerName(player_id), careerActive = false }
end

-- Clean up: vehicle states, money transfers, traffic shares.
function onPlayerDisconnect(player_id)
	local prefix = tostring(player_id) .. "-"
	for id in pairs(vehicleStates) do
		if id:sub(1, #prefix) == prefix then
			vehicleStates[id] = nil
		end
	end
	transfersLeave(player_id)
	if couplingStates[player_id] then
		couplingStates[player_id] = nil
		broadcastCouplings(player_id, encode({ pid = player_id, list = {} }))
	end
	jobsLeave(player_id)
	licensesLeave(player_id)
	refusedNoted[player_id] = nil
	lastGlitch[player_id] = nil
	players[player_id] = nil
	sharesSent[player_id] = nil
	updateTrafficShares()
	broadcastPlayers()
end

-- New vehicle: visible; the owner reports afterwards whether it is traffic.
function onVehicleSpawn(player_id, vehicle_id, data)
	local id = player_id .. "-" .. vehicle_id
	vehicleStates[id] = { active = true }
	broadcastStates({ [id] = vehicleStates[id] })
end

-- A newly built car is active again, for everyone.
function onVehicleEdited(player_id, vehicle_id, data)
	local id = player_id .. "-" .. vehicle_id
	local state = vehicleStates[id] or {}
	state.active = true
	vehicleStates[id] = state
	broadcastStates({ [id] = state })
end

function onVehicleDeleted(player_id, vehicle_id)
	vehicleStates[player_id .. "-" .. vehicle_id] = nil
end

-- BeamMP refused a car (car limit, or another plugin cancelled it) and deleted it on the
-- player's PC. Logged every time; the player hears about it at most every REFUSED_NOTE_EVERY s.
function postVehicleSpawn(confirmed, player_id, vehicle_id, data)
	if confirmed ~= false or not players[player_id] then
		return
	end
	local model = type(data) == "string" and data:match('"jbm"%s*:%s*"([%w_%-]+)"') or "?"
	local count = 0
	local ok, list = pcall(MP.GetPlayerVehicles, player_id)
	if ok and type(list) == "table" then
		for _ in pairs(list) do
			count = count + 1
		end
	end
	local limit = maxCars()
	local atLimit = limit ~= nil and count >= limit
	log(
		string.format(
			"%s: the server refused a car (%s, %s)",
			playerName(player_id),
			model,
			atLimit and ("car limit: " .. count .. " of MaxCars " .. limit)
				or ("has " .. count .. " cars; refused by another plugin?")
		)
	)
	local t = now()
	if atLimit and (not refusedNoted[player_id] or t - refusedNoted[player_id] >= REFUSED_NOTE_EVERY) then
		refusedNoted[player_id] = t
		notify(player_id, "Server car limit reached", "warning")
	end
end

--== Timers ====================================================================
-- sc_signalTick every 10 s (traffic lights), sc_timeTick every 30 s (time of day),
-- sc_tick every second (time limits for transfers, fuel discounts, jobs).

function sc_signalTick()
	if not Config.server.trafficSignalSync then
		return
	end
	local data = tostring(now())
	for id, entry in pairs(players) do
		if entry.careerActive and MP.IsPlayerConnected(id) then
			MP.TriggerClientEvent(id, "sc_signals", data)
		end
	end
end

-- Time sync every 30 s; in between, the day runs on by itself on every player's PC.
function sc_timeTick()
	if Config.client.syncTimeOfDay ~= true then
		return
	end
	local data = encode(timePayload())
	for id, entry in pairs(players) do
		if entry.careerActive and MP.IsPlayerConnected(id) then
			MP.TriggerClientEvent(id, "sc_time", data)
		end
	end
end

function sc_tick()
	transfersTick()
	fuelRecoveryTick(1)
	jobsTick()
	payoutsTick()
	licensesTick()
end

function onInit()
	loadConfig()
	loadProfiles()
	loadFuel()
	loadPayouts()
	loadTransfers()
	loadProgress()
	loadLicenses()

	MP.RegisterEvent("onPlayerJoin", "onPlayerJoin")
	MP.RegisterEvent("onPlayerDisconnect", "onPlayerDisconnect")
	MP.RegisterEvent("onVehicleSpawn", "onVehicleSpawn")
	MP.RegisterEvent("onVehicleEdited", "onVehicleEdited")
	MP.RegisterEvent("onVehicleDeleted", "onVehicleDeleted")
	MP.RegisterEvent("postVehicleSpawn", "postVehicleSpawn")
	MP.RegisterEvent("onVehicleReset", "onVehicleReset")
	MP.RegisterEvent("onChatMessage", "onChatMessage")
	MP.RegisterEvent("onConsoleInput", "onConsoleInput")

	MP.RegisterEvent("sc_hello", "sc_hello")
	MP.RegisterEvent("sc_careerResult", "sc_careerResult")
	MP.RegisterEvent("sc_vehReport", "sc_vehReport")
	MP.RegisterEvent("sc_couplings", "sc_couplings")
	MP.RegisterEvent("sc_vehStatesRequest", "sc_vehStatesRequest")
	MP.RegisterEvent("sc_glitch", "sc_glitch")
	MP.RegisterEvent("sc_timeControl", "sc_timeControl")
	MP.RegisterEvent("sc_setSetting", "sc_setSetting")
	MP.RegisterEvent("sc_status", "sc_status")
	MP.RegisterEvent("sc_fuelDelivered", "sc_fuelDelivered")
	MP.RegisterEvent("sc_payFundsResult", "sc_payFundsResult")
	MP.RegisterEvent("sc_payAnswer", "sc_payAnswer")
	MP.RegisterEvent("sc_payDebitResult", "sc_payDebitResult")
	MP.RegisterEvent("sc_payCreditAck", "sc_payCreditAck")
	MP.RegisterEvent("sc_jobsRequest", "sc_jobsRequest")
	MP.RegisterEvent("sc_jobOffer", "sc_jobOffer")
	MP.RegisterEvent("sc_jobTake", "sc_jobTake")
	MP.RegisterEvent("sc_jobGiveUp", "sc_jobGiveUp")
	MP.RegisterEvent("sc_jobDone", "sc_jobDone")
	MP.RegisterEvent("sc_jobPaidAck", "sc_jobPaidAck")

	MP.RegisterEvent("sc_licensesRequest", "sc_licensesRequest")
	MP.RegisterEvent("sc_licenseBuy", "sc_licenseBuy")
	MP.RegisterEvent("sc_licenseChargeResult", "sc_licenseChargeResult")

	MP.RegisterEvent("sc_signalTick", "sc_signalTick")
	MP.RegisterEvent("sc_tick", "sc_tick")
	MP.RegisterEvent("sc_timeTick", "sc_timeTick")
	MP.CreateEventTimer("sc_signalTick", 10000)
	MP.CreateEventTimer("sc_tick", 1000)
	MP.CreateEventTimer("sc_timeTick", 30000)

	checkCarLimit()
	log("Version " .. VERSION .. " loaded. Console: sc help")
end
