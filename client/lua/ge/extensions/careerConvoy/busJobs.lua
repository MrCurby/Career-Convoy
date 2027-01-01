-- Career-Convoy :: bus jobs: a bus line of the map driven from its first stop to its last
--
-- A job type of the Jobs app (jobs.lua: taking, giving up, the pay). Its jobs are picked, not made
-- up: every line of the map (busLines.lua) can be driven at any time by one player (choices); the
-- server only gets a job once someone picks a line. This file brings what driving a line is about:
--   the pay        PAY_BASE + PAY_PER_KM for every km by road + PAY_PER_STOP for every stop, x
--                  client.jobPay; the line's tier (its length) says the level it needs
--   the bus        you sit in a bus of your own: that one, with a bonus (OWN_BUS_TIP). Else a loaner:
--                  the line's own bus stands at its start once you are within SPAWN_RANGE m. It is
--                  a car of yours for BeamMP: everyone sees it, and it counts towards the server's car
--                  limit (MaxCars). After the job it goes as soon as you got out; after RETURN_AFTER s
--                  you are put out of it. Another line picked while you still sit in it: you keep it
--   the way there  the Jobs app has a shortcut: on foot to the bus at once, with the career's own quick
--                  travel (its price, free nearby), from SHORTCUT_FROM m away
--   the stops      the route leads from stop to stop. In the bay (busLines.isAtStop), standing still
--                  with the doors open (a bus without doors: standing still): first people get off at the
--                  rear door, then those who wait at the stop get on at the front door, one every
--                  PERSON_EVERY s (many: all within BOARD_MAX s). They are figures that walk
--                  (figures.lua); on board they sit (seats.lua), as many as the bus has places for, the
--                  others are only a number. Doors closed or the bus rolling: who walks stands still.
--                  The stop is served once the last one is through the door
--                  Every later stop of the line can be served instead: the ones before are missed.
--                  So is a stop you drove past (closer than PASS_NEAR m, then farther than PASS_FAR m);
--                  only the last one can't be missed
--   the timetable  (busLines.lua) runs from leaving the first stop. A stop served at most LATE s after it
--                  is due is on time
--   the end        at the last stop everyone gets off, then it is handed over (jobs.handOver): the share
--                  of the stops served x what the ride left of the pay (rideRating.lua: jolts, speeding,
--                  damage, a reset with people on board). On top TIPS for 5 or 4 stars, PUNCTUAL_TIP x the
--                  share of stops on time and OWN_BUS_TIP. Then the phone rings with the return trip (the
--                  line's other direction), if nobody drives it: accepted, it begins at once
--   the bus gone   (deleted, stored): the job is given up

local busJobs = {}

local util, jobs, rideRating, figures, seats, buses, busLines

local PAY_BASE, PAY_PER_KM, PAY_PER_STOP = 100, 80, 40
local SPAWN_RANGE = 250 -- m from the line's start: the loaner is put there
local SHORTCUT_FROM = 50 -- m from the bus: closer you walk
local RETURN_AFTER = 60 -- s after the job you may stay in the loaner
local RETURN_CHECK = 1 -- s between two looks whether the loaner can go
local STOP_SPEED = 0.5 -- m/s: slower counts as standing still
local STOP_RADIUS = 6 -- m: the ring of light that shows the stop
local PERSON_EVERY, BOARD_MAX = 0.8, 10 -- s
local EXIT_OUT, EXIT_BACK = 3, 4 -- m from the rear door people walk away: out from the bus, back at most
local WAITING_MAX = 6 -- people waiting at a stop at most
local GET_OFF_MAX = 0.5 -- share of the people on board that get off at a stop at most
local PASS_NEAR, PASS_FAR = 30, 100 -- m
local TIPS = { [5] = 0.1, [4] = 0.05 } -- by stars, as a share of the pay
local PUNCTUAL_TIP = 0.1 -- share of the pay for every stop on time
local OWN_BUS_TIP = 0.05 -- share of the pay
local LATE = 30 -- s after a stop is due that still count as on time
local MARKER_COLOR = { 0.3, 0.75, 1 }
local RETURN_TRIP_CALL = "bus-return-trip" -- the id of the call

busJobs.id = "bus"
busJobs.name = "Bus"
busJobs.icon = "bus"
busJobs.branch = "commercial"
busJobs.deduction = "Missed stops or rough ride"
busJobs.bonus = "Bonus"
busJobs.steps = { "Bus", "Drive", "Paid" }
busJobs.page = {
	label = "Line map",
	icon = "route",
	open = function()
		util.extension("careerConvoy_lineMap").open()
	end,
}

-- the loaner after its job: {id, left (s you may stay in it)}
local returning = nil
local sinceReturnCheck = 0

--== The lines as jobs ============================================================

--- Every line of this map, as a job to pick.
function busJobs.choices()
	local out = {}
	for _, line in ipairs(busLines.list()) do
		local pay = PAY_BASE + PAY_PER_KM * line.length / 1000 + PAY_PER_STOP * #line.stops
		table.insert(out, {
			pick = line.pick,
			tier = line.tier,
			title = "Line " .. line.number,
			position = line.start.position,
			destination = { name = line.destination, position = line.stops[#line.stops].position },
			length = line.length,
			pay = jobs.roundTo(pay * jobs.payFactor(), 10),
			data = { stops = #line.stops },
		})
	end
	return out
end

--- The labels of a line in the Jobs app.
function busJobs.tags(job)
	return { { text = (tonumber(job.data and job.data.stops) or 0) .. " stops", kind = "group" } }
end

--== The bus =======================================================================

local function removeLoaner(id)
	local bus = be:getObjectByID(id)
	if bus then
		pcall(function()
			bus:delete()
		end)
	end
end

local function spawnLoaner(activeJob)
	local line = activeJob.line
	local start = line.start.position
	local options = buses.loanerOptions(line.vehicle.model, line.vehicle.config)
	options.pos, options.rot = vec3(start.x, start.y, start.z), line.start.rotation
	options.autoEnterVehicle = false
	local ok, bus = pcall(core_vehicles.spawnNewVehicle, line.vehicle.model, options)
	if not ok or not bus then
		util.log("E", "jobs", "could not spawn the bus: " .. tostring(bus))
		jobs.giveUp(activeJob, "No bus for this line")
		return
	end
	activeJob.busId, activeJob.loaner = bus:getID(), true
	activeJob.busPosition = util.plainVector(bus:getPosition())
end

-- The people waiting at the next stop stand there.
local function showWaiting(activeJob)
	figures.remove(activeJob.figures)
	activeJob.figures = nil
	if activeJob.waiting > 0 then
		local place = busLines.waitingPlace(activeJob.line.stops[activeJob.nextStop])
		activeJob.figures = figures.place(place.position, place.face, activeJob.waiting)
	end
end

-- Stop `index` is the next one (after the last: none is left). Some get off there, at the last one all.
local function headFor(activeJob, index)
	local isOnTheWay = index < #activeJob.line.stops
	activeJob.nextStop, activeJob.wasNear = index, false
	activeJob.waiting = isOnTheWay and math.random(1, WAITING_MAX) or 0
	activeJob.gettingOff = activeJob.aboard
	if isOnTheWay then
		activeJob.gettingOff = math.random(0, math.floor(activeJob.aboard * GET_OFF_MAX))
	end
	showWaiting(activeJob)
end

-- You sit in the bus: the line begins.
local function beginLine(activeJob, bus)
	activeJob.phase = "drive"
	activeJob.busId = bus:getID()
	activeJob.busPosition = buses.middleOf(bus)
	activeJob.rating = rideRating.begin(activeJob.busId)
	buses.watch(bus)
	busLines.showOn(bus, activeJob.line)
	headFor(activeJob, 1)
	util.toast("info", "First stop: " .. activeJob.line.stops[1].name, 5)
end

--== The stops =====================================================================

-- The stop the bus is at, from the next one on; nil: at none.
local function stopAt(activeJob, position)
	for index = activeJob.nextStop, #activeJob.line.stops do
		if busLines.isAtStop(activeJob.line.stops[index], position) then
			return index
		end
	end
	return nil
end

-- How long until the bus is due at the next stop (s, below 0: late).
local function dueIn(activeJob)
	return activeJob.line.timetable[activeJob.nextStop] - activeJob.sinceStart
end

-- People begin to get off and on at stop `index` (a later one than the next: those before are missed).
local function beginBoarding(activeJob, index)
	if index ~= activeJob.nextStop then
		headFor(activeJob, index)
	end
	local people = activeJob.gettingOff + activeJob.waiting
	activeJob.boarding = {
		every = math.min(PERSON_EVERY, BOARD_MAX / math.max(1, people)), -- s between two people
		untilNext = 0, -- s
		gettingOn = {}, -- the figures on their way to the door
		onTime = dueIn(activeJob) >= -LATE,
	}
	util.log("I", "jobs", string.format("stop %d: %d off, %d on", index, activeJob.gettingOff, activeJob.waiting))
end

-- No more boarding at this stop: who was still walking to the door is gone.
local function endBoarding(activeJob)
	if activeJob.boarding then
		figures.remove(activeJob.boarding.gettingOn)
		activeJob.boarding = nil
	end
end

-- `people` are on board now, and sit in the bus.
local function setAboard(activeJob, people)
	activeJob.aboard = people
	seats.fill(activeJob.busId, people)
end

local function getOn(activeJob)
	activeJob.waiting = activeJob.waiting - 1
	setAboard(activeJob, activeJob.aboard + 1)
end

-- The next one gets off at the rear door or, once all are off, walks to the front door to get on.
local function sendNextPerson(activeJob, bus)
	local place = busLines.waitingPlace(activeJob.line.stops[activeJob.nextStop])
	local doors = buses.doorPlaces(bus, place.position)
	if activeJob.gettingOff > 0 then
		activeJob.gettingOff = activeJob.gettingOff - 1
		setAboard(activeJob, activeJob.aboard - 1)
		local leaving, distanceBack = figures.place(doors.rear, doors.out, 1)[1], math.random() * EXIT_BACK
		if leaving then
			figures.walk(leaving, {
				x = doors.rear.x + doors.out.x * EXIT_OUT + doors.back.x * distanceBack,
				y = doors.rear.y + doors.out.y * EXIT_OUT + doors.back.y * distanceBack,
				z = doors.rear.z,
			})
		end
		return
	end
	local boarding = activeJob.boarding
	local person = figures.takeNearest(activeJob.figures or {}, doors.front)
	if person then
		figures.walk(person, doors.front)
		table.insert(boarding.gettingOn, person)
	elseif activeJob.waiting > #boarding.gettingOn then
		getOn(activeJob) -- without a figure (it could not be placed)
	end
end

-- People get off and on for `seconds`. Returns whether the last one is through the door.
local function stepBoarding(activeJob, bus, seconds)
	local boarding = activeJob.boarding
	for index = #boarding.gettingOn, 1, -1 do
		if boarding.gettingOn[index].arrived then
			table.remove(boarding.gettingOn, index)
			getOn(activeJob)
		end
	end
	boarding.untilNext = boarding.untilNext - seconds
	while boarding.untilNext <= 0 do
		boarding.untilNext = boarding.untilNext + boarding.every
		sendNextPerson(activeJob, bus)
	end
	return activeJob.gettingOff == 0 and activeJob.waiting == 0
end

-- Once per line: the bus stands at a stop with its doors closed.
local function remindOfDoors(activeJob)
	if not activeJob.reminded then
		activeJob.reminded = true
		util.log("I", "jobs", "stop " .. activeJob.atStop .. ": doors closed")
		util.toast("info", "Open the doors: key O", 5)
	end
end

-- The share of the pay earned so far: what the ride left of it, less the stops missed.
local function payShare(activeJob, penalty)
	local missed = activeJob.nextStop - 1 - activeJob.served
	return (1 - missed / #activeJob.line.stops) * (1 - penalty)
end

local function finishLine(activeJob)
	local penalty = rideRating.penalty(activeJob.rating)
	util.log(
		"I",
		"jobs",
		string.format(
			"job %s done: %d of %d stops, %d on time, %s",
			tostring(activeJob.id),
			activeJob.served,
			#activeJob.line.stops,
			activeJob.onTime,
			rideRating.describe(activeJob.rating)
		)
	)
	local smooth = TIPS[rideRating.starsFor(penalty)] or 0
	local punctual = PUNCTUAL_TIP * activeJob.onTime / #activeJob.line.stops
	local ownBus = activeJob.loaner and 0 or OWN_BUS_TIP
	jobs.handOver(activeJob, payShare(activeJob, penalty), smooth + punctual + ownBus)
end

-- Everyone is off and on: on to the next stop, or the line is done.
local function finishBoarding(activeJob)
	activeJob.served = activeJob.served + 1
	activeJob.onTime = activeJob.onTime + (activeJob.boarding.onTime and 1 or 0)
	endBoarding(activeJob)
	activeJob.atStop = nil
	headFor(activeJob, activeJob.nextStop + 1)
	local nextStop = activeJob.line.stops[activeJob.nextStop]
	if nextStop then
		util.toast("success", "Next stop: " .. nextStop.name, 4)
	else
		finishLine(activeJob)
	end
end

-- Whether the next stop was driven past: it is missed then, and the one after it is next.
local function watchPassing(activeJob, position)
	local distance = jobs.distance2D(position, activeJob.line.stops[activeJob.nextStop].position)
	activeJob.wasNear = activeJob.wasNear or distance <= PASS_NEAR
	if activeJob.wasNear and distance > PASS_FAR and activeJob.nextStop < #activeJob.line.stops then
		headFor(activeJob, activeJob.nextStop + 1)
		util.toast("warning", "Stop missed – less pay", 4)
	end
end

--== The return trip ===============================================================

-- The phone rings with the line's other direction, if you could drive it now.
local function offerReturnTrip(line)
	local phone = util.extension("careerConvoy_phone")
	for _, job in ipairs(phone and jobs.openJobsOf(busJobs.id) or {}) do
		if job.pick == line.reverse then
			phone.ring({
				id = RETURN_TRIP_CALL,
				title = "Return trip",
				text = job.title .. " to " .. job.destination.name,
				detail = job.data.stops .. " stops · " .. util.dollars(job.pay),
				icon = busJobs.icon,
				open = { app = "jobs", page = busJobs.id },
				onAnswer = function(accepted)
					if accepted then
						jobs.uiPick(busJobs.id, job.pick)
					end
				end,
			})
		end
	end
end

local function hangUpReturnTrip()
	local phone = util.extension("careerConvoy_phone")
	if phone then
		phone.hangUp(RETURN_TRIP_CALL)
	end
end

--== The job type ==================================================================

function busJobs.start(activeJob)
	activeJob.line = busLines.byPick(activeJob.job.pick)
	activeJob.phase, activeJob.nextStop, activeJob.served, activeJob.aboard = "toBus", 1, 0, 0
	activeJob.sinceStart, activeJob.onTime = 0, 0
	hangUpReturnTrip()
	local vehicle, id = util.ownVehicle()
	if activeJob.line and vehicle and util.vehicleKind(util.modelOf(vehicle)) == "bus" then
		if returning and returning.id == id then
			activeJob.loaner, returning = true, nil
		end
		beginLine(activeJob, vehicle)
	end
end

-- On the way to the bus: it is put at the line's start once you are near; you get in, and it begins.
local function stepToBus(activeJob)
	local myPosition = util.myPosition()
	if not activeJob.busId then
		if myPosition and jobs.distance2D(myPosition, activeJob.line.start.position) <= SPAWN_RANGE then
			spawnLoaner(activeJob)
		end
		return
	end
	local vehicle, id = util.ownVehicle()
	if id == activeJob.busId then
		beginLine(activeJob, vehicle)
	end
end

function busJobs.isOnTheWay(activeJob)
	return activeJob.phase == "toBus"
end

--- To your bus at once, from farther away: what the career's quick travel takes for it.
function busJobs.shortcut(activeJob)
	local myPosition = util.myPosition()
	local quickTravel = rawget(_G, "career_modules_quickTravel")
	if not (activeJob.line and quickTravel and myPosition) or not busJobs.isOnTheWay(activeJob) then
		return nil
	end
	local place = busLines.besideStart(activeJob.line)
	if jobs.distance2D(myPosition, place) < SHORTCUT_FROM then
		return nil
	end
	local ok, price = pcall(quickTravel.getPriceForQuickTravel, vec3(place.x, place.y, place.z))
	return ok and { label = "Go to bus", icon = busJobs.icon, price = math.ceil(price) } or nil
end

function busJobs.takeShortcut(activeJob)
	local shortcut = busJobs.shortcut(activeJob)
	if not shortcut then
		return
	end
	local balance = util.money()
	local blocked = util.travelBlocked() or (balance and balance < shortcut.price and "Not enough money.")
	if not blocked and not (util.walkingPosition() or gameplay_walk.setWalkingMode(true)) then
		blocked = "Stop first."
	end
	if blocked then
		util.toast("warning", blocked)
		return
	end
	local place = busLines.besideStart(activeJob.line)
	career_modules_quickTravel.quickTravelToPos(vec3(place.x, place.y, place.z), true, "Ride to your bus")
end

function busJobs.step(activeJob, seconds)
	if not activeJob.line then
		jobs.giveUp(activeJob, "Line not found")
		return
	end
	local bus = activeJob.busId and be:getObjectByID(activeJob.busId)
	if activeJob.busId and not bus then
		jobs.giveUp(activeJob, "Bus gone – line over")
		return
	end
	if activeJob.phase == "toBus" then
		stepToBus(activeJob)
		return
	end
	rideRating.watch(activeJob.rating, bus, seconds)
	if activeJob.nextStop > 1 then
		activeJob.sinceStart = activeJob.sinceStart + seconds
	end
	local position = buses.middleOf(bus)
	activeJob.busPosition, activeJob.atStop = position, stopAt(activeJob, position)
	activeJob.doorsOpen = buses.doorsOpen(bus)
	if not activeJob.atStop then
		if activeJob.boarding then
			endBoarding(activeJob)
			showWaiting(activeJob) -- who is not on board waits again
		end
		watchPassing(activeJob, position)
		return
	end
	local isStanding = util.speedOf(bus) <= STOP_SPEED
	local canBoard = isStanding and activeJob.doorsOpen ~= false
	for _, person in ipairs(activeJob.boarding and activeJob.boarding.gettingOn or {}) do
		person.waits = not canBoard
	end
	if isStanding and not canBoard then
		remindOfDoors(activeJob)
	end
	if not canBoard then
		return
	end
	if not activeJob.boarding then
		beginBoarding(activeJob, activeJob.atStop)
	end
	if stepBoarding(activeJob, bus, seconds) then
		finishBoarding(activeJob)
	end
end

-- When the bus is due at the next stop: "due in 1:20" or "0:40 late".
local function dueText(activeJob)
	if activeJob.nextStop == 1 then
		return "First stop"
	end
	local left = math.floor(dueIn(activeJob))
	local time = string.format("%d:%02d", math.floor(math.abs(left) / 60), math.abs(left) % 60)
	return left >= 0 and "due in " .. time or time .. " late"
end

local function rideText(activeJob)
	if activeJob.nextStop == 1 then
		return "Drive gently, be on time."
	end
	return activeJob.aboard .. " on board · " .. dueText(activeJob)
end

-- What to do now, in the bus: text (Jobs app) and short (the job strip, the bus bar).
local function drivingTexts(activeJob)
	if activeJob.atStop and activeJob.doorsOpen == false then
		return "Stop and open the doors", "Open the doors"
	elseif activeJob.boarding then
		local people = string.format("%d off, %d on – wait", activeJob.gettingOff, activeJob.waiting)
		return people, people
	elseif activeJob.atStop then
		return "Stop the bus", "Stop the bus"
	elseif activeJob.doorsOpen then
		return "Close the doors", "Close the doors"
	end
	local name = activeJob.line.stops[activeJob.nextStop].name
	return "to " .. name, "Drive to " .. name
end

--- The line you drive in the bus `id`, as the bus bar takes it (busBar.lua); nil: none.
---   number, color, stops (how many), nextStop (its index), aboard
---   text, detail   what to do now; the next stop and when you are due there (late: you are)
---   callsDoors     now is the time to open or close the doors
function busJobs.lineOnBus(id)
	local activeJob = jobs.getActive()
	local isDriven = activeJob and activeJob.type == busJobs and activeJob.phase == "drive" and activeJob.busId == id
	local stop = isDriven and activeJob.line.stops[activeJob.nextStop]
	if not stop then
		return nil
	end
	local _, text = drivingTexts(activeJob)
	local due = dueText(activeJob)
	return {
		number = activeJob.line.number,
		color = activeJob.line.color,
		stops = #activeJob.line.stops,
		nextStop = activeJob.nextStop,
		aboard = activeJob.aboard,
		text = text,
		detail = (activeJob.atStop or activeJob.doorsOpen) and stop.name .. " · " .. due or due,
		late = activeJob.nextStop > 1 and dueIn(activeJob) < 0,
		callsDoors = activeJob.doorsOpen == (activeJob.atStop == nil),
	}
end

function busJobs.status(activeJob)
	if activeJob.phase == "toBus" then
		return {
			step = 0,
			target = activeJob.busPosition or activeJob.job.position,
			text = "to your bus",
			short = "Go to your bus",
			hint = activeJob.busId and "Get in the bus." or "It waits at the line's start.",
		}
	end
	local penalty = rideRating.penalty(activeJob.rating)
	local status = { step = 1, share = payShare(activeJob, penalty), stars = rideRating.starsFor(penalty) }
	local _, id = util.ownVehicle()
	if id ~= activeJob.busId then
		-- the same target as long as you are out of the bus: a new one would set the route again
		activeJob.leftBusAt = activeJob.leftBusAt or activeJob.busPosition
		status.target = activeJob.leftBusAt
		status.text, status.short = "back to your bus", "Back to your bus"
		return status
	end
	activeJob.leftBusAt = nil
	local stop = activeJob.line.stops[activeJob.nextStop]
	if stop then
		status.target, status.from = stop.position, activeJob.busPosition
		status.inZone = activeJob.boarding ~= nil
		status.text, status.short = drivingTexts(activeJob)
		status.hint = (activeJob.atStop or activeJob.doorsOpen) and "Doors: key O" or rideText(activeJob)
	end
	return status
end

function busJobs.stop(activeJob)
	endBoarding(activeJob)
	figures.remove(activeJob.figures)
	if activeJob.aboard > 0 then
		setAboard(activeJob, 0)
	end
	if activeJob.loaner then
		returning = { id = activeJob.busId, left = RETURN_AFTER }
	end
	if activeJob.paidAt then
		offerReturnTrip(activeJob.line)
	end
end

-- a reset (R) with people on board: a rough ride
function busJobs.vehicleReset(activeJob, id)
	if activeJob.phase == "drive" and id == activeJob.busId and activeJob.aboard > 0 then
		rideRating.markRough(activeJob.rating)
	end
end

function busJobs.draw(activeJob)
	if activeJob.phase == "toBus" then
		jobs.drawMarker(activeJob.busPosition or activeJob.job.position, MARKER_COLOR)
		return
	end
	local stop = activeJob.line.stops[activeJob.nextStop]
	if stop then
		jobs.drawDropOff(stop.position, STOP_RADIUS, stop.name, activeJob.boarding ~= nil, "Stop")
	end
end

--== The loaner goes back ========================================================

-- Once a second after the job: the loaner goes when you are out of it, and you get out in time.
local function returnLoaner(seconds)
	local _, id = util.ownVehicle()
	if id ~= returning.id then
		removeLoaner(returning.id)
		returning = nil
		return
	end
	if returning.left == RETURN_AFTER then
		util.toast("info", "Line done – leave the bus", 6)
	end
	returning.left = returning.left - seconds
	if returning.left <= 0 then
		gameplay_walk.setWalkingMode(true) -- refused while the bus still drives: again next time
	end
end

--== Hooks =====================================================================

function busJobs.onUpdate(dtReal)
	if not returning then
		return
	end
	sinceReturnCheck = sinceReturnCheck + (tonumber(dtReal) or 0)
	if sinceReturnCheck >= RETURN_CHECK then
		local seconds = sinceReturnCheck
		sinceReturnCheck = 0
		returnLoaner(seconds)
	end
end

function busJobs.onBeamMPServerLeave()
	returning = nil
end

function busJobs.onExtensionLoaded()
	util = extensions.careerConvoy_util
	jobs = extensions.careerConvoy_jobs
	rideRating = extensions.careerConvoy_rideRating
	figures = extensions.careerConvoy_figures
	seats = extensions.careerConvoy_seats
	buses = extensions.careerConvoy_buses
	busLines = extensions.careerConvoy_busLines
	jobs.registerType(busJobs)
end

busJobs.onInit = function()
	setExtensionUnloadMode(busJobs, "manual")
end

return busJobs
