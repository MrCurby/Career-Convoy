-- Career-Convoy :: busBar: the bar at the bottom of the screen for bus drivers
--
-- It shows from picking a line until its result, wherever you are, and whenever you sit in a bus. It always
-- says what to do now and calls for at most one button.
--
-- It is the UI app ui/modules/apps/CareerConvoy-BusBar/ (cleanup.lua adds it to the career layout
-- once). Every CHECK_EVERY s this sends it guihook CareerConvoyBusBar, only when something changed;
-- {} without a bus or a line (no bar), else:
--   shown      true
--   text       what to do now ("" while there is nothing to do)
--   line, detail, isBad, isGood, key, callsDoors, callsKneel, buttons
--              your line (busJobs.forBar; nil: none); a bus that is down and low on air: detail says so
--   doors      whether they are open (nil: no doors to open, no button)
--   kneeling   the same for kneeling
--   hasLines   the button for the line map
-- The buttons call uiDoors, uiKneel, uiLines and uiAction (busJobs.barAction).

local busBar = {}

local util, jobs, buses, busLines, busJobs

local CHECK_EVERY = 0.25 -- s between two looks at the bus

local sinceCheck = 0
local shown = nil -- what the bar shows, as JSON

-- The bus you sit in, or nil.
local function ownBus()
	local vehicle = util.ownVehicle()
	if vehicle and util.careerActive() and util.isBus(vehicle) then
		return vehicle
	end
	return nil
end

-- The bus is down: whether it has the air to get up, once it is time to (always without a line).
local function warnOfLowAir(state, bus)
	buses.readAir(bus)
	if buses.isLowOnAir(bus) and (state.callsKneel or not state.line) then
		state.text = state.line and state.text or "Raise the bus"
		state.detail, state.isBad = "Low air! Keep the engine on", true
	end
end

local function stateNow()
	local bus = ownBus()
	local state = busJobs.forBar()
	if not bus and not state then
		return {}
	end
	local hasLines = jobs.serverAllows() and #busLines.list() > 0
	state = state or { text = hasLines and not jobs.getActive() and "Pick a line" or "" }
	state.shown = true
	if bus and not state.buttons then
		buses.watch(bus)
		state.doors, state.kneeling, state.hasLines = buses.doorsOpen(bus), buses.isKneeling(bus), hasLines
		if state.kneeling then
			warnOfLowAir(state, bus)
		end
	end
	return state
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

--- A button of your line.
function busBar.uiAction(action)
	busJobs.barAction(action)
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
