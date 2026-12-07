-- Career-Convoy :: the shared job list (server)
--
-- The server keeps one list for everyone; the clients make the jobs up (they know the map: road
-- network, repair shops, vehicles) when the server asks one of them (sc_jobGenerate) – one whose
-- client has that job type (it tells its job types in sc_jobsRequest). A job goes to the first
-- player who takes it, is paid once (payouts.lua) and is open again if that player leaves, gives
-- up or runs out of time. Who may take which job and for what pay: levels.lua, licenses.lua.
-- What a job is about is up to its job type on the client (jobs.lua, towJobs.lua, taxiJobs.lua
-- there); the server only knows what every job has:
-- job = {id, type ("tow"), tier (1.., see levels.lua), title (e.g. the vehicle),
--        pos = {x, y, z} (where it starts), dest = {name, pos = {x, y, z}}, length (m), pay (at
--        level 1), data (the type's own fields, passed on as they are, at most DATA_MAX bytes
--        as JSON), takenBy (player id), takenAt}
-- Enough jobs for everyone: per job type, the open jobs are kept at server.jobsOpen for tier 1 and
-- for the highest tier each player on the server can take (wantedTiers). A job type and tier that
-- got no job after it was asked for (no place for it on this map) waits RETRY s, so the others
-- don't wait for it.
--
-- MESSAGES  (in: from a client, out: to a client)
--   in   sc_jobsRequest  {types}  the Jobs app wants the list; types: the job types this client
--                        can make up
--   out  sc_jobs         {enabled, jobs = [job, with state "open" | "taken" | "mine", takenBy
--                        (name), minLevel, locked, pay and xp (yours)], levels = {type: level}}
--   out  sc_jobGenerate  {type, tier}  please make up a new job
--   in   sc_jobOffer     {type, tier, title, pos, dest, length, pay, data}  a new job
--   in   sc_jobTake      {id}
--   in   sc_jobGiveUp    {id}
--   in   sc_jobDone      {id, share, tip}  done (the pay: payouts.lua)

local U = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")
local levels = require("careerConvoy.levels")
local licenses = require("careerConvoy.licenses")
local payouts = require("careerConvoy.payouts")

local M = {}

local ASK_EVERY = 5 -- s between two requests for a new job
local RETRY = 30 -- s before a job type and tier is asked for again when no job of it came
local TEXT_MAX = 128
local DATA_MAX = 2048
local TYPES_MAX = 16 -- job types one client may tell
local TIP_MAX = 0.25 -- share of the pay a tip may be at most

local jobs = {} -- id -> job
local jobSeq = 0
local askedAt = -math.huge
local asks = {} -- "type|tier" -> when it was asked for, until a job of it comes

local function enabled()
	return config.server.jobs == true
end

local function openWanted()
	return math.max(0, tonumber(config.server.jobsOpen) or 3)
end

local function vecOf(v, withZ)
	if type(v) ~= "table" then
		return nil
	end
	local x, y, z = tonumber(v.x), tonumber(v.y), tonumber(v.z)
	if not x or not y or x ~= x or y ~= y or (withZ and (not z or z ~= z)) then
		return nil
	end
	if math.abs(x) > 1e6 or math.abs(y) > 1e6 or (z and math.abs(z) > 1e6) then
		return nil
	end
	return { x = x, y = y, z = z }
end

-- A job type's own fields: a table, small enough.
local function dataOf(v)
	if v == nil then
		return {}
	end
	if type(v) ~= "table" then
		return nil
	end
	local ok, json = pcall(U.encode, v)
	if not ok or type(json) ~= "string" or #json > DATA_MAX then
		return nil
	end
	return v
end

-- open jobs of a job type and tier
local function openCount(kind, tier)
	local n = 0
	for _, job in pairs(jobs) do
		if not job.takenBy and job.type == kind and job.tier == tier then
			n = n + 1
		end
	end
	return n
end

-- The players whose client can make up jobs of this type (sorted).
local function makers(kind)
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
		if #makers(kind) > 0 then
			want(kind, 1)
			for _, id in ipairs(players.playing()) do
				want(kind, levels.topTierFor(id, kind))
			end
		end
	end
	table.sort(wanted, function(a, b)
		if a.open ~= b.open then
			return a.open < b.open
		end
		if a.type ~= b.type then
			return a.type < b.type
		end
		return a.tier < b.tier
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
		pos = job.pos,
		dest = job.dest,
		length = job.length,
		pay = levels.payAt(job, level),
		xp = math.floor(levels.xpAt(job, level) + 0.5),
		data = job.data,
		state = job.takenBy == nil and "open" or (job.takenBy == player_id and "mine" or "taken"),
		takenBy = job.takenBy and players.name(job.takenBy) or nil,
	}
