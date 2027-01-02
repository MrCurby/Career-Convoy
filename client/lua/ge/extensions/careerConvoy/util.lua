-- Career-Convoy :: shared helpers (client)
--
--   VERSION          mod version; must match the server version (otherwise a warning dialog)
--   log              log line under "careerConvoy.<area>" in beamng.log
--   isMP             true on a BeamMP server (otherwise the mod does nothing)
--   careerActive     the career is running
--   saveCareer       save the running career at once (after money changed hands)
--   refreshPois      the game asks the mod's map markers again (shows or hides them)
--   readSaveFile / writeSaveFile
--                    a file of ours in the career save (written like the career's own files)
--   send / on        message to the server / handler for server messages
--   decode           read JSON safely (broken data -> nil instead of a crash)
--   toast            short notification in the game
--   extension        get an extension without loading it by accident
--   config           client settings from the server (join.lua), nil before they arrive
--   readState / writeState
--                    small file settings/careerConvoy/state.json on the player's PC
--                    (one-time flags, "Don't show again")
--   addKey           key binding via BeamMP (Options → Controls → BeamMP, rebindable)
--   profileName      profile name the way the game builds it (lower case, only a-z0-9)
--   replace / isOurs replace a game function safely without wrapping our own wrapper twice
--   replaceInBeamMP  the same for a function of BeamMP's client Lua; warns once if it is gone
--   modelInfo / modelName / vehicleKind
--                    the game's info of a vehicle model, its name, its kind (car, van, trailer, ...)
--   translate        a game text key in the player's language (nil if there is no text for it)
--   facilities       the map's facilities (gas stations, garages, ...) from freeroam_facilities
--   facilityDoor     the middle of a facility's doors, or nil
--   takeRoute / setRoute / clearRoute
--                    the one route on the road; a new owner makes the old one drop theirs

local util = {}

-- "dev" here; a release stamps its version in when packaging (tools/package.sh)
util.VERSION = "dev"

local unpack = table.unpack or unpack

function util.pack(...)
	return { n = select("#", ...), ... }
end
util.unpack = unpack

function util.log(level, tag, message)
	log(level, "careerConvoy." .. tag, message)
end

--- The career is running (in single player too; combine with isMP for the multiplayer career).
function util.careerActive()
	return career_career and type(career_career.isActive) == "function" and career_career.isActive() == true
end

--- The game caches the points of interest (map markers); clearing makes it ask the extensions
--- again (onGetRawPoiListForLevel), so a marker shows up or goes away.
function util.refreshPois()
	local pois = rawget(_G, "gameplay_rawPois")
	if pois and type(pois.clear) == "function" then
		pois.clear()
	end
end

--- Saves the running career at once (after money changed hands). Logs under `tag` if that fails.
function util.saveCareer(tag)
	local saveSystem = rawget(_G, "career_saveSystem")
	if not saveSystem or type(saveSystem.saveCurrent) ~= "function" then
		return false
	end
	local ok, errorMessage = pcall(saveSystem.saveCurrent)
	if not ok then
		util.log("E", tag, "saving failed: " .. tostring(errorMessage))
	end
	return ok
end

--- A file of ours in the career save (`savePath`: the save's folder, as the game names it in
--- onSetProfile and onSaveCurrentProfile; `file`: its path in there), or nil if it is missing or broken.
function util.readSaveFile(savePath, file)
	if type(savePath) ~= "string" or type(rawget(_G, "jsonReadFile")) ~= "function" then
		return nil
	end
	local ok, saved = pcall(jsonReadFile, savePath .. file)
	return ok and type(saved) == "table" and saved or nil
end

--- Writes a file of ours into the career save, the way the career writes its own files. Logs under
--- `tag` if that fails.
function util.writeSaveFile(savePath, file, data, tag)
	if type(savePath) ~= "string" then
		return
	end
	local saveSystem = rawget(_G, "career_saveSystem")
	local write = saveSystem and type(saveSystem.jsonWriteFileSafe) == "function" and saveSystem.jsonWriteFileSafe
		or rawget(_G, "jsonWriteFile")
	if type(write) ~= "function" then
		return
	end
	local ok, errorMessage = pcall(write, savePath .. file, data, true)
	if not ok then
		util.log("W", tag, "could not save " .. file .. ": " .. tostring(errorMessage))
	end
end

--- A text from a UI page, sent percent-encoded (app.js): "a%20b" -> "a b".
function util.decodedText(text)
	if type(text) ~= "string" then
		return ""
	end
	return (text:gsub("%%(%x%x)", function(code)
		return string.char(tonumber(code, 16))
	end))
end

-- true while we are on a BeamMP server.
function util.isMP()
	local net = rawget(_G, "MPCoreNetwork")
	if type(net) ~= "table" or type(net.isMPSession) ~= "function" then
		return false
	end
	local ok, session = pcall(net.isMPSession)
	return ok and session == true
end

function util.decode(data)
	if type(data) ~= "string" or data == "" or data == "null" then
		return nil
	end
	local ok, value = pcall(jsonDecode, data)
	if ok and type(value) == "table" then
		return value
	end
	return nil
end

function util.send(event, value)
	if type(rawget(_G, "TriggerServerEvent")) ~= "function" then
		return
	end
	TriggerServerEvent(event, type(value) == "string" and value or jsonEncode(value or {}))
end

-- BeamMP keeps one handler per event and name, and without a name it takes the file that calls
-- AddEventHandler - always this one. A second module listening to the same event would then
-- silently replace the first. So the name is the file of the module that calls util.on.
function util.on(event, handler)
	if type(rawget(_G, "AddEventHandler")) ~= "function" then
		return
	end
	local caller = debug.getinfo(2, "S")
	AddEventHandler(event, handler, caller and caller.source or "careerConvoy")
end

function util.toast(kind, message, seconds)
	if guihooks and type(guihooks.trigger) == "function" then
		guihooks.trigger("toastrMsg", {
			type = kind,
			title = "Career-Convoy",
			msg = message,
			config = { timeOut = (seconds or 5) * 1000 },
		})
	end
end

-- Look up an extension without loading it by accident (extensions has an __index that
-- loads missing extensions).
function util.extension(name)
	local extension = (type(extensions) == "table" and rawget(extensions, name)) or rawget(_G, name)
	if type(extension) == "table" then
		return extension
	end
	return nil
end

--- Client settings from the server (nil until convoy_config has arrived).
function util.config()
	local join = util.extension("careerConvoy_join")
	return join and join.getConfig()
end

--- A number setting from the server: `default` while it is missing or below `lowest`, at most
--- `highest`.
function util.numberSetting(key, default, lowest, highest)
	local config = util.config()
	local value = config and tonumber(config[key])
	if not value or value < lowest then
		return default
	end
	return math.min(value, highest)
end

--== Position and money ===========================================================

--- {x, y, z} of a vec3 or table, or nil.
function util.plainVector(vector)
	if vector == nil then
		return nil
	end
	local ok, xCoordinate, yCoordinate, zCoordinate = pcall(function()
		return vector.x, vector.y, vector.z
	end)
	if not ok or not tonumber(xCoordinate) then
		return nil
	end
	return { x = tonumber(xCoordinate), y = tonumber(yCoordinate) or 0, z = tonumber(zCoordinate) or 0 }
end

--- The speed of a vehicle (m/s), 0 if it has none.
function util.speedOf(vehicle)
	if not vehicle or type(vehicle.getVelocity) ~= "function" then
		return 0
	end
	local ok, velocity = pcall(vehicle.getVelocity, vehicle)
	velocity = ok and util.plainVector(velocity)
	if not velocity then
		return 0
	end
	return math.sqrt(velocity.x * velocity.x + velocity.y * velocity.y + velocity.z * velocity.z)
end

--- Where you are: your vehicle (on foot: the unicycle), or the camera. {x, y, z} or nil.
function util.myPosition()
	local vehicle = type(getPlayerVehicle) == "function" and getPlayerVehicle(0) or nil
	if vehicle then
		local ok, position = pcall(function()
			return vehicle:getPosition()
		end)
		if ok and position then
			return util.plainVector(position)
		end
	end
	if core_camera and type(core_camera.getPosition) == "function" then
		local ok, position = pcall(core_camera.getPosition)
		if ok and position then
			return util.plainVector(position)
		end
	end
	return nil
end

--- Straight-line distance between two points {x, y, z} (m); a missing z counts as 0.
function util.distance(from, to)
	local offsetX, offsetY, offsetZ = from.x - to.x, from.y - to.y, (from.z or 0) - (to.z or 0)
	return math.sqrt(offsetX * offsetX + offsetY * offsetY + offsetZ * offsetZ)
end

--- BeamMP's list of vehicles (MPVehicleGE), or nil off a server or when BeamMP lacks it.
function util.multiplayerVehicles()
	local multiplayerVehicles = rawget(_G, "MPVehicleGE")
	if
		type(multiplayerVehicles) == "table"
		and type(multiplayerVehicles.getVehicles) == "function"
		and type(multiplayerVehicles.isOwn) == "function"
	then
		return multiplayerVehicles
	end
	return nil
end

--- The BeamMP server id of game vehicle `gameId` and its entry in multiplayerVehicles, or nil.
function util.serverIdOf(multiplayerVehicles, gameId)
	for serverId, entry in pairs(multiplayerVehicles.getVehicles()) do
		if entry.gameVehicleID == gameId then
			return serverId, entry
		end
	end
	return nil
end

--- The game vehicle id of a BeamMP server id, or nil while it isn't spawned here.
function util.gameIdOf(multiplayerVehicles, serverId)
	local entry = multiplayerVehicles.getVehicles()[serverId]
	local gameId = entry and entry.gameVehicleID
	return gameId and gameId ~= -1 and gameId or nil
end

--- Whether vehicle `id` is yours: on a BeamMP server not another player's (MPVehicleGE.isOwn: you
--- may sit in theirs to watch them); off a server, every vehicle.
function util.isOwnVehicle(id)
	local multiplayerVehicles = util.multiplayerVehicles()
	if not multiplayerVehicles then
		return true
	end
	local ok, own = pcall(multiplayerVehicles.isOwn, id)
	return ok and own == true
