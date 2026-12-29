-- Client tests: career start and money (see docs/development.md, "What gets tests").
-- The BeamNG/BeamMP environment is mocked, the real mod files are loaded.
-- Run (LuaJIT, like in the game):  luajit tests/client_test.lua

package.path = "./tests/?.lua;" .. package.path
local json = require("json")
-- the version in the code ("dev"; a release stamps its own in, see tools/package.sh)
local VERSION = io.open("client/lua/ge/extensions/careerConvoy/util.lua"):read("*a"):match('util%.VERSION = "(.-)"')

local ROOT = "client/lua/ge/extensions/"
local clock = 0
local failures, passed = 0, 0
local function check(condition, description)
	if condition then
		passed = passed + 1
	else
		failures = failures + 1
		print("FAILED: " .. description)
	end
end

--== Game world mock ============================================================

local sentToServer, handlers, loadingScreens

local function newVehicle(id, jbeam)
	local vehicle = { id = id, JBeam = jbeam or "pickup", deleted = false }
	function vehicle:getID()
		return self.id
	end
	function vehicle:delete()
		self.deleted = true
	end
	return vehicle
end

local world -- {objects = {veh...}, mp = {serverId -> entry}, own = {gameId=true}}

local function resetWorld()
	clock = 0
	sentToServer, handlers = {}, {}
	_G.handlerNames = {} -- event -> name given to AddEventHandler
	loadingScreens = {}
	world = { objects = {}, mp = {}, own = {}, playerVehicle = nil }

	_G.log = function() end
	_G.jsonEncode = json.encode
	_G.jsonDecode = json.decode
	_G.setExtensionUnloadMode = function() end
	os.clockhp = function()
		return clock
	end
	_G.guihooks = { trigger = function() end }
	_G.TriggerServerEvent = function(event, data)
		table.insert(sentToServer, { event = event, data = data ~= "" and json.decode(data) or {} })
	end
	_G.AddEventHandler = function(event, handler, name)
		handlers[event] = handler
		_G.handlerNames[event] = name
	end
	_G.MPCoreNetwork = {
		isMPSession = function()
			return true
		end,
	}
	_G.MPConfig = {
		getNickname = function()
			return "John Doe_99"
		end,
	}
	_G.MPVehicleGE = {
		getVehicles = function()
			return world.mp
		end,
		isOwn = function(id)
			return world.own[id] == true
		end,
		getServerVehicleID = function(id)
			for serverId, entry in pairs(world.mp) do
				if entry.gameVehicleID == id then
					return serverId
				end
			end
		end,
	}
	_G.be = {
		getObjectCount = function()
			return #world.objects
		end,
		getObject = function(_, index)
			return world.objects[index + 1]
		end,
		getObjectByID = function(_, id)
			for _, vehicle in ipairs(world.objects) do
				if vehicle.id == id and not vehicle.deleted then
					return vehicle
				end
			end
		end,
		getPlayerVehicleID = function()
			return world.playerVehicle
		end,
	}
	-- be:getObject(i) is called with a colon
	local rawGet = be.getObject
	be.getObject = function(self, index)
		return rawGet(self, index)
	end
	_G.core_gamestate = {
		getLoadingStatus = function(tag)
			return loadingScreens[tag] == true
		end,
		requestExitLoadingScreen = function(tag)
			loadingScreens[tag] = nil
		end,
	}
	_G.gameplay_traffic = {
		setupTrafficHelper = function(road, options, parked)
			world.trafficSetup = { road, options, parked }
		end,
		setActiveAmount = function(amount)
			world.activeRoad = amount
		end,
	}
	_G.gameplay_parking = {
		setActiveAmount = function(amount)
			world.activeParked = amount
		end,
	}
	_G.core_vehicles = {
		removeAll = function()
			for _, vehicle in ipairs(world.objects) do
				vehicle:delete()
			end
		end,
	}
	_G.career_career = nil
	_G.career_modules_playerAttributes = nil
	-- the saves on this PC: folder -> info.json, each with one autosave
	world.saves, world.currentFolder = {}, nil
	_G.jsonReadFile = function(path)
		local folder, file = path:match("^saves/([^/]+)/autosave1(/.*)$")
		local saveInfo = folder and world.saves[folder]
		if saveInfo and file == "/info.json" then
			return json.decode(json.encode(saveInfo))
		end
		return saveInfo and file == "/career/general.json" and { level = saveInfo.level } or nil
	end
	_G.getCurrentLevelIdentifier = function()
		return "west_coast_usa"
	end
	_G.FS = {
		findFiles = function()
			return {}
		end,
		directoryList = function(_, path)
			return { path .. "/autosave1" }
		end,
	}
	_G.career_saveSystem = {
		saveCurrent = function()
			world.saved = (world.saved or 0) + 1
			local folder = world.currentFolder
			world.saves[folder] = world.saves[folder] or { version = 64, creationDate = "2026-12-29T12:00:00Z" }
		end,
		getSaveRootDirectory = function()
			return "saves/"
		end,
		getBackwardsCompVersion = function()
			return 36
		end,
		getAllProfiles = function()
			local folders = {}
			for folder in pairs(world.saves) do
				table.insert(folders, folder)
			end
			return folders
		end,
		getNewestSave = function(path)
			return world.saves[path:match("^saves/(.+)$")] and path .. "/autosave1" or ""
		end,
		getCurrentProfile = function()
			local folder = world.currentFolder
			return folder, folder and world.saves[folder] and "saves/" .. folder .. "/autosave1" or ""
		end,
		jsonWriteFileSafe = function(path, data)
			world.saves[path:match("^saves/([^/]+)/")] = data
			return true
		end,
	}
	_G.worldReadyState = 0
	local store = { trafficSimpleVehicles = false, simplifyRemoteVehicles = false, trafficAllowMods = true }
	_G.settings = {
		getValue = function(key)
			return store[key]
		end,
		setValue = function(key, value)
			store[key] = value
		end,
	}

	-- extension system
	local loaded = {}
	local order = {}
	_G.extensions = {}
	function extensions.getLoadedExtensionsNames()
		return order
	end
	function extensions.hookUpdate() end
	function extensions.hook(name, ...)
		for _, extensionName in ipairs(order) do
			local extension = loaded[extensionName]
			if type(extension[name]) == "function" then
				extension[name](...)
			end
		end
	end
	_G.load = function(path)
		local name = path:gsub("/", "_")
		local extension = assert(loadfile(ROOT .. path .. ".lua"))()
		loaded[name] = extension
		extensions[name] = extension
		_G[name] = extension
		table.insert(order, name)
		if extension.onExtensionLoaded then
			extension.onExtensionLoaded()
		end
	end
	assert(loadfile("client/scripts/careerConvoy/modScript.lua"))()
