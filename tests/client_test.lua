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

local sentToServer, handlers, toasts, loadingScreens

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
	sentToServer, handlers, toasts = {}, {}, {}
	_G.handlerNames = {} -- event -> name given to AddEventHandler
	loadingScreens = {}
	world = { objects = {}, mp = {}, own = {}, playerVeh = nil }

	_G.log = function() end
	_G.jsonEncode = json.encode
	_G.jsonDecode = json.decode
	_G.setExtensionUnloadMode = function() end
	os.clockhp = function()
		return clock
	end
	_G.guihooks = {
		trigger = function(_, data)
			table.insert(toasts, data)
		end,
	}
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
			return world.playerVeh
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
	_G.career_saveSystem = {
		saveCurrent = function()
			world.saved = (world.saved or 0) + 1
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
	_G.registerExtension = function(name, extension)
		loaded[name] = extension
		extensions[name] = extension
		_G[name] = extension
		table.insert(order, name)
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
local function installCareer(behavior)
	behavior = behavior or {}
	local active = false
	_G.career_career = {
		startingOptions = {},
		isActive = function()
			return active
		end,
		createOrLoadCareerAndStart = function(name, folder, options)
			world.careerArgs = { name = name, folder = folder, options = options }
			if behavior.fail then
				error("kaputt")
			end
			extensions.hook("onBeforeCareerActivate")
			core_vehicles.removeAll() -- removeVehicles == true
			loadingScreens.careerActivate = true
			loadingScreens.careerVehicles = true
			gameplay_traffic.setupTrafficHelper(10, {}, 10)
			gameplay_traffic.setActiveAmount(10) -- the career overwrites with its own values
			if not behavior.hang then
				active = true
				extensions.hook("onCareerActive", true)
				loadingScreens.careerActivate = nil
				if not behavior.trafficHang then
					loadingScreens.careerVehicles = nil
				end
			end
			return true
		end,
	}
	local money = behavior.money or 1000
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
configWithProfile.profileBase = "anna"
handlers.convoy_config(json.encode(configWithProfile))
check(
	world.careerArgs.name == "annasrv",
	"server profile + suffix instead of BeamMP name: " .. tostring(world.careerArgs.name)
)
update()
check(lastSent("convoy_careerResult").profile == "annasrv", "profile name reported to the server")

--== 2. Start hangs in the loading screen -> released after the timeout ==========
resetWorld()
installCareer({ trafficHang = true })
extensions.hook("onWorldReadyState", 2)
handlers.convoy_config(json.encode(config))
for _ = 1, 50 do
	update(0.1)
end
check(lastSent("convoy_careerResult") == nil, "no result yet while the start is running")
for _ = 1, 600 do
	update(0.1)
end
check(loadingScreens.careerVehicles == nil, "hanging loading screen released")
check(lastSent("convoy_careerResult").ok == true, "career was running -> success anyway")

--== 3. Start throws an error -> failure reported ================================
resetWorld()
installCareer({ fail = true })
extensions.hook("onWorldReadyState", 2)
handlers.convoy_config(json.encode(config))
local result = lastSent("convoy_careerResult")
check(result and result.ok == false and tostring(result.reason):find("kaputt"), "error is reported")
check(core_vehicles.removeAll ~= nil and #toasts > 0, "player sees an error message")

--== 4. Career module only arrives later ========================================
resetWorld()
extensions.hook("onWorldReadyState", 2)
handlers.convoy_config(json.encode(config))
check(world.careerArgs == nil, "waits for career_career")
installCareer()
update()
check(world.careerArgs ~= nil, "starts as soon as career_career exists")

--== 5. A broken onCareerActive handler doesn't stop the others ==================
resetWorld()
local ran = {}
registerExtension("career_modules_a", {
	onCareerActive = function()
		error("boom")
	end,
})
registerExtension("career_modules_b", {
	onCareerActive = function()
		ran.b = true
	end,
})
installCareer()
extensions.hook("onWorldReadyState", 2)
handlers.convoy_config(json.encode(config))
check(ran.b == true, "handler after the failing one still runs")
check(careerConvoy_protect.getFailures()[1] == "career_modules_a", "error is logged")
update()
local ok = pcall(extensions.hook, "onCareerActive", true)
check(not ok, "after the start the protection is gone again (game behavior unchanged)")

--== 6. Money ===================================================================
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
	installCareer({ money = money })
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
_G.jsonWriteFile, _G.jsonReadFile = nil, nil

print(string.format("Client: %d ok, %d failed", passed, failures))
os.exit(failures == 0 and 0 or 1)