end

function M.send(player_id)
	local list = {}
	if enabled() then
		for _, job in pairs(jobs) do
			table.insert(list, jobFor(job, player_id))
		end
		table.sort(list, function(a, b)
			return a.id < b.id
		end)
	end
	U.send(player_id, "sc_jobs", { enabled = enabled(), jobs = list, levels = levels.levelsFor(player_id) })
end

function M.sendToAll()
	for _, id in ipairs(players.playing()) do
		M.send(id)
	end
end

local function reopen(job, why)
	local taker = job.takenBy
	levels.addGivenUp(taker, job.type)
	job.takenBy, job.takenAt = nil, nil
	U.log(string.format("job %d is open again (%s)", job.id, why))
	if taker and MP.IsPlayerConnected(taker) then
		U.notify(taker, "Job cancelled: " .. why, "warning")
	end
end

--== Called by main.lua ========================================================

-- Every second: taken jobs that ran out of time are open again; if a wanted tier is missing jobs
-- (wantedTiers), one player (in turn) is asked to make one up for it.
function M.tick()
	if not enabled() then
		return
	end
	local timeout = math.max(1, tonumber(config.server.jobTimeoutMinutes) or 30) * 60
	local changed = false
	for _, job in pairs(jobs) do
		if job.takenBy and U.now() - job.takenAt > timeout then
			reopen(job, "out of time")
			changed = true
		end
	end
	if changed then
		M.sendToAll()
	end
	if U.now() - askedAt < ASK_EVERY then
		return
	end
	local need
	for _, w in ipairs(wantedTiers()) do
		if w.open < openWanted() and U.now() - (asks[w.type .. "|" .. w.tier] or -math.huge) >= RETRY then
			need = w
			break
		end
	end
	if not need then
		return
	end
	local ids = makers(need.type)
	askedAt = U.now()
	asks[need.type .. "|" .. need.tier] = U.now()
	U.send(ids[(jobSeq + math.floor(U.now())) % #ids + 1], "sc_jobGenerate", { type = need.type, tier = need.tier })
end

function M.leave(player_id)
	local changed = false
	for _, job in pairs(jobs) do
		if job.takenBy == player_id then
			reopen(job, players.name(player_id) .. " left")
			changed = true
		end
	end
	if changed then
		M.sendToAll()
	end
end

M.consoleCommands = {
	{
		name = "jobs",
		help = { { "sc jobs | sc jobs reset", "show jobs / drop all of them" } },
		run = function(args)
			if args[1] and args[1]:lower() == "reset" then
				jobs = {}
				M.sendToAll()
				return "Jobs dropped (new ones follow)"
			end
			local lines = payouts.lines()
			for _, job in pairs(jobs) do
				table.insert(
					lines,
					string.format(
						"  #%d %s tier %d: %s to %s, %.1f km, $%d%s",
						job.id,
						job.type,
						job.tier,
						job.title,
						job.dest.name,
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
		help = { { "sc levels | sc levels reset <name>", "show job levels / back to level 1" } },
		run = function(args)
			if not (args[1] and args[1]:lower() == "reset") then
				return levels.describe()
			end
			local name = table.concat(args, " ", 2)
			if name == "" then
				return "Usage: sc levels reset <player or profile>"
			end
			local profile = levels.reset(name)
			if not profile then
				return "No job levels for " .. name
			end
			M.sendToAll()
			return "Job levels of " .. profile .. " reset to level 1"
		end,
	},
}

M.events = {}

-- The client sends it when its career starts, before it reports the start (sc_careerResult): the
-- types are kept even then, the list follows with the report.
function M.events.sc_jobsRequest(player_id, data)
	local entry = players.byId[player_id]
	if not entry then
		return
	end
	local msg = U.decodeTable(data)
	if msg and type(msg.types) == "table" then
		entry.jobTypes = {}
		local count = 0
		for _, v in pairs(msg.types) do -- pairs: whatever the decoder numbers the list from
			local kind = U.word(v)
			if kind and count < TYPES_MAX then
				count = count + 1
				entry.jobTypes[kind] = true
				levels.knownTypes[kind] = true
			end
		end
	end
	if entry.careerActive then
		M.send(player_id)
	end
end

-- A client made up a job (after sc_jobGenerate).
function M.events.sc_jobOffer(player_id, data)
	local entry = players.byId[player_id]
	local msg = U.decodeTable(data)
	if not entry or not entry.careerActive or not msg or not enabled() then
		return
	end
	local dest = msg.dest
	local kind, title, own = U.word(msg.type), U.text(msg.title, TEXT_MAX), dataOf(msg.data)
	local tier = tonumber(msg.tier)
	local pos = vecOf(msg.pos, true)
	local destPos = type(dest) == "table" and vecOf(dest.pos, true)
	local length, pay = tonumber(msg.length), tonumber(msg.pay)
	if
		not (kind and title and own and tier and levels.tierLevel(kind, tier) and pos and destPos and length and pay)
		or length ~= length
		or pay ~= pay
	then
		return
	end
	asks[kind .. "|" .. tier] = nil
	if openCount(kind, tier) >= openWanted() then
		return
	end
	levels.knownTypes[kind] = true
	jobSeq = jobSeq + 1
	local job = {
		id = jobSeq,
		type = kind,
		tier = tier,
		title = title,
		data = own,
		pos = pos,
		dest = { name = U.text(dest.name, TEXT_MAX) or "Destination", pos = destPos },
		length = math.max(0, math.min(1e5, length)),
		pay = math.floor(math.max(0, math.min(tonumber(config.server.jobPayMax) or 5000, pay)) + 0.5),
	}
	jobs[job.id] = job
	U.log(
		string.format(
			"new job %d (%s, tier %d): %s to %s, $%d",
			job.id,
			job.type,
			job.tier,
			job.title,
			job.dest.name,
			job.pay
		)
	)
	M.sendToAll()
end

function M.events.sc_jobTake(player_id, data)
	local entry = players.byId[player_id]
	local msg = U.decodeTable(data)
	local job = msg and jobs[tonumber(msg.id)]
	if not entry or not entry.careerActive or not job or not enabled() then
		return
	end
	if job.takenBy then
		if job.takenBy ~= player_id then
			U.notify(player_id, players.name(job.takenBy) .. " took that job first")
		end
		M.send(player_id)
		return
	end
	for _, other in pairs(jobs) do
		if other.takenBy == player_id then
			U.notify(player_id, "Finish your job first", "warning")
			M.send(player_id)
			return
		end
	end
	local license = licenses.missing(player_id, job.type)
	if license then
		U.notify(player_id, "Needs the " .. license.name, "warning")
		M.send(player_id)
		return
	end
	local minLevel = levels.tierLevel(job.type, job.tier) or 1
	if levels.levelFor(player_id, job.type) < minLevel then
		U.notify(player_id, "Needs level " .. minLevel, "warning")
		M.send(player_id)
		return
	end
	job.takenBy, job.takenAt = player_id, U.now()
	U.log(string.format("%s took job %d", players.name(player_id), job.id))
	M.sendToAll()
end

function M.events.sc_jobGiveUp(player_id, data)
	local msg = U.decodeTable(data)
	local job = msg and jobs[tonumber(msg.id)]
	if not job or job.takenBy ~= player_id then
		return
	end
	levels.addGivenUp(player_id, job.type)
	job.takenBy, job.takenAt = nil, nil
	U.log(string.format("%s gave up job %d", players.name(player_id), job.id))
	M.sendToAll()
end

-- share: how much of the pay was earned, 0..1 – less after new damage; tip: a tip on top, as a
-- share of the pay, at most TIP_MAX. Paid once: that share of the taker's pay (with the level
-- bonus) and the tip; the taker gets the XP of the share.
function M.events.sc_jobDone(player_id, data)
	local entry = players.byId[player_id]
	local msg = U.decodeTable(data)
	local job = msg and jobs[tonumber(msg.id)]
	if not entry or not job or job.takenBy ~= player_id then
		return
	end
	local share = tonumber(msg.share)
	share = share and share == share and math.max(0, math.min(1, share)) or 1
	local tip = tonumber(msg.tip)
	tip = tip and tip == tip and math.max(0, math.min(TIP_MAX, tip)) or 0
	local full = levels.payAt(job, levels.levelFor(player_id, job.type))
	local earned = math.floor(full * share + 0.5)
	local deduction = full - earned
	tip = math.floor(full * tip + 0.5)
	local pay = earned + tip
	jobs[job.id] = nil
	local xp, level, levelUp, newTier = levels.addJobXp(player_id, job, share, pay, deduction)
	local payout = payouts.add(player_id, job, pay, deduction, tip, xp)
	U.log(string.format("%s finished job %d: $%d, %d XP (level %d)", players.name(player_id), job.id, pay, xp, level))
	M.sendToAll() -- the new level first, so the client's save copy has it when the pay is saved
	payouts.send(player_id, payout)
	if newTier then
		U.notify(player_id, string.format("Level %d – new jobs!", level), "star")
	elseif levelUp then
		U.notify(player_id, string.format("Level %d – more pay!", level), "star")
	end
	for _, id in ipairs(players.playing()) do
		if id ~= player_id then
			U.notify(
				id,
				string.format("%s brought the %s to %s", players.name(player_id), job.title, job.dest.name),
				"local_shipping"
			)
		end
	end
end

return M