end

local function addVehicle(gameId, serverId, own, jbeam)
	local vehicle = newVehicle(gameId, jbeam)
	table.insert(world.objects, vehicle)
	world.mp[serverId] = { gameVehicleID = gameId, jbeam = vehicle.JBeam }
	if own then
		world.own[gameId] = true
	end
	return vehicle
end

local function lastSent(event)
	for index = #sentToServer, 1, -1 do
		if sentToServer[index].event == event then
			return sentToServer[index].data
		end
	end
end

-- Career mock that behaves like career.lua (removeAll on activation).
local function installCareer(money)
	local active = false
	_G.career_career = {
		startingOptions = {},
		isActive = function()
			return active
		end,
		createOrLoadCareerAndStart = function(name, folder, options)
			world.careerArgs = { name = name, folder = folder, options = options }
			world.currentFolder = world.saves[name] and name or name:lower():gsub("[^a-z0-9]", "")
			extensions.hook("onBeforeCareerActivate")
			core_vehicles.removeAll() -- removeVehicles == true
			loadingScreens.careerActivate = true
			loadingScreens.careerVehicles = true
			gameplay_traffic.setupTrafficHelper(10, {}, 10)
			gameplay_traffic.setActiveAmount(10) -- the career overwrites with its own values
			active = true
			extensions.hook("onCareerActive", true)
			loadingScreens.careerActivate = nil
			loadingScreens.careerVehicles = nil
			return true
		end,
	}
	money = money or 1000
	_G.career_modules_playerAttributes = {
		getAttribute = function(key)
			if key == "money" then
				return { value = money }
			end
		end,
		addAttributes = function(change)
			money = money + (change.money or 0)
		end,
		money = function()
			return money
		end,
	}
