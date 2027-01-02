-- Career-Convoy :: entry point of the client mod
--
-- BeamMP downloads this mod from the server on join; BeamNG runs this script.
--
-- Modules (lua/ge/extensions/careerConvoy/), in the order they are loaded:
--   util           shared helpers (logging, server messages, replacing functions safely)
--   protect        protection during the career start: other players' cars are not deleted
--   traffic        traffic amount from the server, simple vehicles, more careful AI
--   garageComputers  the garage computers: no duplicate cars, computers from a distance; visible
--                  player on foot
--   vehicles       other players' cars: visibility, name tags, collision (ghost)
--   instability    physics glitches: invalid sync values blocked, a glitch shown
--   sendRate       your parked cars and far traffic send their position less often
--   couplings      trailers and dollies stay coupled on every PC
--   money          money transfers between players (/pay, the Bank app), each booked exactly once
--   loans          loans from the bank, paid back by the hour of play (the Bank app)
--   chips          the casino's cashier: buying chips and cashing them out
--   pages          HTML pages over the screen, for any feature that needs a big window
--   casinoGames    the page of the casino game you play (one of those pages)
--   blackjack      the casino's blackjack table: passes the HTML game's moves to the server
--   slots          the casino's slot machines: passes the HTML game's bets to the server
--   roulette       the casino's roulette table, shared by everyone: passes the HTML game's bets
--   poker          the casino's Texas Hold'em lobbies: passes the HTML game's moves to the server
--   jukebox        the casino's jukebox: the same music for everyone, quieter the farther away
--   environment    time of day from the server, environment locked in the pause menu
--   menu           settings in the Career-Convoy menu (traffic, options) – apply to everyone;
--                  menu key
--   players        Players tab (navigate, watch, teleport), status on name tags
--   fuel           shared fuel prices; fuel deliveries make stations cheaper for everyone
--   welcome        welcome dialog on join (with "Don't show again")
--   saves          the career saves on this PC: list, rename, which one is running
--   saveChoice     choosing the save on join, before the career starts
--   licenses       the license office: a career marker on the map, its card opens the shop
--   nodeGrabber    node grabber in the career also in a vehicle / free camera
--                  (client.allowNodeGrabber)
--   rope           ropes between your vehicles: the core of the Tow and Straps apps
--                  (client.allowRopes)
--   ropeRemote     the remote for a rope's loose end (move it, where it would hook on)
--   tow            the Tow app: rope and winch, move your own vehicles slowly by hand
--   straps         the Straps app: ratchet straps that hold a car on a trailer or truck
--   phone          the phone with its apps: Jobs, Tow, Straps, Fuel, Bank, Garage (client.phone,
--                  key F4)
--   bank           the Bank app: balance, money history, sending money, the loan
--   garage         the Garage app: your cars (find them), spaces, the Dealer License (more cars at
--                  every dealer)
--   jobs           jobs: the shared job list and the Jobs app, for every job type (server.jobs)
--   figurePoses    how a person moves: walking, standing around, looking, faces
--   figures        people who stand, wait and walk, for taxi and bus jobs
--   speechBubbles  what people say, as bubbles above their heads
--   seats          people on the seats of a vehicle, for taxi and bus jobs; everyone sees them
--   rideRating     how smooth a ride with passengers is: jolts, speeding, damage, stars
--   towJobs        the towing jobs, a job type: broken-down cars towed to a repair shop
--   taxiJobs       the taxi jobs, a job type: a passenger driven to a place on the map
--   cashJobs       the cash transport jobs, a job type: cash from several stops to the vault,
--                  robbers on the way; the cash bag (key F)
--   buses          what a bus can do: doors, kneeling, where people get in and sit
--   busLines       the map's bus lines: stops, ways by road, lengths
--   busJobs        the bus lines, a job type: one driven from stop to stop, with a loaner bus
--   lineMap        the map of the bus lines, a page over the screen to pick one
--   busBar         the bar at the bottom while you sit in a bus: line, doors, kneeling, line map
--   speedLimit     the speed limit of the road you drive on, as a sign (bottom right)
--   buildingSigns  signs on buildings and billboards of a map (the casino's on West Coast USA)
--   signLights     lights on those signs: running, blinking bulbs around the edge
--   casinoRoom     the room inside the casino on West Coast USA: walk in and out on foot
--   cleanup        UI layouts: removes Mileage leftovers (red "Unknown app" boxes) and adds the
--                  Career-Convoy apps to the career layout once
--   join           join flow: get settings, start the career, report the result
--
-- Order matters: util first (all others use it), jobs before the job types (they register
-- there), protect before join (the protection must be in place before any career starts).
--
-- Also in the mod: levels/west_coast_usa/.../garage_interactions/items.level.json – larger zones
-- at the garage computers (replaces the map file of the same name),
-- levels/west_coast_usa/art/shapes/careerConvoy/ – the models of the building signs and the casino
-- room, art/shapes/careerConvoy/people/ – the models of the people at bus stops, the vehicle
-- Lua in lua/vehicle/extensions/auto/, and the UI apps ui/modules/apps/CareerConvoy-Menu/
-- (Career-Convoy menu), ui/modules/apps/CareerConvoy-Phone/ (the phone, own tab),
-- ui/modules/apps/CareerConvoy-SpeedLimit/ (the speed limit sign) and
-- ui/modules/apps/CareerConvoy-BusBar/ (the bus bar).
-- 'manual' keeps the extensions alive across map changes – the career keeps
-- switching levels and reloading its modules.
-- Kept out of the game's list for a Lua reload: leaving a server, BeamMP removes this mod and
-- reloads Lua, and the game would try to load every extension again from a mod that is gone
-- (about 30 error lines). While the mod is there, BeamMP runs this script again on every join.

local function loadPersistent(path)
	load(path)
	setExtensionUnloadMode(path, "manual")
	if type(extensions.disableSerialization) == "function" then
		extensions.disableSerialization(extensions.luaPathToExtName(path))
	end
end

loadPersistent("careerConvoy/util")
loadPersistent("careerConvoy/protect")
loadPersistent("careerConvoy/traffic")
loadPersistent("careerConvoy/garageComputers")
loadPersistent("careerConvoy/vehicles")
loadPersistent("careerConvoy/instability")
loadPersistent("careerConvoy/sendRate")
loadPersistent("careerConvoy/couplings")
loadPersistent("careerConvoy/money")
loadPersistent("careerConvoy/loans")
loadPersistent("careerConvoy/chips")
loadPersistent("careerConvoy/pages")
loadPersistent("careerConvoy/casinoGames")
loadPersistent("careerConvoy/blackjack")
loadPersistent("careerConvoy/slots")
loadPersistent("careerConvoy/roulette")
loadPersistent("careerConvoy/poker")
loadPersistent("careerConvoy/jukebox")
loadPersistent("careerConvoy/environment")
loadPersistent("careerConvoy/menu")
loadPersistent("careerConvoy/players")
loadPersistent("careerConvoy/fuel")
loadPersistent("careerConvoy/welcome")
loadPersistent("careerConvoy/saves")
loadPersistent("careerConvoy/saveChoice")
loadPersistent("careerConvoy/licenses")
loadPersistent("careerConvoy/nodeGrabber")
loadPersistent("careerConvoy/rope")
loadPersistent("careerConvoy/ropeRemote")
loadPersistent("careerConvoy/tow")
loadPersistent("careerConvoy/straps")
loadPersistent("careerConvoy/phone")
loadPersistent("careerConvoy/bank")
loadPersistent("careerConvoy/garage")
loadPersistent("careerConvoy/jobs")
loadPersistent("careerConvoy/figurePoses")
loadPersistent("careerConvoy/figures")
loadPersistent("careerConvoy/speechBubbles")
loadPersistent("careerConvoy/seats")
loadPersistent("careerConvoy/rideRating")
loadPersistent("careerConvoy/towJobs")
loadPersistent("careerConvoy/taxiJobs")
loadPersistent("careerConvoy/cashJobs")
loadPersistent("careerConvoy/buses")
loadPersistent("careerConvoy/busLines")
loadPersistent("careerConvoy/busJobs")
loadPersistent("careerConvoy/lineMap")
loadPersistent("careerConvoy/busBar")
loadPersistent("careerConvoy/speedLimit")
loadPersistent("careerConvoy/buildingSigns")
loadPersistent("careerConvoy/signLights")
loadPersistent("careerConvoy/casinoRoom")
loadPersistent("careerConvoy/cleanup")
loadPersistent("careerConvoy/join")