end

--- The game's info of a model: {model = {Name, Brand, Type, ["Body Style"], ...}, configs = {...}},
--- or nil.
function util.modelInfo(model)
	if not (core_vehicles and type(core_vehicles.getModel) == "function") then
		return nil
	end
	local ok, data = pcall(core_vehicles.getModel, model)
	return ok and type(data) == "table" and type(data.model) == "table" and data or nil
end

--- A model's name with its brand ("Gavril D-Series"); the model itself, capitalized, if the game
--- doesn't know it.
function util.modelName(model)
	model = tostring(model or "vehicle")
	local modelData = util.modelInfo(model)
	if modelData and modelData.model.Name then
		return (modelData.model.Brand and (tostring(modelData.model.Brand) .. " ") or "")
			.. tostring(modelData.model.Name)
	end
	return (model:gsub("^%l", string.upper))
end

-- the kinds of vehicle (each an icon of icons.svg), by the words in the game's "Body Style" (else
-- its "Type") that make it one, the first that fits; none fits: a car
local VEHICLE_KINDS = {
	{ kind = "bus", words = { "bus" } },
	{ kind = "van", words = { "van" } },
	{ kind = "pickup", words = { "pickup" } },
	{ kind = "suv", words = { "suv", "crossover" } },
	{ kind = "trailer", words = { "trailer" } },
	{ kind = "truck", words = { "truck" } },
}