end

local function update(seconds)
	clock = clock + (seconds or 0.1)
	extensions.hook("onUpdate", seconds or 0.1)
end

local config = {
	saveSuffix = "_srv",
	trafficShare = { road = 4, parked = 3 },
	remoteVehicleGhost = true,
	remoteUnicycleGhost = true,
	allowConsole = false,
	serverVersion = VERSION,
	trafficSimpleVehicles = true,
	simplifyRemoteVehicles = true,
	trafficAllowMods = false,
}

--== 1. Join: career starts, remote cars survive ================================
resetWorld()
installCareer()
local mine = addVehicle(1, "0-0", true)
local theirs = addVehicle(2, "1-0", false)
extensions.hook("onWorldReadyState", 2)
check(lastSent("convoy_hello") ~= nil, "hello sent after world ready")
handlers.convoy_config(json.encode(config))
check(
	handlerNames.convoy_config
		and handlerNames.convoy_config:find("join.lua", 1, true)
		and handlerNames.convoy_vehicleStates
		and handlerNames.convoy_vehicleStates:find("vehicles.lua", 1, true),
	"each event handler is named after its own module, not util.lua"
)
check(world.careerArgs.name == "johndoe99srv", "profile name cleaned up: " .. tostring(world.careerArgs.name))
check(
	type(world.careerArgs.options) == "table" and world.careerArgs.options.startMode == "freshStart",
	"start options as a table with freshStart"
)
check(world.careerArgs.folder == false, "no fixed save folder")
check(theirs.deleted == false, "remote car survives the career start")
check(mine.deleted == true, "own old car is removed by the career")
check(world.trafficSetup[1] == 4 and world.trafficSetup[3] == 3, "server traffic passed to the career")
check(world.trafficSetup[2].simpleVehs == true, "traffic spawns as simple vehicles")
check(settings.getValue("trafficSimpleVehicles") == true, "game setting trafficSimpleVehicles set")
check(settings.getValue("simplifyRemoteVehicles") == true, "BeamMP setting simplifyRemoteVehicles set")
check(settings.getValue("trafficAllowMods") == false, "no mod cars in the traffic")
update()
check(world.activeRoad == 4, "server traffic overrides the career setting afterwards")
update(0.6)
check(lastSent("convoy_careerResult") and lastSent("convoy_careerResult").ok == true, "success reported to the server")
update()
update()
local saved = core_vehicles.removeAll
check(saved ~= nil, "removeAll present")
core_vehicles.removeAll()
check(theirs.deleted == true, "after the start removeAll is the original again")

--== 1b. Profile name comes from the server (per account) =====================
resetWorld()
installCareer()
extensions.hook("onWorldReadyState", 2)
local configWithProfile = {}
for key, value in pairs(config) do
	configWithProfile[key] = value
end
configWithProfile.username = "anna"
handlers.convoy_config(json.encode(configWithProfile))
check(
	world.careerArgs.name == "annasrv",
	"username of the server + suffix instead of BeamMP name: " .. tostring(world.careerArgs.name)
)
update()
update(1)
check(
	lastSent("convoy_careerResult").saveName == "annasrv"
		and lastSent("convoy_careerResult").saveId == "2026-12-29T12:00:00Z"
		and lastSent("convoy_careerResult").isDefault == true,
	"a new default save is written once, then its ID is reported"
)

