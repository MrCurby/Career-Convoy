-- Career-Convoy :: jukebox: the casino's jukebox, the same music for everyone (server)
--
-- The songs are music files of the client mod (ui/careerConvoy/casino/jukebox/music/); their
-- titles and lengths are in jukeboxSongs.lua (written by tools/jukebox/list_songs.py). The server
-- only keeps which song plays since when and the queue; every client plays the same song at the
-- same place (it gets how far the song is) and makes it quieter the farther it is from the box.
-- When a song is over the first song of the queue plays, else the next one of the list (after the
-- last one the list starts again). A song can't be changed while it plays.
-- Any player can put a song at the end of the queue for PRICE chips, and move a song of the queue
-- one place up for PRICE chips; the chips are gone (chips.spend). The queue holds QUEUE_MAX songs.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_jukeboxRequest  the jukebox now (the player's casino is there, or they opened it)
--   in   convoy_jukeboxQueue    {song}  put song (its number in the list) at the end of the queue
--   in   convoy_jukeboxMoveUp   {place, song}  move the song at this place of the queue one up
--                               (song: which one the player saw there; another one there: nothing)
--   out  convoy_jukebox         the jukebox (see stateOf): songs, song, elapsed, queue, chips,
--                               price, message; to everyone after every change

local util = require("careerConvoy.util")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")
local chips = require("careerConvoy.chips")

local jukebox = {}

local PRICE = 5 -- chips to queue a song or move one up
local QUEUE_MAX = 20

local songs = {} -- {{title, file, seconds}}, from jukeboxSongs.lua
local playing = nil -- {song (number in songs), startedAt (util.now())}
local listPlace = 0 -- the song of the list that played last
local queue = {} -- {{song, profile, name}}

-- A song number from a client: a whole number of the list, else nil.
local function songOf(value)
	local song = tonumber(value)
	if not song or song ~= math.floor(song) or song < 1 or song > #songs then
		return nil
	end
	return song
end

-- The jukebox as player `player_id` sees it.
local function stateOf(player_id, note)
	local own = profiles.ofPlayer(player_id)
	local waiting = {}
	for _, entry in ipairs(queue) do
		table.insert(waiting, { song = entry.song, name = entry.name, mine = entry.profile == own or nil })
	end
	return {
		songs = songs,
		song = playing and playing.song or nil,
		elapsed = playing and (util.now() - playing.startedAt) or nil,
		queue = waiting,
		chips = chips.countOf(player_id),
		price = PRICE,
		message = note,
	}
end

local function send(player_id, note)
	util.send(player_id, "convoy_jukebox", stateOf(player_id, note))
end

local function sendAll()
	for _, player_id in ipairs(players.playing()) do
		send(player_id)
	end
end

-- The next song starts now: the first of the queue, else the next one of the list.
local function playNext()
	if #songs == 0 then
		playing = nil
		return
	end
	local entry = table.remove(queue, 1)
	if entry then
		playing = { song = entry.song, startedAt = util.now() }
	else
		listPlace = listPlace % #songs + 1
		playing = { song = listPlace, startedAt = util.now() }
	end
end

--== Called by main.lua ========================================================

function jukebox.load()
	songs = require("careerConvoy.jukeboxSongs")
	queue, listPlace = {}, 0
	playNext()
end

-- Every second: when the song is over the next one plays.
function jukebox.tick()
	if playing and util.now() >= playing.startedAt + songs[playing.song].seconds then
		playNext()
		sendAll()
	end
end

jukebox.events = {}

function jukebox.events.convoy_jukeboxRequest(player_id, data)
	if players.readFromPlaying(player_id, data or "{}") then
		send(player_id)
	end
end

-- A song at the end of the queue: {song}
function jukebox.events.convoy_jukeboxQueue(player_id, data)
	local entry, message = players.readFromPlaying(player_id, data)
	local song = message and songOf(message.song)
	if not entry or not song then
		return
	end
	if #queue >= QUEUE_MAX then
		send(player_id, "The queue is full.")
		return
	end
	if not chips.spend(player_id, PRICE) then
		send(player_id, "Not enough chips.")
		return
	end
	table.insert(queue, { song = song, profile = profiles.ofPlayer(player_id), name = players.name(player_id) })
	util.log(string.format("%s put %s in the jukebox's queue", players.name(player_id), songs[song].title))
	sendAll()
end

-- A song of the queue one place up: {place, song}
function jukebox.events.convoy_jukeboxMoveUp(player_id, data)
	local entry, message = players.readFromPlaying(player_id, data)
	local place = message and tonumber(message.place)
	local song = message and songOf(message.song)
	if not entry or not place or not song or place ~= math.floor(place) or place < 2 or not queue[place] or queue[place].song ~= song then
		return
	end
	if not chips.spend(player_id, PRICE) then
		send(player_id, "Not enough chips.")
		return
	end
	queue[place - 1], queue[place] = queue[place], queue[place - 1]
	sendAll()
end

return jukebox
