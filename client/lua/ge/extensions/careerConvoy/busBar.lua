-- Career-Convoy :: busBar: the bar at the bottom of the screen while you sit in a bus
--
-- It is the UI app ui/modules/apps/CareerConvoy-BusBar/ (cleanup.lua adds it to the career layout
-- once). Every CHECK_EVERY s this sends it guihook CareerConvoyBusBar, only when something changed;
-- {} without a bus (no bar), else:
--   shown      true
--   text       what to do now ("" while there is nothing to do)
--   line       the line you drive (busJobs.lineOnBus; nil: none)
--   doors      whether they are open (nil: no doors to open, no button)
--   kneeling   the same for kneeling
--   hasLines   the button for the line map
-- The buttons call uiDoors, uiKneel and uiLines.

local busBar = {}

local util, jobs, buses, busLines, busJobs

local CHECK_EVERY = 0.25 -- s between two looks at the bus

local sinceCheck = 0
local shown = nil -- what the bar shows, as JSON

-- The bus you sit in and its id, or nil.
local function ownBus()
	local vehicle, id = util.ownVehicle()
	if vehicle and util.careerActive() and util.vehicleKind(util.modelOf(vehicle)) == "bus" then
		return vehicle, id
	end
	return nil
end

local function stateNow()
	local bus, id = ownBus()
	if not bus then
		return {}
	end
	buses.watch(bus)
	local line = busJobs.lineOnBus(id)
	local hasLines = jobs.serverAllows() and #busLines.list() > 0
	return {
		shown = true,
		text = line and line.text or hasLines and not jobs.getActive() and "Pick a line" or "",
		line = line,
		doors = buses.doorsOpen(bus),
		kneeling = buses.isKneeling(bus),
		hasLines = hasLines,
	}
end

local function show(state)
	local json = jsonEncode(state)
	if json ~= shown then
		shown = json
		guihooks.trigger("CareerConvoyBusBar", state)
	end
end

--== The window ================================================================

--- The window asks for the bar when it opens.
function busBar.uiRequest()
	shown = nil
end

function busBar.uiDoors()
	local bus = ownBus()
	if bus then
		buses.toggleDoors(bus)
	end
end

function busBar.uiKneel()
	local bus = ownBus()
	if bus then
		buses.toggleKneel(bus)
	end
end

function busBar.uiLines()
	busJobs.page.open()
end

--== Hooks =====================================================================

function busBar.onUpdate(dtReal)
	sinceCheck = sinceCheck + (tonumber(dtReal) or 0)
	if sinceCheck < CHECK_EVERY or not util.isMP() then
		return
	end
	sinceCheck = 0
	show(stateNow())
end

function busBar.onBeamMPServerLeave()
	show({})
end

function busBar.onExtensionLoaded()
	util = extensions.careerConvoy_util
	jobs = extensions.careerConvoy_jobs
	buses = extensions.careerConvoy_buses
	busLines = extensions.careerConvoy_busLines
	busJobs = extensions.careerConvoy_busJobs
end

busBar.onInit = function()
	setExtensionUnloadMode(busBar, "manual")
end

return busBar
