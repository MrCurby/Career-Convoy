-- Career-Convoy :: job levels per player and job type (server)
--
-- Every player has a level per job type. The server keeps it (config/progress.json, per profile
-- like payouts.json) and is the referee: the shared job list decides who gets which job, so a
-- level must not come from a client. A client's save only keeps a copy to show (the client's jobs.lua).
-- The rules come from RULES: the same for every job type, unless a job type has its own
-- (RULES_BY_TYPE, only the values that differ):
--   tierLevel  every job has a tier; tier t can be taken from level tierLevel[t]
--   bonus      the job's pay + bonus per level above 1: everyone sees their own pay
--   tierXp     tierXp[tier] x the share of the pay that was earned (new damage costs XP too);
--              lowTierXp of it for a job two or more tiers below the highest one you can take
--   level      follows from the XP (levelXp: xpBase x (level - 1)^1.5, or the job type's own list
--              levelXps: the XP each level starts at), at most maxLevel
--   fineMax    the most a job may cost its taker ($, the fine of convoy_jobDone); 0: never
-- progress[profile][type] = {xp, level, stats = {done, givenUp, earned, deducted, bestTier},
--                            history = {{at, job, tier, pay, deduction, xp, levelAfter}, ...}}
--                            (the last HISTORY_MAX jobs, newest first)

local util = require("careerConvoy.util")
local config = require("careerConvoy.config")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")

local levels = {}

local FILE = "progress.json"
local RULES = {
	tierLevel = { 1, 3, 5, 8 },
	tierXp = { 40, 70, 110, 160 },
	maxLevel = 10,
	xpBase = 100,
	bonus = 0.05,
	lowTierXp = 0.5,
	fineMax = 0,
}
-- job type -> the rules that differ from RULES, e.g. delivery = {tierLevel = {1, 4, 7}, tierXp = {50, 90, 140}}
levels.RULES_BY_TYPE = {
	-- a taxi ride is easier than a tow, and a smooth one earns a tip: a smaller level bonus
	taxi = { bonus = 0.03 },
	-- cash transport: three levels at fixed XP, one tier each; the tier sets the pay (no level
	-- bonus), and cash lost to robbers costs up to $5,000
	cash = {
		levelXps = { 0, 1000, 5000 },
		maxLevel = 3,
		tierLevel = { 1, 2, 3 },
		tierXp = { 100, 100, 100 },
		bonus = 0,
		fineMax = 5000,
	},
}
local HISTORY_MAX = 20

local progress = {}
-- job types seen (in progress.json, from a client or in an offer): everyone sees their level in them
levels.knownTypes = {}

-- The level rules of a job type: RULES with the type's own values over them.
local function rulesOf(kind)
	local own = levels.RULES_BY_TYPE[kind]
	if not own then
		return RULES
	end
	local rules = {}
	for key, value in pairs(RULES) do
		rules[key] = value
	end
	for key, value in pairs(own) do
		rules[key] = value
	end
	return rules
end

-- The XP a level needs.
local function levelXp(rules, level)
	if rules.levelXps then
		return rules.levelXps[level] or math.huge
	end
	return math.floor(rules.xpBase * (level - 1) ^ 1.5 + 0.5)
end

local function levelOf(rules, xp)
	local level = 1
	while level < rules.maxLevel and xp >= levelXp(rules, level + 1) do
		level = level + 1
	end
	return level
end

-- The highest tier this level can take.
local function topTier(rules, level)
	local tier = 1
	for candidate, needed in ipairs(rules.tierLevel) do
		if level >= needed then
			tier = candidate
		end
	end
	return tier
end

-- The level a tier needs, or nil for a tier the job type doesn't have.
function levels.tierLevel(kind, tier)
	return rulesOf(kind).tierLevel[tier]
end

-- A player's progress in a job type; with create, it is added to progress (a new player: level 1).
local function progressOf(profile, kind, create)
	local mine = profile and progress[profile]
	local typeProgress = mine and mine[kind]
	if typeProgress then
		return typeProgress
	end
	typeProgress =
		{ xp = 0, level = 1, stats = { done = 0, givenUp = 0, earned = 0, deducted = 0, bestTier = 0 }, history = {} }
	if create and profile then
		progress[profile] = mine or {}
		progress[profile][kind] = typeProgress
	end
	return typeProgress
end

function levels.levelFor(player_id, kind)
	return progressOf(profiles.ofPlayer(player_id), kind).level
end

-- The highest tier of a job type this player can take.
function levels.topTierFor(player_id, kind)
	return topTier(rulesOf(kind), levels.levelFor(player_id, kind))
end

-- The most a job of this type may cost its taker ($).
function levels.fineMax(kind)
	return rulesOf(kind).fineMax
end

-- What this level makes of a job's pay (at level 1).
local function payFactorOf(rules, level)
	return 1 + rules.bonus * (level - 1)
end

-- The pay of a job for a player of this level.
function levels.payAt(job, level)
	local pay = job.pay * payFactorOf(rulesOf(job.type), level)
	return math.floor(math.min(tonumber(config.server.jobPayMax) or 5000, pay) + 0.5)
end

-- The XP a job gives a player of this level when all of its pay is earned (not rounded).
function levels.xpAt(job, level)
	local rules = rulesOf(job.type)
	local xp = rules.tierXp[job.tier] or rules.tierXp[1]
	if topTier(rules, level) - job.tier >= 2 then
		xp = xp * rules.lowTierXp
	end
	return xp
