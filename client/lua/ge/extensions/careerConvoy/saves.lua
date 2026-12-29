-- Career-Convoy :: the career saves on this PC (client)
--
-- What the player can choose from on join (saveChoice.lua), and which save is running (join.lua).
-- A save is a folder in the game's save folder with a few autosaves in it. What it is called on
-- screen (displayName in info.json) is apart from the folder's name, so a rename only changes
-- info.json. Its ID is the time the game created it (creationDate in info.json): it never changes,
-- so the server knows the save by it.
-- Left out of the list: broken saves, ones too old for this version of the game, ones on another map
-- (the game would leave the server to load it) and ones still in the single-player tutorial.

local saves = {}

local util

local DEFAULT_LEVEL = "west_coast_usa" -- the career's map for saves that don't name one
local NAME_MAX = 64 -- bytes

--- The game's save system, or nil while the career isn't loaded.
local function saveSystem()
	local system = rawget(_G, "career_saveSystem")
	return system and type(system.getCurrentProfile) == "function" and system or nil
end

local function infoOf(savePath)
	return savePath ~= "" and util.readSaveFile(savePath, "/info.json") or nil
end

-- Whether the player can go on with this save on the server's map.
local function isPlayable(system, savePath, saveInfo)
	if not saveInfo.version or saveInfo.version < system.getBackwardsCompVersion() then
		return false
	end
	local general = util.readSaveFile(savePath, "/career/general.json") or {}
	local options = type(general.startingOptions) == "table" and general.startingOptions or {}
	local inTutorial = options.startMode == "apmOnboarding" and not general.boughtStarterVehicle
	return not inTutorial and (general.level or DEFAULT_LEVEL) == getCurrentLevelIdentifier()
end

--- Every save the player can choose, the last played first: {folder, name, money, cars, date}.
function saves.list()
	local system = saveSystem()
	local list = {}
	for _, folder in ipairs(system.getAllProfiles()) do
		local savePath = system.getNewestSave(system.getSaveRootDirectory() .. folder)
		local saveInfo = infoOf(savePath)
		if saveInfo and isPlayable(system, savePath, saveInfo) then
			local attributes = util.readSaveFile(savePath, "/career/playerAttributes.json") or {}
			table.insert(list, {
				folder = folder,
				name = saveInfo.displayName or folder,
				money = math.floor(type(attributes.money) == "table" and tonumber(attributes.money.value) or 0),
				cars = #FS:findFiles(savePath .. "/career/vehicles/", "*.json", 0, false, false),
				date = tostring(saveInfo.date or ""),
			})
		end
	end
	table.sort(list, function(left, right)
		return left.date > right.date
	end)
	return list
end

-- Whether a save has this name already, on screen or as its folder (exceptFolder: not that one).
local function isTaken(name, exceptFolder)
	local system = saveSystem()
	for _, folder in ipairs(system.getAllProfiles()) do
		if folder ~= exceptFolder then
			local saveInfo = infoOf(system.getNewestSave(system.getSaveRootDirectory() .. folder))
			if folder:lower() == name:lower() or (saveInfo and tostring(saveInfo.displayName or ""):lower() == name:lower()) then
				return true
			end
		end
	end
	return false
end

--- Checks a name the player typed for a save: the name without spaces around it, or nil and why not.
function saves.checkedName(text, exceptFolder)
	local name = tostring(text or ""):match("^%s*(.-)%s*$")
	if not name:find("[%w\128-\255]") then
		return nil, "Enter a name."
	end
	if #name > NAME_MAX then
		return nil, "Name too long."
	end
	-- the game looks for a folder of this name first
	if name:find('[<>:"/\\|?*%c]') then
		return nil, "Use letters and numbers."
	end
	if isTaken(name, exceptFolder) then
		return nil, "Name already used."
	end
	return name
end

--- A free name for a new save: `name`, or with a number behind it.
function saves.freeName(name)
	local free, number = name, 2
	while isTaken(free) do
		free, number = name .. " " .. number, number + 1
	end
	return free
end

--- Gives a save another name on screen, in all of its autosaves. Returns true if it worked.
function saves.rename(folder, name)
	local system = saveSystem()
	local renamed = false
	for _, savePath in ipairs(FS:directoryList(system.getSaveRootDirectory() .. folder, false, true)) do
		local saveInfo = infoOf(savePath)
		if saveInfo then
			saveInfo.displayName = name
			renamed = system.jsonWriteFileSafe(savePath .. "/info.json", saveInfo, true) or renamed
		end
	end
	return renamed
end

--- The running save: {folder, name, id}; id is nil until the game has written the save once.
function saves.current()
	local system = saveSystem()
	local folder, savePath = nil, nil
	if system then
		folder, savePath = system.getCurrentProfile()
	end
	if not folder then
		return nil
	end
	local saveInfo = infoOf(savePath or "")
	return { folder = folder, name = saveInfo and saveInfo.displayName or folder, id = saveInfo and saveInfo.creationDate }
end

function saves.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

saves.onInit = function()
	setExtensionUnloadMode(saves, "manual")
end

return saves
