-- Career-Convoy :: shared fuel prices
--
-- Game (freeroam/facilities/fuelPrice.lua): every station has a base price per fuel type
-- (priceBaseline) and a random part that EVERY player rolls themselves when the map loads –
-- so everyone pays something different at the same station. setDisplayPrices() calculates the
-- prices and labels the price signs; career/modules/fuel.lua asks getFuelPrice when refueling.
--
-- Career-Convoy:
--   * price = base price × factor from the server, without the random part -> everyone pays the same.
--   * The factors come from the server (convoy_fuelPrices). Here priceBaseline/random part are set in
--     the station data and setDisplayPrices() is called: the game recalculates and labels the
--     signs itself.
--   * Fuel deliveries: career_modules_delivery_progress.onCargoDelivered gets wrapped.
--     Our own deliveries of gasoline/diesel to a station go to the server
--     (convoy_fuelDelivered), which lowers the price of that fuel there for everyone.
-- Switch off: server.fuelEconomy = false (then the normal game prices apply).
--
-- Messages: the server's fuel.lua.

local fuel = {}

local util

local factors = nil -- {[station] = {[fuel] = factor}} from the server
local enabled = false
local originals = {} -- [station][fuel] = {baseline, gain, bias}
local applyPending = false
local expected = {} -- [station][fuel] = price the game should return after apply
local fallback = false -- true if getFuelPrice had to be wrapped directly
local sinceCheck = 1

local function gasStations()
	local data = util.facilities()
	return data and type(data.gasStations) == "table" and data.gasStations or nil
end

--== Applying prices ===========================================================

--- Sets base price × factor (without the random part) in the station data and lets the game
--- recalculate prices and signs. Returns the number of changed prices.
function fuel.apply()
	local stations = gasStations()
	local priceModule = rawget(_G, "freeroam_facilities_fuelPrice")
	if not stations or type(priceModule) ~= "table" or type(priceModule.setDisplayPrices) ~= "function" then
		return 0
	end
	local changed = 0
	expected = {}
	for _, station in pairs(stations) do
		if type(station) == "table" and station.id and type(station.prices) == "table" then
			for fuelType, fuelPrice in pairs(station.prices) do
				if type(fuelPrice) == "table" and tonumber(fuelPrice.priceBaseline) then
					originals[station.id] = originals[station.id] or {}
					local original = originals[station.id][fuelType]
					if not original then
						original = {
							baseline = fuelPrice.priceBaseline,
							gain = fuelPrice.priceRandomnessGain,
							bias = fuelPrice.priceRandomnessBias,
						}
						originals[station.id][fuelType] = original
					end
					if enabled then
						local factor = factors and factors[station.id] and tonumber(factors[station.id][fuelType]) or 1
						fuelPrice.priceBaseline = original.baseline * factor
						fuelPrice.priceRandomnessGain, fuelPrice.priceRandomnessBias = nil, nil
						expected[station.id] = expected[station.id] or {}
						expected[station.id][fuelType] = original.baseline * factor
					else
						fuelPrice.priceBaseline, fuelPrice.priceRandomnessGain, fuelPrice.priceRandomnessBias =
							original.baseline, original.gain, original.bias
					end
					changed = changed + 1
				end
			end
		end
	end
	if changed > 0 then
		local ok, errorMessage = pcall(priceModule.setDisplayPrices)
		if not ok then
			util.log("E", "fuel", "setDisplayPrices failed: " .. tostring(errorMessage))
		end
		fuel.verify(priceModule)
	end
	return changed
end

-- Did the game take over the new prices? Not if getFacilities only returns a copy –
-- then getFuelPrice is wrapped directly (refueling correct, signs keep the old value).
local function makeGetFuelPrice(original)
	return function(stationId, fuelType, ...)
		if enabled and expected[stationId] and expected[stationId][fuelType] then
			return expected[stationId][fuelType]
		end
		return original(stationId, fuelType, ...)
	end
end

function fuel.verify(priceModule)
	if not enabled or fallback or type(priceModule.getFuelPrice) ~= "function" then
		return
	end
	for station, fuels in pairs(expected) do
		for fuelType, price in pairs(fuels) do
			local ok, actual = pcall(priceModule.getFuelPrice, station, fuelType)
			if ok and tonumber(actual) and math.abs(actual - price) > 0.0005 then
				fallback = true
				util.replace(priceModule, "getFuelPrice", makeGetFuelPrice)
				util.log(
					"W",
					"fuel",
					"game did not take the new prices – using getFuelPrice fallback (price signs keep the old value)"
				)
			end
			return
		end
	end