--== 1c. Choosing the save ======================================================
local function joinWithSaves()
	resetWorld()
	installCareer()
	_G.jsonWriteFile = function() end
	core_gamestate.setGameState = function() end
	world.saves = {
		anna = { version = 64, creationDate = "2026-10-20T11:27:07Z", displayName = "Anna", date = "2" },
		truck = { version = 64, creationDate = "2026-11-07T15:30:15Z", displayName = "My truck", date = "1" },
		old = { version = 12, creationDate = "2020-01-01T00:00:00Z", displayName = "Old" },
		italy = { version = 64, creationDate = "2026-01-01T00:00:00Z", displayName = "Italy", level = "italy" },
	}
	extensions.hook("onWorldReadyState", 2)
	handlers.convoy_config(json.encode({ username = "anna", saveSuffix = "", chooseSave = true }))
	update()
end
joinWithSaves()
check(world.careerArgs == nil, "saves: the career waits for the choice")
check(#careerConvoy_saves.list() == 2, "saves: too old ones and ones on another map are left out")
careerConvoy_saveChoice.uiPlay("italy")
check(world.careerArgs == nil, "saves: one that is not in the list can't be started")
careerConvoy_saveChoice.uiPlay("truck")
update()
local result = lastSent("convoy_careerResult")
check(
	world.careerArgs.name == "truck" and result.saveId == "2026-11-07T15:30:15Z" and result.isDefault == false,
	"saves: the chosen save starts and its ID is reported"
)
extensions.hook("onCareerActive", true)
check(lastSent("convoy_saveSwitched") == nil, "saves: the same save again is fine")
world.currentFolder = "anna"
extensions.hook("onCareerActive", true)
check(lastSent("convoy_saveSwitched") ~= nil, "saves: another save in the running game is reported")

joinWithSaves()
careerConvoy_saveChoice.uiPlay("anna")
update()
check(lastSent("convoy_careerResult").isDefault == true, "saves: the default save is reported as such")

joinWithSaves()
careerConvoy_saveChoice.uiRename("truck", "%20Big%20rig%20")
check(
	world.saves.truck.displayName == "Big rig" and world.saves.truck.creationDate == "2026-11-07T15:30:15Z",
	"saves: a rename keeps the folder and the ID"
)
careerConvoy_saveChoice.uiRename("truck", "Anna")
check(world.saves.truck.displayName == "Big rig", "saves: no two saves with the same name")
for _, wrong in ipairs({ "", "%20", "..", "a%2Fb", "anna", "ANNA", "Old" }) do
	careerConvoy_saveChoice.uiCreate(wrong)
end
check(world.careerArgs == nil, "saves: a new save never opens or overwrites another one")
careerConvoy_saveChoice.uiCreate("Rally")
update()
update(1)
check(
	world.careerArgs.name == "Rally" and lastSent("convoy_careerResult").isDefault == false,
	"saves: a new save starts under its name"
)

joinWithSaves()
world.saves.anna = nil
careerConvoy_saveChoice.uiCreate("anna")
update()
update(1)
check(
	world.careerArgs.name == "anna" and lastSent("convoy_careerResult").isDefault == true,
	"saves: a new default save gets the old data at once"
)
_G.jsonWriteFile = nil

--== 2. Money ===================================================================
-- (sent by the server for /pay: each debit and credit booked exactly once, also after a restart)
local SAVE = "saves/annasrv/autosave1"
local saveFiles = {} -- path -> JSON text: the career save on disk
local function startWithSave(money)
	resetWorld()
	_G.jsonWriteFile = function(path, data)
		saveFiles[path] = json.encode(data)
		return true
	end
	_G.jsonReadFile = function(path)
		return saveFiles[path] and json.decode(saveFiles[path])
	end
	career_saveSystem.jsonWriteFileSafe = jsonWriteFile
	career_saveSystem.getCurrentProfile = function()
		return "annasrv", SAVE
	end
	installCareer(money)
	-- like the game: saving the career calls onSaveCurrentProfile at once
	career_saveSystem.saveCurrent = function()
		world.saved = (world.saved or 0) + 1
		extensions.hook("onSaveCurrentProfile", SAVE)
	end
	extensions.hook("onSetProfile", SAVE)
	extensions.hook("onWorldReadyState", 2)
	handlers.convoy_config(json.encode(config))
end
local function money()
	return career_modules_playerAttributes.money()
end

startWithSave(1000)
handlers.convoy_payFunds(json.encode({ id = "f1", amount = 5000 }))
check(lastSent("convoy_payFundsResult").ok == false, "funds check: not enough")
handlers.convoy_payFunds(json.encode({ id = "f2", amount = 300 }))
check(lastSent("convoy_payFundsResult").ok == true and money() == 1000, "funds check: enough, nothing debited")

handlers.convoy_payDebit(json.encode({ id = "a", amount = 5000, to = "Ben" }))
check(lastSent("convoy_payDebitResult").ok == false and money() == 1000, "not enough money -> nothing debited")
handlers.convoy_payDebit(json.encode({ id = "b", amount = 300, to = "Ben" }))
check(lastSent("convoy_payDebitResult").ok == true and money() == 700, "debited")
check((world.saved or 0) >= 1, "saved after debit")
handlers.convoy_payDebit(json.encode({ id = "b", amount = 300, to = "Ben" }))
check(money() == 700 and lastSent("convoy_payDebitResult").ok == true, "duplicate message doesn't debit twice")
handlers.convoy_payCredit(json.encode({ id = "c", amount = 50, from = "Ben" }))
handlers.convoy_payCredit(json.encode({ id = "c", amount = 50, from = "Ben" }))
check(money() == 750, "credit exactly once")
check(lastSent("convoy_payCreditAck").id == "c" and lastSent("convoy_payCreditAck").ok == true, "credit confirmed")
handlers.convoy_payDebit(json.encode({ id = "d", amount = -100, to = "Ben" }))
check(lastSent("convoy_payDebitResult").ok == false and money() == 750, "negative amount rejected")

-- a check only answers whether the id was booked, and never books it afterwards
handlers.convoy_payDebit(json.encode({ id = "b", amount = 300, to = "Ben", check = true }))
check(lastSent("convoy_payDebitResult").ok == true and money() == 750, "check: debit was booked")
handlers.convoy_payDebit(json.encode({ id = "e", amount = 100, to = "Ben", check = true }))
check(lastSent("convoy_payDebitResult").ok == false and money() == 750, "check: debit was not booked")
handlers.convoy_payDebit(json.encode({ id = "e", amount = 100, to = "Ben" }))
check(lastSent("convoy_payDebitResult").ok == false and money() == 750, "a refused debit is never booked later")
handlers.convoy_payCredit(json.encode({ id = "g", amount = 40, from = "Ben", check = true }))
check(lastSent("convoy_payCreditAck").ok == false and money() == 750, "check: credit was not booked")
handlers.convoy_payCredit(json.encode({ id = "g", amount = 40, from = "Ben" }))
check(lastSent("convoy_payCreditAck").ok == false and money() == 750, "a refused credit is never booked later")

-- leaving the server and a game restart keep what was booked (it is in the career save)
extensions.hook("onBeamMPServerLeave")
handlers.convoy_payCredit(json.encode({ id = "c", amount = 50, from = "Ben" }))
check(money() == 750, "after leaving the server: no second credit")
startWithSave(750)
handlers.convoy_payCredit(json.encode({ id = "c", amount = 50, from = "Ben" }))
check(money() == 750 and lastSent("convoy_payCreditAck").ok == true, "after a restart: no second credit")
handlers.convoy_payDebit(json.encode({ id = "b", amount = 300, to = "Ben", check = true }))
check(lastSent("convoy_payDebitResult").ok == true and money() == 750, "after a restart: the debit is known")
handlers.convoy_payCredit(json.encode({ id = "b", amount = 300, from = "Ben", refund = true }))
check(money() == 1050 and lastSent("convoy_payCreditAck").ok == true, "a refund is booked once")

--== 3. Loans ===================================================================
-- (sent by the server's loans.lua: the loan, each rate and paying off, each booked exactly once)
handlers.convoy_loanBook(json.encode({ id = "l1", amount = 5000, label = "Bank loan" }))
handlers.convoy_loanBook(json.encode({ id = "l1", amount = 5000, label = "Bank loan" }))
check(money() == 6050 and lastSent("convoy_loanBooked").ok == true, "a loan is credited once")
handlers.convoy_loanBook(json.encode({ id = "l2", amount = -7000, label = "Loan rate" }))
check(money() == -950 and lastSent("convoy_loanBooked").ok == true, "a rate is taken, also below $0")
handlers.convoy_loanBook(json.encode({ id = "l3", amount = -100, label = "Loan paid off", payOff = true }))
check(money() == -950 and lastSent("convoy_loanBooked").ok == false, "paying off needs the money")
startWithSave(5000)
handlers.convoy_loanBook(json.encode({ id = "l2", amount = -7000, label = "Loan rate" }))
check(money() == 5000 and lastSent("convoy_loanBooked").ok == true, "after a restart: no second rate")
handlers.convoy_loanBook(json.encode({ id = "l4", amount = -100, label = "Loan paid off", payOff = true }))
check(money() == 4900 and lastSent("convoy_loanBooked").ok == true, "paying off with enough money")

--== 4. Purchases ===============================================================
-- (sent by the server's purchases.lua: a license or garage spaces, each paid exactly once)
handlers.convoy_purchaseCharge(json.encode({ id = "p1", name = "Dealer License", price = 25000 }))
check(money() == 4900 and lastSent("convoy_purchaseChargeResult").ok == false, "a purchase needs the money")
handlers.convoy_purchaseCharge(json.encode({ id = "p2", name = "5 garage spaces", price = 1000 }))
handlers.convoy_purchaseCharge(json.encode({ id = "p2", name = "5 garage spaces", price = 1000 }))
check(money() == 3900 and lastSent("convoy_purchaseChargeResult").ok == true, "a purchase is paid once")
handlers.convoy_purchaseCharge(json.encode({ id = "p3", name = "x", price = -500 }))
check(money() == 3900 and lastSent("convoy_purchaseChargeResult").ok == false, "a negative price is refused")
startWithSave(3900)
handlers.convoy_purchaseCharge(json.encode({ id = "p2", name = "5 garage spaces", price = 1000 }))
check(money() == 3900 and lastSent("convoy_purchaseChargeResult").ok == true, "after a restart: not paid again")

-- garage spaces: kept in the career save, the step added in the booking that pays for it
local function garageSteps()
	local saved = saveFiles[SAVE .. "/career/careerConvoyGarage.json"]
	return saved and json.decode(saved).steps
end
local function chargeStep(id, step, price)
	handlers.convoy_purchaseCharge(
		json.encode({ id = id, name = "Garage spaces", price = price or 1000, kind = "garage", item = step })
	)
	return lastSent("convoy_purchaseChargeResult").ok
end
check(lastSent("convoy_garageRequest").steps == 0, "garage: no steps in a new save")
check(not chargeStep("g1", 2) and money() == 3900, "garage: only the next step can be bought")
check(not chargeStep("g2", 1, 5000) and money() == 3900, "garage: a step needs the money")
check(chargeStep("g3", 1) and chargeStep("g3", 1) and money() == 2900, "garage: a step is paid once")
check(garageSteps() == 1, "garage: the step is saved with the money")
check(not chargeStep("g4", 1) and money() == 2900, "garage: a step can't be bought twice")
startWithSave(2900)
check(lastSent("convoy_garageRequest").steps == 1, "garage: after a restart the step is in the save")
check(chargeStep("g3", 1) and money() == 2900 and garageSteps() == 1, "garage: after a restart not added again")
check(chargeStep("g5", 2) and money() == 1900 and garageSteps() == 2, "garage: the next step after a restart")
_G.jsonWriteFile, _G.jsonReadFile = nil, nil

print(string.format("Client: %d ok, %d failed", passed, failures))
os.exit(failures == 0 and 0 or 1)
