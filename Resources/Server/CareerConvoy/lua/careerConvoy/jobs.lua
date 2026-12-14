-- Career-Convoy :: the shared job list (server)
--
-- The server keeps one list for everyone; the clients make the jobs up (they know the map: road
-- network, repair shops, vehicles) when the server asks one of them (convoy_jobGenerate) – one whose
-- client has that job type (it tells its job types in convoy_jobsRequest). A job goes to the first
-- player who takes it, is paid once (payouts.lua) and is open again if that player leaves, gives
-- up or runs out of time. Who may take which job and for what pay: levels.lua, licenses.lua.
-- What a job is about is up to its job type on the client (jobs.lua, towJobs.lua, taxiJobs.lua
-- there); the server only knows what every job has:
-- job = {id, type ("tow"), tier (1.., see levels.lua), title (e.g. the vehicle),
--        position = {x, y, z} (where it starts), destination = {name, nameKey (the game's text
--        key of the name), near ("Near <name>"), position = {x, y, z}}, length (m), pay (at
--        level 1), data (the type's own fields, passed on as they are, at most DATA_MAX bytes
--        as JSON), takenBy (player id), takenAt}
-- Enough jobs for everyone: per job type, the open jobs are kept at server.jobsOpen for tier 1 and
-- for the highest tier each player on the server can take (wantedTiers). A job type and tier that
-- got no job after it was asked for (no place for it on this map) waits RETRY s, so the others
-- don't wait for it.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   convoy_jobsRequest  {types}  the Jobs app wants the list; types: the job types this client
--                        can make up
--   out  convoy_jobs         {enabled, jobs = [job, with state "open" | "taken" | "mine", takenBy
--                        (name), minLevel, locked, pay and xp (yours)], levels = {type: level}}
--   out  convoy_jobGenerate  {type, tier}  please make up a new job
--   in   convoy_jobOffer     {type, tier, title, position, destination, length, pay, data}  a new job
--   in   convoy_jobTake      {id}
--   in   convoy_jobGiveUp    {id}
--   in   convoy_jobDone      {id, share, tip, fine, xpShare}  done (the pay: payouts.lua)

local util = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")
local levels = require("careerConvoy.levels")
local licenses = require("careerConvoy.licenses")
local payouts = require("careerConvoy.payouts")

local jobs = {}

local ASK_EVERY = 5 -- s between two requests for a new job
local RETRY = 30 -- s before a job type and tier is asked for again when no job of it came
local TEXT_MAX = 128
local DATA_MAX = 2048
local TYPES_MAX = 16 -- job types one client may tell
local TIP_MAX = 0.25 -- share of the pay a tip may be at most

local jobsById = {} -- id -> job
local jobCounter = 0
local askedAt = -math.huge
local asks = {} -- "type|tier" -> when it was asked for, until a job of it comes

-- Jobs are switched on on this server.
local function enabled()
	return config.server.jobs == true
end

-- How many open jobs each job type and tier should have.
local function openJobsWanted()
	return math.max(0, tonumber(config.server.jobsOpen) or 3)
end

-- A position {x, y, z} from a client (z only needed with withZ), or nil if it is none.
local function checkedPosition(value, withZ)
	if type(value) ~= "table" then
		return nil
	end
	local positionX, positionY, positionZ = tonumber(value.x), tonumber(value.y), tonumber(value.z)
	if
		not positionX
		or not positionY
		or positionX ~= positionX
		or positionY ~= positionY
		or (withZ and (not positionZ or positionZ ~= positionZ))
	then
		return nil
	end
	if math.abs(positionX) > 1e6 or math.abs(positionY) > 1e6 or (positionZ and math.abs(positionZ) > 1e6) then
		return nil
	end
	return { x = positionX, y = positionY, z = positionZ }
end

-- A job type's own fields: a table, small enough.
local function checkedJobData(value)
	if value == nil then
		return {}
	end
	if type(value) ~= "table" then
		return nil
	end
	local ok, json = pcall(util.encode, value)
	if not ok or type(json) ~= "string" or #json > DATA_MAX then
		return nil
	end
	return value
end

-- open jobs of a job type and tier
local function openCount(kind, tier)
	local count = 0
	for _, job in pairs(jobsById) do
		if not job.takenBy and job.type == kind and job.tier == tier then
			count = count + 1
		end
	end
	return count
