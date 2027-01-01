-- Career-Convoy :: BeamMP server plugin
--
-- The BeamNG career together on BeamMP: everyone plays the normal career in a shared
-- world, each with their own save on their own PC.
--
-- The server is the go-between and referee. This file only wires up the modules in
-- lua/careerConvoy/ (BeamMP runs only the .lua files right in the plugin folder, and finds
-- require("careerConvoy.<name>") in lua/). Only the BeamMP server API (MP.*, Util.*, FS.*), no
-- game code.
--
-- The shared core:
--   util         shared helpers: log, JSON, files, messages to players
--   config       the settings (DEFAULTS) and how they survive updates
--   players      who is on the server, the player list (Players tab, name tags)
--   profiles     a fixed username per BeamMP account, and which save each player plays
--   bookings     money the server has a player's client book, exactly once (loans, chips)
--   settings     the settings each player gets, and changing them live (console, menu)
--   join         a player joins, gets the settings and starts the career
--   commands     chat commands (/...) and console commands (convoy ...) of every module
-- The features (the client has a file of the same name; overview: docs/development.md):
--   traffic      the traffic split fairly across all players, BeamMP's car limit, traffic lights
--   vehicles     which cars are visible, hidden or traffic, for everyone
--   couplings    trailers stay coupled on every PC
--   seats        people on the seats of a vehicle (taxi, bus), for everyone to see
--   instability  physics glitches and resets in the log
--   environment  the time of day (day and night at different speeds, or real time)
--   fuel         shared fuel prices: deliveries make fuel cheaper for everyone
--   money        money transfers between players, booked exactly once
--   purchases    what players buy from the server (licenses, garage spaces), paid exactly once
--   loans        loans from the bank, paid back by the hour of play, booked exactly once
--   levels       every player's job levels, which unlock harder and better-paid jobs
--   licenses     licenses for sale (jobs, the dealer) and who owns which
--   garage       garage spaces for sale (how many you bought is in your career save)
--   chips        casino chips: how many each player has, buying and cashing out
--   blackjack    the casino's blackjack table: the server deals and checks every move
--   slots        the casino's slot machines: the server spins and pays
--   roulette     the casino's roulette table, shared by everyone: the server takes bets and spins
--   poker        the casino's Texas Hold'em lobbies, players and AI: the server deals and checks
--   jukebox      the casino's jukebox: the same song for everyone, a queue paid with chips
--   payouts      the pay of finished jobs, credited exactly once
--   jobs         the shared list of jobs: every job goes to one player
--
-- Every module is built the same way: a header with what it does and its MESSAGES, then its
-- own functions, then what main.lua calls. Its table is named like the module (local fuel = {},
-- return fuel); main.lua uses these parts of it (all optional):
--   load()              at start: read its files (config first)
--   tick()              every second
--   leave(player_id)    a player left (players last: the others need the name and profile)
--   consoleCommands     convoy ... (see commands.lua)
--   chatCommands        /... (see commands.lua)
--   timers              {event = seconds}: the event in events runs that often
--   events              BeamMP events and client messages: event name -> handler
--
-- FILES (Resources/Server/CareerConvoy/config/)
--   config.json      settings (see config.lua) + the defaults the file was written with
--                    (_defaults; for automatic updates)
--   profiles.json    BeamMP account ID -> username
--                    (a profile in the files below is "<username>:<save ID>", see profiles.lua)
--   fuelprices.json  station discounts from fuel deliveries (station -> fuel -> %)
--   payouts.json     pay of finished jobs the player's client hasn't confirmed yet
--   transfers.json   money transfers between players that aren't finished yet
--   progress.json    job levels: XP per profile and job type
--   purchases.json   purchases (licenses, garage spaces) the buyer's client hasn't paid yet
--   licenses.json    who owns which license, per profile
--   loans.json       loans per profile: what is left, the steps that are open, open bookings
--   chips.json       casino chips per profile, chips in a game round, open bookings
--
-- "dev" here; a release stamps its version in when packaging (tools/package.sh)
local VERSION = "dev"

-- every module of lua/careerConvoy/, in the order they load: config first, the others read its settings
local MODULES = {
	"util",
	"config",
	"players",
	"profiles",
	"bookings",
	"settings",
	"join",
	"commands",
	"traffic",
	"vehicles",
	"couplings",
	"seats",
	"instability",
	"environment",
	"fuel",
	"money",
	"purchases",
	"loans",
	"levels",
	"licenses",
	"garage",
	"chips",
	"blackjack",
	"slots",
	"roulette",
	"poker",
	"jukebox",
	"payouts",
	"jobs",
}

-- A hot reload of this file loads the modules again too, not the copies from before.
for _, name in ipairs(MODULES) do
	package.loaded["careerConvoy." .. name] = nil
end
package.loaded["careerConvoy.jukeboxSongs"] = nil -- the jukebox's songs, a data file of jukebox.lua
package.loaded["careerConvoy.cards"] = nil -- the deck of cards of blackjack.lua and poker.lua

local util = require("careerConvoy.util")
util.VERSION = VERSION
local players = require("careerConvoy.players")
local commands = require("careerConvoy.commands")
local traffic = require("careerConvoy.traffic")

local modules = {}
for _, name in ipairs(MODULES) do
	table.insert(modules, require("careerConvoy." .. name))
end

local events = {}
local timers = { convoy_tick = 1 } -- event -> every so many seconds

local function addEvent(event, handler)
	assert(not events[event], "two handlers for " .. event)
	events[event] = handler
	-- BeamMP calls event handlers by the name of a global function
	_G[event] = handler
end

-- Every second: each module's tick.
addEvent("convoy_tick", function()
	for _, module in ipairs(modules) do
		if module.tick then
			module.tick()
		end
	end
end)

-- A player leaves: every module forgets them, the player list last; then the others get their
-- new traffic share.
addEvent("onPlayerDisconnect", function(player_id)
	for _, module in ipairs(modules) do
		if module.leave and module ~= players then
			module.leave(player_id)
		end
	end
	players.leave(player_id)
	traffic.updateShares()
end)

for _, module in ipairs(modules) do
	for event, handler in pairs(module.events or {}) do
		addEvent(event, handler)
	end
	for event, seconds in pairs(module.timers or {}) do
		assert(events[event], "timer without handler: " .. event)
		timers[event] = seconds
	end
	commands.add(module)
end

function onInit()
	for _, module in ipairs(modules) do
		if module.load then
			module.load()
		end
	end
	for event in pairs(events) do
		MP.RegisterEvent(event, event)
	end
	for event, seconds in pairs(timers) do
		MP.CreateEventTimer(event, seconds * 1000)
	end
	util.log("Version " .. VERSION .. " loaded. Console: convoy help")
end
