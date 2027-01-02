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
--   the way there  a shortcut (bus bar, Jobs app): on foot to the bus at once, with the career's own
--                  quick travel (its price, free nearby), from SHORTCUT_FROM m away
--   the stops      the route leads from stop to stop. In the bay (busLines.isAtStop), standing still
--                  with the doors open (a bus without doors: standing still): first people get off at the
--                  rear door, then those who wait at the stop get on at the front door, one every
--                  PERSON_EVERY s (many: all within BOARD_MAX s). They are figures that walk
--                  (figures.lua); on board they sit (seats.lua), as many as the bus has places for, the
--                  others are only a number. Doors closed or the bus rolling: who walks stands still.
--                  The bus is late: one of those who wait says so, once (speechBubbles.lua)
--                  The stop is served once the last one is through the door. Doors opened with the bus
--                  parallel to the curb, close to it and its front door where people wait: a perfect stop
--                  (spotProblem). A line of light along the curb (busLines.curbOf) shows where
--                  At some stops (KNEEL_CHANCE) the last one to get on needs the bus lowered and waits for
--                  it (a bus that can't kneel: nobody does)
--                  Every later stop of the line can be served instead: the ones before are missed.
--                  So is a stop you drove past (closer than PASS_NEAR m, then farther than PASS_FAR m);
--                  only the last one can't be missed
--                  The screens in the bus show the same next stops as the bus bar
--   the timetable  (busLines.lua) runs from leaving the first stop. A stop served at most MAY_BE_LATE s
--                  (less on lines of a higher tier) after it is due is on time
--   the end        at the last stop everyone gets off, then it is handed over (jobs.handOver): the share
--                  of the stops served x what the ride left of the pay (rideRating.lua: hard landings, speeding,
--                  damage, a reset; only with people on board). On top TIPS for 5 or 4 stars, PUNCTUAL_TIP x the
--                  share of stops on time, PERFECT_TIP x the share of perfect stops and OWN_BUS_TIP
--                  (together at most the server's TIP_MAX). The bus bar shows the result with "Finish" and
--                  "Drive back" (the line's other direction, if nobody drives it: it begins at once)
--   the bus gone   (deleted, stored): the job is given up
-- The player is led by the bus bar (busBar.lua) from picking a line to the result: forBar says what it
-- shows, barAction is its buttons.

local busJobs = {}

local util, jobs, rideRating, figures, seats, buses, busLines, speechBubbles

local PAY_BASE, PAY_PER_KM, PAY_PER_STOP = 100, 80, 40
local SPAWN_RANGE = 250 -- m from the line's start: the loaner is put there
local SHORTCUT_FROM = 50 -- m from the bus: closer you walk
local PRICE_AGAIN = 50 -- m you move before the shortcut's price is worked out again (the game searches the way)
local NEAR_BUS = 50 -- m: closer the distance is the straight line, not the way by road
local RETURN_AFTER = 60 -- s after the job you may stay in the loaner, and the result shows
local RETURN_CHECK = 1 -- s between two looks whether the loaner can go
local STOP_SPEED = 0.5 -- m/s: slower counts as standing still
local PERSON_EVERY, BOARD_MAX = 0.8, 10 -- s
local EXIT_OUT, EXIT_BACK = 3, 4 -- m from the rear door people walk away: out from the bus, back at most
local WAITING_MAX = 6 -- people waiting at a stop at most
local GET_OFF_MAX = 0.5 -- share of the people on board that get off at a stop at most
local KNEEL_CHANCE = 0.3 -- how often someone at a stop needs the bus lowered
local PASS_NEAR, PASS_FAR = 30, 100 -- m
-- a perfect stop (m):
local GAP_MIN, GAP_MAX = 0.1, 0.6 -- from the bus to the curb, at its front and rear end
local GAP_DIFFERENCE = 0.3 -- between the two at most: parallel
local NOSE_WITHIN = 1 -- from where the nose belongs
local TIPS = { [5] = 0.05, [4] = 0.025 } -- by stars, as a share of the pay
local PUNCTUAL_TIP = 0.1 -- share of the pay for every stop on time
local PERFECT_TIP = 0.05 -- share of the pay for every stop being perfect
local OWN_BUS_TIP = 0.05 -- share of the pay
local MAY_BE_LATE = { 30, 25, 20, 15 } -- s after a stop is due that still count as on time, by the line's tier
local MARKER_COLOR = { 0.3, 0.75, 1 }
local LATE_WORDS = { "Finally!", "You're late!", "About time!" } -- who waits, when a late bus opens its doors
local THANKS, THANKS_CHANCE, THANKS_STARS = "Thanks!", 0.35, 4 -- who gets off, with at least so many stars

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
	showsJobs = true,
	open = function()
		util.extension("careerConvoy_lineMap").open()
	end,
}

-- the job before, while you still sit in its bus: {busId, isLoaner, left (s it stays), line, result (of
-- activeJob; nil: no pay)}
local finished = nil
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
	activeJob.nextStop, activeJob.wasNear, activeJob.saidLate = index, false, false
	activeJob.waiting = isOnTheWay and math.random(1, WAITING_MAX) or 0
	activeJob.someoneNeedsKneel = isOnTheWay and math.random() < KNEEL_CHANCE
	activeJob.gettingOff = activeJob.aboard
	if isOnTheWay then
		activeJob.gettingOff = math.random(0, math.floor(activeJob.aboard * GET_OFF_MAX))
	end
	showWaiting(activeJob)
	if index > 1 then
		busLines.showPassed(activeJob.busId, activeJob.line, index - 1)
	end
end

-- You sit in the bus: the line begins.
local function beginLine(activeJob, bus)
	activeJob.phase = "drive"
	activeJob.busId = bus:getID()
	activeJob.busPosition, activeJob.busSize = buses.middleOf(bus), buses.sizeOf(bus)
	activeJob.rating = rideRating.begin(activeJob.busId, { brakingIsFree = true })
	buses.watch(bus)
	busLines.showOn(activeJob.busId, activeJob.line)
	headFor(activeJob, 1)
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

-- How long you still are on time for the next stop (s, below 0: late).
local function timeLeft(activeJob)
	local line = activeJob.line
	return line.timetable[activeJob.nextStop] + MAY_BE_LATE[line.tier] - activeJob.sinceStart
end

-- Whether you are on time at the next stop: settled once people get off and on.
local function isOnTime(activeJob)
	if activeJob.boarding then
		return activeJob.boarding.onTime
	end
	return timeLeft(activeJob) >= 0
end

-- One of the people on the ground says something.
local function sayFrom(figure, text)
	speechBubbles.say(text, function()
		return figures.headOf(figure)
	end)
end

-- What keeps the stop from being perfect, as a hint how to stand better; nil: it is perfect.
local function spotProblem(spot)
	local closest, farthest = math.min(spot.frontGap, spot.rearGap), math.max(spot.frontGap, spot.rearGap)
	if math.abs(spot.ahead) > NOSE_WITHIN then
		local way = spot.ahead > 0 and "forward" or "back"
		return string.format("%d m %s · %.1f m to curb", math.ceil(math.abs(spot.ahead)), way, math.max(0, closest))
	elseif closest < GAP_MIN then
		return "Too close to the curb"
	elseif closest > GAP_MAX then
		return string.format("Closer: %.1f m to curb", closest)
	elseif farthest > GAP_MAX or farthest - closest > GAP_DIFFERENCE then
		return spot.frontGap > spot.rearGap and "Front too far out" or "Rear too far out"
	end
	return nil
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
		onTime = isOnTime(activeJob),
		isPerfect = activeJob.spotProblem == nil,
	}
	util.log("I", "jobs", string.format("stop %d: %d off, %d on", index, activeJob.gettingOff, activeJob.waiting))
	local speaker = activeJob.figures and activeJob.figures[1]
	if speaker and not activeJob.boarding.onTime and not activeJob.saidLate then
		activeJob.saidLate = true
		sayFrom(speaker, LATE_WORDS[math.random(#LATE_WORDS)])
	end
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

-- Whether someone at this stop can't get on until you lower the bus.
local function waitsForKneel(activeJob)
	return activeJob.boarding ~= nil and activeJob.someoneNeedsKneel and activeJob.kneeling == false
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
			local isHappy = rideRating.starsFor(rideRating.penalty(activeJob.rating)) >= THANKS_STARS
			if isHappy and math.random() < THANKS_CHANCE then
				sayFrom(leaving, THANKS)
			end
		end
		return
	end
	local boarding = activeJob.boarding
	if activeJob.waiting - #boarding.gettingOn == 1 and waitsForKneel(activeJob) then
		return
	end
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
			"job %s done: %d of %d stops, %d on time, %d perfect, %s",
			tostring(activeJob.id),
			activeJob.served,
			#activeJob.line.stops,
			activeJob.onTime,
			activeJob.perfect,
			rideRating.describe(activeJob.rating)
		)
	)
	local smooth = TIPS[rideRating.starsFor(penalty)] or 0
	local punctual = PUNCTUAL_TIP * activeJob.onTime / #activeJob.line.stops
	local perfect = PERFECT_TIP * activeJob.perfect / #activeJob.line.stops
	local ownBus = activeJob.loaner and 0 or OWN_BUS_TIP
	jobs.handOver(activeJob, payShare(activeJob, penalty), smooth + punctual + perfect + ownBus)
end

-- Everyone is off and on: on to the next stop, or the line is done.
local function finishBoarding(activeJob)
	activeJob.served = activeJob.served + 1
	activeJob.onTime = activeJob.onTime + (activeJob.boarding.onTime and 1 or 0)
	activeJob.perfect = activeJob.perfect + (activeJob.boarding.isPerfect and 1 or 0)
	endBoarding(activeJob)
	activeJob.atStop = nil
	headFor(activeJob, activeJob.nextStop + 1)
	if activeJob.nextStop > #activeJob.line.stops then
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

--== The job type ==================================================================

function busJobs.start(activeJob)
	activeJob.line = busLines.byPick(activeJob.job.pick)
	activeJob.phase, activeJob.nextStop, activeJob.served, activeJob.aboard = "toBus", 1, 0, 0
	activeJob.sinceStart, activeJob.onTime, activeJob.perfect = 0, 0, 0
	local vehicle, id = util.ownVehicle()
	if activeJob.line and vehicle and util.isBus(vehicle) then
		if finished and finished.busId == id then
			activeJob.loaner, finished = finished.isLoaner, nil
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

-- You get out of whatever you sit in. Returns false while it still drives.
local function getOut()
	return util.walkingPosition() ~= nil or gameplay_walk.setWalkingMode(true) == true
end

-- What the career's quick travel to `place` costs from where you are, or nil.
local function shortcutPrice(activeJob, myPosition, place)
	local last = activeJob.lastPrice
	if not last or jobs.distance2D(last.from, myPosition) >= PRICE_AGAIN then
		local ok, price = pcall(career_modules_quickTravel.getPriceForQuickTravel, vec3(place.x, place.y, place.z))
		last = { from = myPosition, price = ok and math.ceil(price) or nil }
		activeJob.lastPrice = last
	end
	return last.price
end

--- To your bus at once, from farther away: what the career's quick travel takes for it.
function busJobs.shortcut(activeJob)
	local myPosition = util.myPosition()
	local canTravel = rawget(_G, "career_modules_quickTravel") ~= nil
	if not (activeJob.line and canTravel and myPosition) or not busJobs.isOnTheWay(activeJob) then
		return nil
	end
	local place = busLines.besideStart(activeJob.line)
	if jobs.distance2D(myPosition, place) < SHORTCUT_FROM then
		return nil
	end
	local price = shortcutPrice(activeJob, myPosition, place)
	return price and { label = "Go to bus", icon = busJobs.icon, price = price } or nil
end

function busJobs.takeShortcut(activeJob)
	local shortcut = busJobs.shortcut(activeJob)
	if not shortcut then
		return
	end
	local balance = util.money()
	local blocked = util.travelBlocked() or (balance and balance < shortcut.price and "Not enough money.")
	if not blocked and not getOut() then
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
	if activeJob.aboard > 0 then
		rideRating.watch(activeJob.rating, bus, seconds)
	else
		rideRating.pause(activeJob.rating)
	end
	if activeJob.nextStop > 1 then
		activeJob.sinceStart = activeJob.sinceStart + seconds
	end
	local position = buses.middleOf(bus)
	activeJob.busPosition, activeJob.atStop = position, stopAt(activeJob, position)
	activeJob.doorsOpen, activeJob.kneeling = buses.doorsOpen(bus), buses.isKneeling(bus)
	if not activeJob.atStop then
		if activeJob.boarding then
			endBoarding(activeJob)
			showWaiting(activeJob) -- who is not on board waits again
		end
		watchPassing(activeJob, position)
		return
	end
	local stop = activeJob.line.stops[activeJob.atStop]
	activeJob.spotProblem =
		spotProblem(busLines.spotAt(stop, activeJob.busSize, position, bus:getDirectionVector()))
	local isStanding = util.speedOf(bus) <= STOP_SPEED
	local canBoard = isStanding and activeJob.doorsOpen ~= false
	for _, person in ipairs(activeJob.boarding and activeJob.boarding.gettingOn or {}) do
		person.waits = not canBoard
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

-- Whether you are on time, on the way with the time left: "On time · 1:20" or "Late".
local function dueText(activeJob)
	if activeJob.nextStop == 1 then
		return "First stop"
	elseif not isOnTime(activeJob) then
		return "Late"
	elseif activeJob.boarding then
		return "On time"
	end
	local left = math.floor(timeLeft(activeJob))
	return string.format("On time · %d:%02d", math.floor(left / 60), left % 60)
end

-- Who still gets off and on: "2 off, 3 on".
local function peopleText(activeJob)
	local parts = {}
	if activeJob.gettingOff > 0 then
		table.insert(parts, activeJob.gettingOff .. " off")
	end
	if activeJob.waiting > 0 then
		table.insert(parts, activeJob.waiting .. " on")
	end
	return table.concat(parts, ", ")
end

local function rideText(activeJob)
	if activeJob.nextStop == 1 then
		return "Drive gently, be on time."
	end
	return activeJob.aboard .. " on board · " .. dueText(activeJob)
end

-- Whether now is the time to lower the bus, or to raise it again.
local function callsKneel(activeJob)
	return waitsForKneel(activeJob) or activeJob.kneeling == true and not activeJob.atStop and not activeJob.doorsOpen
end

-- What to do now, in the bus: text (Jobs app) and short (the job strip, the bus bar).
local function drivingTexts(activeJob)
	if activeJob.atStop and activeJob.doorsOpen == false then
		return "Stop and open the doors", "Open the doors"
	elseif waitsForKneel(activeJob) then
		return "Lower the bus", "Lower the bus"
	elseif activeJob.boarding then
		return "Wait for the people", "Wait for the people"
	elseif activeJob.atStop then
		return "Stop the bus", "Stop the bus"
	elseif activeJob.doorsOpen then
		return "Close the doors", "Close the doors"
	elseif activeJob.kneeling then
		return "Raise the bus", "Raise the bus"
	end
	local name = activeJob.line.stops[activeJob.nextStop].name
	return "to " .. name, "Drive to " .. name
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
		if callsKneel(activeJob) then
			status.hint = "Kneel: key G"
		else
			local isDoorTime = activeJob.doorsOpen or activeJob.atStop and activeJob.doorsOpen == false
			status.hint = isDoorTime and "Doors: key O" or rideText(activeJob)
		end
	end
	return status
end

function busJobs.paid(activeJob, pay, tip)
	activeJob.result = {
		pay = pay,
		tip = tip,
		served = activeJob.served,
		perfect = activeJob.perfect,
		stars = rideRating.starsFor(rideRating.penalty(activeJob.rating)),
	}
end

function busJobs.stop(activeJob)
	endBoarding(activeJob)
	figures.remove(activeJob.figures)
	if activeJob.aboard > 0 then
		setAboard(activeJob, 0)
	end
	if activeJob.loaner or activeJob.result then
		finished = {
			busId = activeJob.busId,
			isLoaner = activeJob.loaner == true,
			left = RETURN_AFTER,
			line = activeJob.line,
			result = activeJob.result,
		}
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
		local isPerfect = activeJob.atStop == activeJob.nextStop and not activeJob.spotProblem
		jobs.drawCurb(busLines.curbOf(stop), "Stop \194\183 " .. stop.name, isPerfect)
	end
end

--== After the line ==============================================================

local function returnTrip(line)
	for _, job in ipairs(jobs.openJobsOf(busJobs.id)) do
		if job.pick == line.reverse then
			return job
		end
	end
	return nil
end

-- Every RETURN_CHECK s after the job: out of the bus or out of time, the result goes, and a loaner too.
local function watchFinished(seconds)
	finished.left = finished.left - seconds
	local _, id = util.ownVehicle()
	if id ~= finished.busId then
		if finished.isLoaner then
			removeLoaner(finished.busId)
		end
		finished = nil
	elseif finished.left <= 0 then
		if finished.isLoaner then
			getOut() -- refused while the bus still drives: again next time
		else
			finished = nil
		end
	end
end

-- "Finish": you get out and a loaner goes; your own bus you keep.
local function finish()
	jobs.closePaid()
	if finished and finished.isLoaner then
		if not getOut() then
			util.toast("warning", "Stop first.")
		end
	else
		finished = nil
	end
end

--== The bus bar =================================================================

local function distanceText(position, target)
	local distance = position and jobs.distance2D(position, target) or 0
	if distance > NEAR_BUS then
		distance = math.max(distance, util.routeLength("jobs") or 0)
	end
	if distance >= 1000 then
		return string.format("%.1f km", distance / 1000)
	end
	return jobs.roundTo(distance, distance < NEAR_BUS and 1 or 10) .. " m"
end

-- The bar on the way to your bus, before the line or after you got out.
local function wayToBusForBar(activeJob)
	local position, target = util.myPosition(), activeJob.busPosition or activeJob.job.position
	local isNear = activeJob.busId ~= nil and position ~= nil and jobs.distance2D(position, target) < SHORTCUT_FROM
	local shortcut = busJobs.shortcut(activeJob)
	local text = isNear and "Get in the bus" or "Get to your bus"
	return {
		text = busJobs.isOnTheWay(activeJob) and text or "Back to your bus",
		detail = distanceText(position, target),
		key = isNear and "F" or nil,
		buttons = shortcut and {
			{
				action = "shortcut",
				label = shortcut.label .. " · " .. (shortcut.price > 0 and util.dollars(shortcut.price) or "Free"),
				isMain = true,
			},
		} or nil,
	}
end

-- The bar while you drive the line.
local function drivingForBar(activeJob)
	local stop = activeJob.line.stops[activeJob.nextStop]
	if not stop then
		return { text = "Line done", detail = "Checking…" }
	end
	local _, text = drivingTexts(activeJob)
	local detail = dueText(activeJob)
	if waitsForKneel(activeJob) then
		detail = "Someone needs a low step"
	elseif activeJob.boarding then
		detail = peopleText(activeJob) .. " · " .. (activeJob.boarding.isPerfect and "Perfect stop!" or detail)
	elseif activeJob.atStop then
		detail = activeJob.spotProblem or "Perfect spot"
	elseif activeJob.doorsOpen then
		detail = stop.name .. " · " .. detail
	else
		detail = distanceText(activeJob.busPosition, stop.position) .. " · " .. detail
	end
	return {
		text = text,
		detail = detail,
		isGood = activeJob.atStop ~= nil and not activeJob.spotProblem,
		isBad = activeJob.nextStop > 1 and not isOnTime(activeJob),
		callsDoors = activeJob.doorsOpen == (activeJob.atStop == nil),
		callsKneel = callsKneel(activeJob),
	}
end

-- The bar after the line: what it brought, and how it goes on.
local function resultForBar(line, result, left)
	local buttons = { { action = "finish", label = "Finish" .. (left and " · " .. math.ceil(left) or "") } }
	local back = result and returnTrip(line)
	if back then
		local label = "Drive back · " .. util.dollars(back.pay)
		table.insert(buttons, { action = "driveBack", label = label, isMain = true })
	end
	if not result then
		return { text = "Line over", detail = "Leave the bus", buttons = buttons }
	end
	return {
		text = string.format("Line done: %s · %d stars", util.dollars(result.pay), result.stars),
		detail = string.format("%d of %d stops · %d perfect", result.served, #line.stops, result.perfect)
			.. (result.tip > 0 and " · +" .. util.dollars(result.tip) .. " bonus" or ""),
		buttons = buttons,
	}
end

--- What the bus bar shows (busBar.lua) about your line, or the one just done; nil: nothing.
---   line      {number, color, stops (how many), nextStop (its index), aboard (nil: not in the bus)}
---   text, detail   what to do now; how far, and whether you are on time (isBad: you are not);
---                  in the bay: how to stand better (isGood: you stand perfectly)
---   key       the key to press now, if there is no button for it
---   callsDoors, callsKneel   now is the time to open or close the doors, to lower or raise the bus
---   buttons   {{action (for barAction), label, isMain}, ...}, instead of the ones for the bus
function busJobs.forBar()
	local activeJob = jobs.getActive()
	if activeJob and activeJob.type ~= busJobs then
		return nil
	end
	local line, bar = activeJob and activeJob.line, nil
	local _, id = util.ownVehicle()
	local isDriving = false
	if activeJob and activeJob.result then
		bar = resultForBar(line, activeJob.result)
	elseif line then
		isDriving = activeJob.phase == "drive" and id == activeJob.busId
		bar = isDriving and drivingForBar(activeJob) or wayToBusForBar(activeJob)
	elseif finished and finished.busId == id then
		line = finished.line
		bar = resultForBar(line, finished.result, finished.left)
	else
		return nil
	end
	bar.line = {
		number = line.number,
		color = line.color,
		stops = #line.stops,
		nextStop = activeJob and activeJob.nextStop or #line.stops + 1,
		aboard = isDriving and activeJob.aboard or nil,
	}
	return bar
end

--- A button of the bus bar.
function busJobs.barAction(action)
	local activeJob = jobs.getActive()
	if action == "shortcut" then
		jobs.uiShortcut()
	elseif action == "finish" then
		finish()
	elseif action == "driveBack" then
		local line = activeJob and activeJob.result and activeJob.line or finished and finished.line
		local back = line and returnTrip(line)
		if back then
			jobs.uiPick(busJobs.id, back.pick)
		end
	end
end

--== Hooks =====================================================================

function busJobs.onUpdate(dtReal)
	if not finished then
		return
	end
	sinceReturnCheck = sinceReturnCheck + (tonumber(dtReal) or 0)
	if sinceReturnCheck >= RETURN_CHECK then
		local seconds = sinceReturnCheck
		sinceReturnCheck = 0
		watchFinished(seconds)
	end
end

function busJobs.onBeamMPServerLeave()
	finished = nil
end

function busJobs.onExtensionLoaded()
	util = extensions.careerConvoy_util
	jobs = extensions.careerConvoy_jobs
	rideRating = extensions.careerConvoy_rideRating
	figures = extensions.careerConvoy_figures
	seats = extensions.careerConvoy_seats
	buses = extensions.careerConvoy_buses
	busLines = extensions.careerConvoy_busLines
	speechBubbles = extensions.careerConvoy_speechBubbles
	jobs.registerType(busJobs)
end

busJobs.onInit = function()
	setExtensionUnloadMode(busJobs, "manual")
end

return busJobs