end

-- The players whose client can make up jobs of this type (sorted).
local function jobMakers(kind)
	local ids = {}
	for _, id in ipairs(players.playing()) do
		local types = players.byId[id].jobTypes
		if types and types[kind] then
			table.insert(ids, id)
		end
	end
	return ids
end

-- The tiers to keep stocked: per job type a player's client can make up, tier 1 and the highest
-- tier of every player on the server. {{type, tier, open}}, the emptiest first.
local function wantedTiers()
	local wanted, seen = {}, {}
	local function want(kind, tier)
		local key = kind .. "|" .. tier
		if seen[key] then
			return
		end
		seen[key] = true
		table.insert(wanted, { type = kind, tier = tier, open = openCount(kind, tier) })
	end
	for kind in pairs(levels.knownTypes) do
		if #jobMakers(kind) > 0 then
			want(kind, 1)
			for _, id in ipairs(players.playing()) do
				want(kind, levels.topTierFor(id, kind))
			end
		end
	end
	table.sort(wanted, function(left, right)
		if left.open ~= right.open then
			return left.open < right.open
		end
		if left.type ~= right.type then
			return left.type < right.type
		end
		return left.tier < right.tier
	end)
	return wanted
end

-- A job as this player sees it in the Jobs app.
local function jobFor(job, player_id)
	local level = levels.levelFor(player_id, job.type)
	local minLevel = levels.tierLevel(job.type, job.tier) or 1
	return {
		id = job.id,
		type = job.type,
		tier = job.tier,
		minLevel = minLevel,
		locked = level < minLevel,
		title = job.title,
		position = job.position,
		destination = job.destination,
		length = job.length,
		pay = levels.payAt(job, level),
		xp = math.floor(levels.xpAt(job, level) + 0.5),
		data = job.data,
		state = job.takenBy == nil and "open" or (job.takenBy == player_id and "mine" or "taken"),
		takenBy = job.takenBy and players.name(job.takenBy) or nil,
	}
end

function jobs.send(player_id)
	local list = {}
	if enabled() then
		for _, job in pairs(jobsById) do
			table.insert(list, jobFor(job, player_id))
		end
		table.sort(list, function(left, right)
			return left.id < right.id
		end)
	end
	util.send(player_id, "convoy_jobs", { enabled = enabled(), jobs = list, levels = levels.levelsFor(player_id) })
end

function jobs.sendToPlaying()
	for _, id in ipairs(players.playing()) do
		jobs.send(id)
	end
end

local function reopen(job, why)
	local taker = job.takenBy
	levels.countGivenUp(taker, job.type)
	job.takenBy, job.takenAt = nil, nil
	util.log(string.format("job %d is open again (%s)", job.id, why))
	if taker and MP.IsPlayerConnected(taker) then
		util.notify(taker, "Job cancelled: " .. why, "warning")
	end
end

--== Called by main.lua ========================================================