end

local function save()
	util.writeJson(FILE, { version = 1, profiles = progress })
end

-- A player's levels for the Jobs app: type -> {level, xp, from, to, payFactor, tiers} (from/to: the XP of
-- this level and the next one; to = nil at the top level; payFactor: of this level; tiers: {level (needed),
-- xp (of a job)} per tier – for jobs that aren't in the list yet, e.g. bus lines). Every known job type,
-- level 1 without progress.
function levels.levelsFor(player_id)
	local out = {}
	for kind in pairs(levels.knownTypes) do
		local typeProgress, rules = progressOf(profiles.ofPlayer(player_id), kind), rulesOf(kind)
		local tiers = {}
		for tier, needed in ipairs(rules.tierLevel) do
			local xp = levels.xpAt({ type = kind, tier = tier }, typeProgress.level)
			tiers[tier] = { level = needed, xp = math.floor(xp + 0.5) }
		end
		out[kind] = {
			level = typeProgress.level,
			xp = typeProgress.xp,
			from = levelXp(rules, typeProgress.level),
			to = typeProgress.level < rules.maxLevel and levelXp(rules, typeProgress.level + 1) or nil,
			payFactor = payFactorOf(rules, typeProgress.level),
			tiers = tiers,
		}
	end
	return out
end

-- A finished job (share: of the XP earned, 0..1; pay: what the taker got, below 0 after a fine): XP
-- and stats for the taker. Returns the XP, the level, whether it rose and whether a new tier opened.
function levels.addJobXp(player_id, job, share, pay, deduction)
	local kind = job.type
	local typeProgress = progressOf(profiles.ofPlayer(player_id), kind, true)
	local rules = rulesOf(kind)
	local before, levelBefore = topTier(rules, typeProgress.level), typeProgress.level
	local xp = math.floor(levels.xpAt(job, typeProgress.level) * share + 0.5)
	typeProgress.xp = typeProgress.xp + xp
	typeProgress.level = levelOf(rules, typeProgress.xp)
	typeProgress.stats.done = typeProgress.stats.done + 1
	typeProgress.stats.earned = typeProgress.stats.earned + pay
	typeProgress.stats.deducted = typeProgress.stats.deducted + deduction
	typeProgress.stats.bestTier = math.max(typeProgress.stats.bestTier, job.tier)
	table.insert(typeProgress.history, 1, {
		at = os.time(),
		job = job.id,
		tier = job.tier,
		pay = pay,
		deduction = deduction,
		xp = xp,
		levelAfter = typeProgress.level,
	})
	while #typeProgress.history > HISTORY_MAX do
		table.remove(typeProgress.history)
	end
	save()
	return xp, typeProgress.level, typeProgress.level > levelBefore, topTier(rules, typeProgress.level) > before
end

function levels.countGivenUp(player_id, kind)
	if not player_id or not kind then
		return
	end
	local typeProgress = progressOf(profiles.ofPlayer(player_id), kind, true)
	typeProgress.stats.givenUp = typeProgress.stats.givenUp + 1
	save()
end

-- convoy levels reset <name>: a player on the server (part of the name is enough) or a profile back to
-- level 1. Returns the profile, or nil if it has no levels.
function levels.reset(name)
	local profile = progress[name] and name or nil
	if not profile then
		for id in pairs(players.byId) do
			if players.name(id):lower():find(name:lower(), 1, true) then
				profile = profiles.ofPlayer(id)
				break
			end
		end
	end
	if not profile or not progress[profile] then
		return nil
	end
	progress[profile] = nil
	save()
	return profile
end

-- convoy levels: every player's job levels
function levels.describe()
	local lines = {}
	for profile, kinds in pairs(progress) do
		for kind, typeProgress in pairs(kinds) do
			table.insert(
				lines,
				string.format(
					"  %s %s: level %d, %d XP, %d done",
					profile,
					kind,
					typeProgress.level,
					typeProgress.xp,
					typeProgress.stats.done
				)
			)
		end
	end
	table.sort(lines)
	if #lines == 0 then
		return "Job levels: nobody has any yet"
	end
	return "Job levels:\n" .. table.concat(lines, "\n")
end

--- What is kept for the save `from` belongs to the save `to` from now on (see profiles.lua).
function levels.moveSave(from, to)
	if util.moveKey(progress, from, to) then
		save()
	end
end

--== Called by main.lua ========================================================

function levels.load()
	local value = util.readJson(FILE, "job levels start over", function(loaded)
		return type(loaded.profiles) == "table"
	end)
	if not value then
		return
	end
	progress = {}
	for profile, kinds in pairs(value.profiles) do
		if type(profile) == "string" and type(kinds) == "table" then
			for kind, typeProgress in pairs(kinds) do
				local xp = type(typeProgress) == "table" and tonumber(typeProgress.xp)
				if type(kind) == "string" and xp and xp >= 0 then
					local entry = progressOf(profile, kind, true)
					entry.xp, entry.level = xp, levelOf(rulesOf(kind), xp)
					local stats = type(typeProgress.stats) == "table" and typeProgress.stats or {}
					for statName in pairs(entry.stats) do
						entry.stats[statName] = tonumber(stats[statName]) or 0
					end
					entry.history = type(typeProgress.history) == "table" and typeProgress.history or {}
					levels.knownTypes[kind] = true
				end
			end
		end
	end
end

return levels
