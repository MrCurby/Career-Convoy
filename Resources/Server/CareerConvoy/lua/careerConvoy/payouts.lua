-- Career-Convoy :: pay for finished jobs, credited exactly once (server)
--
-- A finished job (sc_jobDone) becomes a payout for the taker's save (profile). It is kept in
-- config/payouts.json and sent (sc_jobPaid) until that player's client confirms that it credited
-- and saved it (sc_jobPaidAck): every RESEND s while they play, and at once on their next
-- career start. So a crash, a lost connection or a loading screen never costs the pay; the
-- client credits each payout id only once.
-- payout = {id (string, unique across server restarts), job (job id), type, title, pay (with the tip),
--           deduction, tip, xp, profile, sentAt}

local U = require("careerConvoy.util")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")
local levels = require("careerConvoy.levels")
local jobs = require("careerConvoy.jobs")

local M = {}

local FILE = "payouts.json"
local RESEND = 10
local TIP_MAX = 0.25 -- share of the pay a tip may be at most
local payouts = {}
local payoutSeq = 0

local function save()
	local stored = {}
	for id, p in pairs(payouts) do
		stored[id] = {
			job = p.job,
			type = p.type,
			title = p.title,
			pay = p.pay,
			deduction = p.deduction,
			tip = p.tip,
			xp = p.xp,
			profile = p.profile,
		}
	end
	U.writeJson(FILE, stored)
end

function M.load()
	local value = U.readJson(FILE, "open job payouts are not sent")
	if not value then
		return
	end
	payouts = {}
	for id, p in pairs(value) do
		local pay = type(p) == "table" and tonumber(p.pay)
		if type(id) == "string" and pay and pay >= 0 and type(p.profile) == "string" then
			-- older versions only had towing jobs and called the title "vehicle"
			payouts[id] = {
				id = id,
				job = tonumber(p.job),
				type = jobs.typeId(p.type) or "tow",
				title = jobs.text(p.title) or jobs.text(p.vehicle),
				pay = pay,
				deduction = tonumber(p.deduction) or 0,
				tip = tonumber(p.tip) or 0,
				xp = tonumber(p.xp) or 0,
				profile = p.profile,
			}
		end
	end
end

local function send(player_id, p)
	p.sentAt = U.now()
	U.send(player_id, "sc_jobPaid", {
		payout = p.id,
		job = p.job,
		type = p.type,
		title = p.title,
		pay = p.pay,
		deduction = p.deduction,
		tip = p.tip,
		xp = p.xp,
	})
end

-- Sends this player every payout of their save that is still open (on their career start).
function M.deliver(player_id)
	local entry = players.byId[player_id]
	if not entry or not entry.careerActive or not entry.profile then
		return
	end
	for _, p in pairs(payouts) do
		if p.profile == entry.profile then
			send(player_id, p)
		end
	end
end

-- Every second: payouts without confirmation go out again.
function M.tick()
	if not next(payouts) then
		return
	end
	local byProfile = {}
	for _, id in ipairs(players.playing()) do
		local profile = players.byId[id].profile
		if profile then
			byProfile[profile] = id
		end
	end
	for _, p in pairs(payouts) do
		local id = byProfile[p.profile]
		if id and U.now() - (p.sentAt or -math.huge) >= RESEND then
			send(id, p)
		end
	end
end

-- sc jobs: one console line per payout that isn't confirmed yet
function M.lines()
	local lines = {}
	for _, p in pairs(payouts) do
		table.insert(
			lines,
			string.format("  payout $%d for %s to save %s – not confirmed yet", p.pay, tostring(p.title), p.profile)
		)
	end
	return lines
end

M.events = {}

-- The job is done: {id, share, tip} (share: how much of the pay was earned, 0..1 – less after new
-- damage; tip: a tip on top, as a share of the pay, at most TIP_MAX). Paid once: that share of the
-- taker's pay (with the level bonus) and the tip; the taker gets the XP of the share.
function M.events.sc_jobDone(player_id, data)
	local entry = players.byId[player_id]
	local msg = U.decodeTable(data)
	if not entry or not msg then
		return
	end
	local job = jobs.finish(player_id, msg.id)
	if not job then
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
	local xp, level, levelUp, newTier = levels.addJobXp(player_id, job, share, pay, deduction)
	payoutSeq = payoutSeq + 1
	local p = {
		id = string.format("%d-%d-%d", os.time(), job.id, payoutSeq),
		job = job.id,
		type = job.type,
		title = job.title,
		pay = pay,
		deduction = deduction,
		tip = tip,
		xp = xp,
		profile = profiles.ofPlayer(player_id),
	}
	payouts[p.id] = p
	save()
	U.log(string.format("%s finished job %d: $%d, %d XP (level %d)", players.name(player_id), job.id, pay, xp, level))
	jobs.sendToAll() -- the new level first, so the client's save copy has it when the pay is saved
	send(player_id, p)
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

-- The client credited and saved a payout: {payout}
function M.events.sc_jobPaidAck(player_id, data)
	local entry = players.byId[player_id]
	local msg = U.decodeTable(data)
	local p = msg and type(msg.payout) == "string" and payouts[msg.payout]
	if not entry or not p or p.profile ~= entry.profile then
		return
	end
	payouts[p.id] = nil
	save()
	U.log(string.format("%s received $%d for job %s", players.name(player_id), p.pay, tostring(p.job)))
end

return M
