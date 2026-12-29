-- Career-Convoy :: pay for finished jobs, credited exactly once (server)
--
-- A finished job (convoy_jobDone, jobs.lua) becomes a payout for the taker's save (profile). It is kept
-- in config/payouts.json and sent until that player's client confirms that it credited and saved
-- it: every RESEND s while they play, and at once on their next career start. So a crash, a lost
-- connection or a loading screen never costs the pay; the client credits each payout id only once.
-- payout = {id (string, unique across server restarts), job (job id), type, title, pay (with the tip;
--           below 0 after a fine: the client debits it), deduction, tip, xp, profile, sentAt}
--
-- MESSAGES  (in: from a client, out: to a client)
--   out  convoy_jobPaid     {payout, job, type, title, pay, deduction, tip, xp}  credit this (again
--                       until convoy_jobPaidAck)
--   in   convoy_jobPaidAck  {payout}  credited and saved

local util = require("careerConvoy.util")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")

local payouts = {}

local FILE = "payouts.json"
local RESEND = 10
local TITLE_MAX = 128

local payoutsById = {}
local payoutCounter = 0

local function save()
	local stored = {}
	for id, payout in pairs(payoutsById) do
		stored[id] = {
			job = payout.job,
			type = payout.type,
			title = payout.title,
			pay = payout.pay,
			deduction = payout.deduction,
			tip = payout.tip,
			xp = payout.xp,
			profile = payout.profile,
		}
	end
	util.writeJson(FILE, stored)
end

-- Sends a payout to the player of its save (again until confirmed, see payouts.tick).
function payouts.send(player_id, payout)
	payout.sentAt = util.now()
	util.send(player_id, "convoy_jobPaid", {
		payout = payout.id,
		job = payout.job,
		type = payout.type,
		title = payout.title,
		pay = payout.pay,
		deduction = payout.deduction,
		tip = payout.tip,
		xp = payout.xp,
	})
end

-- A finished job of this player: kept until their client confirms it. Returns the payout;
-- payouts.send sends it.
function payouts.add(player_id, job, pay, deduction, tip, xp)
	payoutCounter = payoutCounter + 1
	local payout = {
		id = string.format("%d-%d-%d", os.time(), job.id, payoutCounter),
		job = job.id,
		type = job.type,
		title = job.title,
		pay = pay,
		deduction = deduction,
		tip = tip,
		xp = xp,
		profile = profiles.ofPlayer(player_id),
	}
	payoutsById[payout.id] = payout
	save()
	return payout
end

-- Sends this player every payout of their save that is still open (on their career start).
function payouts.deliver(player_id)
	local entry = players.byId[player_id]
	if not entry or not entry.careerActive or not entry.profile then
		return
	end
	for _, payout in pairs(payoutsById) do
		if payout.profile == entry.profile then
			payouts.send(player_id, payout)
		end
	end
end

-- convoy jobs: one console line per payout that isn't confirmed yet
function payouts.lines()
	local lines = {}
	for _, payout in pairs(payoutsById) do
		table.insert(
			lines,
			string.format(
				"  payout %s for %s to save %s – not confirmed yet",
				util.dollars(payout.pay),
				tostring(payout.title),
				payout.profile
			)
		)
	end
	return lines
end

--- What is kept for the save `from` belongs to the save `to` from now on (see profiles.lua).
function payouts.moveSave(from, to)
	local moved = false
	for _, payout in pairs(payoutsById) do
		if payout.profile == from then
			payout.profile, moved = to, true
		end
	end
	if moved then
		save()
	end
end

--== Called by main.lua ========================================================

function payouts.load()
	local value = util.readJson(FILE, "open job payouts are not sent")
	if not value then
		return
	end
	payoutsById = {}
	for id, payout in pairs(value) do
		local pay = type(payout) == "table" and tonumber(payout.pay)
		if type(id) == "string" and pay and pay == pay and type(payout.profile) == "string" then
			payoutsById[id] = {
				id = id,
				job = tonumber(payout.job),
				type = util.checkedWord(payout.type),
				title = util.checkedText(payout.title, TITLE_MAX),
				pay = pay,
				deduction = tonumber(payout.deduction) or 0,
				tip = tonumber(payout.tip) or 0,
				xp = tonumber(payout.xp) or 0,
				profile = payout.profile,
			}
		end
	end
end

-- Every second: payouts without confirmation go out again.
function payouts.tick()
	if not next(payoutsById) then
		return
	end
	local byProfile = {}
	for _, id in ipairs(players.playing()) do
		local profile = players.byId[id].profile
		if profile then
			byProfile[profile] = id
		end
	end
	for _, payout in pairs(payoutsById) do
		local id = byProfile[payout.profile]
		if id and util.now() - (payout.sentAt or -math.huge) >= RESEND then
			payouts.send(id, payout)
		end
	end
end

payouts.events = {}

function payouts.events.convoy_jobPaidAck(player_id, data)
	local entry = players.byId[player_id]
	local message = util.decodeTable(data)
	local payout = message and type(message.payout) == "string" and payoutsById[message.payout]
	if not entry or not payout or payout.profile ~= entry.profile then
		return
	end
	payoutsById[payout.id] = nil
	save()
	util.log(
		string.format("%s received %s for job %s", players.name(player_id), util.dollars(payout.pay), tostring(payout.job))
	)
end

return payouts
