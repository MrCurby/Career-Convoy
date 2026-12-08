-- Career-Convoy :: other players (Players tab in the menu, status on name tags)
--
-- Players tab:
--   Navigate  route on the road to a player, follows them when they drive on
--             (BeamMP: MPVehicleGE.groundmarkerFollowPlayer)
--   Watch     camera to a player (BeamMP: focusCameraOnPlayer) – "Back" puts you back
--             into your own vehicle. While you watch, your traffic stays around your own
--             car instead of following the camera.
--   Teleport  your current vehicle to the player (BeamMP: teleportVehToPlayer); only if the
--             server allows it (server.allowTeleport, off by default)
--
-- Status on name tags (client.showPlayerStatus): every client reports its status every 2 s
-- (convoy_status: driving / walking / mission / loading); the server sends the list to everyone
-- (convoy_players), and here e.g. "[Mission]" is put after the other players' names.
--
-- Messages: the server's players.lua.

local players = {}

local util

local STATUS_EVERY = 2
local SUFFIX_SOURCE = "careerConvoy"
local SUFFIX_TEXT = { mission = "[Mission]", walking = "[On foot]", loading = "[Loading]" }

local list = {} -- {{id, name, status}, ...} from the server
local sentStatus = nil
local sinceStatus = STATUS_EVERY
local navigating = nil -- name of the player we navigate to
local watching = nil -- {name, ownVehicleId}
local suffixed = {} -- name -> text that was set (for cleaning up)

local function getMultiplayerVehicles()
	local multiplayerVehicles = rawget(_G, "MPVehicleGE")
	if type(multiplayerVehicles) == "table" then
		return multiplayerVehicles
	end
	return nil
end

local function myName()
	local multiplayerConfig = rawget(_G, "MPConfig")
	return multiplayerConfig and type(multiplayerConfig.getNickname) == "function" and multiplayerConfig.getNickname()
		or nil
end

--== own status ================================================================

function players.currentStatus()
	if not util.careerActive() then
		return "loading"
	end
	local missions = rawget(_G, "gameplay_missions_missionManager")
	if missions and type(missions.getForegroundMissionId) == "function" then
		local ok, id = pcall(missions.getForegroundMissionId)
		if ok and id ~= nil then
			return "mission"
		end
	end
	local walk = rawget(_G, "gameplay_walk")
	if walk and type(walk.isWalking) == "function" then
		local ok, walking = pcall(walk.isWalking)
		if ok and walking then
			return "walking"
		end
	end
	return "driving"
end

local function sendStatus(force)
	local status = players.currentStatus()
	if status ~= sentStatus or force then
		sentStatus = status
		util.send("convoy_status", { status = status })
	end
end

--== name tags =================================================================

local function setSuffix(name, text)
	local multiplayerVehicles = getMultiplayerVehicles()
	if not multiplayerVehicles or type(multiplayerVehicles.setPlayerNickSuffix) ~= "function" then
		return
	end
	-- Empty text instead of nil: with nil BeamMP would show "careerConvoy" as the text.
	pcall(multiplayerVehicles.setPlayerNickSuffix, name, SUFFIX_SOURCE, text or "")
	if text and text ~= "" then
		suffixed[name] = text
	else
		suffixed[name] = nil
	end
end

local function applySuffixes()
	local config = util.config()
	local show = config and config.showPlayerStatus ~= false
	local me = myName()
	local seen = {}
	for _, player in ipairs(list) do
		if player.name ~= me then
			seen[player.name] = true
			local text = show and SUFFIX_TEXT[player.status] or ""
			if (suffixed[player.name] or "") ~= text then
				setSuffix(player.name, text)
			end
		end
	end
	for name in pairs(suffixed) do
		if not seen[name] then
			setSuffix(name, "")
		end
	end
end
players.applySuffixes = applySuffixes

local function receivePlayers(data)
	local message = util.decode(data)
	if not message or type(message.players) ~= "table" then
		return
	end
	list = {}
	for _, player in ipairs(message.players) do
		if type(player) == "table" and type(player.name) == "string" then
			table.insert(list, { id = player.id, name = player.name, status = player.status })
		end
	end
	if navigating then
		local still = false
		for _, player in ipairs(list) do
			if player.name == navigating then
				still = true
			end
		end
		if not still then
			players.uiStopNavigate()
		end
	end
	applySuffixes()
	local menu = util.extension("careerConvoy_menu")
	if menu then
		menu.onSettingsChanged()
	end
