-- Career-Convoy :: BeamMP server plugin
--
-- The BeamNG career together on BeamMP: everyone plays the normal career in a shared
-- world, each with their own save on their own PC.
--
-- The server is the go-between and referee. This file only wires up the modules in
-- lua/careerConvoy/ (BeamMP runs only the .lua files right in the plugin folder, and finds
-- require("careerConvoy.<name>") in lua/):
--   join         a player joins, gets the settings, starts the career, leaves
--   config       the settings (DEFAULTS) and how they survive updates
--   settings     the settings each player gets, and changing them live (console, menu)
--   profiles     a fixed save (profile) per BeamMP account
--   players      who is on the server, the player list (Players tab, name tags)
--   traffic      the traffic split fairly across all players, BeamMP's car limit, traffic lights
--   vehicles     which cars are visible, hidden or traffic, for everyone
--   couplings    trailers stay coupled on every PC
--   instability  physics glitches and resets in the log
--   time         the time of day (day and night at different speeds, or real time)
--   fuel         shared fuel prices: deliveries make fuel cheaper for everyone
--   money        money transfers between players: the receiver accepts on the phone, then the
--                sender is debited and the receiver credited, each exactly once
--   jobs         the shared list of jobs: every job goes to one player
--   levels       every player's job levels (XP per job type), which unlock harder and better-paid jobs
--   licenses     job licenses for sale, and who owns which
--   payouts      the pay of finished jobs, credited exactly once
--   commands     chat commands (/pay) and console commands (sc ...)
--   util         shared helpers
-- Only the BeamMP server API (MP.*, Util.*, FS.*), no game code.
--
-- FILES (Resources/Server/CareerConvoy/config/)
--   config.json      settings (see config.lua) + the defaults the file was written with
--                    (_defaults; for automatic updates)
--   profiles.json    BeamMP account ID -> profile name
--   fuelprices.json  station discounts from fuel deliveries (station -> fuel -> %)
--   payouts.json     pay of finished jobs the player's client hasn't confirmed yet
--   transfers.json   money transfers between players that aren't finished yet
--   progress.json    job levels: XP per profile and job type
--   licenses.json    who owns which job license, per profile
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
--   Money transfers (see money.lua):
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
--   Jobs (see jobs.lua, levels.lua, payouts.lua):
--   sc_jobsRequest {types}            sc_jobs        {enabled, jobs = [job, with state "open" |
--   sc_jobOffer   {a new job}                         "taken" | "mine", takenBy (name), minLevel,
--   sc_jobTake    {id}                                locked, pay and xp (yours)], levels = {type: level}}
--   sc_jobDone    {id, share, tip}    sc_jobGenerate {type, tier}  please make up a new job
--   sc_jobGiveUp  {id}                sc_jobPaid     {payout, job, type, title, pay, deduction, tip, xp}
--   sc_jobPaidAck {payout}                           credit this (again until sc_jobPaidAck)
--   Licenses (see licenses.lua):
--   sc_licensesRequest                sc_licenses    {list = [{id, name, price, jobType, owned,
--   sc_licenseBuy {license}                           buying}], message}
--   sc_licenseChargeResult            sc_licenseCharge {id, license, name, price}  debit the price
--                 {id, ok, reason}

-- "dev" here; a release stamps its version in when packaging (tools/package.sh)
local VERSION = "dev"

-- every module of lua/careerConvoy/
local MODULES = {
	"util",
	"config",
	"players",
	"profiles",
	"traffic",
	"vehicles",
	"couplings",
	"instability",
	"time",
	"fuel",
	"levels",
	"licenses",
	"jobs",
	"payouts",
	"money",
	"settings",
	"commands",
	"join",
}

-- A hot reload of this file loads the modules again too, not the copies from before.
for _, name in ipairs(MODULES) do
	package.loaded["careerConvoy." .. name] = nil
end

local U = require("careerConvoy.util")
U.VERSION = VERSION
local config = require("careerConvoy.config")
local profiles = require("careerConvoy.profiles")
local traffic = require("careerConvoy.traffic")
local fuel = require("careerConvoy.fuel")
local levels = require("careerConvoy.levels")
local licenses = require("careerConvoy.licenses")
local jobs = require("careerConvoy.jobs")
local payouts = require("careerConvoy.payouts")
local money = require("careerConvoy.money")

-- BeamMP calls event handlers by the name of a global function: every module's handlers
-- (M.events) become globals of the same name.
local events = {}
for _, name in ipairs(MODULES) do
	for event, handler in pairs(require("careerConvoy." .. name).events or {}) do
		assert(not events[event], "two handlers for " .. event)
		events[event] = handler
		_G[event] = handler
	end
end

-- Every second: time limits of money transfers and license purchases, fuel discounts, jobs.
function sc_tick()
	money.tick()
	fuel.tick(1)
	jobs.tick()
	payouts.tick()
	licenses.tick()
end
events.sc_tick = sc_tick

local TIMERS = { sc_tick = 1000, sc_signalTick = 10000, sc_timeTick = 30000 } -- event -> every ms

function onInit()
	config.load()
	profiles.load()
	fuel.load()
	payouts.load()
	money.load()
	levels.load()
	licenses.load()

	for event in pairs(events) do
		MP.RegisterEvent(event, event)
	end
	for event, ms in pairs(TIMERS) do
		MP.CreateEventTimer(event, ms)
	end

	traffic.checkCarLimit()
	U.log("Version " .. VERSION .. " loaded. Console: sc help")
end