--- Whether `kind` is one of the kinds util.vehicleKind gives (from another player's data: only those).
function util.isVehicleKind(kind)
	if kind == "car" then
		return true
	end
	for _, kindEntry in ipairs(VEHICLE_KINDS) do
		if kindEntry.kind == kind then
			return true
		end
	end
	return false
end

--- The kind of a vehicle ("car", "pickup", "trailer", ... see VEHICLE_KINDS), also the name of its
--- icon: from `vehicleInfo` (a config's info), else its model's; its body style first, else its type.
function util.vehicleKind(model, vehicleInfo)
	local function has(candidate)
		return type(candidate) == "table"
			and (type(candidate["Body Style"]) == "string" or type(candidate.Type) == "string")
	end
	if not has(vehicleInfo) then
		local modelData = util.modelInfo(model)
		vehicleInfo = modelData and modelData.model
	end
	if not has(vehicleInfo) then
		return "car"
	end
	for _, field in ipairs({ "Body Style", "Type" }) do
		local text = tostring(vehicleInfo[field] or ""):lower()
		for _, kindEntry in ipairs(VEHICLE_KINDS) do
			for _, word in ipairs(kindEntry.words) do
				if text:find(word, 1, true) then
					return kindEntry.kind
				end
			end
		end
	end
	return "car"
end

--- The game's info of a model's config, from a vehicle's config ({partConfigFilename = ...}); or nil.
function util.configInfo(model, config)
	local modelData = util.modelInfo(model)
	local configFile = type(config) == "table" and config.partConfigFilename
	local configKey = type(configFile) == "string" and configFile:match("([^/]+)%.pc$")
	return modelData and type(modelData.configs) == "table" and configKey and modelData.configs[configKey] or nil
end

--- Whether a vehicle on the map is a bus: its model (city bus) or only its config (a truck's school bus).
function util.isBus(vehicle)
	local model = util.modelOf(vehicle)
	if util.vehicleKind(model) == "bus" then
		return true
	end
	local data = core_vehicle_manager.getVehicleData(vehicle:getID())
	return util.vehicleKind(model, util.configInfo(model, data and data.config)) == "bus"
end

--- A vehicle's model ("pickup"; "unicycle" for a player on foot), or nil.
function util.modelOf(vehicle)
	local model = vehicle.JBeam
	if model == nil and type(vehicle.getJBeamFilename) == "function" then
		model = vehicle:getJBeamFilename()
	end
	return model
end

--- The vehicle you sit in and its id, if it is yours; else nil (on foot, none, or another player's
--- vehicle you watch).
function util.ownVehicle()
	local id = be:getPlayerVehicleID(0)
	local vehicle = id and id >= 0 and be:getObjectByID(id)
	if not vehicle or util.modelOf(vehicle) == "unicycle" or not util.isOwnVehicle(id) then
		return nil
	end
	return vehicle, id
end

--- Where you walk: your position on foot (the unicycle) {x, y, z}, or nil in a vehicle.
function util.walkingPosition()
	local id = be:getPlayerVehicleID(0)
	local walker = id and id >= 0 and be:getObjectByID(id)
	if not walker or util.modelOf(walker) ~= "unicycle" then
		return nil
	end
	return util.plainVector(walker:getPosition())
end

--- Why neither you nor a car of yours can be brought to another place right now (a short line for the
--- player), or nil.
function util.travelBlocked()
	if not util.isMP() or not util.careerActive() then
		return "Not now."
	end
	local playerDriving = rawget(_G, "career_modules_playerDriving")
	if playerDriving and type(playerDriving.playerPursuitActive) == "function" then
		local ok, chased = pcall(playerDriving.playerPursuitActive)
		if ok and chased then
			return "Not during a police chase."
		end
	end
	local players = util.extension("careerConvoy_players")
	if players and players.currentStatus() == "mission" then
		return "Not during a mission."
	end
	local testDrive = rawget(_G, "career_modules_testDrive")
	if testDrive and type(testDrive.isActive) == "function" then
		local ok, driving = pcall(testDrive.isActive)
		if ok and driving then
			return "Not during a test drive."
		end
	end
	return nil
end

--- An amount of money for the player: "$12,500", "-$5,000".
function util.dollars(amount)
	local digits = tostring(math.floor(math.abs(amount) + 0.5)):reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (amount < 0 and "-$" or "$") .. digits:gsub("^,", "")
end

--- Your career money, or nil without a running career.
function util.money()
	local attrs = rawget(_G, "career_modules_playerAttributes")
	if type(attrs) ~= "table" or type(attrs.getAttribute) ~= "function" then
		return nil
	end
	local attribute = attrs.getAttribute("money")
	return type(attribute) == "table" and tonumber(attribute.value) or nil
end

--== Route (the game's navigation on the road) ==================================
-- There is only one route. Who set it last owns it: players.lua (following a player),
-- jobs.lua, fuel.lua. The owner before is told with onRouteLost() and drops its route –
-- otherwise BeamMP's player following would keep putting the route back to the player.

local routeOwner = nil -- extension short name, e.g. "jobs"

--- `owner` takes the route over; the owner before gets onRouteLost().
function util.takeRoute(owner)
	local before = routeOwner
	routeOwner = owner
	if before and before ~= owner then
		local previousExtension = util.extension("careerConvoy_" .. before)
		if previousExtension and type(previousExtension.onRouteLost) == "function" then
			previousExtension.onRouteLost()
		end
	end
end

--- `owner` sets the route to `position` ({x, y, z}); false if the game has no navigation.
function util.setRoute(owner, position)
	local markers = rawget(_G, "core_groundMarkers")
	if not markers or type(markers.setPath) ~= "function" then
		return false
	end
	util.takeRoute(owner)
	local ok, errorMessage = pcall(markers.setPath, vec3(position.x, position.y, position.z))
	if not ok then
		util.log("E", owner, "setting the route failed: " .. tostring(errorMessage))
	end
	return ok
end

--- How long the way by road to the end of the route is (m), or nil: `owner` doesn't own the route, or the
--- game has not worked it out yet.
function util.routeLength(owner)
	local markers = rawget(_G, "core_groundMarkers")
	if routeOwner ~= owner or not markers or type(markers.getPathLength) ~= "function" then
		return nil
	end
	local ok, length = pcall(markers.getPathLength)
	return ok and tonumber(length) and length > 0 and length < math.huge and length or nil
end

--- Clears the route, but only if `owner` still owns it (not a route someone else set since).
function util.clearRoute(owner)
	if routeOwner ~= owner then
		return
	end
	routeOwner = nil
	local markers = rawget(_G, "core_groundMarkers")
	if markers and type(markers.setPath) == "function" then
		pcall(markers.setPath, nil)
	end
end

--- Shows or hides the minimap: the game draws it over the UI, so it covers what opens there.
function util.showMinimap(visible)
	local minimapInfo = util.extension("ui_apps_minimap_additionalInfo")
	if minimapInfo and minimapInfo.setVisible then
		minimapInfo.setVisible(visible)
	end
end

--== The world =====================================================================

--- How far from `from` along `direction` (vec3, length 1) the first static obstacle is (objects and
--- terrain: castRayStatic), or nil when there is none within `range` m.
function util.castRay(from, direction, range)
	local ok, cast = pcall(function()
		return castRayStatic
	end)
	if not ok or type(cast) ~= "function" then
		return nil
	end
	local hitOk, hit = pcall(cast, from, direction, range)
	hit = hitOk and tonumber(hit)
	return hit and hit >= 0 and hit < range and hit or nil
end

--- The height of the ground at `position`, looked for from `above` m over it down to `below` m under it;
--- nil: none there.
function util.groundHeight(position, above, below)
	local top = position.z + above
	local hit = util.castRay(vec3(position.x, position.y, top), vec3(0, 0, -1), above + below)
	return hit and top - hit or nil
end

--== Game texts and map facilities ==============================================

--- A game text key (e.g. a facility name) in the player's language, nil without a text for it.
function util.translate(key)
	if type(key) ~= "string" then
		return nil
	end
	if type(translateLanguage) == "function" then
		local ok, text = pcall(translateLanguage, key, key)
		if ok and type(text) == "string" and text ~= key then
			return text
		end
	end
	return nil
end

--- The facilities of the current map ({gasStations = {...}, garages = {...}, ...}), or nil.
function util.facilities()
	local facilities = rawget(_G, "freeroam_facilities")
	if type(facilities) ~= "table" or type(facilities.getFacilities) ~= "function" then
		return nil
	end
	local level = type(getCurrentLevelIdentifier) == "function" and getCurrentLevelIdentifier() or nil
	if not level then
		return nil
	end
	local ok, data = pcall(facilities.getFacilities, level)
	if not ok or type(data) ~= "table" then
		return nil
	end
	return data
end

--- The middle of a facility's doors {x, y, z}, or nil when none of its doors is on the map.
--- Like freeroam_facilities.getAverageDoorPositionForFacility, which logs an error for every
--- facility without doors (and the jobs ask for all of them with every new job).
function util.facilityDoor(facility)
	if type(facility.doors) ~= "table" or not scenetree or type(scenetree.findObject) ~= "function" then
		return nil
	end
	local sumX, sumY, sumZ, count = 0, 0, 0, 0
	for _, door in ipairs(facility.doors) do
		local object = type(door) == "table" and type(door[1]) == "string" and scenetree.findObject(door[1])
		local position = object and util.plainVector(object:getPosition())
		if position then
			sumX, sumY, sumZ, count = sumX + position.x, sumY + position.y, sumZ + position.z, count + 1
		end
	end
	if count == 0 then
		return nil
	end
	return { x = sumX / count, y = sumY / count, z = sumZ / count }
end

--== state.json =================================================================

local STATE_FILE = "settings/careerConvoy/state.json"

-- flags in state.json that were renamed: old -> new (taken over once on reading)
local STATE_RENAMED = {
	timeAppAdded = "menuAppAdded", -- 0.15.0: the menu app was called sharedCareerTime
}

-- where the file was while the mod was called SharedCareer (moved once on reading)
local STATE_FILE_BEFORE_RENAME = "settings/sharedCareer/state.json"

local function moveStateFileOnce()
	if not FS or type(FS.fileExists) ~= "function" then
		return
	end
	if FS:fileExists(STATE_FILE) or not FS:fileExists(STATE_FILE_BEFORE_RENAME) then
		return
	end
	local ok, old = pcall(jsonReadFile, STATE_FILE_BEFORE_RENAME)
	if ok and type(old) == "table" and pcall(jsonWriteFile, STATE_FILE, old, true) then
		pcall(function()
			FS:removeFile(STATE_FILE_BEFORE_RENAME)
		end)
	end
end

--- The state file as a table (empty if it is missing or broken), with renamed flags migrated.
function util.readState()
	moveStateFileOnce()
	local ok, state = pcall(jsonReadFile, STATE_FILE)
	state = (ok and type(state) == "table") and state or {}
	for old, new in pairs(STATE_RENAMED) do
		if state[old] ~= nil then
			if state[new] == nil then
				state[new] = state[old]
			end
			state[old] = nil
		end
	end
	return state
end

--- Writes the state file. Returns true if it worked; logs the error otherwise.
function util.writeState(state)
	local ok, errorMessage = pcall(jsonWriteFile, STATE_FILE, state, true)
	if not ok then
		util.log("E", "util", "could not write " .. STATE_FILE .. ": " .. tostring(errorMessage))
	end
	return ok
end

--== Phone apps ==================================================================

--- Puts an app on the phone (phone.registerApp: {id, title, icon, color, order, onOpen, onClose}).
function util.registerPhoneApp(appDefinition)
	local phone = util.extension("careerConvoy_phone")
	if phone and type(phone.registerApp) == "function" then
		phone.registerApp(appDefinition)
	end
end

--- Takes app `id` off the phone.
function util.unregisterPhoneApp(id)
	local phone = util.extension("careerConvoy_phone")
	if phone and type(phone.unregisterApp) == "function" then
		phone.unregisterApp(id)
	end
end

--== Keys ========================================================================

--- Registers a key via BeamMP's key bindings (MPKeybindsGE.addAction). binding = {title, desc,
--- default, onDown, onUp}. Returns true if it worked; logs under `tag` otherwise.
function util.addKey(tag, action, binding)
	local keys = rawget(_G, "MPKeybindsGE")
	if type(keys) ~= "table" or type(keys.addAction) ~= "function" then
		util.log(
			"W",
			tag,
			"MPKeybindsGE.addAction not available – no key '" .. tostring(binding.title) .. "' (BeamMP too old?)"
		)
		return false
	end
	local ok, errorMessage = pcall(keys.addAction, action, binding)
	if not ok then
		util.log("E", tag, "could not register the key '" .. tostring(binding.title) .. "': " .. tostring(errorMessage))
	end
	return ok
end

-- Profile name from the BeamMP name. The game itself lowercases, keeps only a-z0-9 and
-- appends a number on a collision – that would make the name differ from PC to PC.
-- So we do it deterministically up front.
function util.profileName(nickname, suffix)
	local name = string.lower(tostring(nickname or "") .. tostring(suffix or ""))
	name = name:gsub("[^a-z0-9]", "")
	if name == "" then
		name = "careerconvoy"
	end
	return name
end

--== Replacing functions without wrapping twice ===============================
-- Career modules are reloaded on every career start (new table). A wrapper therefore has
-- to be checked regularly and set again on the current table. So that we never wrap our
-- own wrapper again (stack overflow after a few levels), all wrappers are remembered in a
-- weak table.

local ours = setmetatable({}, { __mode = "k" })

function util.isOurs(candidate)
	return type(candidate) == "function" and ours[candidate] == true
end

-- Replaces module[functionName] with makeWrapper(original). Returns true if the function is
-- now our wrapper (newly set or already before).
function util.replace(module, functionName, makeWrapper)
	if type(module) ~= "table" or type(module[functionName]) ~= "function" then
		return false
	end
	if ours[module[functionName]] then
		return true
	end
	local wrapper = makeWrapper(module[functionName])
	ours[wrapper] = true
	module[functionName] = wrapper
	return true
end

-- BeamMP functions that were not found, so the warning is logged once per function
local missingInBeamMP = {}

-- Like util.replace, for a function of BeamMP's own client Lua (a global module such as
-- positionGE). Those are no fixed interface: a BeamMP update can rename them. Then nothing is
-- replaced and one warning says which feature is off.
function util.replaceInBeamMP(moduleName, functionName, makeWrapper, feature)
	if util.replace(rawget(_G, moduleName), functionName, makeWrapper) then
		return true
	end
	local key = moduleName .. "." .. functionName
	if util.isMP() and not missingInBeamMP[key] then
		missingInBeamMP[key] = true
		util.log("W", feature, "BeamMP has no " .. key .. " (changed in an update?) – " .. feature .. " is off")
	end
	return false
end

return util