end

local function receiveFuelPrices(data)
	local message = util.decode(data)
	if not message then
		return
	end
	enabled = message.enabled == true
	factors = type(message.factors) == "table" and message.factors or {}
	applyPending = true
end

--== Detecting deliveries ======================================================

local function fuelTypeOf(cargo)
	local material = tostring(cargo.materialType or ""):lower()
	if material:find("diesel", 1, true) then
		return "diesel"
	end
	if material:find("gasoline", 1, true) or material:find("petrol", 1, true) then
		return "gasoline"
	end
	return nil
end

--- Station ID (for the prices) for a delivery location (e.g. "apex_fuel").
function fuel.stationFor(deliveryFacId)
	local stations = gasStations()
	if not stations or type(deliveryFacId) ~= "string" then
		return nil
	end
	local name
	local generator = rawget(_G, "career_modules_delivery_generator")
	if generator and type(generator.getFacilityById) == "function" then
		local ok, facility = pcall(generator.getFacilityById, deliveryFacId)
		if ok and type(facility) == "table" then
			name = facility.name
		end
	end
	local stripped = deliveryFacId:gsub("_fuel$", ""):gsub("^fuel_", "")
	for _, station in pairs(stations) do
		if type(station) == "table" and station.id then
			if (name and station.name == name) or station.id == deliveryFacId or station.id == stripped then
				return station.id, station.name
			end
		end
	end
	return nil
end

--- Pick the fuel deliveries out of the delivered cargo items and report them.
function fuel.reportDelivered(cargoItems)
	if not enabled or type(cargoItems) ~= "table" then
		return
	end
	local totals = {} -- [station][fuel] = {amount, name}
	for _, cargo in ipairs(cargoItems) do
		local fuelType = type(cargo) == "table" and fuelTypeOf(cargo)
		local facId = fuelType and type(cargo.location) == "table" and cargo.location.facId
		if facId then
			local station, stationName = fuel.stationFor(facId)
			if station then
				totals[station] = totals[station] or {}
				local total = totals[station][fuelType] or { amount = 0, name = util.translate(stationName) }
				total.amount = total.amount + (tonumber(cargo.slots) or 0)
				totals[station][fuelType] = total
			else
				util.log("W", "fuel", "no gas station found for delivery facility " .. tostring(facId))
			end
		end
	end
	for station, fuels in pairs(totals) do
		for fuelType, total in pairs(fuels) do
			if total.amount > 0 then
				util.log("I", "fuel", string.format("delivered %s %s to %s", tostring(total.amount), fuelType, station))
				util.send(
					"convoy_fuelDelivered",
					{ station = station, fuel = fuelType, amount = total.amount, stationName = total.name }
				)
			end
		end
	end
end

local function makeOnCargoDelivered(original)
	return function(cargoItems, ...)
		local results = util.pack(original(cargoItems, ...))
		if util.isMP() then
			local ok, errorMessage = pcall(fuel.reportDelivered, cargoItems)
			if not ok then
				util.log("E", "fuel", "fuel delivery check failed: " .. tostring(errorMessage))
			end
		end
		return util.unpack(results, 1, results.n)
	end
end

local function ensurePatch()
	local progress = rawget(_G, "career_modules_delivery_progress")
	if type(progress) ~= "table" then
		return
	end
	local before = progress.onCargoDelivered
	util.replace(progress, "onCargoDelivered", makeOnCargoDelivered)
	-- If the game calls the function via extensions.hook: rebuild the hook cache.
	if
		progress.onCargoDelivered ~= before
		and type(extensions) == "table"
		and type(extensions.hookUpdate) == "function"
	then
		pcall(extensions.hookUpdate, "onCargoDelivered")
	end
end
fuel.ensurePatch = ensurePatch

--== Overview for the Fuel app on the phone =====================================
-- All stations with the current price per fuel type (as when refueling: getFuelPrice), discount
-- from deliveries, distance to the player. "Go" sets a route to the station.
-- Prices in the map's unit (West Coast: per US gallon, like on the signs).

local GALLON = 3.78541
local positions = {} -- [station id] = {x, y, z, source}; only found positions are kept
local navigatingStation = nil
local sourcesLogged = false

