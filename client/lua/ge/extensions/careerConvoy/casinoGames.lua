-- Career-Convoy :: casinoGames: the page of the casino game you play (client side)
--
-- Every casino game is an HTML page (ui/careerConvoy/casino/<game>/), shown over the screen by
-- pages.lua with {state, guideSeen, volume}. The game's own module (blackjack.lua, slots.lua,
-- roulette.lua, poker.lua, jukebox.lua) sends the player's moves to the server; what the server
-- sends back (the game's state) comes here (receive) and goes on to the page while it is open.
-- Each page's guide opens by itself until the player closed it once (casinoGuidesSeen.<game> in
-- state.json); the sound's volume (loud, quiet, off) is one for all games (casinoVolume in state.json).
-- open(game), receive(game, data). What a page calls: guideSeen and volume come here, the game's own
-- moves go to its module (GAME_CALLS: uiBet, uiAction), and so does closing the page (uiClose, if it
-- has one).

local casinoGames = {}

local util, pages

local VOLUMES = { loud = true, quiet = true, off = true }
-- a page's call -> the function of the game's module
local GAME_CALLS = { bet = "uiBet", action = "uiAction" }

local states = {} -- game -> the last state the server sent

local function pathOf(game)
	return "casino/" .. game
end

local function messageFor(game)
	local saved = util.readState()
	return {
		state = states[game],
		guideSeen = type(saved.casinoGuidesSeen) == "table" and saved.casinoGuidesSeen[game] == true,
		volume = VOLUMES[saved.casinoVolume] and saved.casinoVolume or "loud",
	}
end

-- The player closed the guide of `game`; it no longer opens by itself.
local function rememberGuide(game)
	local state = util.readState()
	state.casinoGuidesSeen = type(state.casinoGuidesSeen) == "table" and state.casinoGuidesSeen or {}
	if not state.casinoGuidesSeen[game] then
		state.casinoGuidesSeen[game] = true
		util.writeState(state)
	end
end

-- The player set the sound to `volume` (loud, quiet, off), for all casino games.
local function rememberVolume(volume)
	local state = util.readState()
	if VOLUMES[volume] and state.casinoVolume ~= volume then
		state.casinoVolume = volume
		util.writeState(state)
	end
end

-- Calls a function of the game's module, if it has it.
local function callGame(game, functionName, ...)
	local module = util.extension("careerConvoy_" .. game)
	if module and functionName and type(module[functionName]) == "function" then
		module[functionName](...)
	end
end

--- Opens the page of `game` with the last state the server sent (none yet: it waits for it).
function casinoGames.open(game)
	pages.open(pathOf(game), {
		message = function()
			return messageFor(game)
		end,
		onCall = function(name, ...)
			if name == "guideSeen" then
				rememberGuide(game)
			elseif name == "volume" then
				rememberVolume(...)
			else
				callGame(game, GAME_CALLS[name], ...)
			end
		end,
		onClose = function()
			callGame(game, "uiClose")
		end,
	})
end

--- The server sent the state of `game` (JSON): kept, shown if its page is open (its note in the
--- page's banner), else its note as a toast. The note shows once: the state is kept without it.
function casinoGames.receive(game, data)
	local message = util.decode(data)
	if type(message) ~= "table" then
		return
	end
	states[game] = message
	if type(message.message) == "string" and not pages.isOpen(pathOf(game)) then
		util.toast("warning", message.message)
	end
	pages.refresh(pathOf(game))
	message.message = nil
end

--== Hooks =====================================================================

function casinoGames.onBeamMPServerLeave()
	states = {}
end

function casinoGames.onExtensionLoaded()
	util = extensions.careerConvoy_util
	pages = extensions.careerConvoy_pages
end

casinoGames.onInit = function()
	setExtensionUnloadMode(casinoGames, "manual")
end

return casinoGames
