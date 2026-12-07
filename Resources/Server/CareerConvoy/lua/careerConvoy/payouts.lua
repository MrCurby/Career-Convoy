-- Career-Convoy :: pay for finished jobs, credited exactly once (server)
--
-- A finished job (sc_jobDone, jobs.lua) becomes a payout for the taker's save (profile). It is kept
-- in config/payouts.json and sent until that player's client confirms that it credited and saved
-- it: every RESEND s while they play, and at once on their next career start. So a crash, a lost
-- connection or a loading screen never costs the pay; the client credits each payout id only once.
-- payout = {id (string, unique across server restarts), job (job id), type, title, pay (with the tip),
--           deduction, tip, xp, profile, sentAt}
--
-- MESSAGES  (in: from a client, out: to a client)
--   out  sc_jobPaid     {payout, job, type, title, pay, deduction, tip, xp}  credit this (again
--                       until sc_jobPaidAck)
--   in   sc_jobPaidAck  {payout}  credited and saved

local U = require("careerConvoy.util")
local players = require("careerConvoy.players")
local profiles = require("careerConvoy.profiles")

local M = {}

local FILE = "payouts.json"
local RESEND = 10
local TITLE_MAX = 128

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

-- Sends a payout to the player of its save (again until confirmed, see M.tick).
function M.send(player_id, p)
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

-- A finished job of this player: kept until their client confirms it. Returns the payout; M.send
-- sends it.
function M.add(player_id, job, pay, deduction, tip, xp)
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
	return p
end

-- Sends this player every payout of their save that is still open (on their career start).
function M.deliver(player_id)
	local entry = players.byId[player_id]
	if not entry or not entry.careerActive or not entry.profile then
		return
	end
	for _, p in pairs(payouts) do
		if p.profile == entry.profile then
			M.send(player_id, p)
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

--== Called by main.lua ========================================================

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
				type = U.word(p.type) or "tow",
				title = U.text(p.title, TITLE_MAX) or U.text(p.vehicle, TITLE_MAX),
				pay = pay,
				deduction = tonumber(p.deduction) or 0,
				tip = tonumber(p.tip) or 0,
				xp = tonumber(p.xp) or 0,
				profile = p.profile,
			}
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
			M.send(id, p)
		end
	end
end

M.events = {}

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
