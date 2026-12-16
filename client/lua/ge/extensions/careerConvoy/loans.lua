-- Career-Convoy :: loans from the bank (client)
--
-- The server keeps the loans (the steps, the fee, a rate per hour of play) and sends the state for
-- the Bank app (convoy_loan) and every booking: the loan itself, a rate, paying off
-- (convoy_loanBook). Each booking is booked once (money.book: the ids go into the career save) and
-- confirmed (convoy_loanBooked). A rate is always taken, also below $0; paying off is refused
-- without enough money.
-- state(): the loan for the Bank app (bank.lua); request, uiTake, uiPayOff: what the app asks for.
--
-- Messages: the server's loans.lua.

local loans = {}

local util, money

local current = nil -- the last convoy_loan, nil until it came
local clock = 0 -- s since the start (real time)
local receivedAt = 0 -- clock when it came: the next rate counts down from there

-- The Bank app shows the change at once (if it is open).
local function pushBank()
	local bank = util.extension("careerConvoy_bank")
	if bank then
		bank.push()
	end
end

--- The state for the Bank app: {enabled, steps = [{amount, total, open}], hours, loan = {amount,
--- total, left, rate, nextIn}, payingOff}, or nil until the server sent it. nextIn counts down here
--- (play time; the server sends it again with every rate).
function loans.state()
	if not current then
		return nil
	end
	local loan = type(current.loan) == "table" and current.loan or nil
	return {
		enabled = current.enabled == true,
		steps = type(current.steps) == "table" and current.steps or {},
		hours = type(current.hours) == "table" and current.hours or {},
		loan = loan and {
			amount = tonumber(loan.amount) or 0,
			total = tonumber(loan.total) or 0,
			left = tonumber(loan.left) or 0,
			rate = tonumber(loan.rate) or 0,
			nextIn = math.max(0, (tonumber(loan.nextIn) or 0) - (clock - receivedAt)),
		} or nil,
		payingOff = current.payingOff == true,
	}
end

--- The state again from the server (the Bank app opens).
function loans.request()
	util.send("convoy_loanRequest", {})
end

--- From the Bank app: borrow the step's amount (1 = the smallest), paid back in `hours` rates.
function loans.uiTake(step, hours)
	util.send("convoy_loanTake", { step = tonumber(step), hours = tonumber(hours) })
end

--- From the Bank app: pay the rest now.
function loans.uiPayOff()
	util.send("convoy_loanPayOff", {})
end

local function receiveLoan(data)
	local message = util.decode(data)
	if not message then
		return
	end
	current, receivedAt = message, clock
	if type(message.message) == "string" then
		util.toast("warning", message.message)
	end
	pushBank()
end

-- A booking: {id, amount (below 0: taken from the save), label, payOff}
local function receiveBooking(data)
	local message = util.decode(data)
	local amount = message and tonumber(message.amount)
	if not message or type(message.id) ~= "string" or not amount or amount == 0 or amount ~= math.floor(amount) then
		return
	end
	local label = type(message.label) == "string" and message.label:sub(1, 64) or "Loan"
	local ok, _, isNew = money.book("loan", message.id, amount, label, message.payOff == true)
	if ok == nil then
		return -- no answer: the server sends it again
	end
	util.send("convoy_loanBooked", { id = message.id, ok = ok })
	if isNew then
		local sign = amount > 0 and "+" or ""
		util.toast(amount < 0 and "info" or "success", sign .. util.dollars(amount) .. " · " .. label)
	end
	pushBank()
end

--== Hooks =====================================================================

function loans.onUpdate(dtReal)
	clock = clock + (tonumber(dtReal) or 0)
end

function loans.onBeamMPServerLeave()
	current = nil
end

function loans.onExtensionLoaded()
	util = extensions.careerConvoy_util
	money = extensions.careerConvoy_money
	util.on("convoy_loan", receiveLoan)
	util.on("convoy_loanBook", receiveBooking)
end

loans.onInit = function()
	setExtensionUnloadMode(loans, "manual")
end

return loans
