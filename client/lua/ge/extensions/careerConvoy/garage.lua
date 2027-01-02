-- Career-Convoy :: the Garage app on the phone (client)
--
-- Your cars and the market in one place:
--   cars    every car of your career (the game's inventory, career_modules_inventory), with the
--           game's photo of it (else the icon of its kind: car, van, truck, trailer, ...): where it is
--           (you drive it, out in the world with its distance, stored, on its way after buying it,
--           at the repair shop), "Find": the route to a car that is out, "Call": the car comes
--           to you (see "Calling a car" below), "Store": a car that is out goes back to the
--           garage, and "Repair": a damaged car goes to the shop (see "Storing and repairing a car")
--   spaces  how many cars you own and how many you may own; more spaces are for sale, SPACES_PER_STEP
--           at a time (the server's garage.lua knows the prices; how many you bought is kept in
--           the career save, SAVE_FILE, like your money and cars)
--   market  the Dealer License (licenses.lua; the server keeps who owns it): with it every dealer and
--           private seller offers DEALER_OFFERS times as many cars; the Import License (needs the
--           Dealer License): the import dealer (see "The import dealer" below)
-- How the game fills its market (career/modules/vehicleShopping.lua): only when the market opens.
-- A seller gets a new car every minute, divided by its vehicleGenerationMultiplier (from the map's
-- facility files, 1 if it has none), and keeps each one 10 minutes: about 10 cars per seller. The
-- license raises that multiplier in the map's facilities (freeroam_facilities keeps them once per
-- map, and the market reads them each time it fills up), so the market grows over the next
-- minutes, the game's own way. But the game dates the cars it adds at once a minute apart, however many
-- they are: the 11th and later ones would be gone the next time the market opens, so they are dated
-- closer together (dateOffers). Without the license, off a server and when leaving one, the
-- multipliers are set back.
-- How the spaces grow: the game's inventory (career/modules/inventory.lua) allows a fixed number of
-- cars (slotAmount, 20, a local of the module; the game's sandbox doesn't let mods change it). The
-- market asks the module's getNumberOfFreeSlots and hasFreeSlot whether you may buy a car
-- (career/modules/vehicleShopping.lua), so those two are replaced (util.replace, again after the
-- career modules load again): they add the spaces you bought, while you play the career on a server
-- (0 otherwise). The game's own inventory screen still counts its 20. A step you buy is added in
-- the same booking that pays for it (money.sells), so both are saved together.
-- The state goes to the phone window as "CareerConvoyGarage" while the app is open: every second
-- and at once when the licenses (push, from licenses.lua) or the spaces change.
--
-- Messages: the server's garage.lua (spaces) and licenses.lua; paid: purchases.lua.

local garage = {}

local util