-- Where a gas station is: the middle of its pumps. In *.facilities.json each pump is a pair of
-- level object names {gameplay area, point of interest/icon}; both are placed at the pump.
-- util.facilityDoor (the middle of a facility's doors) is meant for facilities with doors
-- (garages, dealers); for gas stations the game's version of it returned the same point for every station (issue #1:
-- every station 1.1 km away, "Go" routed to nowhere). It's only used as a fallback, and only
-- if the point is believable: not the map origin and not shared with another station.
local function objectPosition(name)
	if type(name) ~= "string" or name == "" then
		return nil
	end
	local tree = rawget(_G, "scenetree")
	if not tree or type(tree.findObject) ~= "function" then
		return nil
	end
	local ok, object = pcall(tree.findObject, name)
	if not ok or not object then
		return nil
	end
	local okPos, position = pcall(function()
		return object:getPosition()
	end)
	if okPos and position and tonumber(position.x) then
		return position
	end
	return nil
end

local function pumpPosition(station)
	if type(station.pumps) ~= "table" then
		return nil
	end
	local sumX, sumY, sumZ, count = 0, 0, 0, 0
	for _, pump in ipairs(station.pumps) do
		local position
		if type(pump) == "table" then
			position = objectPosition(pump[1]) or objectPosition(pump[2])
		else
			position = objectPosition(pump)
		end
		if position then
			sumX, sumY, sumZ, count = sumX + position.x, sumY + position.y, sumZ + position.z, count + 1
		end
	end
	if count == 0 then
		return nil
	end
	return { x = sumX / count, y = sumY / count, z = sumZ / count, source = "pumps" }
end

local doorPoints = nil -- [station id] = believable door point; nil = not looked up yet

-- The door point of every station, once per map; points shared by two stations are dropped.
local function lookUpDoorPoints()
	if doorPoints then
		return doorPoints
	end
	local found, any = {}, false
	for _, station in pairs(gasStations() or {}) do
		if type(station) == "table" and station.id then
			local doorPoint = util.facilityDoor(station)
			if doorPoint then
				any = true
				found[station.id] = { x = doorPoint.x, y = doorPoint.y, z = doorPoint.z, source = "doors" }
			end
		end
	end
	local shared = {}
	for id, point in pairs(found) do
		for other, otherPoint in pairs(found) do
			if id ~= other and math.abs(otherPoint.x - point.x) < 2 and math.abs(otherPoint.y - point.y) < 2 then
				shared[id] = true
			end
		end
	end
	for id in pairs(shared) do
		found[id] = nil
	end
	-- shortly after loading the game may not know any yet: then ask again next time
	if any then
		doorPoints = found
	end
	return found
end

local function doorPosition(station)
	return lookUpDoorPoints()[station.id]
end

-- Only remember positions that were found: shortly after loading the game may not know them
-- yet, then it is tried again next time.
local function stationPosition(station)
	if positions[station.id] then
		return positions[station.id]
	end
	local position = pumpPosition(station) or doorPosition(station)
	if position then
		positions[station.id] = position
	end
	return position
end

--- Where the stations' positions came from (for the log and the tests): {pumps, doors, none}.
function fuel.positionSources()
	local count = { pumps = 0, doors = 0, none = 0 }
	for _, station in pairs(gasStations() or {}) do
		if type(station) == "table" and station.id then
			local position = stationPosition(station)
			local key = position and position.source or "none"
			count[key] = (count[key] or 0) + 1
		end
	end
	return count
end

local function unitFor(fuel)
	local levels = rawget(_G, "core_levels")
	local level = type(getCurrentLevelIdentifier) == "function" and getCurrentLevelIdentifier() or nil
	if levels and level and type(levels.getLevelByName) == "function" then
		local ok, levelInfo = pcall(levels.getLevelByName, level)
		if
			ok
			and type(levelInfo) == "table"
			and type(levelInfo.localUnits) == "table"
			and levelInfo.localUnits[fuel] == "gallonUS"
		then
			return "gal", GALLON
		end
	end
	return "l", 1
end

local function playerPosition()
	local vehicle = type(getPlayerVehicle) == "function" and getPlayerVehicle(0) or nil
	if vehicle then
		local ok, position = pcall(function()
			return vehicle:getPosition()
		end)
		if ok then
			return position
		end
	end
	return nil
end

