-- Career-Convoy :: buses: what a bus can do, for the bus jobs: its doors, kneeling, where people get in and sit
--
-- The doors and kneeling are the game's own (the "bus" controller of its city bus); their state comes
-- from the vehicle with core_vehicleBridge.
--   watch(bus)                 reads doors and kneeling from now on (again for the same bus: nothing to do)
--   doorsOpen(bus)             true or false; nil: it has no doors to open, or is not watched yet
--   isKneeling(bus)            the same for kneeling
--   toggleDoors(bus), toggleKneel(bus)
--                              like the game's keys; the bus refuses while it rolls
--   readAir(bus)               asks for the air in its tank; isLowOnAir(bus) says so a moment later: braking a
--                              lot empties it, and without air a kneeling bus stays down with its brakes on
--                              until the running engine has filled it again
--   middleOf(bus)              the middle of it {x, y, z}
--   sizeOf(bus)                {width (without its mirrors), length} (m)
--   doorPlaces(bus, position)  the ground at its doors on the side of `position`: {front, rear} (each
--                              {x, y, z}) and two ways {x, y} of length 1: out (away from the bus) and back
--                              (towards its rear end)
--   loanerOptions(model, config)
--                              options for core_vehicles.spawnNewVehicle: this bus with places for people on
--                              its PASSENGER_SEATS (seats.lua; the game's buses come with only a few) and
--                              the screens that show the next stops (STOP_SCREENS)

local buses = {}

local util

local WATCHED = { "dooropen", "kneel" } -- the vehicle's electrics values, 0 or 1
local AIR_TANK = "auxAirTank" -- the city bus's tank for kneeling and the doors
local LOW_AIR = 0.6 -- of a full tank: with less it may not get up
local FRONT_DOOR = 1 -- m from the front end to the middle of the front door
local REAR_DOOR = 1 -- m from the middle of the bus back to the middle of the rear door
local GROUND_BELOW = 4 -- m below the middle of the bus the ground is looked for
-- by model: the seats that get a place for a person (row, side, seat; each costs every PC some physics)
local PASSENGER_SEATS = {
	citybus = { "1LB", "1RA", "2LW", "2RA", "3RW", "4LA", "4RW", "5LB", "6LW", "7RB", "8RW", "8C" },
}
-- by model: the part with the screens, its slot has the same name
local STOP_SCREENS = { citybus = "citybus_intdisplays" }
-- by model: how wide it is without its mirrors (m; not listed: with them)
local BODY_WIDTHS = { citybus = 2.6 }

local airByBus = {} -- by vehicle id: how full the tank is (0 to 1)

function buses.watch(bus)
	for _, value in ipairs(WATCHED) do
		core_vehicleBridge.registerValueChangeNotification(bus, value)
	end
end

-- A watched value of it as true or false; nil: not known.
local function isOn(bus, value)
	local state = core_vehicleBridge.getCachedVehicleData(bus:getID(), value)
	if state == nil then
		return nil
	end
	return state == 1
end

function buses.doorsOpen(bus)
	return isOn(bus, "dooropen")
end

function buses.isKneeling(bus)
	return isOn(bus, "kneel")
end

local function control(bus, command)
	bus:queueLuaCommand("controller.getControllerSafe('bus')." .. command .. "()")
end

function buses.toggleDoors(bus)
	control(bus, "toggleDoors")
end

function buses.toggleKneel(bus)
	control(bus, "toggleKneel")
end

function buses.readAir(bus)
	local id = bus:getID()
	core_vehicleBridge.requestValue(bus, function(answer)
		for _, tank in ipairs(answer[1] or {}) do
			if tank.name == AIR_TANK then
				airByBus[id] = tank.currentEnergy / tank.maxEnergy
			end
		end
	end, "energyStorage")
end

function buses.isLowOnAir(bus)
	return (airByBus[bus:getID()] or 1) < LOW_AIR
end

function buses.middleOf(bus)
	return util.plainVector(bus:getSpawnWorldOOBB():getCenter())
end

function buses.sizeOf(bus)
	local half = bus:getSpawnWorldOOBB():getHalfExtents()
	return { width = BODY_WIDTHS[util.modelOf(bus)] or half.x * 2, length = half.y * 2 }
end

function buses.doorPlaces(bus, position)
	local middle, forward = buses.middleOf(bus), util.plainVector(bus:getDirectionVector())
	local half = bus:getSpawnWorldOOBB():getHalfExtents()
	local out = { x = forward.y, y = -forward.x } -- to its right
	if (position.x - middle.x) * out.x + (position.y - middle.y) * out.y < 0 then
		out = { x = -out.x, y = -out.y }
	end
	local function doorAt(ahead)
		local place = {
			x = middle.x + forward.x * ahead + out.x * half.x,
			y = middle.y + forward.y * ahead + out.y * half.x,
			z = middle.z,
		}
		place.z = util.groundHeight(place, 0, GROUND_BELOW) or position.z
		return place
	end
	return {
		front = doorAt(half.y - FRONT_DOOR),
		rear = doorAt(-REAR_DOOR),
		out = out,
		back = { x = -forward.x, y = -forward.y },
	}
end

function buses.loanerOptions(model, config)
	local seatIds = PASSENGER_SEATS[model]
	local setup = seatIds and jsonReadFile("/vehicles/" .. model .. "/" .. config .. ".pc")
	if type(setup) ~= "table" or type(setup.parts) ~= "table" then
		return { config = config }
	end
	for _, seatId in ipairs(seatIds) do
		setup.parts["seat_occupant_" .. seatId] = "occupant_generic"
	end
	local screens = STOP_SCREENS[model]
	if screens then
		setup.parts[screens] = screens
	end
	-- the game finds the paints of a setup only by its name
	local modelInfo = util.modelInfo(model)
	local configInfo = modelInfo and type(modelInfo.configs) == "table" and modelInfo.configs[config] or {}
	return {
		config = setup,
		paintName = configInfo.defaultPaintName1,
		paintName2 = configInfo.defaultPaintName2,
		paintName3 = configInfo.defaultPaintName3,
	}
end

--== Hooks =====================================================================

function buses.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

buses.onInit = function()
	setExtensionUnloadMode(buses, "manual")
end

return buses
