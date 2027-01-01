-- Career-Convoy :: lineMap: the map of the bus lines, a page over the screen (pages.lua)
--
-- Opened from the Bus page of the Jobs app (busJobs.page). The page (ui/careerConvoy/lineMap/) shows the map
-- from above with every line on it and a list next to it; "Start line" picks the line
-- (jobs.uiPick). You can go on driving behind it. While it is open it gets its data every
-- REFRESH_EVERY s:
--   {tiles = {{file, left, top, width, height}, ...}   the map's pictures, in m on the map (the game's
--                          own minimap pictures: core_levels; top: the north edge)
--    lines = {{pick, number, destination, color, stops = {{name, x, y, due (s
--              after leaving the first stop)}, ...}, points = {x, y, x, y, ...}
--              (the way by road), length, reverse (see busLines.lua), pay, xp, minLevel, locked,
--              state ("open", "taken", "mine"), takenBy (see jobs.jobsOf), bus = {x, y} (where the
--              one who took it drives, nil: in no bus yet)}, ...}
--    me = {x, y}, license (the name of the one you still need), hasOffice (this map has an office that
--    sells it), busy (you have a job)}
-- The page calls start(pick) and license() (the route to the license office).

local lineMap = {}

local util, pages, jobs, busLines

local PATH = "lineMap"
local REFRESH_EVERY = 1 -- s
local JOB_TYPE = "bus" -- the job type of the lines (busJobs.lua)

local sinceRefresh = 0

local function rounded(position)
	return { x = jobs.roundTo(position.x, 0.1), y = jobs.roundTo(position.y, 0.1) }
end

-- The map's pictures as the page takes them. Maps without any named in their info.json: the one of
-- the terrain, as the game's own navigation does it.
local function mapTiles()
	local level = core_levels.getLevelByName(getCurrentLevelIdentifier())
	local tiles = {}
	for _, tile in ipairs(level and type(level.minimap) == "table" and level.minimap or {}) do
		table.insert(tiles, {
			file = tile.file,
			left = tile.offset[1],
			top = tile.offset[2],
			width = tile.size[1],
			height = tile.size[2],
		})
	end
	local terrain = #tiles == 0 and getObjectByClass("TerrainBlock")
	if terrain then
		local corner, size = terrain:getPosition(), terrain:getWorldBlockSize()
		table.insert(tiles, {
			file = tostring(terrain.minimapImage),
			left = corner.x,
			top = corner.y + size,
			width = size,
			height = size,
		})
	end
	for _, tile in ipairs(tiles) do
		tile.file = "/" .. tile.file:gsub("^/+", "")
	end
	return tiles
end

-- Where the bus of the player called `owner` is {x, y}, or nil without one.
local function busOf(owner)
	local multiplayerVehicles = util.multiplayerVehicles()
	for _, entry in pairs(multiplayerVehicles and multiplayerVehicles.getVehicles() or {}) do
		local vehicle = entry.ownerName == owner and entry.gameVehicleID and be:getObjectByID(entry.gameVehicleID)
		if vehicle and util.vehicleKind(util.modelOf(vehicle)) == "bus" then
			return rounded(vehicle:getPosition())
		end
	end
	return nil
end

-- A line with its job (jobs.jobsOf) as the page takes it.
local function lineForPage(line, job)
	local stops, points = {}, {}
	for index, stop in ipairs(line.stops) do
		local position = rounded(stop.position)
		table.insert(stops, { name = stop.name, x = position.x, y = position.y, due = line.timetable[index] })
	end
	for _, leg in ipairs(line.legs) do
		for _, point in ipairs(leg.points) do
			local position = rounded(point)
			table.insert(points, position.x)
			table.insert(points, position.y)
		end
	end
	return {
		pick = line.pick,
		number = line.number,
		destination = line.destination,
		color = line.color,
		stops = stops,
		points = points,
		length = line.length,
		reverse = line.reverse,
		pay = job.pay,
		xp = job.xp,
		minLevel = job.minLevel,
		locked = job.locked,
		state = job.state,
		takenBy = job.takenBy,
		bus = job.state == "taken" and busOf(job.takenBy) or nil,
	}
end

local function message()
	local lines = {}
	for _, job in ipairs(jobs.jobsOf(JOB_TYPE)) do
		local line = busLines.byPick(job.pick)
		if line then
			table.insert(lines, lineForPage(line, job))
		end
	end
	table.sort(lines, function(first, second)
		return first.pick < second.pick
	end)
	local licenses = util.extension("careerConvoy_licenses")
	local license = licenses and licenses.byJobType()[JOB_TYPE]
	local myPosition = util.myPosition()
	return {
		tiles = mapTiles(),
		lines = lines,
		me = myPosition and rounded(myPosition),
		license = license and not license.owned and license.name or nil,
		hasOffice = licenses ~= nil and licenses.hasOffice(),
		busy = jobs.getActive() ~= nil,
	}
end

-- "Start line": the server makes it your job or says why not (a toast).
local function startLine(pick)
	pages.close(PATH)
	jobs.uiPick(JOB_TYPE, pick)
end

-- "Get license": the route to the license office.
local function goToLicenseOffice()
	pages.close(PATH)
	util.extension("careerConvoy_licenses").uiRoute()
	util.toast("info", "Route set: License Office", 5)
end

function lineMap.open()
	sinceRefresh = 0
	pages.open(PATH, {
		message = message,
		onCall = function(name, pick)
			if name == "start" then
				startLine(pick)
			elseif name == "license" then
				goToLicenseOffice()
			end
		end,
		keepControls = true, -- a bus that still rolls would roll on without them
		large = true,
	})
end

--== Hooks =====================================================================

function lineMap.onUpdate(dtReal)
	if not pages.isOpen(PATH) then
		return
	end
	sinceRefresh = sinceRefresh + (tonumber(dtReal) or 0)
	if sinceRefresh >= REFRESH_EVERY then
		sinceRefresh = 0
		pages.refresh(PATH)
	end
end

function lineMap.onExtensionLoaded()
	util = extensions.careerConvoy_util
	pages = extensions.careerConvoy_pages
	jobs = extensions.careerConvoy_jobs
	busLines = extensions.careerConvoy_busLines
end

lineMap.onInit = function()
	setExtensionUnloadMode(lineMap, "manual")
end

return lineMap
