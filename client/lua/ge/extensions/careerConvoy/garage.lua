-- Career-Convoy :: the Garage app on the phone (client)
--
-- Your cars and the market in one place:
--   cars    every car of your career (the game's inventory, career_modules_inventory): where it is
--           (you drive it, out in the world with its distance, stored, on its way after buying it,
--           at the repair shop) and "Find": the route to a car that is out
--   spaces  how many cars you own and how many you may own; more spaces are for sale (the server's
--           garage.lua keeps the prices and how many you bought)
--   market  the Dealer License (licenses.lua; the server keeps who owns it): with it every dealer and
--           private seller offers DEALER_OFFERS times as many cars
-- How the game fills its market (career/modules/vehicleShopping.lua): only when the market opens.
-- A seller gets a new car every minute, divided by its vehicleGenerationMultiplier (from the map's
-- facility files, 1 if it has none), and keeps each one 10 minutes: about 10 cars per seller. The
-- license raises that multiplier in the map's facilities (freeroam_facilities keeps them once per
-- map, and the market reads them each time it fills up), so the market grows over the next
-- minutes, the game's own way. Without the license, off a server and when leaving one, the
-- multipliers are set back.
-- How the spaces grow: the game's inventory (career/modules/inventory.lua) allows a fixed number of
-- cars (slotAmount, 20), a local of the module that getNumberOfFreeSlots reads. Every UPDATE_EVERY s
-- that local is set to the game's own number plus the spaces you bought (also after the career
-- modules load again); off a server and when leaving one it is set back. The market and the
-- inventory screen both ask getNumberOfFreeSlots, so both follow.
-- The state goes to the phone window as "CareerConvoyGarage" while the app is open: every second
-- and at once when the licenses (push, from licenses.lua) or the spaces change.
--
-- Messages: the server's garage.lua (spaces) and licenses.lua; paid: purchases.lua.

local garage = {}

local util

