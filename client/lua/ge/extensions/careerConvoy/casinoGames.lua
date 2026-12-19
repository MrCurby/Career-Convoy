-- Career-Convoy :: casinoGames: the page of the casino game you play (client side)
--
-- Every casino game is an HTML page (ui/careerConvoy/casino/<game>/), shown over the screen by
-- the Career-Convoy menu window (guihook CareerConvoyGame: {game, state, guideSeen, volume},
-- nothing: closed). The game's own module (blackjack.lua, slots.lua, roulette.lua, poker.lua,
-- jukebox.lua) sends the player's moves to the server; what the server sends back (the game's
-- state) comes here (receive) and goes on to the page while it is open. One page at a time. Each page's guide opens by itself until the player closed it
-- once (casinoGuidesSeen.<game> in state.json); the sound's volume (loud, quiet, off) is one for
-- all games (casinoVolume in state.json). While a page is open the player can't walk, jump or
-- drive (the game's action filter, as its own menus do).
-- open(game), close(game), receive(game, data); uiRequest, uiGuideSeen, uiVolume: what the menu
-- window asks.

local casinoGames = {}

local util

local VOLUMES = { loud = true, quiet = true, off = true }
-- what is blocked while a page is open: walking (its own keys), getting in or out, driving
local BLOCKED_GROUP = "careerConvoyCasinoGame"
local BLOCKED_ACTIONS = {
	"walkUp", "walkDown", "walkLeft", "walkRight", "walkUpDown", "walkLeftRight",
	"sprintHold", "crouchToggle", "jump", "toggleWalkingMode",
	"accelerate", "brake", "accelerate_brake", "steer_left", "steer_right", "steering",
}

local openGame = nil -- the game whose page is open
local states = {} -- game -> the last state the server sent

local controlsBlocked = false

-- Blocks or frees walking and driving (only when that changes: every state comes through here).
local function blockControls(blocked)
	local filter = core_input_actionFilter
	if blocked == controlsBlocked or not filter then
		return
	end
	controlsBlocked = blocked
	filter.setGroup(BLOCKED_GROUP, BLOCKED_ACTIONS)
	filter.addAction(0, BLOCKED_GROUP, blocked)
end

local function trigger()
	if not (guihooks and type(guihooks.trigger) == "function") then
		return
	end
	blockControls(openGame ~= nil)
	if not openGame then
		guihooks.trigger("CareerConvoyGame", nil)
		return
	end
	local saved = util.readState()
	local guideSeen = type(saved.casinoGuidesSeen) == "table" and saved.casinoGuidesSeen[openGame] == true
	local volume = VOLUMES[saved.casinoVolume] and saved.casinoVolume or "loud"
	guihooks.trigger("CareerConvoyGame", { game = openGame, state = states[openGame], guideSeen = guideSeen, volume = volume })
end

--- Opens the page of `game` with the last state the server sent (none yet: it waits for it).
function casinoGames.open(game)
	openGame = game
	trigger()
end

--- Closes the page of `game` if it is open.
function casinoGames.close(game)
	if openGame == game then
		openGame = nil
		trigger()
	end
end

--- The server sent the state of `game` (JSON): kept, shown if its page is open (its note in the
--- page's banner), else its note as a toast. The note shows once: the state is kept without it.
function casinoGames.receive(game, data)
	local message = util.decode(data)
	if type(message) ~= "table" then
		return
	end
	states[game] = message
	if type(message.message) == "string" and openGame ~= game then
		util.toast("warning", message.message)
	end
	if openGame == game then
		trigger()
	end
	message.message = nil
end

--- From the menu window (it was rebuilt): show the open page again.
function casinoGames.uiRequest()
	if openGame then
		trigger()
	end
end

--- From a page: the player closed the guide of `game`; it no longer opens by itself.
function casinoGames.uiGuideSeen(game)
	if type(game) ~= "string" then
		return
	end
	local state = util.readState()
	state.casinoGuidesSeen = type(state.casinoGuidesSeen) == "table" and state.casinoGuidesSeen or {}
	if not state.casinoGuidesSeen[game] then
		state.casinoGuidesSeen[game] = true
		util.writeState(state)
	end
end

--- From a page: the player set the sound to `volume` (loud, quiet, off), for all casino games.
function casinoGames.uiVolume(volume)
	if not VOLUMES[volume] then
		return
	end
	local state = util.readState()
	if state.casinoVolume ~= volume then
		state.casinoVolume = volume
		util.writeState(state)
	end
end

--== Hooks =====================================================================

function casinoGames.onBeamMPServerLeave()
	states = {}
	if openGame then
		openGame = nil
		trigger()
	end
end

function casinoGames.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

function casinoGames.onExtensionUnloaded()
	blockControls(false)
end

casinoGames.onInit = function()
	setExtensionUnloadMode(casinoGames, "manual")
end

return casinoGames
