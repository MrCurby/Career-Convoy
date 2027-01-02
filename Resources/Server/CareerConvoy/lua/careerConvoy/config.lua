-- Career-Convoy :: the server settings and how they survive updates (server)
--
-- config.server and config.client hold the settings in effect (see DEFAULTS); they stay the same
-- tables for the whole run, also when config.json is read again (convoy reload), so every module can
-- read them at any time. Changing a setting from the console or the menu: settings.lua.

local util = require("careerConvoy.util")

local config = {}

local FILE = "config.json"

local DEFAULTS = {
	server = {
		-- money transfers between players: "Send" in the Bank app on the phone, or /pay <name> <amount>
		allowPayments = true,
		paymentMax = 1000000,
		paymentCooldownSeconds = 5,
		-- Loans in the Bank app: $5,000, $10,000, $25,000 and $50,000; paying one back opens the next.
		-- Paid back by the hour of play. false = no new loans (loans already taken are still paid back).
		loans = true,
		loanFeePercent = 15, -- paid back on top of the loan, in % of it
		-- kick a player whose career doesn't start (otherwise a notice dialog)
		kickOnFailedStart = false,
		-- same traffic light cycle for everyone (synced every 10 s)
		trafficSignalSync = true,
		-- Time of day: start time after a server start (hour 0–24, e.g. 10.5 = 10:30).
		-- Day (dayStartHour to nightStartHour) and night run at different speeds:
		-- dayMinutes / nightMinutes = real minutes for the whole day or night part.
		-- Either one at 0 = time stands still. While running: convoy time 18:30
		startHour = 10,
		dayMinutes = 50,
		nightMinutes = 5,
		dayStartHour = 6,
		nightStartHour = 20,
		-- Every player may change the time and the day/night length in the Career-Convoy menu;
		-- it applies to everyone immediately. false = console only (convoy time).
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
		-- convoy time start. Pause: window or convoy time stop.
		timePaused = false,
		-- Real time: the time of day follows the real clock at real speed; the start time,
		-- day/night length and pause don't apply then. Switch in the menu ("Real time") or
		-- convoy time real; "Run" / "Pause" in the menu, setting a time or convoy time stop | start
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
		-- repair shop), taxi rides, cash transport and bus lines. One list for everyone, every job goes
		-- to one player.
		jobs = true,
		jobsOpen = 3, -- open jobs per level group that players on the server have reached
		jobTimeoutMinutes = 30, -- a taken job is open again after this many minutes (bus lines: at least 60)
		jobPayMax = 5000, -- the highest pay of one job, in $
		-- Garage spaces in the Garage app on the phone, 5 at a time: the first 5 cost
		-- garageSpacesPrice, each next 5 garageSpacesPriceRise more, up to garageSpacesPriceMax;
		-- from then on every 5 cost garageSpacesPriceMax. In $.
		garageSpacesPrice = 10000,
		garageSpacesPriceRise = 10000,
		garageSpacesPriceMax = 50000,
	},
	client = {
		-- On join, players choose which of their saves they play. Off = always their default save
		-- (named after their account). Guests always play their default save.
		chooseSave = true,
		-- Appended to the name of the default save, e.g. "_myserver", so that every server gets its
		-- own. Empty = the same default save on every Career-Convoy server.
		saveSuffix = "",
		-- Traffic that EVERY player spawns (driving / parked, 0–50 each). BeamMP shows it to
		-- everyone; the server limits roadTrafficTotal / parkedTrafficTotal apply on top, and
		-- with the reserve it must fit 10 cars below MaxCars (see traffic.lua).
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
		-- The police are excluded. Can be changed live: convoy set client.trafficAggression 0.15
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
		-- Add the Career-Convoy menu, the phone tab, the speed limit sign and the bus bar to the career
		-- layout automatically on the first join (once; players who remove them don't get them back).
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
		-- People at bus stops, for taxis and on the seats: true = this mod's own figures, false = the
		-- game's dummy.
		customFigures = true,
		-- "Call" in the Garage app brings one of your cars to you: carCallPrice plus
		-- carCallPricePerKm for every km it comes, in $.
		carCallPrice = 100,
		carCallPricePerKm = 3,
	},
}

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