-- Every second: taken jobs that ran out of time are open again; if a wanted tier is missing jobs
-- (wantedTiers), one player (in turn) is asked to make one up for it.
function jobs.tick()
	if not enabled() then
		return
	end
	local timeout = math.max(1, tonumber(config.server.jobTimeoutMinutes) or 30) * 60
	local changed = false
	for _, job in pairs(jobsById) do
		if job.takenBy and util.now() - job.takenAt > timeout then
			reopen(job, "out of time")
			changed = true
		end
	end
	if changed then
		jobs.sendToPlaying()
	end
	if util.now() - askedAt < ASK_EVERY then
		return
	end
	local need
	for _, wanted in ipairs(wantedTiers()) do
		if
			wanted.open < openJobsWanted()
			and util.now() - (asks[wanted.type .. "|" .. wanted.tier] or -math.huge) >= RETRY
		then
			need = wanted
			break
		end
	end
	if not need then
		return
	end
	local ids = jobMakers(need.type)
	askedAt = util.now()
	asks[need.type .. "|" .. need.tier] = util.now()
	util.send(
		ids[(jobCounter + math.floor(util.now())) % #ids + 1],
		"convoy_jobGenerate",
		{ type = need.type, tier = need.tier }
	)
end

function jobs.leave(player_id)
	local changed = false
	for _, job in pairs(jobsById) do
		if job.takenBy == player_id then
			reopen(job, players.name(player_id) .. " left")
			changed = true
		end
	end
	if changed then
		jobs.sendToPlaying()
	end
end

jobs.consoleCommands = {
	{
		name = "jobs",
		help = { { "convoy jobs | convoy jobs reset", "show jobs / drop all of them" } },
		run = function(words)
			if words[1] and words[1]:lower() == "reset" then
				jobsById = {}
				jobs.sendToPlaying()
				return "Jobs dropped (new ones follow)"
			end
			local lines = payouts.lines()
			for _, job in pairs(jobsById) do
				table.insert(
					lines,
					string.format(
						"  #%d %s tier %d: %s to %s, %.1f km, $%d%s",
						job.id,
						job.type,
						job.tier,
						job.title,
						job.destination.name,
						job.length / 1000,
						job.pay,
						job.takenBy and (" – taken by " .. players.name(job.takenBy)) or " – open"
					)
				)
			end
			table.sort(lines)
			if #lines == 0 then
				return "Jobs: none" .. (enabled() and "" or " (switched off)")
			end
			return "Jobs:\n" .. table.concat(lines, "\n")
		end,
	},
	{
		name = "levels",
		help = { { "convoy levels | convoy levels reset <name>", "show job levels / back to level 1" } },
		run = function(words)
			if not (words[1] and words[1]:lower() == "reset") then
				return levels.describe()
			end
			local name = table.concat(words, " ", 2)
			if name == "" then
				return "Usage: convoy levels reset <player or profile>"
			end
			local profile = levels.reset(name)
			if not profile then
				return "No job levels for " .. name
			end
			jobs.sendToPlaying()
			return "Job levels of " .. profile .. " reset to level 1"
		end,
	},
}

jobs.events = {}

-- The client sends it when its career starts, before it reports the start (convoy_careerResult): the
-- types are kept even then, the list follows with the report.
function jobs.events.convoy_jobsRequest(player_id, data)
	local entry = players.byId[player_id]
	if not entry then
		return
	end
	local message = util.decodeTable(data)
	if message and type(message.types) == "table" then
		entry.jobTypes = {}
		local count = 0
		for _, typeName in pairs(message.types) do -- pairs: whatever the decoder numbers the list from
			local kind = util.checkedWord(typeName)
			if kind and count < TYPES_MAX then
				count = count + 1
				entry.jobTypes[kind] = true
				levels.knownTypes[kind] = true
			end
		end
	end
	if entry.careerActive then
		jobs.send(player_id)
	end
end

-- A client made up a job (after convoy_jobGenerate).
function jobs.events.convoy_jobOffer(player_id, data)
	local _, message = players.readFromPlaying(player_id, data)
	if not message or not enabled() then
		return
	end
	local destination = message.destination
	local kind, title, own =
		util.checkedWord(message.type), util.checkedText(message.title, TEXT_MAX), checkedJobData(message.data)
	local tier = tonumber(message.tier)
	local position = checkedPosition(message.position, true)
	local destinationPosition = type(destination) == "table" and checkedPosition(destination.position, true)
	local length, pay = tonumber(message.length), tonumber(message.pay)
	if
		not (
			kind
			and title
			and own
			and tier
			and levels.tierLevel(kind, tier)
			and position
			and destinationPosition
			and length
			and pay
		)
		or length ~= length
		or pay ~= pay
	then
		return
	end
	asks[kind .. "|" .. tier] = nil
	if openCount(kind, tier) >= openJobsWanted() then
		return
	end
	levels.knownTypes[kind] = true
	jobCounter = jobCounter + 1
	local job = {
		id = jobCounter,
		type = kind,
		tier = tier,
		title = title,
		data = own,
		position = position,
		destination = {
			name = util.checkedText(destination.name, TEXT_MAX) or "Destination",
			nameKey = util.checkedText(destination.nameKey, TEXT_MAX),
			near = destination.near == true or nil,
			position = destinationPosition,
		},
		length = math.max(0, math.min(1e5, length)),
		pay = math.floor(math.max(0, math.min(tonumber(config.server.jobPayMax) or 5000, pay)) + 0.5),
	}
	jobsById[job.id] = job
	util.log(
		string.format(
			"new job %d (%s, tier %d): %s to %s, $%d",
			job.id,
			job.type,
			job.tier,
			job.title,
			job.destination.name,
			job.pay
		)
	)
	jobs.sendToPlaying()
end

function jobs.events.convoy_jobTake(player_id, data)
	local _, message = players.readFromPlaying(player_id, data)
	local job = message and jobsById[tonumber(message.id)]
	if not job or not enabled() then
		return
	end
	if job.takenBy then
		if job.takenBy ~= player_id then
			util.notify(player_id, players.name(job.takenBy) .. " took that job first")
		end
		jobs.send(player_id)
		return
	end
	for _, other in pairs(jobsById) do
		if other.takenBy == player_id then
			util.notify(player_id, "Finish your job first", "warning")
			jobs.send(player_id)
			return
		end
	end
	local license = licenses.missing(player_id, job.type)
	if license then
		util.notify(player_id, "Needs the " .. license.name, "warning")
		jobs.send(player_id)
		return
	end
	local minLevel = levels.tierLevel(job.type, job.tier) or 1
	if levels.levelFor(player_id, job.type) < minLevel then
		util.notify(player_id, "Needs level " .. minLevel, "warning")
		jobs.send(player_id)
		return
	end
	job.takenBy, job.takenAt = player_id, util.now()
	util.log(string.format("%s took job %d", players.name(player_id), job.id))
	jobs.sendToPlaying()
end

function jobs.events.convoy_jobGiveUp(player_id, data)
	local _, message = players.readFromPlaying(player_id, data)
	local job = message and jobsById[tonumber(message.id)]
	if not job or job.takenBy ~= player_id then
		return
	end
	levels.countGivenUp(player_id, job.type)
	job.takenBy, job.takenAt = nil, nil
	util.log(string.format("%s gave up job %d", players.name(player_id), job.id))
	jobs.sendToPlaying()
end

-- share: how much of the pay was earned, 0..1 – less after new damage; tip: a tip on top, as a
-- share of the pay, at most TIP_MAX; fine: $ the job costs on top (cash lost), at most the job
-- type's fineMax (levels.lua; 0 for most); xpShare: how much of the XP was earned, 0..1 (default:
-- share). Paid once: that share of the taker's pay (with the level bonus) and the tip, less the
-- fine – below 0 the taker pays.
function jobs.events.convoy_jobDone(player_id, data)
	local _, message = players.readFromPlaying(player_id, data)
	local job = message and jobsById[tonumber(message.id)]
	if not job or job.takenBy ~= player_id then
		return
	end
	local share = util.checkedNumber(message.share, 0, 1, 1)
	local tip = util.checkedNumber(message.tip, 0, TIP_MAX, 0)
	local fine = math.floor(util.checkedNumber(message.fine, 0, levels.fineMax(job.type), 0) + 0.5)
	local xpShare = util.checkedNumber(message.xpShare, 0, 1, share)
	local full = levels.payAt(job, levels.levelFor(player_id, job.type))
	local earned = math.floor(full * share + 0.5)
	local deduction = full - earned + fine
	tip = math.floor(full * tip + 0.5)
	local pay = earned + tip - fine
	jobsById[job.id] = nil
	local xp, level, levelUp, newTier = levels.addJobXp(player_id, job, xpShare, pay, deduction)
	local payout = payouts.add(player_id, job, pay, deduction, tip, xp)
	util.log(
		string.format(
			"%s finished job %d: %s, %d XP (level %d)",
			players.name(player_id),
			job.id,
			util.dollars(pay),
			xp,
			level
		)
	)
	jobs.sendToPlaying() -- the new level first, so the client's save copy has it when the pay is saved
	payouts.send(player_id, payout)
	if newTier then
		util.notify(player_id, string.format("Level %d – new jobs!", level), "star")
	elseif levelUp then
		util.notify(player_id, string.format("Level %d – more pay!", level), "star")
	end
	for _, id in ipairs(players.playing()) do
		if id ~= player_id then
			util.notify(
				id,
				string.format("%s brought the %s to %s", players.name(player_id), job.title, job.destination.name),
				"local_shipping"
			)
		end
	end
end

return jobs