local DEALER_LICENSE = "dealer" -- the id of the Dealer License (the server's licenses.lua)
local IMPORT_LICENSE = "import" -- the id of the Import License
local DEALER_OFFERS = 5 -- with the Dealer License: this many times the cars at every seller
-- the licenses the app sells, in its order: their icon and what they give (below their name)
local MARKET_LICENSES = {
	{ id = DEALER_LICENSE, icon = "car", text = DEALER_OFFERS .. "× cars at every dealer" },
	{ id = IMPORT_LICENSE, icon = "globe", text = "A new car dealer" },
}
local SELLER_LISTS = { "dealerships", "privateSellers" } -- the map's facilities that sell cars
local UPDATE_EVERY = 1 -- s between updates (the market, the route, the app's state)
local ARRIVED = 15 -- m from the car you look for: the route ends
local SPACES_PER_STEP = 5 -- spaces one purchase adds
local MOST_STEPS = 10000 -- steps anyone can buy (the server has the same limit)
local SAVE_FILE = "/career/careerConvoyGarage.json" -- in the career save: {version, steps}

local appOpen = false
local sinceUpdate = 0
local findingId = nil -- the inventory id of the car the route leads to
-- seller (the game's facility table) -> {own = its own multiplier, nil if it has none}, while the
-- license changes it; weak keys, so the facilities of a map the game threw away are forgotten
local changedSellers = setmetatable({}, { __mode = "k" })
local stepsBought = 0 -- steps of spaces bought, from the career save
-- the next step from the server (convoy_garage): {next = {step, price} | nil, buying}; nil until it
-- sent them
local spacesForSale = nil
local slotsMissing = false -- logged once: the game's inventory has no getNumberOfFreeSlots any more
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

-- The cars for sale in the market: the game's own list ({} without a market).
local function marketOffers()
	local shopping = rawget(_G, "career_modules_vehicleShopping")
	local offers = shopping and type(shopping.getVehiclesInShop) == "function" and shopping.getVehiclesInShop()
	return type(offers) == "table" and offers or {}
end

-- The new cars of a seller the license changes: as much closer together as it has more of them. Each
-- one once (isDated stays with it in the career save).
local function dateOffers()
	local offers, timesMore, newest = marketOffers(), {}, {}
	for seller in pairs(changedSellers) do
		timesMore[seller.id] = seller.vehicleGenerationMultiplier
	end
	for _, offer in ipairs(offers) do
		if timesMore[offer.sellerId] and not offer.isDated then
			newest[offer.sellerId] = math.max(newest[offer.sellerId] or 0, offer.generationTime)
		end
	end
	for _, offer in ipairs(offers) do
		local latest = newest[offer.sellerId]
		if latest and not offer.isDated then
			local age = (latest - offer.generationTime) / timesMore[offer.sellerId]
			offer.generationTime = latest - math.floor(age)
			offer.isDated = true
		end
	end
end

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

-- Whether you own this license while it counts: in the career, on a server.
local function hasLicense(id)
	local licensesModule = licenses()
	return util.isMP() and util.careerActive() and licensesModule ~= nil and licensesModule.has(id)
end

--== The import dealer =============================================================
-- With the Import License the game's market has one more dealer: new cars the map's dealers don't
-- sell, only from afar, delivered to your garage (remotePurchaseOnly, a kind of dealer the game
-- has). The map's dealers sell "Factory" cars of North America; work cars ("Service") only old, at
-- one of them. So the import dealer sells, each kind as one of its sub-filters (the game picks one
-- by its probability for every car; a kind without cars in this game version is left out):
--   taxis           for taxi jobs
--   tow trucks      rollbacks: carry a car on the bed (tow jobs, Straps app)
--   work cars       the armored cash truck (cash transport jobs), box trucks, a work van
--   buses           for bus jobs: every normal bus the game knows, by its body style. The game's own
--                   are American (city bus, school buses); a mod's, e.g. European ones, come by themselves
--   imports         cars and trucks from Europe and Japan that no dealer here sells
-- It is a dealer like the map's own in the facilities that freeroam_facilities keeps once per map;
-- the market reads them each time it fills up. Without the license, off a server and when leaving
-- one, it goes again, and so do its offers.

local IMPORT_DEALER = "careerConvoyImports" -- its id (the market keeps its offers by it)
local IMPORT_NAME = "Import Dealer"
local IMPORT_DESCRIPTION = "Taxis, buses, tow trucks, work vans and cars from abroad. Delivered to your garage."
local IMPORT_FEE = 2500 -- $ on every car (the game's fees of a dealer)
-- what it sells (the game's filters: util/configListGenerator.lua; "key" is the config's name)
local IMPORT_FILTER = { whiteList = { Type = { "Car", "Truck" } } }
local IMPORT_KINDS = {
	{
		probability = 4,
		whiteList = {
			["Config Type"] = { "Service" },
			key = { "taxi", "25_taxi_A", "nine_taxi", "4door_early_v8_3M_taxi" },
		},
	},
	{
		probability = 3,
		whiteList = {
			["Config Type"] = { "Service" },
			key = { "d45_diesel_rollback_M", "h45_rollback", "t83s_rollback", "tc82s_rollback" },
		},
	},
	{
		probability = 2,
		whiteList = {
			["Config Type"] = { "Service" },
			key = { "md_70_armored_bank", "d45_cargobox_A", "md_70_cargobox_facelift", "deliverytruck", "h25_worker" },
		},
	},
	{
		probability = 3,
		whiteList = {
			["Config Type"] = { "Service", "Factory" },
			["Body Style"] = { "Bus" },
		},
		blackList = { key = { "md_60_prisonbus", "md_70_prisonbus", "md_70_schoolbus_ramplow" } },
	},
	{
		probability = 3,
		whiteList = {
			["Config Type"] = { "Factory" },
			model_key = { "autobello", "pigeon", "vivace", "wigeon", "starlander", "midtruck", "percheron" },
		},
	},
}

-- The import dealer's place in the map's dealer list, or nil.
local function importDealerIndex(dealers)
	for index, dealer in ipairs(dealers) do
		if type(dealer) == "table" and dealer.id == IMPORT_DEALER then
			return index
		end
	end
	return nil
end

-- Its offers leave the market with it.
local function removeImportOffers()
	local offers = marketOffers()
	for index = #offers, 1, -1 do
		if type(offers[index]) == "table" and offers[index].sellerId == IMPORT_DEALER then
			table.remove(offers, index)
		end
	end
end

--- The import dealer is in the market (on) or not.
local function setImportDealer(on)
	local facilities = util.facilities()
	local dealers = facilities and facilities.dealerships
	if type(dealers) ~= "table" then
		return
	end
	local index = importDealerIndex(dealers)
	if on and not index then
		local first = dealers[1]
		table.insert(dealers, {
			id = IMPORT_DEALER,
			type = "dealership",
			name = IMPORT_NAME,
			description = IMPORT_DESCRIPTION,
			preview = type(first) == "table" and first.preview or nil,
			remotePurchaseOnly = true,
			fees = IMPORT_FEE,
			filter = deepcopy(IMPORT_FILTER),
			subFilters = deepcopy(IMPORT_KINDS),
			zoneNames = {},
			parkingSpotNames = {},
		})
	elseif not on and index then
		table.remove(dealers, index)
		removeImportOffers()
	end
end

--== Garage spaces =================================================================

-- A number of steps: a whole number from `lowest` to MOST_STEPS.
local function validSteps(value, lowest)
	return type(value) == "number" and value >= lowest and value <= MOST_STEPS and value == math.floor(value)
end

-- The spaces you bought, while they count: in the career, on a server (0 otherwise).
local function extraSlots()
	if not util.isMP() or not util.careerActive() then
		return 0
	end
	return stepsBought * SPACES_PER_STEP
end

-- Asks the server for the price of the next step.
local function requestSpaces()
	util.send("convoy_garageRequest", { steps = stepsBought })
end

-- A step paid for (money.sells): added, if it is the next one, in the booking that pays for it.
local function handOutStep(step)
	if step ~= stepsBought + 1 or not validSteps(step, 1) then
		return false
	end
	stepsBought = step
	util.toast("success", string.format("+%d garage spaces!", SPACES_PER_STEP))
	return true
end

-- The game's getNumberOfFreeSlots, plus the spaces you bought.
local function makeCountFree(original)
	return function(...)
		local free = original(...)
		return type(free) == "number" and free + extraSlots() or free
	end
end

-- The game's hasFreeSlot, with the spaces you bought (it asks its own count, without them).
local function makeHasFreeSlot(original)
	return function(...)
		local inventoryModule = rawget(_G, "career_modules_inventory")
		if extraSlots() == 0 or not inventoryModule or not util.isOurs(inventoryModule.getNumberOfFreeSlots) then
			return original(...)
		end
		return inventoryModule.getNumberOfFreeSlots() > 0
	end
end

-- Whether the game counts the spaces you bought (its free-space count is ours).
local function slotsReplaced()
	local inventoryModule = rawget(_G, "career_modules_inventory")
	return type(inventoryModule) == "table" and util.isOurs(inventoryModule.getNumberOfFreeSlots)
end

-- The game's inventory counts the spaces you bought (once per load of its module).
local function applySpaces()
	local inventoryModule = rawget(_G, "career_modules_inventory")
	if type(inventoryModule) ~= "table" then
		return
	end
	local replaced = util.replace(inventoryModule, "getNumberOfFreeSlots", makeCountFree)
	util.replace(inventoryModule, "hasFreeSlot", makeHasFreeSlot)
	if not replaced and extraSlots() > 0 and not slotsMissing then
		slotsMissing = true
		util.log("W", "garage", "the game's inventory has no getNumberOfFreeSlots: bought spaces can't be added")
	end
end

-- Runs one step of the update; a step that fails never holds up the others (logged once per step).
local function runStep(name, step, ...)
	local ok, errorMessage = pcall(step, ...)
	if not ok and not failedSteps[name] then
		failedSteps[name] = true
		util.log("E", "garage", name .. " failed: " .. tostring(errorMessage))
	end
end

-- The next step from the server: {next = {step, price}, buying, message}
local function receiveSpaces(data)
	local message = util.decode(data)
	if not message then
		return
	end
	local nextStep = type(message.next) == "table" and message.next or nil
	if nextStep and not (validSteps(nextStep.step, 1) and type(nextStep.price) == "number" and nextStep.price >= 0) then
		nextStep = nil
	end
	-- a price for a step that isn't your next one (your save changed in between): asked again
	if nextStep and nextStep.step ~= stepsBought + 1 then
		nextStep = nil
		requestSpaces()
	end
	spacesForSale = {
		next = nextStep and { step = nextStep.step, spaces = SPACES_PER_STEP, price = nextStep.price },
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

-- A car's picture as the app can load it: the game's photo of it (as at the garage computer; else
-- its config's picture), or nil.
local function carPicture(inventoryModule, inventoryId, vehicle)
	if type(inventoryModule.getVehicleThumbnail) ~= "function" then
		return nil
	end
	local ok, picture = pcall(inventoryModule.getVehicleThumbnail, inventoryId)
	if not ok or type(picture) ~= "string" or picture == "" then
		return nil
	end
	-- a photo in the save is named from the game's folder ("settings/…"), the UI needs it from "/"
	if picture:sub(1, 1) ~= "/" then
		picture = "/" .. picture
	end
	-- a new photo after the car changed (as the garage computer asks for it)
	return picture .. "?" .. tostring(vehicle.dirtyDate or "")
end

-- A car's kind (util.vehicleKind: "car", "pickup", "trailer", ...): from its config's info, else
-- its model's.
local function carKind(vehicle)
	return util.vehicleKind(vehicle.model, util.configInfo(vehicle.model, vehicle.config))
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

--== Calling a car =================================================================
-- "Call" brings one of your cars to you. It comes after CALL_WAIT s plus CALL_WAIT_PER_KM s per km
-- (at most CALL_WAIT_MAX) and stands at the nearest free roadside CALL_NEAREST..CALL_FARTHEST m
-- from you (jobs.roadsideNear, no other vehicle within CALL_CLEAR m). A car that is out is moved
-- there (spawn.safeTeleport, its damage kept); a stored one is taken out first, like "Retrieve" at
-- the garage computer (the inventory's spawnVehicle), if the server's car limit (carLimit, BeamMP's
-- MaxCars) has room for it. It costs client.carCallPrice $ plus client.carCallPricePerKm $ per km
-- from where the car is (server settings; a stored one: from the garage nearest to you), checked when you call and paid once it is there
-- (money.book, once). One call at a time; cancelling is free. Not with a car that needs a repair,
-- nor during a mission, a police chase, a test drive or a job that has begun (jobs.isOnTheWay: until
-- then you may need a car to get there). When there is no free roadside or one of those starts while it
-- is on its way, the car waits; after CALL_GIVE_UP s the call ends.

local CALL_WAIT = 30 -- s every call takes
local CALL_WAIT_PER_KM = 10 -- s per km the car comes
local CALL_WAIT_MAX = 180 -- s a call takes at most
local CALL_NEAREST = 12 -- m from you the car stands at least ...
local CALL_FARTHEST = 150 -- ... and at most
local CALL_TRIES = 40 -- roadside spots looked at (each casts rays), nearest first
local CALL_CLEAR = 6 -- m from the spot to the next vehicle
local CALL_GIVE_UP = 60 -- s a car that is due waits for a spot (or for a chase to end)
local STORED_FROM = 2000 -- m a stored car comes when the garage nearest to you isn't known

-- the call that runs: {id, name, price, wait, left (s until it is due; below 0: overdue), booking}
local calling = nil
local callCounter = 0

local function jobsModule()
	return util.extension("careerConvoy_jobs")
end

-- How far a stored car comes (m): from the garage nearest to you, or nil.
local function garageDistance(inventoryModule, myPosition)
	if not myPosition or type(inventoryModule.getClosestGarage) ~= "function" then
		return nil
	end
	local ok, garageFacility = pcall(inventoryModule.getClosestGarage, vec3(myPosition.x, myPosition.y, myPosition.z))
	local door = ok and type(garageFacility) == "table" and util.facilityDoor(garageFacility)
	return door and util.distance(myPosition, door) or nil
end

-- What calling a car costs ($) and how long it takes (s), for the distance it comes (m).
local function callTerms(distance)
	local kilometers = (distance or STORED_FROM) / 1000
	local price = util.numberSetting("carCallPrice", 100, 0, math.huge)
		+ util.numberSetting("carCallPricePerKm", 3, 0, math.huge) * kilometers
	price = math.floor(price + 0.5)
	return price, math.floor(math.min(CALL_WAIT + CALL_WAIT_PER_KM * kilometers, CALL_WAIT_MAX))
end

-- Why no car can be stored or repaired right now (a short line for the player), or nil.
local function carsBlockedNow()
	local jobs = jobsModule()
	return util.travelBlocked() or (jobs and jobs.getActive() and "Not during a job.") or nil
end

-- The same for calling one: fine until the job really begins, so you get to it.
local function callBlockedNow()
	local jobs = jobsModule()
	if jobs and jobs.isOnTheWay() then
		return util.travelBlocked()
	end
	return carsBlockedNow()
end

-- Whether the server's car limit has room for one more car of yours (unknown: yes).
local function roomForCar()
	local config = util.config()
	local limit = config and tonumber(config.carLimit)
	local multiplayerVehicles = util.multiplayerVehicles()
	if not limit or not multiplayerVehicles then
		return true
	end
	local ok, list = pcall(multiplayerVehicles.getVehicles)
	if not ok or type(list) ~= "table" then
		return true
	end
	local count = 0
	for _, entry in pairs(list) do
		if type(entry) == "table" and entry.gameVehicleID and util.isOwnVehicle(entry.gameVehicleID) then
			count = count + 1
		end
	end
	return count < limit
end

-- Why this car can't come (a short line for the player), or nil.
local function carBlocked(car)
	if car.damaged then
		return "Repair first."
	end
	if car.state == "stored" and not roomForCar() then
		return "Too many cars out."
	end
	return nil
end

local function endCall(message)
	calling = nil
	if message then
		util.toast("warning", message)
	end
end

-- Puts a car at a roadside place, facing along the road, with its damage.
local function putAt(object, place)
	local position = vec3(place.position.x, place.position.y, place.position.z)
	local rotation = quatFromDir(vec3(place.direction.x, place.direction.y, 0), vec3(0, 0, 1))
	spawn.safeTeleport(object, position, rotation, nil, nil, nil, nil, false)
end

-- A stored car that was spawned is ready (its parts are set up): what "Retrieve" at the garage
-- computer does then (career/modules/inventory.lua): a reset brings back this damage, not a new
-- car; the tank gets the career's minimum; the save knows the car is out.
local function readyAfterSpawn(inventoryModule, inventoryId)
	local object = objectOf(inventoryModule, inventoryId)
	if not object then
		return
	end
	local vehicleBridge = rawget(_G, "core_vehicleBridge")
	if vehicleBridge and type(vehicleBridge.executeAction) == "function" then
		pcall(vehicleBridge.executeAction, object, "createPartConditionSnapshot", "beforeReset")
		pcall(vehicleBridge.executeAction, object, "setPartConditionResetSnapshotKey", "beforeReset")
	end
	local fuel = rawget(_G, "career_modules_fuel")
	if fuel and type(fuel.minimumRefuelingCheck) == "function" then
		pcall(fuel.minimumRefuelingCheck, object:getID())
	end
	pcall(inventoryModule.setVehicleDirty, inventoryId)
end

-- The car is due: it comes now if it can; otherwise it waits and this runs again next time.
local function deliver(inventoryModule)
	local vehicles = inventoryModule.getVehicles()
	local vehicle = type(vehicles) == "table" and vehicles[calling.id]
	if type(vehicle) ~= "table" or (tonumber(vehicle.timeToAccess) or 0) > 0 then
		return endCall("Call cancelled.")
	end
	local object = objectOf(inventoryModule, calling.id)
	if object and be:getPlayerVehicleID(0) == object:getID() then
		return endCall() -- you got in on your own
	end
	local blocked = callBlockedNow() or (not object and not roomForCar() and "Too many cars out.")
	local myPosition = util.myPosition()
	local jobs = jobsModule()
	local place = not blocked
		and myPosition
		and jobs
		and jobs.roadsideNear(myPosition, CALL_NEAREST, CALL_FARTHEST, function(candidate)
			return jobs.farFromVehicles(candidate.position, CALL_CLEAR)
		end, CALL_TRIES)
	if not place then
		if -calling.left >= CALL_GIVE_UP then
			endCall(blocked or "No space nearby.")
		end
		return
	end
	if not object then
		local inventoryId = calling.id
		object = inventoryModule.spawnVehicle(inventoryId, nil, function()
			readyAfterSpawn(inventoryModule, inventoryId)
		end)
		if not object then
			return endCall("Call failed.")
		end
	end
	putAt(object, place)
	local moneyModule = util.extension("careerConvoy_money")
	if moneyModule then
		moneyModule.book("delivery", calling.booking, -calling.price, "Car delivery: " .. calling.name, false)
	end
	util.log("I", "garage", string.format("%s called for %s", calling.name, util.dollars(calling.price)))
	-- on a job the route stays the job's; the car stands close by
	if not (jobs and jobs.getActive()) and util.setRoute("garage", place.position) then
		findingId = calling.id
	end
	calling = nil
	util.toast("success", "Your car is here.")
end

-- Once a second: the call counts down; once due, the car comes.
local function followCall(elapsed)
	if not calling then
		return
	end
	local inventoryModule = inventory()
	if not inventoryModule or not util.isMP() or not util.careerActive() then
		calling = nil
		return
	end
	calling.left = calling.left - elapsed
	if calling.left > 0 then
		return
	end
	if -calling.left > CALL_GIVE_UP + UPDATE_EVERY then
		return endCall("Call failed.") -- deliver keeps failing (logged by runStep)
	end
	deliver(inventoryModule)
end

--== Storing and repairing a car ===================================================
-- "Store" sends a car that is out back to the garage, free; the next "Call" or "Retrieve" at a
-- garage computer brings it back with the same damage. "Repair" sends a damaged car that is out or
-- stored to the repair shop with the choices and prices of the garage computer's repair screen
-- (career/modules/insurance/repairScreen.lua, getRepairData), and the game's own repair
-- (the insurance module's startRepair): insured, a claim for the deductible, in the policy's repair
-- time or (for a price) at once; privately, the damage plus PRIVATE_REPAIRS' price for the time.
-- A repair with time takes the car to the shop, then it waits in the garage. First the game reads
-- the car's damage into the save (the inventory's updatePartConditions, as before saving): the
-- price is the one of that damage. Not the car you drive or a loaned one, and not during a
-- mission, a police chase, a test drive or any job (carsBlockedNow). While the app is open the
-- damage of your cars that are out is read every DAMAGE_EVERY s, so "Needs repair" and the prices
-- are up to date.

local SEND_GIVE_UP = 10 -- s to wait for the car's damage before trying again is allowed
local DAMAGE_EVERY = 10 -- s between reading the damage of your cars that are out, while the app is open
-- a private repair: s at the shop and $ on top of the damage (as the garage computer has them)
local PRIVATE_REPAIRS = {
	{ id = 1, seconds = 0, price = 500 },
	{ id = 2, seconds = 120, price = 350 },
	{ id = 3, seconds = 300, price = 150 },
	{ id = 4, seconds = 600, price = 50 },
}

-- the car being sent away, while the game reads its damage: {id, name, to = "garage" | "shop",
-- choice (the repair chosen), left (s until it is given up)}
local sending = nil
local sinceDamage = math.huge

local function insuranceModule()
	local module = rawget(_G, "career_modules_insurance_insurance")
	return type(module) == "table" and module or nil
end

-- A number of $ the insurance module gives (a number, or {money = …}).
local function dollarsOf(value)
	return tonumber(type(value) == "table" and value.money or value)
end

-- The insured repairs of a car, as the garage computer offers them: the policy's repair time for
-- the deductible, and at once for the deductible plus that choice's price; {} if it isn't insured.
local function insuredRepairs(insurance, inventoryId)
	local ok, choices = pcall(function()
		local insuranceId = insurance.getInvVehs()[inventoryId].insuranceId
		if not insurance.doesInsuranceExist(insuranceId) then
			return {}
		end
		local option = insurance.sanitizeCoverageOption(insuranceId, "repairTime", inventoryId)
		local deductible = dollarsOf(insurance.getPlCoverageOptionValue(inventoryId, "deductible")) or 0
		local list = {}
		for _, choice in pairs(option.choices) do
			local seconds = tonumber(choice.value)
			if seconds and (choice.id == option.currentValueId or seconds == 0) then
				local extra = choice.id == option.currentValueId and 0 or (dollarsOf(choice.premiumInfluence) or 0)
				table.insert(list, {
					id = "insurance-" .. tostring(choice.id),
					insured = true,
					seconds = seconds,
					deductible = deductible,
					extra = extra,
					price = deductible + extra,
				})
			end
		end
		return list
	end)
	return ok and type(choices) == "table" and choices or {}
end

-- A car's repairs as the garage computer offers them, slowest first per kind: [{id, insured,
-- seconds, price, canPay}], or nil (no damage the game knows, or its modules are missing). An
-- insured repair may take you below $0, as at the computer; a private one needs the money.
local function repairChoices(inventoryModule, inventoryId)
	local insurance = insuranceModule()
	local calculator = rawget(_G, "career_modules_valueCalculator")
	if not insurance or type(calculator) ~= "table" or type(calculator.getRepairDetails) ~= "function" then
		return nil
	end
	local okDetails, details = pcall(calculator.getRepairDetails, inventoryModule.getVehicles()[inventoryId])
	local damage = okDetails and type(details) == "table" and tonumber(details.price)
	if not damage then
		return nil
	end
	local balance = util.money()
	local choices = insuredRepairs(insurance, inventoryId)
	for _, choice in ipairs(choices) do
		choice.canPay = true
	end
	for _, repair in ipairs(PRIVATE_REPAIRS) do
		local price = math.floor(damage + repair.price + 0.5)
		table.insert(choices, {
			id = "private-" .. repair.id,
			insured = false,
			seconds = repair.seconds,
			damage = damage,
			extra = repair.price,
			price = price,
			canPay = balance == nil or balance >= price,
		})
	end
	table.sort(choices, function(first, second)
		if first.insured ~= second.insured then
			return first.insured
		end
		return first.seconds > second.seconds
	end)
	return choices
end

-- The car's damage is in the save: now it goes back to the garage.
local function storeNow(inventoryModule, inventoryId, name)
	inventoryModule.removeVehicleObject(inventoryId)
	pcall(inventoryModule.setVehicleDirty, inventoryId)
	util.log("I", "garage", name .. " stored")
	util.toast("success", "Car stored.")
end

-- The car's damage is in the save: now it is repaired as chosen, for the price of that damage.
local function repairNow(inventoryModule, inventoryId, name, choiceId)
	local insurance = insuranceModule()
	local choices = needsRepair(inventoryId) and repairChoices(inventoryModule, inventoryId)
	local choice = nil
	for _, candidate in ipairs(choices or {}) do
		if candidate.id == choiceId then
			choice = candidate
		end
	end
	if not insurance or not choice then
		util.toast("info", "No damage.")
		return
	end
	if not choice.canPay then
		util.toast("warning", "Not enough money.")
		return
	end
	local cost = choice.insured and { deductible = choice.deductible, repairTime = choice.extra }
		or { damage = choice.damage, repairTime = choice.extra }
	local ok, errorMessage = pcall(
		insurance.startRepair,
		inventoryId,
		{ isInsuranceRepair = choice.insured, repairTime = choice.seconds, cost = cost }
	)
	if not ok then
		util.log("E", "garage", "repair failed: " .. tostring(errorMessage))
		util.toast("warning", "Repair failed.")
		return
	end
	util.log(
		"I",
		"garage",
		string.format("%s repaired (%s) for %d, %d s", name, choice.id, choice.price, choice.seconds)
	)
	util.toast("success", choice.seconds > 0 and "Car at the shop." or "Car repaired.")
end

-- The car's damage is in the save: it goes where it was sent.
local function sendNow(inventoryModule, inventoryId)
	if not sending or sending.id ~= inventoryId then
		return
	end
	local sent = sending
	sending = nil
	if sent.to == "garage" then
		storeNow(inventoryModule, inventoryId, sent.name)
	else
		repairNow(inventoryModule, inventoryId, sent.name, sent.choice)
	end
	if findingId == inventoryId and not objectOf(inventoryModule, inventoryId) then
		findingId = nil
		util.clearRoute("garage")
	end
	garage.push()
end

-- Once a second: a car that got no answer about its damage stays.
local function followSend(elapsed)
	if not sending then
		return
	end
	sending.left = sending.left - elapsed
	if sending.left <= 0 then
		sending = nil
		util.toast("warning", "Try again.")
	end
end

-- Every DAMAGE_EVERY s while the app is open: the game reads the damage of your cars that are out.
local function readDamage(elapsed)
	sinceDamage = sinceDamage + elapsed
	local inventoryModule = inventory()
	if not appOpen or sinceDamage < DAMAGE_EVERY or not inventoryModule then
		return
	end
	sinceDamage = 0
	if type(inventoryModule.updatePartConditions) ~= "function" then
		return
	end
	for inventoryId, vehicle in pairs(inventoryModule.getVehicles()) do
		if type(vehicle) == "table" and vehicle.owned and objectOf(inventoryModule, inventoryId) then
			pcall(inventoryModule.updatePartConditions, nil, inventoryId)
		end
	end
end

--- Your cars, the one you drive first, then the nearest: [{id, name, kind (its icon), picture,
--- plate, value, state, distance,
--- seconds, damaged, loaned, finding, callPrice and callWait (one that can be called), calling =
--- {left, wait} (the one on its way to you), canStore (one that can go back to the garage),
--- repairs (one that can go to the shop: repairChoices), sending ("garage" | "shop": on its way)}].
local function carList(inventoryModule)
	local ok, vehicles = pcall(inventoryModule.getVehicles)
	if not ok or type(vehicles) ~= "table" then
		return {}
	end
	local myPosition = util.myPosition()
	local storedFrom = garageDistance(inventoryModule, myPosition)
	local list = {}
	for inventoryId, vehicle in pairs(vehicles) do
		if type(vehicle) == "table" then
			local car = placeOf(inventoryModule, inventoryId, vehicle, myPosition)
			car.id = inventoryId
			car.name = carName(inventoryModule, inventoryId, vehicle)
			car.kind = carKind(vehicle)
			car.picture = carPicture(inventoryModule, inventoryId, vehicle)
			car.plate = type(vehicle.config) == "table" and vehicle.config.licenseName or nil
			car.value = carValue(inventoryId)
			car.damaged = needsRepair(inventoryId)
			car.loaned = vehicle.owned == false
			car.finding = findingId == inventoryId
			if car.state == "out" or car.state == "stored" then
				car.callPrice, car.callWait = callTerms(car.state == "out" and car.distance or storedFrom)
			end
			if calling and calling.id == inventoryId then
				car.calling = { left = math.max(0, calling.left), wait = calling.wait }
			end
			car.sending = sending and sending.id == inventoryId and sending.to or nil
			local canSend = not car.loaned and not car.calling and not car.sending
			car.canStore = canSend and car.state == "out"
			if canSend and car.damaged and (car.state == "out" or car.state == "stored") then
				car.repairs = repairChoices(inventoryModule, inventoryId)
			end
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
--- (the game counts the bought ones), next = {step, spaces, price} (for sale), buying}, or nil
--- without the game's inventory.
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
	local spaces = { used = used, total = used + tonumber(free), bought = extraSlots() }
	-- the game counts the bought spaces (the app warns if not)
	spaces.working = spaces.bought == 0 or slotsReplaced()
	spaces.own = spaces.working and spaces.total - spaces.bought or spaces.total
	if spacesForSale then
		spaces.next = spacesForSale.next
		spaces.buying = spacesForSale.buying
	end
	return spaces
end

--== The app =======================================================================

--- The state for the Garage app: {cars, calling (a car is on its way), sending (a car goes to the
--- garage or the shop),
--- spaces (spacesOf), market = [{id, name, icon, text, price, owned, buying, needs}] (the licenses the app
--- sells; empty until the server sent them), balance}.
function garage.state()
	local inventoryModule = inventory()
	local licensesModule = licenses()
	local market = {}
	for _, offer in ipairs(MARKET_LICENSES) do
		local license = licensesModule and licensesModule.get(offer.id)
		if license then
			table.insert(market, {
				id = offer.id,
				name = license.name,
				icon = offer.icon,
				text = offer.text,
				price = license.price,
				owned = license.owned == true,
				buying = license.buying == true,
				needs = type(license.needs) == "string" and license.needs or nil,
			})
		end
	end
	return {
		cars = inventoryModule and carList(inventoryModule) or {},
		calling = calling ~= nil,
		sending = sending ~= nil,
		spaces = inventoryModule and spacesOf(inventoryModule) or nil,
		market = market,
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
		requestSpaces()
		sinceDamage = math.huge -- the damage of your cars, at once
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

--- From the app: "Call" – the car comes to you (or a short line says why it can't).
function garage.uiCall(inventoryId)
	local inventoryModule = inventory()
	if calling or sending or not inventoryModule then
		return
	end
	local car
	for _, candidate in ipairs(carList(inventoryModule)) do
		if candidate.id == tonumber(inventoryId) and candidate.callPrice then
			car = candidate
		end
	end
	if not car then
		return
	end
	local balance = util.money()
	local blocked = callBlockedNow() or carBlocked(car) or (balance and balance < car.callPrice and "Not enough money.")
	if blocked then
		util.toast("warning", blocked)
		return
	end
	callCounter = callCounter + 1
	calling = {
		id = car.id,
		name = car.name,
		price = car.callPrice,
		wait = car.callWait,
		left = car.callWait,
		-- unique across restarts of the game: the ids it booked are kept in the career save
		booking = string.format("delivery-%d-%d", os.time(), callCounter),
	}
	garage.push()
end

--- From the app: "Cancel" – the car you called stays where it is (free).
function garage.uiCancelCall()
	calling = nil
	garage.push()
end

-- Sends one of your cars to the garage or the shop, once the game read its damage; `allowed(car)`:
-- whether the app may send this car there.
local function sendCar(inventoryId, destination, choice, allowed)
	local inventoryModule = inventory()
	if sending or not inventoryModule or type(inventoryModule.removeVehicleObject) ~= "function" then
		return
	end
	local car
	for _, candidate in ipairs(carList(inventoryModule)) do
		if candidate.id == tonumber(inventoryId) and allowed(candidate) then
			car = candidate
		end
	end
	if not car then
		return
	end
	local blocked = carsBlockedNow()
	if blocked then
		util.toast("warning", blocked)
		return
	end
	sending = { id = car.id, name = car.name, to = destination, choice = choice, left = SEND_GIVE_UP }
	if not objectOf(inventoryModule, car.id) then
		sendNow(inventoryModule, car.id) -- stored: its damage is in the save already
		return
	end
	local ok = pcall(inventoryModule.updatePartConditions, nil, car.id, function()
		sendNow(inventoryModule, car.id)
	end)
	if not ok then
		sending = nil
		util.toast("warning", "Try again.")
	end
	garage.push()
end

--- From the app: "Store" – a car that is out goes back to the garage (free).
function garage.uiStore(inventoryId)
	sendCar(inventoryId, "garage", nil, function(car)
		return car.canStore
	end)
end

--- From the app: a repair (its id, from the car's repairs) – the car goes to the shop.
function garage.uiRepair(inventoryId, choiceId)
	sendCar(inventoryId, "shop", tostring(choiceId), function(car)
		return car.repairs ~= nil
	end)
end

--- From the app: "Buy" for a license of the market (the server asks to debit the price).
function garage.uiBuyLicense(id)
	local licensesModule = licenses()
	for _, offer in ipairs(MARKET_LICENSES) do
		if licensesModule and offer.id == id then
			licensesModule.uiBuy(id)
		end
	end
end

--- From the app: "Buy" for more spaces (step: the one the app showed; the server asks for the price).
function garage.uiBuySpaces(step)
	if tonumber(step) == stepsBought + 1 then
		util.send("convoy_garageSpacesBuy", { step = stepsBought + 1 })
	end
end

local function applyMarket()
	setImportDealer(hasLicense(IMPORT_LICENSE))
	setDealerOffers(hasLicense(DEALER_LICENSE) and DEALER_OFFERS or 1)
	dateOffers()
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

-- Once a second (`elapsed` s since the last time): the spaces you bought, the market as the license
-- says, the car you called, the route to the car you look for, the app.
local function update(elapsed)
	runStep("spaces", applySpaces)
	runStep("market", applyMarket)
	runStep("call", followCall, elapsed)
	runStep("send", followSend, elapsed)
	runStep("damage", readDamage, elapsed)
	runStep("route", followRoute)
	runStep("app", garage.push)
end

--== Hooks =====================================================================

function garage.onUpdate(dtReal)
	sinceUpdate = sinceUpdate + (tonumber(dtReal) or 0)
	if sinceUpdate < UPDATE_EVERY then
		return
	end
	local elapsed = sinceUpdate
	sinceUpdate = 0
	update(elapsed)
end

-- Someone else took the route (a job, a gas station, a player).
function garage.onRouteLost()
	findingId = nil
end

function garage.onBeamMPServerLeave()
	findingId = nil
	calling = nil
	sending = nil
	spacesForSale = nil
	pcall(setImportDealer, false)
	pcall(setDealerOffers, 1)
end

-- The spaces bought in the career save in `savePath` (the save's folder).
local function loadSteps(savePath)
	local saved = util.readSaveFile(savePath, SAVE_FILE)
	stepsBought = saved and validSteps(saved.steps, 0) and saved.steps or 0
	spacesForSale = nil
end

-- The game loads a career save: the spaces bought in it.
function garage.onSetProfile(currentSavePath)
	loadSteps(currentSavePath)
end

-- The game saves the career: the spaces you bought go with it.
function garage.onSaveCurrentProfile(currentSavePath)
	util.writeSaveFile(currentSavePath, SAVE_FILE, { version = 1, steps = stepsBought }, "garage")
end

function garage.onCareerActive(active)
	if active and util.isMP() then
		-- read again: after a Lua reload the career runs on without loading its save (onSetProfile)
		local saveSystem = rawget(_G, "career_saveSystem")
		if saveSystem and type(saveSystem.getCurrentProfile) == "function" then
			local _, savePath = saveSystem.getCurrentProfile()
			if type(savePath) == "string" then
				loadSteps(savePath)
			end
		end
		runStep("spaces", applySpaces)
		requestSpaces()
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
	local moneyModule = util.extension("careerConvoy_money")
	if moneyModule then
		moneyModule.sells("garage", handOutStep)
	end
end

-- Unloaded (e.g. the mod is switched off): the game gets its own numbers back.
function garage.onExtensionUnloaded()
	stepsBought, spacesForSale = 0, nil
	pcall(setImportDealer, false)
	pcall(setDealerOffers, 1)
end

garage.onInit = function()
	setExtensionUnloadMode(garage, "manual")
end

return garage