config.DEFAULTS, config.RENAMED, config.REMOVED = DEFAULTS, RENAMED, REMOVED
config.SECTIONS = { "server", "client" }
config.server, config.client = {}, {}

local retired = {} -- "section.name" -> value of settings this version doesn't use (see merge)

local function wasDefault(section, key, value, recorded)
	local recordedSection = type(recorded) == "table" and type(recorded[section]) == "table" and recorded[section]
		or nil
	return recordedSection ~= nil and recordedSection[key] ~= nil and recordedSection[key] == value
end

-- Merges the loaded file with DEFAULTS (see above). Returns the settings, the retired values,
-- the list of settings that moved to a new default and the list of newly retired ones.
local function merge(loaded)
	loaded = type(loaded) == "table" and loaded or {}
	local kept = {}
	if type(loaded._retired) == "table" then
		for name, value in pairs(loaded._retired) do
			kept[name] = value
		end
	end
	local result, updated, newlyRetired = {}, {}, {}
	local function retire(name, value, why)
		kept[name] = value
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
					value = kept[oldName]
				end
				kept[oldName] = nil
			end
			-- a setting that comes back gets its old value
			local name = section .. "." .. key
			if value == nil and kept[name] ~= nil and type(kept[name]) == type(default) then
				value = kept[name]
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
				kept[name] = nil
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
	return result, kept, updated, newlyRetired
end

-- Besides the settings, the file contains the defaults it was last written with
-- (_defaults). From that, config.load recognizes after an update which values are still
-- on the old default (-> they get the new one) and which someone changed (-> they stay).
-- That way simply installing an update is enough.
function config.save()
	return util.writeJson(FILE, {
		server = config.server,
		client = config.client,
		_retired = next(retired) and retired or nil,
		_defaults = DEFAULTS,
		_version = util.VERSION,
	})
end

--== Called by main.lua ========================================================

-- Reads config.json (again) and merges it with DEFAULTS.
function config.load()
	local loaded = util.readJson(FILE, "using default settings")
	local result, updated, newlyRetired
	result, retired, updated, newlyRetired = merge(loaded)
	for _, section in ipairs(config.SECTIONS) do
		local values = config[section]
		for key in pairs(values) do
			values[key] = nil
		end
		for key, value in pairs(result[section]) do
			values[key] = value
		end
	end
	if #updated > 0 then
		util.log("Update: " .. #updated .. " setting(s) moved to the new default (values you changed are kept):")
		for _, line in ipairs(updated) do
			util.log("  " .. line)
		end
	end
	if #newlyRetired > 0 then
		util.log(
			"Update: " .. #newlyRetired .. " setting(s) this version doesn't use, kept in config.json under _retired:"
		)
		for _, line in ipairs(newlyRetired) do
			util.log("  " .. line)
		end
	end
	config.save() -- new settings and defaults show up in the file automatically this way
end

config.consoleCommands = {
	{
		name = "get",
		help = { { "convoy get", "show all settings" } },
		run = function()
			local lines = {}
			for _, section in ipairs(config.SECTIONS) do
				local keys = {}
				for key in pairs(config[section]) do
					table.insert(keys, key)
				end
				table.sort(keys)
				for _, key in ipairs(keys) do
					table.insert(lines, section .. "." .. key .. " = " .. tostring(config[section][key]))
				end
			end
			return table.concat(lines, "\n")
		end,
	},
	{
		name = "reload",
		help = { { "convoy reload", "reload config.json" } },
		run = function()
			config.load()
			return "Configuration reloaded"
		end,
	},
}

return config
