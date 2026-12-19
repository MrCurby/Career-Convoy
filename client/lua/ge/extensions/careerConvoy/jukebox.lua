-- Career-Convoy :: jukebox: the casino's jukebox, the same music for everyone (client side)
--
-- The server (its jukebox.lua) says which song plays and how far it is; this file passes that on
-- to the menu window, which plays the music file (ui/careerConvoy/casino/jukebox/music/) at that
-- place: guihook CareerConvoyMusic {src, position, title} (nothing: no song). How loud it is depends
-- on where you are (casinoRoom.jukeboxHearing): in the room the same everywhere; outside, through
-- the walls, at most OUTSIDE_MOST and muffled, quieter the farther away, gone after OUTSIDE_REACH m.
-- That times the player's own volume (jukeboxVolume in state.json, 0 to 100, DEFAULT_VOLUME at
-- first; squared, because the ear hears in ratios: so the slider's lower half is still quiet) goes
-- out as guihook CareerConvoyMusicVolume {volume (0 to 1), muffled}, a few times a second when it
-- changed.
-- The jukebox's page (ui/careerConvoy/casino/jukebox/, opened by casinoGames.lua when you stand in
-- front of the box, casinoRoom.lua) shows the songs and the queue; its clicks come here.
-- open(): step up to the box; uiAction (queue, moveUp, volume), uiClose: what the page asks for.
--
-- Messages: the server's jukebox.lua.

local jukebox = {}

local util

local GAME = "jukebox" -- the page's folder and this extension's name after careerConvoy_
local MUSIC = "/ui/careerConvoy/casino/jukebox/music/"
local DEFAULT_VOLUME = 30
local OUTSIDE_MOST = 0.12 -- the music outside, right at the walls
local OUTSIDE_REACH = 45 -- m from the box: outside, farther away it is gone
local VOLUME_STEP = 0.25 -- s between two looks at where you are
local REQUEST_STEP = 3 -- s between two asks for the jukebox while the server sent none yet

local jukeboxState = nil -- what the server sent last
local sinceReceived = 0 -- s since then (the song went on)
local volumeWait = 0 -- s until the next look
local requestWait = 0 -- s until the next ask
local sentVolume = nil -- {volume, muffled} the menu window has

local function games()
	return util.extension("careerConvoy_casinoGames")
end

-- The player's own volume, 0 to 100.
local function ownVolume()
	local volume = tonumber(util.readState().jukeboxVolume)
	return volume and math.max(0, math.min(100, volume)) or DEFAULT_VOLUME
end

-- How loud the music is where you are (0 to 1, before your own volume), and whether it is muffled.
local function loudnessHere()
	local room = util.extension("careerConvoy_casinoRoom")
	if not room then
		return 0, false
	end
	local distance, inside = room.jukeboxHearing()
	if not distance then
		return 0, false
	end
	if inside then
		return 1, false
	end
	return OUTSIDE_MOST * math.max(0, 1 - distance / OUTSIDE_REACH), true
end

local function sendVolume()
	local loudness, muffled = loudnessHere()
	local volume = math.floor(loudness * (ownVolume() / 100) ^ 2 * 10000 + 0.5) / 10000
	if sentVolume and sentVolume.volume == volume and sentVolume.muffled == muffled then
		return
	end
	sentVolume = { volume = volume, muffled = muffled }
	guihooks.trigger("CareerConvoyMusicVolume", sentVolume)
end

-- The song that plays now goes to the menu window.
local function sendSong()
	local song = jukeboxState and jukeboxState.song and jukeboxState.songs[jukeboxState.song]
	if not song then
		guihooks.trigger("CareerConvoyMusic", nil)
		return
	end
	local position = (jukeboxState.elapsed or 0) + sinceReceived
	guihooks.trigger("CareerConvoyMusic", { src = MUSIC .. song.file, position = position, title = song.title })
end

-- The server sent the jukebox: the music and the page get it (the page with your own volume).
local function receive(data)
	local message = util.decode(data)
	if type(message) ~= "table" then
		return
	end
	message.songs = type(message.songs) == "table" and message.songs or {}
	jukeboxState, sinceReceived = message, 0
	sendSong()
	message.musicVolume = ownVolume()
	games().receive(GAME, jsonEncode(message))
end

--- Step up to the box: the page opens and asks the server for the jukebox.
function jukebox.open()
	util.send("convoy_jukeboxRequest", {})
	games().open(GAME)
end

--- From the page: queue (`value`: the song's number), moveUp (`value`: its place in the queue) or
--- volume (`value`: 0 to 100, the player's own).
function jukebox.uiAction(action, value)
	value = tonumber(value)
	if not value then
		return
	end
	if action == "queue" then
		util.send("convoy_jukeboxQueue", { song = value })
	elseif action == "moveUp" then
		local waiting = jukeboxState and jukeboxState.queue
		local entry = type(waiting) == "table" and waiting[value]
		if entry then
			util.send("convoy_jukeboxMoveUp", { place = value, song = entry.song })
		end
	elseif action == "volume" then
		local state = util.readState()
		state.jukeboxVolume = math.floor(math.max(0, math.min(100, value)) + 0.5)
		util.writeState(state)
		sentVolume = nil
	end
end

--- From the page: step away.
function jukebox.uiClose()
	games().close(GAME)
end

--== Hooks =====================================================================

-- While your career runs and the server sent no jukebox yet, it is asked for it every
-- REQUEST_STEP s (the first asks can come before the server knows your career runs).
function jukebox.onUpdate(dtReal)
	local seconds = tonumber(dtReal) or 0
	sinceReceived = sinceReceived + seconds
	if not jukeboxState then
		requestWait = requestWait - seconds
		if requestWait <= 0 and util.careerActive() then
			requestWait = REQUEST_STEP
			util.send("convoy_jukeboxRequest", {})
		end
		return
	end
	volumeWait = volumeWait - seconds
	if volumeWait > 0 then
		return
	end
	volumeWait = VOLUME_STEP
	sendVolume()
end

-- The menu window was rebuilt: the song again.
function jukebox.uiRequest()
	sentVolume = nil
	sendSong()
end

function jukebox.onBeamMPServerLeave()
	jukeboxState, sentVolume = nil, nil
	guihooks.trigger("CareerConvoyMusic", nil)
end

function jukebox.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_jukebox", receive)
end

jukebox.onInit = function()
	setExtensionUnloadMode(jukebox, "manual")
end

return jukebox
