-- Career-Convoy :: jobs: the shared job list and the Jobs app, for every kind of job
--
-- The server keeps one list of jobs for everyone (server.jobs, see the server's jobs.lua). This file is
-- what all jobs have in common. What a job is about comes from its job type, an extension that
-- registers itself here (registerType): towJobs.lua (towing jobs), taxiJobs.lua (taxi rides), cashJobs.lua
-- (cash transport), busJobs.lua (bus lines). A job type:
--   id               short name, sent with every job ("tow")
--   name             its name in the Jobs app ("Towing") and in the money history ("Towing job: <title>")
--   icon             the icon of its jobs in the Jobs app (an icon of ui/careerConvoy/icons.svg, e.g. "tow")
--   branch           optional: the career branch whose XP a job also gives, next to the game's
--                    BeamXP ("commercial"): the branch whose attribute key, id or path id is or
--                    ends with it (career_branches; the names change between game versions).
--                    No branch XP if the career has no such branch
--   deduction        optional: the hint in the pay's toast when pay was held back and there was no
--                    tip: "Job done: +$450 · +40 XP · Rough ride"; default "Damage"
--   bonus            optional: the hint in the pay's toast for a tip, with its amount: "Job done:
--                    +$480 · +40 XP · Smooth ride bonus +$60"; default "Tip"
--   steps            the steps of a job in the Jobs app, e.g. {"Pick up", "Tow", "Paid"}; the last
--                    one is reached when the pay arrives
--   generate(tier)   makes up a job of this tier (1 easy .. 4 hard, see the server's levels.lua) on
--                    this map: {title, position, destination, length, pay, data} (destination: see
--                    jobs.destinationAt)
--                    (position: where it starts; pay: at level 1; data: the type's own fields, the server passes them
--                    on), or nil and why not. Not for a job type with choices
--   choices()        instead of generate: the jobs a player can pick at any time, a list of what
--                    generate gives, each with its tier and pick (a short id of its own, "line5a"). The
--                    app lists them like open jobs; picking one (uiPick) makes the job on the server,
--                    whose jobs.lua must know the type as picked (PICKED). {}: none on this map, and the
--                    job type isn't in the app
--   iconOf(job)      optional: the icon of this job in the Jobs app (an icon of icons.svg, e.g. "pickup");
--                    nil: the type's icon
--   page             optional: a page of its own (pages.lua), opened with a button at the top of the job
--                    type's page in the Jobs app: {label, icon (of icons.svg), open(), showsJobs (true: the
--                    page shows the type's jobs, the app doesn't list them again)}
--   tags(job)        short labels for the job in the app: {{text, kind}} (kind picks the color)
--   start(activeJob) the job is yours: activeJob = {id, job}; the type keeps its own state in it
--   step(activeJob, seconds)  every CHECK_EVERY s until it is handed over; calls
--                    jobs.handOver(activeJob, share, tip, fine, xpShare)
--                    when the job is done (share: how much of the pay was earned, 0..1 – less after
--                    damage, for example; tip: optional, a tip on top as a share of the pay; fine:
--                    optional, $ the job costs on top, up to the job type's fineMax on the server –
--                    the pay can go below 0; xpShare: optional, the share of the XP, default share;
--                    the server turns it into money and XP); or jobs.giveUp(activeJob, message)
--                    when the job can't go on (no pay, open again for everyone)
--   status(activeJob)  {step (0-based index into steps), text (Jobs app), short (the job strip),
--                    target (position: the route and the distance in the app), from (position the distance
--                    is measured from; default: you), hint (optional), inZone (optional),
--                    share (optional: the share of the pay earned so far, 0..1: the app shows the
--                    pay as it is now), stars (optional: a rating, 1..5, shown as stars)}
--   isOnTheWay(activeJob)  optional: you still have to get to where the job begins: until then you can
--                    call a car (garage.lua). Without it: no car during the job
--   shortcut(activeJob)  optional: a button on your job in the Jobs app that saves you a way:
--                    {label, icon (of icons.svg), price ($)}, or nil while there is none; a click calls
--   takeShortcut(activeJob)
--   paid(activeJob, pay, tip)  optional: the pay arrived ($ with the tip, $ of it the tip)
--   stop(activeJob)  the job ends here (paid, given up, taken away, no answer): clean up
--   draw(activeJob)  optional, every frame: markers in the world
--   vehicleReset(activeJob, id)  optional: a vehicle was reset (R)
--   isOnDuty(), setOnDuty(on)  optional: an "On duty" switch on its page in the Jobs app (taxi:
--                    while on duty, rides nearby call you; removing the Jobs app puts every type
--                    off duty); openJobsOf gives it the jobs to call about
-- (Not named like the game's hooks – onUpdate, onVehicleResetted, ... – the game calls those on
-- every extension.)
--
-- Common to all jobs:
--   making one up  this client tells the server its job types (convoy_jobsRequest {types}); when jobs
--                  are missing, the server asks one player for a job of a type and tier
--                  (convoy_jobGenerate {type, tier}); this client asks that job type and sends the job
--                  (convoy_jobOffer). The helpers below find places for it (randomRoadside,
--                  inTown, farFromVehicles, pickDestination, roadLength); roadsideNear also puts a
--                  car you call from the Garage app (garage.lua) at the roadside
--   levels         every player has a level per job type; the server keeps it and decides (the
--                  server's levels.lua): which tiers you can take, your pay, the XP. The Jobs app has a
--                  section per job type with your level in it and its jobs by level, the ones you
--                  can't take yet at the bottom.
--                  The last levels the server sent are kept in the career save (LEVELS_FILE), to
--                  show them before the server's list has arrived
--   licenses       a job type can need a license (the server's licenses.lua): the server refuses its jobs
--                  without it; the app greys them out and offers the route to the license office
--                  (licenses.lua)
--   taking         convoy_jobTake, the server gives it to the first one; then the type's start() and
--                  the route to its status target (updated whenever the target changes)
--   giving up      convoy_jobGiveUp; a job the server takes away (out of time, switched off) ends too
--   handing over   handOver -> convoy_jobDone with the share, tip, fine and xpShare; without the
--                  server's answer within PAID_WAIT s the job ends here (a pay the server did book
--                  still arrives later)
--   the pay        convoy_jobPaid: credited to the career (playerAttributes; below 0: debited), the
--                  career is saved and the server gets convoy_jobPaidAck; until then it sends the
--                  pay again (also after a crash or reconnect, see the server's payouts.lua). Each
--                  payout is credited once, with the job's XP also as the game's BeamXP (and branch
--                  XP). The type's stop() follows REMOVE_AFTER s later
--
-- Settings: server.jobs (on/off, also the Jobs app), server.jobsOpen, server.jobTimeoutMinutes,
-- server.jobPayMax (server); client.jobPay (factor on the pay, payFactor).
--
-- Messages: the server's jobs.lua and payouts.lua (convoy_jobPaid).

local jobs = {}

local util

local PAID_WAIT = 15 -- s for the server's answer to convoy_jobDone; then the job ends here
local REMOVE_AFTER = 6 -- s after paying, the job ends (the type's stop())
local CHECK_EVERY = 0.25 -- s between two checks of the job
local PUSH_EVERY = 1 -- s between two app updates while the phone is out
local ROUTE_MOVE = 0.05 -- share of a drive distance you move before the app works it out again
local ROUTE_MOVE_MIN = 50 -- m: at least this far
local ROUTES_PER_PUSH = 4 -- drive distances worked out at most per app update (each searches the roads)
local LEVELS_FILE = "/career/careerConvoyJobLevels.json" -- in the career save: a copy of your levels
-- places beside the road (randomRoadside)
local MIN_ROAD_RADIUS = 2.5 -- m: half the width of a road the place may be on
local MIN_DRIVABILITY = 0.6 -- the road must be a normal road (not a dirt track)
local ROADSIDE = 1.8 -- m beyond the road's edge
local SIDE_CLEAR = 1.2 -- m free beyond the spot (half a car's width)
local GROUND_STEP = 1.5 -- m the roadside's ground may be above or below the road
local RAY_HEIGHT = 1 -- m above the road the rays start (above curbs, below a tunnel's roof)
local DEST_NEAREST = 400 -- m: a destination at least this far away when none fits (pickDestination)
local ROAD_FACTOR = 1.3 -- without a way by road: roads are about this much longer than the straight line
local MARKER_RANGE = 250 -- m: the markers in the world show within this distance
-- the town of a map (inTown): where road junctions are densest
local TOWN_CELL = 200 -- m: junctions are counted in a grid of this size, each with its 8 neighbours
local TOWN_SHARE = 0.3 -- in town: at least this share of the most junctions anywhere on the map
local TOWN_MIN_JUNCTIONS = 15 -- in town: at least this many junctions around (fewer: the map has no town)

local types = {} -- id -> job type
local typeOrder = {} -- ids, in the order they registered
local roads = nil -- the map's road network worked out once (roadsOf): {nodes, neighbours, cells,
-- needed, names, town, out}
local list = {} -- jobs from the server (convoy_jobs)
local levels = {} -- your levels from the server (its levels.levelsFor): type -> {level, xp, from, to, ...}
local enabled = false
local active = nil -- your job: {id, job, type, doneSent, doneAt, paidAt, route}
-- and the type's own fields
-- payout ids already credited: a payout the server sends again is only confirmed. Kept when leaving
-- the server, so a payout sent again after a reconnect isn't credited twice.
local creditedPayouts = {}
local clock = 0
local sinceCheck, sincePush = 0, 0
local routes = {} -- drive distances for the app: key -> {from, to, distance}
local pushApp -- defined with the app below

--== Helpers for the job types ====================================================

function jobs.distance2D(from, to)
	local offsetX, offsetY = from.x - to.x, from.y - to.y
	return math.sqrt(offsetX * offsetX + offsetY * offsetY)
end
local distance2D = jobs.distance2D

--- The game's way by road from `from` to `to` (map.getPointToPointPath, which also finds where to join
--- and leave the roads): the road points on it ({{x, y, z}, ...}) and its length (m). nil without a
--- road map or a way.
function jobs.drivePath(from, to)
	if
		not (
			map
			and type(map.getPointToPointPath) == "function"
			and type(map.getPathLen) == "function"
			and type(map.getMap) == "function"
			and type(vec3) == "function"
		)
	then
		return nil
	end
	local ok, path = pcall(map.getPointToPointPath, vec3(from.x, from.y, from.z or 0), vec3(to.x, to.y, to.z or 0))
	if not ok or type(path) ~= "table" or #path == 0 then
		return nil
	end
	local nodes, points = map.getMap().nodes, {}
	for _, name in ipairs(path) do
		table.insert(points, nodes[name] and util.plainVector(nodes[name].pos) or nil)
	end
	if #points < #path then
		return nil
	end
	return points, map.getPathLen(path)
end

--- The distance from `from` to `to` by road (m): the way between them and the bits off the road at
--- both ends. nil without a road map or a way.
function jobs.driveDistance(from, to)
	local points, length = jobs.drivePath(from, to)
	if not points then
		return nil
	end
	return util.distance(from, points[1]) + length + util.distance(points[#points], to)
end

--- client.jobPay: the server's factor on every pay (0..10, default 1).
function jobs.payFactor()
	return util.numberSetting("jobPay", 1, 0, 10)
end

function jobs.roundTo(value, step)
	return math.floor(value / step + 0.5) * step
end

--- The length of a drive from `from` to `to` (m, rounded to 10): by road, else the straight line x ROAD_FACTOR.
function jobs.roadLength(from, to)
	return jobs.roundTo(jobs.driveDistance(from, to) or distance2D(from, to) * ROAD_FACTOR, 10)
end

--- The settings of `tier` in a job type's list of tiers (clamped to the list).
function jobs.tierSettings(tiers, tier)
	return tiers[math.max(1, math.min(#tiers, tonumber(tier) or 1))]
end

-- road nodes a place beside the road may be at: wide enough, on a normal road (cached per map)
-- The junctions in grid cell (cellX, cellY) of `cells` and its 8 neighbours.
local function junctionsAround(cells, cellX, cellY)
	local count = 0
	for columnX = cellX - 1, cellX + 1 do
		local column = cells[columnX]
		for rowY = cellY - 1, cellY + 1 do
			count = count + (column and column[rowY] or 0)
		end
	end
	return count
end

local function cellOf(position)
	return math.floor(position.x / TOWN_CELL), math.floor(position.y / TOWN_CELL)
end

-- The map's road network `nodes` (map.getMap().nodes), worked out once:
--   neighbours  name -> the names of the nodes a normal car can drive to from it (sorted). The game
--               keeps each link at one of its two ends only, so both ends are looked at
--   cells       the junctions (3 or more neighbours) per grid cell; `needed`: how many around a
--               place make it a town (TOWN_SHARE of the most anywhere, at least TOWN_MIN_JUNCTIONS)
--   names       the road nodes a place beside the road may be at (wide enough, drivable), sorted:
--               the same order on every PC; `town` and `out`: those in town and outside it
local function roadsOf(nodes)
	if roads and roads.nodes == nodes then
		return roads
	end
	local neighbours = {}
	local function link(from, to)
		neighbours[from] = neighbours[from] or {}
		neighbours[from][to] = true
	end
	for name, node in pairs(nodes) do
		for other, linkInfo in pairs(type(node) == "table" and type(node.links) == "table" and node.links or {}) do
			if
				type(linkInfo) == "table"
				and (tonumber(linkInfo.drivability) or 0) >= MIN_DRIVABILITY
				and nodes[other]
			then
				link(name, other)
				link(other, name)
			end
		end
	end
	local function byName(first, second)
		return tostring(first) < tostring(second)
	end
	local cells = {}
	for name, set in pairs(neighbours) do
		local list = {}
		for other in pairs(set) do
			table.insert(list, other)
		end
		table.sort(list, byName)
		neighbours[name] = list
		local position = util.plainVector(nodes[name].pos)
		if position and #list >= 3 then
			local cellX, cellY = cellOf(position)
			cells[cellX] = cells[cellX] or {}
			cells[cellX][cellY] = (cells[cellX][cellY] or 0) + 1
		end
	end
	local most = 0
	for cellX, column in pairs(cells) do
		for cellY in pairs(column) do
			most = math.max(most, junctionsAround(cells, cellX, cellY))
		end
	end
	local needed = math.max(TOWN_MIN_JUNCTIONS, most * TOWN_SHARE)
	local names, town, out = {}, {}, {}
	for name in pairs(neighbours) do
		local node = nodes[name]
		if util.plainVector(node.pos) and (tonumber(node.radius) or 0) >= MIN_ROAD_RADIUS then
			table.insert(names, name)
		end
	end
	table.sort(names, byName)
	for _, name in ipairs(names) do
		local cellX, cellY = cellOf(util.plainVector(nodes[name].pos))
		table.insert(junctionsAround(cells, cellX, cellY) >= needed and town or out, name)
	end
	roads = {
		nodes = nodes,
		neighbours = neighbours,
		cells = cells,
		needed = needed,
		names = names,
		town = town,
		out = out,
	}
	util.log(
		"I",
		"jobs",
		string.format(
			"roads: %d places beside them, %d in town (%d junctions around at most, %d make a town)",
			#names,
			#town,
			most,
			math.ceil(needed)
		)
	)
	return roads
end

-- The map's road network, worked out (roadsOf), or nil without one.
local function mapRoads()
	local nodes = map and type(map.getMap) == "function" and map.getMap().nodes
	return type(nodes) == "table" and roadsOf(nodes) or nil
end

--- Whether this map has a town (inTown).
function jobs.hasTown()
	local network = mapRoads()
	return network ~= nil and #network.town > 0
end

--- Whether `position` ({x, y}) is in a town of this map: road junctions are dense there (roadsOf). A map
--- without a town: false everywhere.
function jobs.inTown(position)
	local network = position and mapRoads()
	if not network then
		return false
	end
	local cellX, cellY = cellOf(position)
	return junctionsAround(network.cells, cellX, cellY) >= network.needed
end

-- The spot `side` m from the road point `roadPoint` towards `out` (x, y, length 1) with its ground, or nil
-- when something stands in the way or there is no ground at about the road's height.
local function freeSpot(roadPoint, out, side)
	local from = vec3(roadPoint.x, roadPoint.y, roadPoint.z + RAY_HEIGHT)
	if util.castRay(from, vec3(out.x, out.y, 0), side + SIDE_CLEAR) then
		return nil
	end
	local spot = { x = roadPoint.x + out.x * side, y = roadPoint.y + out.y * side, z = roadPoint.z }
	spot.z = util.groundHeight(spot, RAY_HEIGHT, GROUND_STEP)
	return spot.z and spot or nil
end

-- Where on the roadside of this node a car can stand: {position, direction} or nil. The right side of the
-- road first, else the left.
local function roadside(network, name)
	local node = network.nodes[name]
	local nodePosition = node and util.plainVector(node.pos)
	if not nodePosition then
		return nil
	end
	for _, other in ipairs(network.neighbours[name] or {}) do
		local otherPosition = util.plainVector(network.nodes[other].pos)
		if otherPosition then
			local directionX, directionY = otherPosition.x - nodePosition.x, otherPosition.y - nodePosition.y
			local length = math.sqrt(directionX * directionX + directionY * directionY)
			if length > 1 then
				directionX, directionY = directionX / length, directionY / length
				local side = tonumber(node.radius) + ROADSIDE
				for _, sideSign in ipairs({ 1, -1 }) do
					local spot = freeSpot(nodePosition, { x = directionY * sideSign, y = -directionX * sideSign }, side)
					if spot then
						return { position = spot, direction = { x = directionX * sideSign, y = directionY * sideSign } }
					end
				end
				return nil
			end
		end
	end
	return nil
end

--- A place beside a normal road at a random road node of this map: {position, direction (along the road)}, or
--- nil (that node has no free side: try again) and why. ROADSIDE m beyond the road's edge, on the
--- side that is free: nothing stands between the road and the spot (a tunnel wall, a rock: a ray at
--- car height) and there is ground at about the road's height (GROUND_STEP). The right side first.
--- `town`: true only in town, false only outside (inTown); nil, or none there: anywhere.
function jobs.randomRoadside(town)
	local network = mapRoads()
	if not network then
		return nil, "no road network"
	end
	local names = network.names
	if town ~= nil and #network[town and "town" or "out"] > 0 then
		names = network[town and "town" or "out"]
	end
	if #names == 0 then
		return nil, "no normal roads"
	end
	return roadside(network, names[math.random(#names)])
end

--- The nearest place beside a normal road between `minimum` and `maximum` m from `from` (in a
--- straight line), like randomRoadside: {position, direction (along the road)}, or nil. `isFree`
--- (optional): a place it refuses (another car stands there) is skipped. At most `tries` road
--- nodes are looked at (each casts rays), nearest first.
function jobs.roadsideNear(from, minimum, maximum, isFree, tries)
	local network = mapRoads()
	if not network then
		return nil
	end
	local candidates = {}
	for _, name in ipairs(network.names) do
		local position = util.plainVector(network.nodes[name].pos)
		local distance = position and distance2D(position, from)
		if distance and distance >= minimum and distance <= maximum then
			table.insert(candidates, { name = name, distance = distance })
		end
	end
	table.sort(candidates, function(first, second)
		return first.distance < second.distance
	end)
	for index = 1, math.min(#candidates, tries or #candidates) do
		local place = roadside(network, candidates[index].name)
		if place and (not isFree or isFree(place)) then
			return place
		end
	end
	return nil
end

--- The points on normal roads (road nodes, wide enough, drivable) between `minimum` and `maximum` m
--- from `from` in a straight line: {{x, y, z}, ...}, empty without a road network.
function jobs.roadPointsBetween(from, minimum, maximum)
	local network, points = mapRoads(), {}
	for _, name in ipairs(network and network.names or {}) do
		local position = util.plainVector(network.nodes[name].pos)
		local distance = position and distance2D(position, from)
		if distance and distance >= minimum and distance <= maximum then
			table.insert(points, position)
		end
	end
	return points
end

--- Whether no vehicle is within `range` m of `position`.
function jobs.farFromVehicles(position, range)
	local count = type(be.getObjectCount) == "function" and be:getObjectCount() or 0
	for index = 0, count - 1 do
		local vehicle = be:getObject(index)
		local vehiclePosition = vehicle
			and type(vehicle.getPosition) == "function"
			and util.plainVector(vehicle:getPosition())
		if vehiclePosition and distance2D(vehiclePosition, position) < range then
			return false
		end
	end
	return true
end

--- A job's destination at `place` ({name, nameKey, position}); near: only near it ("Near ...").
--- nameKey is the game's text key of the name, so every PC shows it in its own language.
function jobs.destinationAt(place, near)
	return {
		name = near and ("Near " .. place.name) or place.name,
		nameKey = place.nameKey,
		near = near or nil,
		position = place.position,
	}
end

--- The name of a destination in this PC's language (the sender's name if the key has no text here).
function jobs.destinationName(destination)
	local translated = util.translate(destination.nameKey)
	if not translated then
		return destination.name
	end
	return destination.near and ("Near " .. translated) or translated
end

--- A destination for a job starting at `from`: one of `places` ({name, nameKey, position}) between `minimum` and `maximum` m
--- away in a straight line; none there (a small map): the one nearest to that range, at least
--- DEST_NEAREST m away. {place, distance} or nil.
function jobs.pickDestination(places, from, minimum, maximum)
	local fitting, nearest, miss = {}, nil, math.huge
	for _, place in ipairs(places) do
		local distance = distance2D(place.position, from)
		if distance >= minimum and distance <= maximum then
			table.insert(fitting, { place = place, distance = distance })
		end
		local outOfRange = distance < minimum and minimum - distance or math.max(0, distance - maximum)
		if distance >= DEST_NEAREST and outOfRange < miss then
			nearest, miss = { place = place, distance = distance }, outOfRange
		end
	end
	return #fitting > 0 and fitting[math.random(#fitting)] or nearest
end

--- The map's facilities of these kinds ({"garages", ...}) as places {name, nameKey (the game's text key),
--- position (the middle of their doors)}; the first kind that has any wins. All kinds without `kinds`.
function jobs.facilityPlaces(kinds)
	local data = util.facilities()
	if not data then
		return {}
	end
	local order = kinds
	if not order then
		order = {}
		for kind in pairs(data) do
			table.insert(order, kind)
		end
		table.sort(order) -- the same order on every PC
	end
	local places = {}
	for _, kind in ipairs(order) do
		for _, facility in pairs(type(data[kind]) == "table" and data[kind] or {}) do
			local doorPosition = type(facility) == "table" and util.facilityDoor(facility)
			if doorPosition then
				table.insert(places, {
					name = util.translate(facility.name)
						or (type(facility.name) == "string" and facility.name)
						or tostring(facility.id),
					nameKey = type(facility.name) == "string" and facility.name or nil,
					position = doorPosition,
				})
			end
		end
		if kinds and #places > 0 then
			break
		end
	end
	return places
end

function jobs.sendToVehicle(id, command)
	local vehicle = id and be:getObjectByID(id)
	if vehicle and type(vehicle.queueLuaCommand) == "function" then
		-- guarded by the vehicle module the command calls (e.g. careerConvoyTowJobs)
		local module = command:match("^([%w_]+)%.") or "careerConvoyTowJobs"
		vehicle:queueLuaCommand("if " .. module .. " then " .. command .. " end")
	end
end

-- Every job for you: the server's list, and the jobs that can be picked (choices) as the server would
-- list them for your level, except those someone is on.
local function allJobs()
	local out, onIt = {}, {}
	if not enabled then
		return out
	end
	for _, job in ipairs(list) do
		table.insert(out, job)
		if job.pick then
			onIt[job.type .. "|" .. job.pick] = true
		end
	end
	for _, kind in ipairs(typeOrder) do
		local level = levels[kind]
		for _, choice in ipairs(level and types[kind].choices and types[kind].choices() or {}) do
			if not onIt[kind .. "|" .. choice.pick] then
				local tier = type(level.tiers) == "table" and level.tiers[choice.tier] or {}
				choice.type, choice.state = kind, "open"
				choice.minLevel, choice.xp = tier.level or 1, tier.xp
				choice.locked = level.level < choice.minLevel
				choice.pay = math.floor(choice.pay * (tonumber(level.payFactor) or 1) + 0.5)
				table.insert(out, choice)
			end
		end
	end
	return out
end

--- Every job of a job type: open, taken by someone, yours, also the ones locked by your level.
function jobs.jobsOf(kind)
	local out = {}
	for _, job in ipairs(allJobs()) do
		if job.type == kind then
			table.insert(out, job)
		end
	end
	return out
end

--- The jobs of a job type you could take now: open and not locked by your level.
function jobs.openJobsOf(kind)
	local out = {}
	for _, job in ipairs(jobs.jobsOf(kind)) do
		if job.state == "open" and job.locked ~= true then
			table.insert(out, job)
		end
	end
	return out
end

--- Whether this server has jobs.
function jobs.serverAllows()
	local config = util.config()
	return config ~= nil and type(config.ui) == "table" and config.ui.jobs == true
end

local function navigate(position)
	if position then
		util.setRoute("jobs", position)
	else
		util.clearRoute("jobs")
	end
end

--== Job types =====================================================================

--- A job type registers itself (see the top of this file for what it brings).
function jobs.registerType(jobType)
	if type(jobType) ~= "table" or type(jobType.id) ~= "string" then
		return
	end
	if not types[jobType.id] then
		table.insert(typeOrder, jobType.id)
	end
	types[jobType.id] = jobType
end

-- The job type's status of your job.
local function statusOf(activeJob)
	local ok, status = pcall(activeJob.type.status, activeJob)
	if ok and type(status) == "table" then
		return status
	end
	return { step = 0, text = "", short = "" }
end

--== Making up a job ===============================================================

--- Makes up a new job of a job type and tier (default 1). Returns the job (with its type and tier)
--- or nil and why not.
function jobs.generate(kind, tier)
	tier = math.max(1, math.floor(tonumber(tier) or 1))
	local jobType = types[kind]
	if not jobType then
		return nil, "unknown job type " .. tostring(kind)
	end
	local ok, job, errorMessage = pcall(jobType.generate, tier)
	if not ok or type(job) ~= "table" then
		return nil, tostring(kind) .. ": " .. tostring(ok and errorMessage or job)
	end
	job.type, job.tier = kind, tier
	return job
end

--== Your job ======================================================================

-- The job ends here: the type cleans up, no route.
local function endActive()
	if not active then
		return
	end
	local endedJob = active
	active = nil
	pcall(endedJob.type.stop, endedJob)
	navigate(nil)
end

local function startActive(job)
	local jobType = types[job.type]
	if not jobType then
		util.log("W", "jobs", "job " .. tostring(job.id) .. " has an unknown type: " .. tostring(job.type))
		return
	end
	active = { id = job.id, job = job, type = jobType }
	local ok, errorMessage = pcall(jobType.start, active)
	if not ok then
		util.log("E", "jobs", "job start failed: " .. tostring(errorMessage))
	end
	active.route = statusOf(active).target
	navigate(active.route)
end

--- The job type: the job is done, and this share of the pay was earned (0..1), plus a tip (a share
--- of the pay on top, default none). Optional: a fine ($ the job costs on top, as far as the
--- server's rules for the job type allow) and xpShare (the share of the XP earned, 0..1; default:
--- share). Sends it to the server once; the server works out your pay (with your level bonus), the
--- tip, the fine and the XP.
function jobs.handOver(activeJob, share, tip, fine, xpShare)
	if activeJob ~= active or activeJob.doneSent then
		return
	end
	activeJob.doneSent, activeJob.doneAt = true, clock
	share = math.max(0, math.min(1, tonumber(share) or 1))
	util.send("convoy_jobDone", {
		id = activeJob.id,
		share = share,
		tip = math.max(0, tonumber(tip) or 0),
		fine = math.max(0, tonumber(fine) or 0),
		xpShare = math.max(0, math.min(1, tonumber(xpShare) or share)),
	})
end

-- One check of your job (every CHECK_EVERY s).
function jobs.step(seconds)
	if not active then
		return
	end
	if active.paidAt then
		if clock - active.paidAt >= REMOVE_AFTER then
			endActive()
			pushApp()
		end
		return
	end
	if active.doneSent and clock - active.doneAt >= PAID_WAIT then
		util.log("W", "jobs", "no answer from the server to job " .. tostring(active.id) .. " – ended here")
		util.toast("warning", "No answer from the server – job ended", 6)
		endActive()
		pushApp()
		return
	end
	if not active.doneSent then
		active.type.step(active, seconds)
	end
	-- the route follows the type's target
	local target = active and not active.paidAt and statusOf(active).target
	if active and target ~= active.route then
		active.route = target
		navigate(target)
	end
end

--== Messages from the server ======================================================

local function mineIn(jobList)
	for _, job in ipairs(jobList) do
		if job.state == "mine" then
			return job
		end
	end
end

local function receiveJobs(data)
	local message = util.decode(data)
	if not message then
		return
	end
	enabled = message.enabled == true
	list = type(message.jobs) == "table" and message.jobs or {}
	for _, job in pairs(list) do
		if type(job) == "table" and type(job.destination) == "table" then
			job.destination.name = jobs.destinationName(job.destination)
		end
	end
	if type(message.levels) == "table" then
		levels = message.levels
	end
	local mine = mineIn(list)
	if active and not active.doneSent and (not mine or mine.id ~= active.id) then
		-- taken away (out of time, switched off, given up elsewhere)
		endActive()
	end
	if mine and not active then
		startActive(mine)
	end
	jobs.registerApp()
	pushApp()
end

local function receiveGenerate(data)
	if not enabled or not util.careerActive() then
		return
	end
	local message = util.decode(data) or {}
	local job, why = jobs.generate(message.type, message.tier)
	if job then
		util.send("convoy_jobOffer", job)
	else
		util.log("W", "jobs", "could not make up a job: " .. tostring(why))
	end
end

-- A payout for a finished job: {payout, job, type, title, pay (with the tip), deduction, tip, xp}. Credited and saved,
-- then confirmed (convoy_jobPaidAck); without the confirmation the server sends it again (also after a
-- reconnect). The XP also go to the career: BeamXP and the job type's branch, if the career has them.

-- The career's attribute key of a branch (see "branch" at the top), or nil.
local function branchKey(name)
	local branches = rawget(_G, "career_branches")
	if type(name) ~= "string" or not branches or type(branches.getSortedBranches) ~= "function" then
		return nil
	end
	local ok, list = pcall(branches.getSortedBranches)
	if not ok or type(list) ~= "table" then
		return nil
	end
	local function fits(candidate)
		if type(candidate) ~= "string" then
			return false
		end
		local tail = candidate:sub(-#name - 1)
		return candidate == name or tail == "/" .. name or tail == "-" .. name or tail == "_" .. name
	end
	for _, branch in ipairs(list) do
		if
			type(branch) == "table"
			and type(branch.attributeKey) == "string"
			and (fits(branch.attributeKey) or fits(branch.id) or fits(branch.pathId))
		then
			return branch.attributeKey
		end
	end
	return nil
end
local function receivePaid(data)
	local message = util.decode(data)
	local pay = message and tonumber(message.pay)
	-- below 0 after a fine: debited
	if not message or type(message.payout) ~= "string" or not pay or pay ~= pay then
		return
	end
	if creditedPayouts[message.payout] then
		util.send("convoy_jobPaidAck", { payout = message.payout })
		return
	end
	local attributes = rawget(_G, "career_modules_playerAttributes")
	if not util.careerActive() or not attributes or type(attributes.addAttributes) ~= "function" then
		return
	end
	local mine = active ~= nil and active.id == message.job
	local jobType = types[message.type]
	local label = (jobType and (jobType.name .. " job") or "Job")
		.. ": "
		.. (type(message.title) == "string" and message.title or "?")
	local xp = math.max(0, math.floor(tonumber(message.xp) or 0))
	local change = { money = pay }
	local function has(key)
		local ok, value = pcall(function()
			return type(attributes.getAttribute) == "function" and attributes.getAttribute(key)
		end)
		return ok and value ~= nil and value ~= false
	end
	if xp > 0 then
		if has("beamXP") then
			change.beamXP = xp
		end
		local key = jobType and branchKey(jobType.branch)
		if key and has(key) then
			change[key] = xp
		end
	end
	if pay ~= 0 or xp > 0 then
		local ok, errorMessage = pcall(attributes.addAttributes, change, { tags = { "gameplay" }, label = label })
		if not ok then
			util.log(
				"E",
				"jobs",
				"could not credit the pay of job " .. tostring(message.job) .. ": " .. tostring(errorMessage)
			)
			return
		end
		util.saveCareer("jobs")
	end
	creditedPayouts[message.payout] = true
	util.send("convoy_jobPaidAck", { payout = message.payout })
	local deduction = math.max(0, math.floor(tonumber(message.deduction) or 0))
	local tip = math.max(0, math.floor(tonumber(message.tip) or 0))
	-- one total, and at most one short hint: the tip with its amount, else what was held back
	local hint = nil
	if tip > 0 then
		hint = string.format("%s +$%d", jobType and jobType.bonus or "Tip", tip)
	elseif deduction > 0 then
		hint = jobType and jobType.deduction or "Damage"
	end
	util.toast(
		pay < 0 and "warning" or "success",
		"Job done: "
			.. (pay < 0 and "" or "+")
			.. util.dollars(pay)
			.. (xp > 0 and string.format(" · +%d XP", xp) or "")
			.. (hint and " · " .. hint or ""),
		8
	)
	if mine then
		active.paidAt = clock
		active.route = nil
		navigate(nil)
		if jobType.paid then
			jobType.paid(active, pay, tip)
		end
	end
	pushApp()
end

--== Jobs app (phone) ============================================================

local appOpen = false
local routesLeft = 0 -- drive distances still allowed in this app update
local routesUsed = {} -- keys asked for in this app update; the others are dropped after it

-- The drive distance for the app under a key (a job, your job): worked out again only once the
-- start moved ROUTE_MOVE of it (at least ROUTE_MOVE_MIN m) or the target changed, and at most
-- ROUTES_PER_PUSH per update – until then the last one (nil before the first).
local function routeFor(key, from, to)
	routesUsed[key] = true
	local route = routes[key]
	local fresh = route and route.to.x == to.x and route.to.y == to.y
	if fresh and distance2D(route.from, from) < math.max(ROUTE_MOVE_MIN, route.distance * ROUTE_MOVE) then
		return route.distance
	end
	if routesLeft <= 0 then
		return fresh and route.distance or nil
	end
	routesLeft = routesLeft - 1
	local distance = jobs.driveDistance(from, to)
	routes[key] = distance and { from = from, to = to, distance = distance } or nil
	return distance
end

local function iconOf(job)
	local jobType = types[job.type]
	local ok, icon = pcall(function()
		return jobType and jobType.iconOf and jobType.iconOf(job)
	end)
	return ok and type(icon) == "string" and icon or (jobType and jobType.icon) or "?"
end

local function tagsOf(job)
	local jobType = types[job.type]
	local ok, tags = pcall(function()
		return jobType and jobType.tags and jobType.tags(job)
	end)
	return ok and type(tags) == "table" and tags or {}
end

-- Your level in a job type for the app: {level, share (0..1 of the way to the next level), toGo
-- (XP to the next level; nil at the top)}, or nil before the server has sent it.
local function levelForApp(id)
	local levelEntry = levels[id]
	if type(levelEntry) ~= "table" or not tonumber(levelEntry.level) then
		return nil
	end
	local xp, from, to = tonumber(levelEntry.xp) or 0, tonumber(levelEntry.from) or 0, tonumber(levelEntry.to)
	return {
		level = math.floor(levelEntry.level),
		share = to and to > from and math.max(0, math.min(1, (xp - from) / (to - from))) or 1,
		toGo = to and math.max(0, math.ceil(to - xp)) or nil,
	}
end

-- One job of the list, for the app.
local function jobForApp(job, me)
	return {
		id = job.id or job.pick,
		pick = job.pick,
		icon = iconOf(job),
		title = job.title or "?",
		tags = tagsOf(job),
		destination = job.destination and job.destination.name or "?",
		length = job.length,
		pay = job.pay,
		xp = tonumber(job.xp),
		state = job.state,
		takenBy = job.takenBy,
		locked = job.locked == true,
		minLevel = math.max(1, math.floor(tonumber(job.minLevel) or 1)),
		distance = me and job.position and routeFor(job.id or job.type .. "|" .. job.pick, me, job.position) or nil,
	}
end

-- A job type's jobs in groups by the level they need: the ones you can take first, the hardest at
-- the top; the ones you can't take yet at the bottom, the nearest level first.
local function levelGroups(jobList)
	local byLevel, groups = {}, {}
	for _, job in ipairs(jobList) do
		local key = job.minLevel .. (job.locked and "L" or "")
		if not byLevel[key] then
			byLevel[key] = { minLevel = job.minLevel, locked = job.locked, open = 0, jobs = {} }
			table.insert(groups, byLevel[key])
		end
		table.insert(byLevel[key].jobs, job)
		if job.state == "open" then
			byLevel[key].open = byLevel[key].open + 1
		end
	end
	for _, group in ipairs(groups) do
		table.sort(group.jobs, function(first, second)
			if (first.state == "open") ~= (second.state == "open") then
				return first.state == "open"
			end
			return (first.distance or 1e12) < (second.distance or 1e12)
		end)
	end
	table.sort(groups, function(first, second)
		if first.locked ~= second.locked then
			return not first.locked
		end
		if first.locked then
			return first.minLevel < second.minLevel
		end
		return first.minLevel > second.minLevel
	end)
	return groups
end

-- Whether the jobs of a type are on its own page: the app doesn't list them.
local function pageShowsJobs(id)
	local page = types[id] and types[id].page
	return page ~= nil and page.showsJobs == true
end

--- State for the Jobs app: a section per job type (in the order they registered; job types this
--- client doesn't know last) with your level in it and its jobs in groups by level (levelGroups).
--- Your own job is not in the list, it has its own card.
function jobs.appState()
	local me = util.myPosition()
	routesLeft, routesUsed = ROUTES_PER_PUSH, {}
	-- your job's distance first: it matters most
	local activeStatus, activeDistance
	if active then
		activeStatus = statusOf(active)
		local from = activeStatus.from or me
		activeDistance = from and activeStatus.target and routeFor("active", from, activeStatus.target) or nil
	end
	local byType, order = {}, {}
	local function section(id)
		if not byType[id] then
			local jobType = types[id]
			local duty = nil -- a job type without the switch: none in the app
			if jobType and jobType.isOnDuty then
				duty = jobType.isOnDuty() == true
			end
			byType[id] = {
				type = id,
				name = jobType and jobType.name or id,
				icon = jobType and jobType.icon or "?",
				level = levelForApp(id),
				duty = duty,
				page = jobType and jobType.page and { label = jobType.page.label, icon = jobType.page.icon } or nil,
				jobs = {},
			}
			table.insert(order, id)
		end
		return byType[id]
	end
	for _, id in ipairs(typeOrder) do
		if levels[id] and not types[id].choices then
			section(id)
		end
	end
	for _, job in ipairs(allJobs()) do
		if job.state ~= "mine" and type(job.type) == "string" then
			local typeSection = section(job.type)
			table.insert(typeSection.jobs, jobForApp(job, not pageShowsJobs(job.type) and me or nil))
		end
	end
	local rank = {}
	for index, id in ipairs(typeOrder) do
		rank[id] = index
	end
	table.sort(order, function(first, second)
		if (rank[first] ~= nil) ~= (rank[second] ~= nil) then
			return rank[first] ~= nil
		end
		if rank[first] then
			return rank[first] < rank[second]
		end
		return first < second
	end)
	local sections, open = {}, 0
	for _, id in ipairs(order) do
		local typeSection = byType[id]
		typeSection.groups, typeSection.open = levelGroups(typeSection.jobs), 0
		typeSection.jobs = nil
		for _, group in ipairs(typeSection.groups) do
			if not group.locked then
				typeSection.open = typeSection.open + group.open
			end
		end
		if pageShowsJobs(id) then
			typeSection.groups = {}
		end
		open = open + typeSection.open
		table.insert(sections, typeSection)
	end
	for key in pairs(routes) do
		if not routesUsed[key] then
			routes[key] = nil
		end
	end
	local licenses = util.extension("careerConvoy_licenses")
	local state = {
		enabled = enabled and jobs.serverAllows(),
		sections = sections,
		open = open,
		licenses = licenses and licenses.byJobType() or {},
	}
	if active then
		local job, status = active.job, activeStatus
		local steps = active.type.steps or {}
		state.active = {
			id = job.id,
			type = active.type.id,
			icon = iconOf(job),
			title = job.title,
			tags = tagsOf(job),
			destination = job.destination.name,
			pay = job.pay,
			xp = tonumber(job.xp),
			steps = steps,
			step = active.paidAt and math.max(0, #steps - 1) or (status.step or 0),
			phase = active.paidAt and "paid" or (active.doneSent and "checking" or "running"),
			text = status.text,
			short = status.short,
			hint = status.hint,
			shortcut = active.type.shortcut and active.type.shortcut(active) or nil,
			inZone = status.inZone == true,
			distance = activeDistance,
			payNow = tonumber(status.share) and math.floor(job.pay * math.max(0, math.min(1, status.share)) + 0.5)
				or nil,
			stars = tonumber(status.stars) and math.max(0, math.min(5, math.floor(status.stars))) or nil,
		}
	end
	return state
end

function pushApp()
	if guihooks and type(guihooks.trigger) == "function" then
		guihooks.trigger("CareerConvoyJobs", jobs.appState())
	end
end

function jobs.setAppOpen(on)
	appOpen = on == true
	pushApp()
end

-- Every job type off duty (the Jobs app was removed: nothing may call you about a job any more).
local function offDuty()
	for _, jobType in pairs(types) do
		if jobType.setOnDuty and jobType.isOnDuty and jobType.isOnDuty() then
			jobType.setOnDuty(false)
		end
	end
	pushApp()
end

function jobs.registerApp()
	local phone = util.extension("careerConvoy_phone")
	if not phone or type(phone.registerApp) ~= "function" then
		return
	end
	if jobs.serverAllows() then
		phone.registerApp({
			id = "jobs",
			title = "Jobs",
			icon = "jobs",
			color = "#2d6fd8",
			order = 5,
			onOpen = function()
				jobs.setAppOpen(true)
			end,
			onClose = function()
				jobs.setAppOpen(false)
			end,
			onRemove = offDuty,
		})
	else
		phone.unregisterApp("jobs")
		appOpen = false
	end
end

--- A job that is paid ends at once, not only after REMOVE_AFTER s.
function jobs.closePaid()
	if active and active.paidAt then
		endActive()
		pushApp()
	end
end

-- Whether a job of yours is in the way of a new one (with a toast).
local function isBusy()
	jobs.closePaid()
	if active then
		util.toast("warning", "Finish your job first", 4)
	end
	return active ~= nil
end

-- buttons of the Jobs app
function jobs.uiTake(id)
	if isBusy() then
		return
	end
	util.send("convoy_jobTake", { id = tonumber(id) })
end

--- Picks one of a job type's choices: the server makes it a job, yours at once.
function jobs.uiPick(kind, pick)
	if isBusy() then
		return
	end
	for _, choice in ipairs(types[kind] and types[kind].choices and types[kind].choices() or {}) do
		if choice.pick == pick then
			choice.type = kind
			util.send("convoy_jobPick", choice)
		end
	end
end

--- Gives the job up: open again for everyone, no pay. The player's Give up, or the job type when
--- the job can't go on (message: the toast, default "Job given up").
function jobs.giveUp(activeJob, message)
	if not activeJob or activeJob ~= active or active.doneSent then
		return
	end
	util.send("convoy_jobGiveUp", { id = active.id })
	endActive()
	util.toast("info", message or "Job given up", 4)
	pushApp()
end

function jobs.uiGiveUp()
	jobs.giveUp(active)
end

function jobs.uiNavigate()
	if not active or active.paidAt then
		return
	end
	local target = statusOf(active).target
	active.route = target
	navigate(target)
end

--- The shortcut of your job (the job type's shortcut).
function jobs.uiShortcut()
	if active and not active.doneSent and active.type.takeShortcut then
		active.type.takeShortcut(active)
		pushApp()
	end
end

function jobs.uiRequest()
	pushApp()
end

--- The "On duty" switch of a job type's page.
function jobs.uiDuty(kind, on)
	local jobType = types[kind]
	if jobType and jobType.setOnDuty then
		jobType.setOnDuty(on == true)
		pushApp()
	end
end

--- The button of a job type's own page.
function jobs.uiOpenPage(kind)
	local jobType = types[kind]
	if jobType and jobType.page then
		jobType.page.open()
	end
end

--- Something the app shows changed elsewhere (licenses.lua: a license bought).
function jobs.refreshApp()
	pushApp()
end

function jobs.getActive()
	return active
end

--- Whether you have a job but still have to get to where it begins.
function jobs.isOnTheWay()
	return active ~= nil and active.type.isOnTheWay ~= nil and active.type.isOnTheWay(active)
end

--== Markers in the world (for the job types' draw) ==============================

-- Whether something at `position` is drawn: within MARKER_RANGE of you.
local function isDrawn(position)
	local me = util.myPosition()
	return debugDrawer and ColorF and vec3 and me ~= nil and distance2D(me, position) <= MARKER_RANGE
end

--- A marker floating above `position` (a ball on a short pole) in a color {r, g, b}, within MARKER_RANGE of you.
function jobs.drawMarker(position, color)
	if not isDrawn(position) then
		return
	end
	local markerColor = ColorF(color[1], color[2], color[3], 0.85)
	local bob = 0.15 * math.sin(clock * 2.5)
	debugDrawer:drawSphere(vec3(position.x, position.y, position.z + 3.2 + bob), 0.35, markerColor)
	debugDrawer:drawCylinder(
		vec3(position.x, position.y, position.z + 2.3 + bob),
		vec3(position.x, position.y, position.z + 2.85 + bob),
		0.06,
		markerColor
	)
end

-- the drop-off zone's look (drawDropOff): a column of light, bright at the ground and fading to clear
-- at the top. It is made of see-through shells of growing height: low down they overlap, high up
-- only the tallest is left.
local ZONE_HEIGHT = 4 -- m: the column fades out this high above the ground
local ZONE_SHELLS = 7 -- shells the column is made of (more: a smoother fade)
local ZONE_SHELL_ALPHA = 0.035 -- how strong each shell is
local ZONE_SEGMENTS = 36 -- pieces of each ring around the zone
local ZONE_RAY = 6 -- m above and below the zone's middle the ground is looked for
local ZONE_INSIDE = 0.3 -- with the camera inside: the column this strong (it would tint the view)
local ZONE_BLUE, ZONE_GREEN = { 0.25, 0.55, 1 }, { 0.3, 0.9, 0.45 } -- to get to; you are in it

-- the look of a curb (drawCurb): a line on the ground and a glow beside it, fading out towards the road. It is
-- made of see-through strips of growing width, like the column.
local GLOW_WIDTH = 2.5 -- m
local GLOW_STRIPS = 8
local GLOW_STRIP_ALPHA = 0.07
local GLOW_HEIGHT = 0.06 -- m above the ground
local CURB_PIECE = 3 -- m: line and glow follow the ground in pieces at most this long
local CURB_ASIDE = 0.1 -- m from the curb to the line: on the road
local CURB_RAY_UP = 2 -- m above the curb the ground is looked for: below the roof of a shelter

-- The ground at a point of a zone, looked for from `rayUp` m above the zone's middle: {x, y, z}.
local function groundPoint(center, pointX, pointY, rayUp)
	local height = util.groundHeight({ x = pointX, y = pointY, z = center.z }, rayUp, ZONE_RAY)
	return { x = pointX, y = pointY, z = height or center.z }
end

-- The ground below each point of the zone's edge: {x, y, z} for ZONE_SEGMENTS points, kept while the
-- zone stays where it is (rays only once per zone).
-- The rays start `rayUp` m above the zone's middle (under a ceiling: below it, or they find its top).
local zoneEdge = nil -- {x, y, z, radius, rayUp, points}

local function edgePoints(center, radius, rayUp)
	local cached = zoneEdge
	if
		cached
		and cached.x == center.x
		and cached.y == center.y
		and cached.z == center.z
		and cached.radius == radius
		and cached.rayUp == rayUp
	then
		return cached.points
	end
	local points = {}
	for index = 1, ZONE_SEGMENTS do
		local angle = (index - 1) / ZONE_SEGMENTS * 2 * math.pi
		local edgeX, edgeY = center.x + math.cos(angle) * radius, center.y + math.sin(angle) * radius
		points[index] = groundPoint(center, edgeX, edgeY, rayUp)
	end
	zoneEdge = { x = center.x, y = center.y, z = center.z, radius = radius, rayUp = rayUp, points = points }
	return points
end

-- A line from point to point, `height` m above the ground at each; all the way around, unless `isOpen`.
local function groundLine(points, height, thickness, color, isOpen)
	for index = 1, isOpen and #points - 1 or #points do
		local from, to = points[index], points[index % #points + 1]
		debugDrawer:drawCylinder(
			vec3(from.x, from.y, from.z + height),
			vec3(to.x, to.y, to.z + height),
			thickness,
			color
		)
	end
end

-- A bright line on the ground with a soft glow around it (see groundLine).
local function brightLine(points, zoneColor, isOpen)
	local red, green, blue = zoneColor[1], zoneColor[2], zoneColor[3]
	groundLine(points, 0.05, 0.08, ColorF(red, green, blue, 0.95), isOpen)
	groundLine(points, 0.05, 0.3, ColorF(red, green, blue, 0.15), isOpen)
end

-- The sign of a zone, `height` m above its middle.
local function drawSign(center, height, text)
	debugDrawer:drawTextAdvanced(
		vec3(center.x, center.y, center.z + height),
		String and String(text) or text,
		ColorF(1, 1, 1, 1),
		true,
		false,
		ColorI(20, 30, 50, 200)
	)
end

-- How strong the column is drawn: ZONE_INSIDE with the camera well inside, full from 2 m outside.
local function columnStrength(center, radius)
	local ok, cameraPosition = pcall(function()
		return core_camera.getPosition()
	end)
	if not ok or not cameraPosition then
		return 1
	end
	local share = (distance2D(cameraPosition, center) - (radius - 4)) / 6
	return ZONE_INSIDE + (1 - ZONE_INSIDE) * math.max(0, math.min(1, share))
end

--- The drop-off zone at `center`, within MARKER_RANGE of you: a column of light of `radius` m standing on the
--- ground and fading out upwards (a bright ring at its foot) with a sign ("<title> · <name>", title
--- default "Drop-off"), blue; green while you stand in it, the sign counting down the s still to
--- wait (waitLeft; true: green without a count). Indoors, `ceiling` is how many m above `center` the
--- ceiling is: column and sign then stay below it.
function jobs.drawDropOff(center, radius, name, waitLeft, title, ceiling)
	if not isDrawn(center) then
		return
	end
	local zoneColor = waitLeft and ZONE_GREEN or ZONE_BLUE
	local rayUp = ceiling and ceiling - 0.2 or ZONE_RAY
	local columnHeight = ceiling and math.min(ZONE_HEIGHT, ceiling - 0.6) or ZONE_HEIGHT
	local points = edgePoints(center, radius, rayUp)
	local low = center.z
	for _, point in ipairs(points) do
		low = math.min(low, point.z)
	end
	local strength = columnStrength(center, radius)
	-- the shells, tallest first: from below the lowest ground at the edge, so it never floats on a slope
	local shell = ColorF(zoneColor[1], zoneColor[2], zoneColor[3], ZONE_SHELL_ALPHA * strength)
	for index = ZONE_SHELLS, 1, -1 do
		local top = center.z + columnHeight * index / ZONE_SHELLS
		debugDrawer:drawCylinder(vec3(center.x, center.y, low - 0.5), vec3(center.x, center.y, top), radius, shell)
	end
	brightLine(points, zoneColor)
	debugDrawer:drawCylinder(
		vec3(center.x, center.y, center.z),
		vec3(center.x, center.y, center.z + columnHeight),
		0.08,
		ColorF(zoneColor[1], zoneColor[2], zoneColor[3], 0.7)
	)
	title = title or "Drop-off"
	local label = title .. " \194\183 " .. name
	if tonumber(waitLeft) then
		label = string.format("%s \194\183 %d s", title, math.max(1, math.ceil(waitLeft)))
	end
	drawSign(center, columnHeight + 0.4, label)
end

local curbGround = nil -- the ground at the curb drawn last: {curb, line, outside (points from rear to front)}

local function groundAtCurb(curb)
	if curbGround and curbGround.curb == curb then
		return curbGround
	end
	curbGround = { curb = curb, line = {}, outside = {} }
	local pieces = math.ceil((curb.front - curb.rear) / CURB_PIECE)
	for piece = 0, pieces do
		local along = curb.rear + (curb.front - curb.rear) * piece / pieces
		local function pointAt(distance)
			local pointX = curb.middle.x + curb.ahead.x * along + curb.toRoad.x * distance
			local pointY = curb.middle.y + curb.ahead.y * along + curb.toRoad.y * distance
			return groundPoint(curb.middle, pointX, pointY, CURB_RAY_UP)
		end
		table.insert(curbGround.line, pointAt(CURB_ASIDE))
		table.insert(curbGround.outside, pointAt(CURB_ASIDE + GLOW_WIDTH))
	end
	return curbGround
end

-- The point `share` of the way from one point to another, on the glow's height.
local function glowPoint(from, to, share)
	return vec3(
		from.x + (to.x - from.x) * share,
		from.y + (to.y - from.y) * share,
		from.z + (to.z - from.z) * share + GLOW_HEIGHT
	)
end

--- The curb of a bus stop (busLines.curbOf) within MARKER_RANGE of you: a bright line along it that glows towards
--- the road, a short line across where the nose of the bus belongs, and the sign `text` above; blue, green
--- while the bus stands well (isGood).
function jobs.drawCurb(curb, text, isGood)
	if not isDrawn(curb.middle) then
		return
	end
	local ground, zoneColor = groundAtCurb(curb), isGood and ZONE_GREEN or ZONE_BLUE
	local line, outside = ground.line, ground.outside
	local red, green, blue = zoneColor[1] * 255, zoneColor[2] * 255, zoneColor[3] * 255
	local glow = color(red, green, blue, GLOW_STRIP_ALPHA * 255) -- a number: triangles take no ColorF
	for index = 1, #line - 1 do
		local near = glowPoint(line[index], outside[index], 0)
		local nextNear = glowPoint(line[index + 1], outside[index + 1], 0)
		for strip = 1, GLOW_STRIPS do
			local share = strip / GLOW_STRIPS
			local far = glowPoint(line[index], outside[index], share)
			local nextFar = glowPoint(line[index + 1], outside[index + 1], share)
			-- both ways around: a face is only seen from its front
			debugDrawer:drawTriSolid(near, nextNear, nextFar, glow)
			debugDrawer:drawTriSolid(nextFar, far, near, glow)
			debugDrawer:drawTriSolid(nextFar, nextNear, near, glow)
			debugDrawer:drawTriSolid(near, far, nextFar, glow)
		end
	end
	brightLine(line, zoneColor, true)
	brightLine({ line[#line], outside[#outside] }, zoneColor, true)
	drawSign(line[#line], ZONE_HEIGHT + 0.4, text)
end

--== Hooks =====================================================================

function jobs.onUpdate(dtReal)
	local seconds = tonumber(dtReal) or 0
	clock = clock + seconds
	if not active and not appOpen then
		return
	end
	sinceCheck = sinceCheck + seconds
	if sinceCheck >= CHECK_EVERY then
		local stepSeconds = sinceCheck
		sinceCheck = 0
		local ok, errorMessage = pcall(jobs.step, stepSeconds)
		if not ok then
			util.log("E", "jobs", "job check failed: " .. tostring(errorMessage))
		end
	end
	sincePush = sincePush + seconds
	if sincePush >= PUSH_EVERY then
		sincePush = 0
		local menu = util.extension("careerConvoy_menu")
		if appOpen or (menu and menu.isVisible("phone")) then
			pcall(pushApp)
		end
	end
	if active and not active.paidAt and active.type.draw then
		pcall(active.type.draw, active)
	end
end

function jobs.onVehicleResetted(id)
	if active and not active.paidAt and active.type.vehicleReset then
		pcall(active.type.vehicleReset, active, id)
	end
end

-- The career save's folder: the game names it when it loads a profile (career_saveSystem).
local savePath = nil

function jobs.onSetProfile(currentSavePath)
	savePath = type(currentSavePath) == "string" and currentSavePath or nil
end

-- The game saves the career: a copy of your levels goes with it (written like the career's own files).
function jobs.onSaveCurrentProfile(currentSavePath)
	if type(currentSavePath) ~= "string" or not next(levels) then
		return
	end
	savePath = currentSavePath
	util.writeSaveFile(currentSavePath, LEVELS_FILE, { version = 1, levels = levels }, "jobs")
end

function jobs.onCareerActive(on)
	if on and util.isMP() then
		-- the copy in the save, until the server's list arrives
		local saved = not next(levels) and util.readSaveFile(savePath, LEVELS_FILE)
		if saved and type(saved.levels) == "table" then
			levels = saved.levels
		end
		jobs.registerApp()
		util.send("convoy_jobsRequest", { types = typeOrder })
	end
end

function jobs.onConfigChanged()
	jobs.registerApp()
	pushApp()
end

function jobs.onBeamMPServerLeave()
	navigate(nil)
	active, list, levels, enabled = nil, {}, {}, false
	appOpen, routes, roads = false, {}, nil
end

function jobs.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_jobs", receiveJobs)
	util.on("convoy_jobGenerate", receiveGenerate)
	util.on("convoy_jobPaid", receivePaid)
end

jobs.onInit = function()
	setExtensionUnloadMode(jobs, "manual")
end

return jobs