local DEALER_LICENSE = "dealer" -- the id of the Dealer License (the server's licenses.lua)
local DEALER_OFFERS = 2 -- with the Dealer License: this many times the cars at every seller
local SELLER_LISTS = { "dealerships", "privateSellers" } -- the map's facilities that sell cars
local UPDATE_EVERY = 1 -- s between updates (the market, the route, the app's state)
local ARRIVED = 15 -- m from the car you look for: the route ends
local SLOTS = "slotAmount" -- the inventory's local for the cars you may own
local MAX_SLOTS = 1000 -- more spaces than this are no number of the game's (or the server's): ignored

local appOpen = false
local sinceUpdate = 0
local findingId = nil -- the inventory id of the car the route leads to
-- seller (the game's facility table) -> {own = its own multiplier, nil if it has none}, while the
-- license changes it; weak keys, so the facilities of a map the game threw away are forgotten
local changedSellers = setmetatable({}, { __mode = "k" })
-- the spaces from the server (convoy_garage): {extraSpaces, maxExtraSpaces, next = {step, spaces,
-- price} | nil, buying}; nil until it sent them
local spacesForSale = nil
-- getNumberOfFreeSlots (one per load of the inventory module) -> the game's own slotAmount; weak
-- keys, so a module the game loaded again is forgotten
local ownSlots = setmetatable({}, { __mode = "k" })
local slotsMissing = false -- logged once: the game's inventory has no slotAmount any more
local failedSteps = {} -- step name -> true: logged once that this step of the update failed

local function licenses()
	return util.extension("careerConvoy_licenses")
end

local function inventory()
	local module = rawget(_G, "career_modules_inventory")
	if type(module) ~= "table" or type(module.getVehicles) ~= "function" then
		return nil
	end
	return module
end

--== The market ====================================================================

--- Every seller of the map makes `factor` times its own cars (1: as the game has it; sellers the
--- license never changed are left alone).
local function setDealerOffers(factor)
	local facilities = util.facilities()
	if not facilities then
		return
	end
	for _, listName in ipairs(SELLER_LISTS) do
		for _, seller in ipairs(type(facilities[listName]) == "table" and facilities[listName] or {}) do
			if type(seller) == "table" then
				local changed = changedSellers[seller]
				if not changed and factor ~= 1 then
					changed = { own = seller.vehicleGenerationMultiplier }
					changedSellers[seller] = changed
				end
				if changed and factor == 1 then
					seller.vehicleGenerationMultiplier = changed.own
					changedSellers[seller] = nil
				elseif changed then
					seller.vehicleGenerationMultiplier = (tonumber(changed.own) or 1) * factor
				end
			end
		end
	end
end

local function hasDealerLicense()
	local licensesModule = licenses()
	return util.isMP() and util.careerActive() and licensesModule ~= nil and licensesModule.has(DEALER_LICENSE)
end

--== Garage spaces =================================================================

-- A number of spaces as the game or the server could mean it: a whole number from 0 to MAX_SLOTS.
local function validCount(value)
	return type(value) == "number" and value >= 0 and value <= MAX_SLOTS and value == math.floor(value)
end

-- The index of the inventory's slotAmount among the upvalues of getNumberOfFreeSlots, or nil (also
-- when the game's Lua can't change upvalues).
local function slotsIndex(countFree)
	if type(debug) ~= "table" or type(debug.getupvalue) ~= "function" or type(debug.setupvalue) ~= "function" then
		return nil
	end
	local index = 1
	while true do
		local name = debug.getupvalue(countFree, index)
		if name == nil then
			return nil
		elseif name == SLOTS then
			return index
		end
		index = index + 1
	end
end

-- The game's slotAmount: {countFree (getNumberOfFreeSlots), index, current}, or nil if it isn't
-- there (career not running, or the game changed it).
local function findSlots()
	local inventoryModule = rawget(_G, "career_modules_inventory")
	local countFree = type(inventoryModule) == "table" and inventoryModule.getNumberOfFreeSlots
	if type(countFree) ~= "function" then
		return nil
	end
	local index = slotsIndex(countFree)
	if not index then
		return nil
	end
	local _, current = debug.getupvalue(countFree, index)
	if not validCount(current) then
		return nil
	end
	return { countFree = countFree, index = index, current = current }
end

--- The game's inventory allows its own number of cars plus `extra`.
local function setExtraSlots(extra)
	local slots = findSlots()
	if not slots then
		if extra > 0 and not slotsMissing and rawget(_G, "career_modules_inventory") then
			slotsMissing = true
			util.log("W", "garage", "the game's inventory has no " .. SLOTS .. ": bought spaces can't be added")
		end
		return
	end
	local own = ownSlots[slots.countFree] or slots.current
	if slots.current ~= own + extra then
		debug.setupvalue(slots.countFree, slots.index, own + extra)
	end
	ownSlots[slots.countFree] = extra > 0 and own or nil
end

-- The number of cars the game itself allows (without bought spaces), or nil.
local function gameSlots()
	local slots = findSlots()
	return slots and (ownSlots[slots.countFree] or slots.current) or nil
end

local function extraSlots()
	if not spacesForSale or not util.isMP() or not util.careerActive() then
		return 0
	end
	return spacesForSale.extraSpaces
end

-- Runs one step of the update; a step that fails never holds up the others (logged once per step).
local function runStep(name, step)
	local ok, errorMessage = pcall(step)
	if not ok and not failedSteps[name] then
		failedSteps[name] = true
		util.log("E", "garage", name .. " failed: " .. tostring(errorMessage))
	end
end

local function applySpaces()
	setExtraSlots(extraSlots())
end

local function receiveSpaces(data)
	local message = util.decode(data)
	if not message then
		return
	end
	local nextStep = type(message.next) == "table" and message.next or nil
	if
		nextStep
		and not (
			validCount(nextStep.step)
			and validCount(nextStep.spaces)
			and nextStep.spaces > 0
			and type(nextStep.price) == "number"
			and nextStep.price >= 0
		)
	then
		nextStep = nil
	end
	spacesForSale = {
		extraSpaces = validCount(message.extraSpaces) and message.extraSpaces or 0,
		maxExtraSpaces = validCount(message.maxExtraSpaces) and message.maxExtraSpaces or nil,
		next = nextStep and { step = nextStep.step, spaces = nextStep.spaces, price = nextStep.price },
		buying = message.buying == true,
	}
	runStep("spaces", applySpaces)
	garage.push()
	if type(message.message) == "string" then
		util.toast("warning", message.message)
	end
end

--== Your cars =====================================================================

-- The game's object of a car of the inventory, if it is out in the world.
local function objectOf(inventoryModule, inventoryId)
	local vehicleId = type(inventoryModule.getVehicleIdFromInventoryId) == "function"
		and inventoryModule.getVehicleIdFromInventoryId(inventoryId)
	return vehicleId and be:getObjectByID(vehicleId) or nil
end

local function carName(inventoryModule, inventoryId, vehicle)
	if type(inventoryModule.getVehicleNiceNameTranslated) == "function" then
		local ok, name = pcall(inventoryModule.getVehicleNiceNameTranslated, inventoryId)
		if ok and type(name) == "string" and name ~= "" then
			return name
		end
	end
	return util.translate(vehicle.niceName) or tostring(vehicle.niceName or vehicle.model or "Car")
end

local function carValue(inventoryId)
	local calculator = rawget(_G, "career_modules_valueCalculator")
	if type(calculator) ~= "table" or type(calculator.getInventoryVehicleValue) ~= "function" then
		return nil
	end
	local ok, value = pcall(calculator.getInventoryVehicleValue, inventoryId)
	return ok and tonumber(value) or nil
end

local function needsRepair(inventoryId)
	local insurance = rawget(_G, "career_modules_insurance_insurance")
	if type(insurance) ~= "table" or type(insurance.inventoryVehNeedsRepair) ~= "function" then
		return false
	end
	local ok, needed = pcall(insurance.inventoryVehNeedsRepair, inventoryId)
	return ok and needed == true
end

-- Where a car is: state "driving", "out" (with its distance), "delivery" or "repair" (with the
-- seconds left), or "stored".
local function placeOf(inventoryModule, inventoryId, vehicle, myPosition)
	local waiting = tonumber(vehicle.timeToAccess)
	if waiting and waiting > 0 then
		return { state = vehicle.delayReason == "repair" and "repair" or "delivery", seconds = math.ceil(waiting) }
	end
	local object = objectOf(inventoryModule, inventoryId)
	if not object then
		return { state = "stored" }
	end
	if be:getPlayerVehicleID(0) == object:getID() then
		return { state = "driving" }
	end
	local position = util.plainVector(object:getPosition())
	return { state = "out", distance = myPosition and position and util.distance(myPosition, position) or nil }
end

local STATE_ORDER = { driving = 1, out = 2, delivery = 3, repair = 4, stored = 5 }

--- Your cars, the one you drive first, then the nearest: [{id, name, plate, value, state, distance,
--- seconds, damaged, loaned, finding}].
local function carList(inventoryModule)
	local ok, vehicles = pcall(inventoryModule.getVehicles)
	if not ok or type(vehicles) ~= "table" then
		return {}
	end
	local myPosition = util.myPosition()
	local list = {}
	for inventoryId, vehicle in pairs(vehicles) do
		if type(vehicle) == "table" then
			local car = placeOf(inventoryModule, inventoryId, vehicle, myPosition)
			car.id = inventoryId
			car.name = carName(inventoryModule, inventoryId, vehicle)
			car.plate = type(vehicle.config) == "table" and vehicle.config.licenseName or nil
			car.value = carValue(inventoryId)
			car.damaged = needsRepair(inventoryId)
			car.loaned = vehicle.owned == false
			car.finding = findingId == inventoryId
			table.insert(list, car)
		end
	end
	table.sort(list, function(first, second)
		if first.state ~= second.state then
			return STATE_ORDER[first.state] < STATE_ORDER[second.state]
		end
		if first.distance and second.distance and first.distance ~= second.distance then
			return first.distance < second.distance
		end
		return first.name < second.name
	end)
	return list
end

--- How many cars you own and may own: {used, total, own (the game's own number), bought, working
--- (the game counts the bought ones), next = {step, spaces, price} (for sale), buying, max (with all
--- bought)}, or nil without the game's inventory.
local function spacesOf(inventoryModule)
	if type(inventoryModule.getNumberOfFreeSlots) ~= "function" then
		return nil
	end
	local okVehicles, vehicles = pcall(inventoryModule.getVehicles)
	local okFree, free = pcall(inventoryModule.getNumberOfFreeSlots)
	if not okVehicles or not okFree or type(vehicles) ~= "table" or not tonumber(free) then
		return nil
	end
	-- counted like the game: cars you own that take a space
	local used = 0
	for _, vehicle in pairs(vehicles) do
		if type(vehicle) == "table" and vehicle.owned and not vehicle.takesNoInventorySpace then
			used = used + 1
		end
	end
	local spaces = { used = used, total = used + tonumber(free), own = gameSlots(), bought = extraSlots() }
	-- the game counts the bought spaces (the app warns if not)
	spaces.working = spaces.bought == 0 or spaces.own ~= nil and spaces.total == spaces.own + spaces.bought
	if spacesForSale then
		spaces.next = spacesForSale.next
		spaces.buying = spacesForSale.buying
		spaces.max = spaces.own and spacesForSale.maxExtraSpaces and spaces.own + spacesForSale.maxExtraSpaces
	end
	return spaces
end

--== The app =======================================================================

--- The state for the Garage app: {cars, spaces (spacesOf), dealer = {name, price, owned, buying}
--- (nil until the server sent the licenses), offers (DEALER_OFFERS), balance}.
function garage.state()
	local inventoryModule = inventory()
	local licensesModule = licenses()
	local dealer = licensesModule and licensesModule.get(DEALER_LICENSE)
	return {
		cars = inventoryModule and carList(inventoryModule) or {},
		spaces = inventoryModule and spacesOf(inventoryModule) or nil,
		dealer = dealer and {
			name = dealer.name,
			price = dealer.price,
			owned = dealer.owned == true,
			buying = dealer.buying == true,
		},
		offers = DEALER_OFFERS,
		balance = util.money(),
	}
end

--- Sends the state to the phone window, if the app is open.
function garage.push()
	if appOpen and guihooks and type(guihooks.trigger) == "function" then
		guihooks.trigger("CareerConvoyGarage", garage.state())
	end
end

local function setAppOpen(on)
	appOpen = on == true
	if appOpen then
		util.send("convoy_licensesRequest", {})
		util.send("convoy_garageRequest", {})
		garage.push()
	end
end

local function stopFinding()
	findingId = nil
	util.clearRoute("garage")
end

--- From the app: "Find" – the route to one of your cars that is out.
function garage.uiFind(inventoryId)
	local inventoryModule = inventory()
	local object = inventoryModule and objectOf(inventoryModule, tonumber(inventoryId))
	local position = object and util.plainVector(object:getPosition())
	if position and util.setRoute("garage", position) then
		findingId = tonumber(inventoryId)
	end
	garage.push()
end

--- From the app: "Stop" – the route to your car ends.
function garage.uiStopFind()
	stopFinding()
	garage.push()
end

--- From the app: "Buy" for the Dealer License (the server asks to debit the price).
function garage.uiBuyDealer()
	local licensesModule = licenses()
	if licensesModule then
		licensesModule.uiBuy(DEALER_LICENSE)
	end
end

--- From the app: "Buy" for more spaces (step: the one the app showed; the server asks for the price).
function garage.uiBuySpaces(step)
	if tonumber(step) then
		util.send("convoy_garageSpacesBuy", { step = tonumber(step) })
	end
end

local function applyDealerOffers()
	setDealerOffers(hasDealerLicense() and DEALER_OFFERS or 1)
end

-- The route to the car you look for ends when you are there (or the car is gone).
local function followRoute()
	if not findingId then
		return
	end
	local inventoryModule = inventory()
	local object = inventoryModule and objectOf(inventoryModule, findingId)
	local carPosition = object and util.plainVector(object:getPosition())
	local myPosition = util.myPosition()
	if not carPosition or (myPosition and util.distance(myPosition, carPosition) < ARRIVED) then
		stopFinding()
	end
end

-- Once a second: the spaces you bought, the market as the license says, the route to the car you
-- look for, the app.
local function update()
	runStep("spaces", applySpaces)
	runStep("market", applyDealerOffers)
	runStep("route", followRoute)
	runStep("app", garage.push)
end

--== Hooks =====================================================================

function garage.onUpdate(dtReal)
	sinceUpdate = sinceUpdate + (tonumber(dtReal) or 0)
	if sinceUpdate < UPDATE_EVERY then
		return
	end
	sinceUpdate = 0
	update()
end

-- Someone else took the route (a job, a gas station, a player).
function garage.onRouteLost()
	findingId = nil
end

function garage.onBeamMPServerLeave()
	findingId = nil
	spacesForSale = nil
	pcall(setExtraSlots, 0)
	pcall(setDealerOffers, 1)
end

function garage.onCareerActive(active)
	if active and util.isMP() then
		-- the spaces you bought count at once, not only once the app opens (also after a Lua reload)
		util.send("convoy_garageRequest", {})
		util.registerPhoneApp({
			id = "garage",
			title = "Garage",
			icon = "garage",
			color = "#b23a48",
			order = 30,
			onOpen = function()
				setAppOpen(true)
			end,
			onClose = function()
				setAppOpen(false)
			end,
		})
	end
end

function garage.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_garage", receiveSpaces)
end

-- Unloaded (e.g. the mod is switched off): the game gets its own numbers back.
function garage.onExtensionUnloaded()
	pcall(setExtraSlots, 0)
	pcall(setDealerOffers, 1)
end

garage.onInit = function()
	setExtensionUnloadMode(garage, "manual")
end

return garage