end

--== menu actions ==============================================================

function players.uiNavigate(name)
	local multiplayerVehicles = getMultiplayerVehicles()
	if
		not multiplayerVehicles
		or type(name) ~= "string"
		or type(multiplayerVehicles.groundmarkerFollowPlayer) ~= "function"
	then
		return
	end
	util.takeRoute("players")
	pcall(multiplayerVehicles.groundmarkerFollowPlayer, name)
	navigating = name
end

local function stopFollowing()
	local multiplayerVehicles = getMultiplayerVehicles()
	if navigating and multiplayerVehicles and type(multiplayerVehicles.groundmarkerFollowPlayer) == "function" then
		pcall(multiplayerVehicles.groundmarkerFollowPlayer, nil)
	end
	navigating = nil
end

function players.uiStopNavigate()
	stopFollowing()
	util.clearRoute("players")
end

-- A job or a gas station got the route: stop following the player, or BeamMP puts it back.
function players.onRouteLost()
	stopFollowing()
end

local function pinTraffic(vehicleId)
	local traffic = rawget(_G, "gameplay_traffic")
	if not traffic or type(traffic.setFocus) ~= "function" then
		return
	end
	if vehicleId then
		pcall(traffic.setFocus, "vehicle", { vehId = vehicleId, auto = false })
	else
		pcall(traffic.setFocus)
	end
end

function players.uiWatch(name)
	local multiplayerVehicles = getMultiplayerVehicles()
	if
		not multiplayerVehicles
		or type(name) ~= "string"
		or type(multiplayerVehicles.focusCameraOnPlayer) ~= "function"
	then
		return
	end
	local own = watching and watching.ownVehicleId or be:getPlayerVehicleID(0)
	watching = { name = name, ownVehicleId = own }
	pinTraffic(own) -- your traffic stays around your car, not around the camera
	pcall(multiplayerVehicles.focusCameraOnPlayer, name)
end

function players.uiBack()
	if not watching then
		return
	end
	local vehicle = watching.ownVehicleId and be:getObjectByID(watching.ownVehicleId)
	watching = nil
	pinTraffic(nil)
	if vehicle then
		be:enterVehicle(0, vehicle)
	end
end

function players.uiTeleport(name)
	local multiplayerVehicles = getMultiplayerVehicles()
	local config = util.config()
	local allowed = config and type(config.ui) == "table" and config.ui.allowTeleport == true
	if
		not allowed
		or not multiplayerVehicles
		or type(name) ~= "string"
		or type(multiplayerVehicles.teleportVehToPlayer) ~= "function"
	then
		return
	end
	pcall(multiplayerVehicles.teleportVehToPlayer, name)
end

--- State for the Players tab.
function players.state()
	local config = util.config()
	local me = myName()
	local out = {}
	for _, player in ipairs(list) do
		table.insert(out, { name = player.name, status = player.status, me = player.name == me })
	end
	return {
		list = out,
		navigating = navigating,
		watching = watching and watching.name or nil,
		canTeleport = config and type(config.ui) == "table" and config.ui.allowTeleport == true or false,
	}
end

--== Hooks =====================================================================

function players.onUpdate(dtReal)
	if not util.isMP() or not util.config() then
		return
	end
	sinceStatus = sinceStatus + (tonumber(dtReal) or 0)
	if sinceStatus < STATUS_EVERY then
		return
	end
	sinceStatus = 0
	sendStatus(false)
end

function players.onCareerActive(active)
	if not active or not util.isMP() or not util.config() then
		return
	end
	sendStatus(true)
end

function players.onConfigChanged()
	applySuffixes()
end

function players.onBeamMPServerLeave()
	list, sentStatus, navigating, watching, suffixed = {}, nil, nil, nil, {}
	sinceStatus = STATUS_EVERY
end

function players.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_players", receivePlayers)
end

players.onInit = function()
	setExtensionUnloadMode(players, "manual")
end

return players