--- State for the Fuel app on the phone, or nil without stations.
function fuel.overview()
	local stations = gasStations()
	local priceModule = rawget(_G, "freeroam_facilities_fuelPrice")
	if not stations or type(priceModule) ~= "table" or type(priceModule.getFuelPrice) ~= "function" then
		return nil
	end
	local me = playerPosition()
	local list = {}
	for _, station in pairs(stations) do
		if type(station) == "table" and station.id and type(station.prices) == "table" then
			local entry = { id = station.id, name = util.translate(station.name) or station.id, fuels = {} }
			for fuelType in pairs(station.prices) do
				local ok, price = pcall(priceModule.getFuelPrice, station.id, fuelType)
				if ok and tonumber(price) then
					local unit, multiplier = unitFor(fuelType)
					local factor = enabled
							and factors
							and factors[station.id]
							and tonumber(factors[station.id][fuelType])
						or 1
					entry.fuels[fuelType] =
						{ price = price * multiplier, unit = unit, discount = math.floor((1 - factor) * 100 + 0.5) }
				end
			end
			local position = stationPosition(station)
			if position and me then
				local offsetX, offsetY = position.x - me.x, position.y - me.y
				entry.distance = math.sqrt(offsetX * offsetX + offsetY * offsetY)
			end
			entry.canNavigate = position ~= nil
			if next(entry.fuels) then
				table.insert(list, entry)
			end
		end
	end
	if not sourcesLogged and #list > 0 then
		local sources = fuel.positionSources()
		if sources.pumps + sources.doors > 0 then
			sourcesLogged = true
			util.log(
				"I",
				"fuel",
				string.format(
					"gas station positions: %d from pumps, %d from doors, %d unknown",
					sources.pumps,
					sources.doors,
					sources.none
				)
			)
		end
	end
	return { stations = list, navigating = navigatingStation, enabled = enabled }
end

function fuel.uiNavigate(stationId)
	local stations = gasStations()
	if not stations then
		return
	end
	for _, station in pairs(stations) do
		if type(station) == "table" and station.id == stationId then
			local position = stationPosition(station)
			if position and util.setRoute("fuel", position) then
				navigatingStation = stationId
			end
			return
		end
	end
end

function fuel.uiStopNavigate()
	util.clearRoute("fuel")
	navigatingStation = nil
end

-- Someone else got the route (a job, a player): the app no longer shows "Stop".
function fuel.onRouteLost()
	navigatingStation = nil
end

--== Hooks =====================================================================

function fuel.onUpdate(dtReal)
	if not util.isMP() then
		return
	end
	sinceCheck = sinceCheck + (tonumber(dtReal) or 0)
	if applyPending and util.careerActive() then
		applyPending = false
		local appliedCount = fuel.apply()
		if appliedCount == 0 then
			applyPending = true
		end -- map/stations not ready yet
	end
	if sinceCheck >= 1 then
		sinceCheck = 0
		if util.careerActive() then
			ensurePatch()
		end
	end
end

--- Look the station positions up again (new map).
function fuel.forgetPositions()
	positions, doorPoints, sourcesLogged = {}, nil, false
end

-- After loading a map the game rolls the prices again: apply them again afterwards.
function fuel.onClientStartMission()
	originals = {}
	fuel.forgetPositions()
	navigatingStation = nil
	applyPending = factors ~= nil
end

-- The fuel prices are an app on the phone (phone.lua); its screen is in the phone window and
-- gets the data with "CareerConvoyState" (menu.lua -> fuel.overview, only while the app is open).
-- The prices at the pumps and on the signs are set by fuel.apply above, independent of the app.
local function registerPhoneApp()
	local phone = util.extension("careerConvoy_phone")
	if phone and type(phone.registerApp) == "function" then
		phone.registerApp({ id = "fuel", title = "Fuel", icon = "fuel", color = "#2a9d55", order = 20 })
	end
end

function fuel.onCareerActive(active)
	if active then
		applyPending = factors ~= nil
		if util.isMP() then
			ensurePatch()
			registerPhoneApp()
		end
	end
end

function fuel.onBeamMPServerLeave()
	if factors then
		enabled = false
		pcall(fuel.apply) -- original prices back
	end
	factors, enabled, originals, applyPending = nil, false, {}, false
	positions, doorPoints, sourcesLogged, navigatingStation = {}, nil, false, nil
end

function fuel.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_fuelPrices", receiveFuelPrices)
end

fuel.onInit = function()
	setExtensionUnloadMode(fuel, "manual")
end

return fuel
