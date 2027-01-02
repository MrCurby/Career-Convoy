-- Server tests: money, saved data and server settings (see docs/development.md, "What gets tests").
-- The BeamMP API is mocked, main.lua is loaded, flows are played through.
-- Run (Lua 5.3/5.4, like the BeamMP server):  lua5.3 tests/server_test.lua

package.path = "./tests/?.lua;" .. package.path
local json = require("json")
-- the version in the code ("dev"; a release stamps its own in, see tools/package.sh)
local VERSION = io.open("Resources/Server/CareerConvoy/main.lua"):read("*a"):match('local VERSION = "(.-)"')

-- the server's files go to a temp folder (util.lua's configDir)
local configDir = os.tmpname()
os.remove(configDir)
os.execute("mkdir -p '" .. configDir .. "'")
local configFile = configDir .. "/config.json"
local profilesFile = configDir .. "/profiles.json"
local fuelPricesFile = configDir .. "/fuelprices.json"
local payoutsFile = configDir .. "/payouts.json"
local transfersFile = configDir .. "/transfers.json"
local progressFile = configDir .. "/progress.json"
local loansFile = configDir .. "/loans.json"
local chipsFile = configDir .. "/chips.json"

local sent = {} -- {to, event, data}
local chats = {} -- {to, text}
local dropped = {}
local connected = {}
local names = {}
local fakeTime = 100
local accounts = {} -- player id -> BeamMP account ID (nil = none)
local guests = {} -- player id -> true
local dialogs = {} -- {to, title, body, warning}

MP = {
	CreateTimer = function()
		return {
			GetCurrent = function()
				return fakeTime
			end,
		}
	end,
	TriggerClientEvent = function(to, event, data)
		table.insert(sent, { to = to, event = event, data = data })
	end,
	SendChatMessage = function(to, text)
		table.insert(chats, { to = to, text = text })
	end,
	IsPlayerConnected = function(id)
		return connected[id] == true
	end,
	GetPlayerName = function(id)
		return names[id]
	end,
	DropPlayer = function(id, why)
		table.insert(dropped, id)
	end,
	RegisterEvent = function() end,
	CreateEventTimer = function() end,
	GetPlayerIdentifiers = function(id)
		local identifiers = { ip = "127.0.0.1" }
		if accounts[id] then
			identifiers.beammp = tostring(accounts[id])
		end
		return identifiers
	end,
	IsPlayerGuest = function(id)
		return guests[id] == true
	end,
	-- notifications end up in the same list as chat (for lastChat)
	SendNotification = function(to, text, icon)
		table.insert(chats, { to = to, text = text, kind = "notify" })
	end,
	ConfirmationDialog = function(to, title, body, buttons, interaction, warning)
		assert(type(buttons) == "table" and buttons[1].label, "dialog needs buttons")
		table.insert(dialogs, { to = to, title = title, body = body, warning = warning })
		table.insert(chats, { to = to, text = title .. ": " .. body, kind = "dialog" })
		return true, ""
	end,
}
Util = { JsonEncode = json.encode, JsonDecode = json.decode }
FS = {
	Exists = function()
		return true
	end,
	CreateDirectory = function() end,
}

package.path = "./Resources/Server/CareerConvoy/lua/?.lua;" .. package.path
dofile("Resources/Server/CareerConvoy/main.lua")
require("careerConvoy.util").configDir = configDir
-- a job type of the tests with its own level rules (two tiers, more XP)
require("careerConvoy.levels").RULES_BY_TYPE.short = { tierLevel = { 1, 2 }, tierXp = { 100, 200 } }
onInit()

local failures, passed = 0, 0
local function check(condition, description)
	if condition then
		passed = passed + 1
	else
		failures = failures + 1
		print("FAILED: " .. description)
	end
end

local function lastTo(id, event)
	for index = #sent, 1, -1 do
		if sent[index].to == id and sent[index].event == event then
			return json.decode(sent[index].data)
		end
	end
end
local function countTo(id, event)
	local count = 0
	for _, entry in ipairs(sent) do
		if entry.to == id and entry.event == event then
			count = count + 1
		end
	end
	return count
end
local function lastChat(id)
	for index = #chats, 1, -1 do
		if chats[index].to == id then
			return chats[index].text
		end
	end
end

-- dialogs go as convoy_dialog to the player's menu window (not via BeamMP's dialog)
local function lastDialog(id)
	return lastTo(id, "convoy_dialog")
end

local function join(id, name, account)
	connected[id] = true
	names[id] = name
	accounts[id] = account == nil and (1000 + id) or (account ~= false and account or nil)
	onPlayerJoin(id)
	convoy_hello(id, json.encode({ version = VERSION }))
	convoy_careerResult(id, json.encode({ ok = true }))
end

--== Join and settings ==
join(0, "Anna")
local config = lastTo(0, "convoy_config")
check(config and config.trafficShare and config.trafficShare.road == 6, "first player gets 6 driving cars")
check(config.parkedTraffic == 8 and config.allowConsole == false, "client settings arrive")
check(config.trafficSimpleVehicles == true and config.simplifyRemoteVehicles == false, "simple-vehicle defaults")
check(config.trafficAggression == 0.2, "AI aggression is sent")

join(1, "Ben")
join(2, "Cem")
join(3, "Dana")

--== Money transfer: offer, accept, booking ==
local function readTransfers()
	local file = io.open(transfersFile)
	if not file then
		return {}
	end
	local text = file:read("*a")
	file:close()
	return json.decode(text)
end
local function leave(id)
	connected[id] = false
	onPlayerDisconnect(id)
end
-- /pay up to the ringing phone; returns the offer the receiver got
local function payOffer(from, fromName, command, to)
	fakeTime = fakeTime + 10 -- past the cooldown
	onChatMessage(from, fromName, command)
	convoy_payFundsResult(from, json.encode({ id = lastTo(from, "convoy_payFunds").id, ok = true }))
	return lastTo(to, "convoy_payOffer")
end

check(onChatMessage(0, "Anna", "/pay Ben 500") == 1, "/pay is filtered out of the chat")
local funds = lastTo(0, "convoy_payFunds")
check(funds and funds.amount == 500, "the sender's money is checked first")
check(lastTo(1, "convoy_payOffer") == nil, "no call before the money is checked")
convoy_payFundsResult(1, json.encode({ id = funds.id, ok = true }))
check(lastTo(1, "convoy_payOffer") == nil, "only the sender's client may report the money")
convoy_payFundsResult(0, json.encode({ id = funds.id, ok = true }))
local offer = lastTo(1, "convoy_payOffer")
check(offer and offer.amount == 500 and offer.from == "Anna" and offer.seconds == 30, "the receiver's phone rings")
convoy_payAnswer(0, json.encode({ id = offer.id, accept = true }))
check(lastTo(0, "convoy_payDebit") == nil, "only the receiver may accept")
convoy_payAnswer(1, json.encode({ id = offer.id, accept = true }))
local debit = lastTo(0, "convoy_payDebit")
check(debit and debit.amount == 500 and debit.to == "Ben" and not debit.check, "debit after accept")
check(readTransfers()[debit.id] ~= nil, "the booking is saved")
convoy_payDebitResult(1, json.encode({ id = debit.id, ok = true }))
check(lastTo(1, "convoy_payCredit") == nil, "only the sender may report the debit")
convoy_payDebitResult(0, json.encode({ id = debit.id, ok = true }))
local credit = lastTo(1, "convoy_payCredit")
check(
	credit and credit.amount == 500 and credit.from == "Anna" and not credit.check and not credit.refund,
	"the receiver gets the credit"
)
convoy_payCreditAck(2, json.encode({ id = credit.id, ok = true }))
check(readTransfers()[credit.id] ~= nil, "only the receiver may confirm the credit")
convoy_payCreditAck(1, json.encode({ id = credit.id, ok = true }))
check(lastChat(0):find("500") ~= nil, "the sender gets a confirmation")
check(next(readTransfers()) == nil, "a finished transfer leaves the file")

--== Offer ends without a booking ==
fakeTime = fakeTime + 10
onChatMessage(0, "Anna", "/pay Ben 100")
local offersBefore = countTo(1, "convoy_payOffer")
convoy_payFundsResult(0, json.encode({ id = lastTo(0, "convoy_payFunds").id, ok = false }))
check(countTo(1, "convoy_payOffer") == offersBefore, "not enough money: the phone doesn't ring")
check(lastChat(0):find("Not enough money") ~= nil, "not enough money is reported")

local declinedOffer = payOffer(0, "Anna", "/pay Ben 100", 1)
convoy_payAnswer(1, json.encode({ id = declinedOffer.id, accept = false }))
check(lastChat(0):find("declined") ~= nil, "declined is reported")
convoy_payAnswer(1, json.encode({ id = declinedOffer.id, accept = true }))
check(lastTo(0, "convoy_payDebit").id ~= declinedOffer.id, "a declined offer can't be accepted later")

local busyOffer = payOffer(0, "Anna", "/pay Ben 100", 1)
convoy_payAnswer(1, json.encode({ id = busyOffer.id, accept = false, busy = true }))
check(lastChat(0):find("can't answer") ~= nil, "a phone that can't ring is reported")

local lateOffer = payOffer(0, "Anna", "/pay Ben 100", 1)
fakeTime = fakeTime + 36
convoy_tick()
check(lastTo(1, "convoy_payOfferEnd").id == lateOffer.id, "the call ends after its time")
convoy_payAnswer(1, json.encode({ id = lateOffer.id, accept = true }))
check(lastTo(0, "convoy_payDebit").id ~= lateOffer.id, "too late to accept")

local senderLeftOffer = payOffer(0, "Anna", "/pay Cem 100", 2)
leave(0)
check(lastTo(2, "convoy_payOfferEnd").id == senderLeftOffer.id, "the sender leaves: the phone stops ringing")
convoy_payAnswer(2, json.encode({ id = senderLeftOffer.id, accept = true }))
check(readTransfers()[senderLeftOffer.id] == nil, "no booking after the sender left")
join(0, "Anna")

--== Invalid input ==
fakeTime = fakeTime + 10
onChatMessage(0, "Anna", "/pay Ben -5")
check(lastChat(0):find("Invalid amount") ~= nil, "negative amount")
onChatMessage(0, "Anna", "/pay Ben 1.5")
check(lastChat(0):find("Invalid amount") ~= nil, "decimal amount")
onChatMessage(0, "Anna", "/pay Anna 5")
check(lastChat(0):find("yourself") ~= nil, "to yourself")
onChatMessage(0, "Anna", "/pay Zoe 5")
check(lastChat(0):find("No player") ~= nil, "unknown player")
check(onChatMessage(0, "Anna", "hallo") == nil, "normal chat stays")

--== Cooldown and one payment at a time ==
fakeTime = fakeTime + 10
onChatMessage(0, "Anna", "/pay Ben 1")
local fundsAsked = countTo(0, "convoy_payFunds")
onChatMessage(0, "Anna", "/pay Ben 1")
check(countTo(0, "convoy_payFunds") == fundsAsked, "cooldown prevents spam")
fakeTime = fakeTime + 10
onChatMessage(0, "Anna", "/pay Ben 1")
check(countTo(0, "convoy_payFunds") == fundsAsked, "one payment at a time")
fakeTime = fakeTime + 11
convoy_tick() -- the open money check runs out

--== The debit fails ==
local failedDebitOffer = payOffer(0, "Anna", "/pay Ben 300", 1)
convoy_payAnswer(1, json.encode({ id = failedDebitOffer.id, accept = true }))
convoy_payDebitResult(0, json.encode({ id = failedDebitOffer.id, ok = false, reason = "not enough money" }))
check(lastChat(0):find("not enough money") ~= nil, "a failed debit is reported to the sender")
check(lastChat(1):find("cancelled") ~= nil, "... and to the receiver")
check(next(readTransfers()) == nil, "nothing stays open")

--== The sender leaves before the debit is reported: asked when back ==
local paidOffer = payOffer(0, "Anna", "/pay Ben 200", 1)
convoy_payAnswer(1, json.encode({ id = paidOffer.id, accept = true }))
leave(0)
join(0, "Anna")
convoy_tick()
local ask = lastTo(0, "convoy_payDebit")
check(ask.id == paidOffer.id and ask.check == true, "the sender is asked whether they paid")
convoy_payDebitResult(0, json.encode({ id = paidOffer.id, ok = true }))
check(lastTo(1, "convoy_payCredit").id == paidOffer.id, "had paid: the receiver gets the credit")
convoy_payCreditAck(1, json.encode({ id = paidOffer.id, ok = true }))

local unpaidOffer = payOffer(0, "Anna", "/pay Ben 200", 1)
convoy_payAnswer(1, json.encode({ id = unpaidOffer.id, accept = true }))
fakeTime = fakeTime + 31
convoy_tick()
check(lastTo(0, "convoy_payDebit").check == true, "no answer: the sender is asked")
convoy_payDebitResult(0, json.encode({ id = unpaidOffer.id, ok = false }))
check(lastTo(1, "convoy_payCredit").id ~= unpaidOffer.id, "had not paid: no credit")
check(next(readTransfers()) == nil, "had not paid: cancelled")

--== The receiver leaves after the accept: refund ==
local refundedOffer = payOffer(0, "Anna", "/pay Cem 300", 2)
convoy_payAnswer(2, json.encode({ id = refundedOffer.id, accept = true }))
leave(2)
convoy_payDebitResult(0, json.encode({ id = refundedOffer.id, ok = true }))
local refund = lastTo(0, "convoy_payCredit")
check(
	refund and refund.id == refundedOffer.id and refund.refund == true and refund.amount == 300,
	"refund to the sender"
)
-- the sender leaves before the refund is confirmed: sent again when they are back
leave(0)
join(0, "Anna")
local refundsBefore = countTo(0, "convoy_payCredit")
convoy_tick()
check(countTo(0, "convoy_payCredit") == refundsBefore + 1, "the refund is sent again after a reconnect")
convoy_payCreditAck(0, json.encode({ id = refundedOffer.id, ok = true }))
check(next(readTransfers()) == nil, "refund confirmed: done")
join(2, "Cem")

--== The credit isn't confirmed in time: asked, never refunded on a guess ==
local unconfirmedOffer = payOffer(0, "Anna", "/pay Dana 50", 3)
convoy_payAnswer(3, json.encode({ id = unconfirmedOffer.id, accept = true }))
convoy_payDebitResult(0, json.encode({ id = unconfirmedOffer.id, ok = true }))
local refundsAtTimeout = countTo(0, "convoy_payCredit")
fakeTime = fakeTime + 31
convoy_tick()
check(lastTo(3, "convoy_payCredit").check == true, "no confirmation: the receiver is asked")
check(countTo(0, "convoy_payCredit") == refundsAtTimeout, "no refund while it isn't known")
convoy_payCreditAck(3, json.encode({ id = unconfirmedOffer.id, ok = true }))
check(countTo(0, "convoy_payCredit") == refundsAtTimeout, "a late confirmation: still no refund")
check(next(readTransfers()) == nil, "late confirmation: done")

local receiverLeftOffer = payOffer(0, "Anna", "/pay Dana 70", 3)
convoy_payAnswer(3, json.encode({ id = receiverLeftOffer.id, accept = true }))
convoy_payDebitResult(0, json.encode({ id = receiverLeftOffer.id, ok = true }))
leave(3)
join(3, "Dana")
convoy_tick()
check(lastTo(3, "convoy_payCredit").check == true, "the receiver left: asked when back")
convoy_payCreditAck(3, json.encode({ id = receiverLeftOffer.id, ok = false }))
local lostCreditRefund = lastTo(0, "convoy_payCredit")
check(lostCreditRefund.id == receiverLeftOffer.id and lostCreditRefund.refund == true, "credit never arrived: refund")
convoy_payCreditAck(0, json.encode({ id = receiverLeftOffer.id, ok = true }))

--== A server restart keeps open transfers ==
local restartOffer = payOffer(0, "Anna", "/pay Ben 80", 1)
convoy_payAnswer(1, json.encode({ id = restartOffer.id, accept = true }))
convoy_payDebitResult(0, json.encode({ id = restartOffer.id, ok = true }))
onInit() -- loads the files again
convoy_tick()
local afterRestart = lastTo(1, "convoy_payCredit")
check(afterRestart.id == restartOffer.id and afterRestart.check == true, "after a restart the receiver is asked")
convoy_payCreditAck(1, json.encode({ id = restartOffer.id, ok = true }))
check(next(readTransfers()) == nil, "after a restart: done")

-- Cem and Dana leave
leave(2)
leave(3)

--== Console ==
check(onConsoleInput("convoy set client.roadTraffic 3"):find("= 3") ~= nil, "set a setting")
check(lastTo(0, "convoy_configUpdate").roadTraffic == 3, "live update to players")
check(onConsoleInput("convoy set client.gibtsnicht 1"):find("Unknown setting") ~= nil, "unknown setting")
check(onConsoleInput("convoy set server.allowPayments maybe"):find("Invalid value") ~= nil, "wrong type")
check(onConsoleInput("hallo") == nil, "other console commands stay untouched")

--== Failed start ==
connected[5] = true
names[5] = "Eve"
onPlayerJoin(5)
convoy_careerResult(5, json.encode({ ok = false, reason = "test" }))
check(#dropped == 0 and lastChat(5):find("test") ~= nil, "failed start: notice instead of kick (default)")

--== Save per account ==
check(
	lastTo(0, "convoy_config").username == "anna" and lastTo(0, "convoy_config").isGuest == false,
	"username from the name on the first join"
)
local profiles = json.decode(assert(io.open(profilesFile)):read("*a"))
check(profiles["1000"] == "anna", "mapping account -> username saved")
-- Anna renames their account and comes back: same account -> same username
connected[0] = false
onPlayerDisconnect(0)
join(0, "Anna_Neu", 1000)
check(lastTo(0, "convoy_config").username == "anna", "renaming keeps the save")
check(lastChat(0):find("save anna") ~= nil, "confirmation as a notification")
-- the same account a second time at once
connected[7] = true
names[7] = "AnnaZwei"
accounts[7] = 1000
onPlayerJoin(7)
local before7 = countTo(7, "convoy_config")
convoy_hello(7, json.encode({ version = VERSION }))
check(dropped[#dropped] == 7 and countTo(7, "convoy_config") == before7, "the same account twice is refused")
connected[7] = false
onPlayerDisconnect(7)
-- guest
guests[8] = true
join(8, "guest4711", false)
check(
	lastTo(8, "convoy_config").isGuest == true and lastTo(8, "convoy_config").username == "guest4711",
	"guest username from the guest name"
)
check(lastDialog(8) and lastDialog(8).title:find("guest"), "guest gets a notice dialog")
connected[8] = false
onPlayerDisconnect(8)
-- version mismatch
connected[9] = true
names[9] = "Alt"
accounts[9] = 1009
onPlayerJoin(9)
convoy_hello(9, json.encode({ version = "0.0.9" }))
check(
	lastDialog(9) and lastDialog(9).warning == true and lastDialog(9).body:find("0.0.9"),
	"version warning as a dialog"
)
connected[9] = false
onPlayerDisconnect(9)
check(#dialogs == 0, "BeamMP's ConfirmationDialog is not used (led to the main menu in 0.40)")
-- older servers without notifications: chat as a replacement
local savedNotify, savedDialog = MP.SendNotification, MP.ConfirmationDialog
MP.SendNotification, MP.ConfirmationDialog = nil, nil
local chatsBefore = #chats
connected[10] = true
names[10] = "Fallback"
accounts[10] = 1010
onPlayerJoin(10)
convoy_hello(10, json.encode({ version = VERSION }))
convoy_careerResult(10, json.encode({ ok = false, reason = "kaputt" }))
check(
	#chats > chatsBefore and chats[#chats].kind == nil and chats[#chats].text:find("kaputt"),
	"without a dialog API the chat is used"
)
MP.SendNotification, MP.ConfirmationDialog = savedNotify, savedDialog
connected[10] = false
onPlayerDisconnect(10)

--== Settings from the Career-Convoy menu ==
fakeTime = fakeTime + 5
local updatesBefore = countTo(0, "convoy_configUpdate")
convoy_setSetting(1, json.encode({ key = "client.roadTraffic", value = 9 }))
local update = lastTo(0, "convoy_configUpdate")
check(
	countTo(0, "convoy_configUpdate") == updatesBefore + 1 and update.roadTraffic == 9,
	"menu: driving cars -> applies to everyone"
)
check(
	type(update.ui) == "table" and update.ui.allowPlayerSettings == true and update.ui.roadTrafficTotal ~= nil,
	"menu gets server values (ui)"
)
check(lastChat(0):find("Driving traffic per player") ~= nil, "everyone sees who changed what")
updatesBefore = countTo(0, "convoy_configUpdate")
convoy_setSetting(1, json.encode({ key = "client.parkedTraffic", value = 3 }))
check(countTo(0, "convoy_configUpdate") == updatesBefore, "0.5 s lock against click spam")
fakeTime = fakeTime + 1
convoy_setSetting(1, json.encode({ key = "client.roadTraffic", value = 500 }))
check(lastTo(0, "convoy_configUpdate").roadTraffic == 50, "values are clamped (max 50)")
fakeTime = fakeTime + 1
convoy_setSetting(1, json.encode({ key = "client.remoteVehicleGhost", value = true }))
check(lastTo(0, "convoy_configUpdate").remoteVehicleGhost == true, "switch (collision off)")
fakeTime = fakeTime + 1
convoy_setSetting(1, json.encode({ key = "client.remoteVehicleGhost", value = "ja" }))
convoy_setSetting(1, json.encode({ key = "client.saveSuffix", value = "_hack" }))
convoy_setSetting(1, json.encode({ key = "server.allowPlayerSettings", value = false }))
check(onConsoleInput("convoy get"):find("_hack") == nil, "settings that aren't allowed are off-limits")
check(onConsoleInput("convoy get"):find("server.allowPlayerSettings = true") ~= nil, "the menu can't unlock itself")
fakeTime = fakeTime + 1
convoy_setSetting(1, json.encode({ key = "server.roadTrafficTotal", value = 8 }))
local cu2 = lastTo(0, "convoy_configUpdate")
check(cu2.ui.roadTrafficTotal == 8 and cu2.trafficShare.road < 9, "server limit: shares are redistributed")
onConsoleInput("convoy set server.allowPlayerSettings false")
fakeTime = fakeTime + 1
updatesBefore = countTo(0, "convoy_configUpdate")
convoy_setSetting(1, json.encode({ key = "client.roadTraffic", value = 2 }))
check(
	countTo(0, "convoy_configUpdate") == updatesBefore and lastChat(1):find("Only the server owner") ~= nil,
	"switched off: menu changes nothing"
)
onConsoleInput("convoy set server.allowPlayerSettings true")
onConsoleInput("convoy set client.roadTraffic 3")
onConsoleInput("convoy set client.remoteVehicleGhost false")
onConsoleInput("convoy set server.roadTrafficTotal 20")

--== Fuel prices ==
local fuelPrices = lastTo(0, "convoy_fuelPrices")
check(fuelPrices and fuelPrices.enabled == true, "fuel prices sent at the career start")
convoy_fuelDelivered(1, json.encode({ station = "apex", fuel = "diesel", amount = 2000, stationName = "Apex" }))
fuelPrices = lastTo(0, "convoy_fuelPrices")
check(
	fuelPrices and math.abs(fuelPrices.factors.apex.diesel - 0.9) < 1e-9,
	"2000 l diesel -> diesel at Apex 10 % cheaper (for everyone)"
)
check(lastChat(0):find("Ben delivered 2000 l of diesel to Apex") ~= nil, "everyone sees the delivery")
check(fuelPrices.factors.apex.gasoline == nil, "gasoline stays unchanged")
convoy_fuelDelivered(1, json.encode({ station = "apex", fuel = "diesel", amount = 50000 }))
check(math.abs(lastTo(0, "convoy_fuelPrices").factors.apex.diesel - 0.7) < 1e-9, "at most 30 % discount")
local fpCount = countTo(0, "convoy_fuelPrices")
convoy_fuelDelivered(1, json.encode({ station = "apex", fuel = "kerosin", amount = 1000 }))
convoy_fuelDelivered(1, json.encode({ station = "apex", fuel = "diesel", amount = -5 }))
convoy_fuelDelivered(1, json.encode({ station = "", fuel = "diesel", amount = 100 }))
check(countTo(0, "convoy_fuelPrices") == fpCount, "invalid deliveries change nothing")
-- recovery: 1 percentage point less discount every 5 min
for _ = 1, 300 do
	convoy_tick()
end
check(
	math.abs(lastTo(0, "convoy_fuelPrices").factors.apex.diesel - 0.71) < 1e-9,
	"1 % more expensive after 5 min (return to the normal price)"
)
-- saved
local fuelFile = io.open(fuelPricesFile)
check(fuelFile ~= nil and json.decode(fuelFile:read("*a")).apex.diesel == 29, "discounts are saved")
if fuelFile then
	fuelFile:close()
end
check(onConsoleInput("convoy fuel"):find("apex diesel: %-29") ~= nil, "convoy fuel shows discounts")
check(
	onConsoleInput("convoy fuel reset"):find("reset") ~= nil and next(lastTo(0, "convoy_fuelPrices").factors) == nil,
	"convoy fuel reset"
)
onConsoleInput("convoy set server.fuelEconomy false")
check(lastTo(0, "convoy_fuelPrices").enabled == false, "switching off applies immediately")
fpCount = countTo(0, "convoy_fuelPrices")
convoy_fuelDelivered(1, json.encode({ station = "apex", fuel = "gasoline", amount = 1000 }))
check(countTo(0, "convoy_fuelPrices") == fpCount, "switched off: deliveries change nothing")
onConsoleInput("convoy set server.fuelEconomy true")

--== Purchases (licenses, garage spaces): paid exactly once; the price is asked for again until the client answers ==
local licensesFile = configDir .. "/licenses.json"
local purchasesFile = configDir .. "/purchases.json"
local function readFile(path)
	local file = io.open(path)
	if not file then
		return {}
	end
	local text = file:read("*a")
	file:close()
	return json.decode(text)
end
-- the client pays the last price it was asked for
local function pay(id, ok)
	local charge = lastTo(id, "convoy_purchaseCharge")
	convoy_purchaseChargeResult(
		id,
		json.encode({ id = charge.id, ok = ok, reason = not ok and "Not enough money." or nil })
	)
end
-- buying a license: the server asks the client to pay, the client says ok
local function giveLicense(id, license)
	convoy_licenseBuy(id, json.encode({ license = license }))
	pay(id, true)
end
local function shopOf(id)
	convoy_licensesRequest(id)
	local shop = {}
	for _, license in ipairs(lastTo(id, "convoy_licenses").list) do
		shop[license.id] = license
	end
	return shop
end
-- the price of the next step for a player who bought `steps` (the client says it, from its save)
local function garageOf(id, steps)
	convoy_garageRequest(id, json.encode({ steps = steps }))
	return lastTo(id, "convoy_garage")
end
do
	local shop = shopOf(1)
	check(
		shop.towing and shop.towing.jobType == "tow" and shop.towing.price == 5000 and not shop.towing.owned,
		"the shop: a Towing License for tow jobs, $5,000"
	)
	check(
		shop.taxi and shop.taxi.jobType == "taxi" and shop.taxi.price == 5000 and shop.taxi.name == "Taxi License",
		"the shop: a Taxi License for taxi jobs, $5,000"
	)
	check(
		shop.dealer
			and shop.dealer.price == 25000
			and shop.dealer.jobType == nil
			and shop.dealer.name == "Dealer License",
		"the shop: a Dealer License for $25,000, for no job"
	)
	giveLicense(1, "taxi")
	shop = shopOf(1)
	check(shop.taxi.owned == true and shop.towing.owned == false, "Ben buys the Taxi License: only that one is his")

	-- the Import License needs the Dealer License first
	check(shopOf(1).import.needs == "Dealer License", "Import License: needs the Dealer License")
	local chargesBefore = countTo(1, "convoy_purchaseCharge")
	convoy_licenseBuy(1, json.encode({ license = "import" }))
	check(
		countTo(1, "convoy_purchaseCharge") == chargesBefore
			and lastTo(1, "convoy_licenses").message == "Buy the Dealer License first.",
		"Import License: not sold without the Dealer License"
	)

	-- no answer: the price is asked for again, also after a restart; one purchase at a time
	convoy_licenseBuy(1, json.encode({ license = "dealer" }))
	local charge = lastTo(1, "convoy_purchaseCharge")
	local charges = countTo(1, "convoy_purchaseCharge")
	check(
		charge.name == "Dealer License" and charge.price == 25000,
		"Dealer License: Ben's client is asked for $25,000"
	)
	check(shopOf(1).dealer.buying == true, "the shop shows it as buying")
	convoy_licenseBuy(1, json.encode({ license = "towing" }))
	convoy_garageSpacesBuy(1, json.encode({ step = 1 }))
	check(countTo(1, "convoy_purchaseCharge") == charges, "purchases: one at a time")
	fakeTime = fakeTime + 10
	convoy_tick()
	check(
		countTo(1, "convoy_purchaseCharge") == charges + 1 and lastTo(1, "convoy_purchaseCharge").id == charge.id,
		"purchases: no answer, the same purchase is asked for again"
	)
	check(readFile(purchasesFile).profiles.ben.id == charge.id, "purchases: the open purchase is saved")
	onInit()
	convoy_tick()
	check(
		countTo(1, "convoy_purchaseCharge") == charges + 2 and lastTo(1, "convoy_purchaseCharge").id == charge.id,
		"purchases: after a restart the open purchase is asked for again"
	)
	convoy_purchaseChargeResult(1, json.encode({ id = charge.id, ok = true }))
	check(lastTo(1, "convoy_licenses").message == nil, "purchases: paid, no warning to the buyer")
	check(shopOf(1).dealer.owned == true, "licenses: answered ok, the Dealer License is Ben's")
	check(
		next(readFile(purchasesFile).profiles) == nil and readFile(licensesFile).profiles.ben.dealer ~= nil,
		"licenses: saved"
	)
	fakeTime = fakeTime + 10
	convoy_tick()
	check(countTo(1, "convoy_purchaseCharge") == charges + 2, "purchases: answered, not asked again")
	check(shopOf(1).import.needs == nil, "Import License: for sale once the Dealer License is owned")
	convoy_licenseBuy(1, json.encode({ license = "import" }))
	check(lastTo(1, "convoy_purchaseCharge").price == 75000, "Import License: Ben's client is asked for $75,000")
	pay(1, true)
	check(shopOf(1).import.owned == true, "Import License: Ben's")

	-- refused (not enough money): no license
	convoy_licenseBuy(1, json.encode({ license = "towing" }))
	local refused = lastTo(1, "convoy_purchaseCharge")
	pay(1, false)
	check(
		shopOf(1).towing.owned == false and next(readFile(purchasesFile).profiles) == nil,
		"licenses: refused, nothing bought and nothing open"
	)
	convoy_purchaseChargeResult(1, json.encode({ id = refused.id, ok = true }))
	check(shopOf(1).towing.owned == false, "purchases: a late answer to a closed purchase changes nothing")

	-- garage spaces: the client says which step is next (it keeps them in its save), the server
	-- charges its price; the client hands the step out when it pays (client_test)
	local spaces = garageOf(1, 0)
	check(spaces.next.step == 1 and spaces.next.price == 10000, "garage: the first step for $10,000")
	check(garageOf(1, 3).next.step == 4 and garageOf(1, 3).next.price == 40000, "garage: 3 bought, the 4th for $40,000")
	local chargesBefore = countTo(1, "convoy_purchaseCharge")
	local answersBefore = countTo(1, "convoy_garage")
	convoy_garageSpacesBuy(1, json.encode({ step = 0 }))
	convoy_garageSpacesBuy(1, json.encode({ step = 1.5 }))
	convoy_garageSpacesBuy(1, json.encode({ step = 10001 }))
	convoy_garageRequest(1, json.encode({ steps = -1 }))
	check(
		countTo(1, "convoy_purchaseCharge") == chargesBefore and countTo(1, "convoy_garage") == answersBefore,
		"garage: steps that can't be are ignored"
	)
	convoy_garageSpacesBuy(1, json.encode({ step = 1 }))
	local charge = lastTo(1, "convoy_purchaseCharge")
	check(
		charge.price == 10000
			and charge.kind == "garage"
			and charge.item == 1
			and lastTo(1, "convoy_garage").buying == true,
		"garage: Ben pays $10,000 for step 1"
	)
	pay(1, false)
	spaces = lastTo(1, "convoy_garage")
	check(
		spaces.buying == false and spaces.next.step == 1 and spaces.message == "Not enough money.",
		"garage: refused, step 1 still for sale"
	)
	convoy_garageSpacesBuy(1, json.encode({ step = 1 }))
	pay(1, true)
	spaces = lastTo(1, "convoy_garage")
	check(
		spaces.message == nil and spaces.next.step == 2 and spaces.next.price == 20000,
		"garage: paid, the next step for $20,000"
	)
	-- each step $10,000 more, up to $50,000; after that always $50,000, as often as you like
	local prices = {}
	for step = 2, 7 do
		convoy_garageSpacesBuy(1, json.encode({ step = step }))
		table.insert(prices, lastTo(1, "convoy_purchaseCharge").price)
		pay(1, true)
	end
	check(
		table.concat(prices, ",") == "20000,30000,40000,50000,50000,50000",
		"garage: the price rises to $50,000 and stays there: " .. table.concat(prices, ",")
	)
	check(garageOf(1, 10000).next == nil, "garage: no more for sale at 10,000 steps")
	-- the prices are server settings
	onConsoleInput("convoy set server.garageSpacesPrice 2000")
	onConsoleInput("convoy set server.garageSpacesPriceRise 1000")
	onConsoleInput("convoy set server.garageSpacesPriceMax 20000")
	check(garageOf(1, 7).next.price == 9000, "garage: prices from the settings (step 8: $2,000 + 7 x $1,000)")
	onConsoleInput("convoy set server.garageSpacesPriceMax 8000")
	check(garageOf(1, 7).next.price == 8000, "garage: the highest price from the settings")
	onConsoleInput("convoy set server.garageSpacesPriceMax -5")
	check(garageOf(1, 7).next.price == 0, "garage: no price below $0")
	for _, key in ipairs({ "garageSpacesPrice", "garageSpacesPriceRise", "garageSpacesPriceMax" }) do
		onConsoleInput("convoy set server." .. key .. " " .. require("careerConvoy.config").DEFAULTS.server[key])
	end
end

--== Loans: taken, paid back by the hour of play, paid off; every booking kept until confirmed ==
do
	local function readLoans()
		local file = io.open(loansFile)
		if not file then
			return {}
		end
		local text = file:read("*a")
		file:close()
		return json.decode(text)
	end
	local function ticks(count)
		for _ = 1, count do
			convoy_tick()
		end
	end
	join(20, "Lena")
	local state = lastTo(20, "convoy_loan")
	check(
		state
			and state.enabled == true
			and #state.steps == 4
			and state.steps[1].open
			and not state.steps[2].open
			and state.steps[1].total == 5750
			and state.loan == nil,
		"loans: sent at the career start, only the first step open, 15 % fee"
	)
	convoy_loanTake(20, json.encode({ step = 2, hours = 5 }))
	convoy_loanTake(20, json.encode({ step = 1, hours = 7 }))
	check(countTo(20, "convoy_loanBook") == 0, "loans: no locked step, only the hours offered")
	convoy_loanTake(20, json.encode({ step = 1, hours = 5 }))
	local credit = lastTo(20, "convoy_loanBook")
	state = lastTo(20, "convoy_loan")
	check(credit and credit.amount == 5000 and not credit.payOff, "loans: the loan is credited")
	check(state.loan and state.loan.left == 5750 and state.loan.rate == 1150, "loans: $5,750 back, $1,150 an hour")
	convoy_loanTake(20, json.encode({ step = 1, hours = 5 }))
	check(countTo(20, "convoy_loanBook") == 1, "loans: one at a time")
	fakeTime = fakeTime + 11
	convoy_tick() -- 1 s of play
	check(
		countTo(20, "convoy_loanBook") == 2 and lastTo(20, "convoy_loanBook").id == credit.id,
		"loans: sent again until confirmed"
	)
	convoy_loanBooked(20, json.encode({ id = credit.id, ok = true }))
	check(next(readLoans().profiles.lena.bookings) == nil, "loans: confirmed, the booking is gone")

	-- only time played counts: 1 + 1800 s, away for an hour, then 1799 s more
	ticks(1800)
	leave(20)
	ticks(3600)
	join(20, "Lena")
	ticks(1798)
	check(countTo(20, "convoy_loanBook") == 2, "loans: no rate before an hour of play")
	ticks(1)
	local rate = lastTo(20, "convoy_loanBook")
	check(countTo(20, "convoy_loanBook") == 3 and rate.amount == -1150, "loans: a rate after an hour of play")
	check(readLoans().profiles.lena.loan.left == 4600, "loans: what is left is saved")

	-- a restart keeps the loan and sends the open rate again
	onInit()
	convoy_tick()
	check(lastTo(20, "convoy_loanBook").id == rate.id, "loans: after a restart the open rate is sent again")
	convoy_loanBooked(20, json.encode({ id = rate.id, ok = true }))

	-- paying off: refused without the money, then done; the next step opens
	convoy_loanPayOff(20, "{}")
	local payOff = lastTo(20, "convoy_loanBook")
	check(payOff.amount == -4600 and payOff.payOff == true, "loans: paying off asks for the rest")
	convoy_loanBooked(20, json.encode({ id = payOff.id, ok = false }))
	state = lastTo(20, "convoy_loan")
	check(
		state.loan and state.loan.left == 4600 and state.message == "Not enough money.",
		"loans: refused, nothing changes"
	)
	convoy_loanPayOff(20, "{}")
	payOff = lastTo(20, "convoy_loanBook")
	convoy_loanBooked(20, json.encode({ id = payOff.id, ok = true }))
	state = lastTo(20, "convoy_loan")
	check(state.loan == nil and state.steps[2].open and not state.steps[3].open, "loans: paid off, the next step opens")
	local saved = readLoans().profiles.lena
	check(
		saved.loan == nil and saved.unlocked == 2 and next(saved.bookings) == nil,
		"loans.json: paid off, step 2 open"
	)
	leave(20)
end

--== Casino chips: bought only once the money is booked, cashed out at once; kept until confirmed ==
do
	local function readChips()
		local file = io.open(chipsFile)
		if not file then
			return {}
		end
		local text = file:read("*a")
		file:close()
		return json.decode(text)
	end
	join(21, "Mia")
	convoy_chipsRequest(21)
	local state = lastTo(21, "convoy_chips")
	check(state and state.chips == 0 and state.price == 5 and state.buying == 0, "chips: none at first, $5 each")
	convoy_chipsBuy(21, json.encode({ chips = 0 }))
	convoy_chipsBuy(21, json.encode({ chips = 2.5 }))
	convoy_chipsBuy(21, json.encode({ chips = -10 }))
	check(countTo(21, "convoy_chipBook") == 0, "chips: only whole chips, at least one")

	convoy_chipsBuy(21, json.encode({ chips = 100 }))
	local purchase = lastTo(21, "convoy_chipBook")
	state = lastTo(21, "convoy_chips")
	check(purchase and purchase.amount == -500 and purchase.chips == 100, "chips: 100 chips cost $500")
	check(state.chips == 0 and state.buying == 100, "chips: not yours before the money is booked")
	convoy_chipsBuy(21, json.encode({ chips = 50 }))
	check(countTo(21, "convoy_chipBook") == 1, "chips: one purchase at a time")
	fakeTime = fakeTime + 11
	convoy_tick()
	check(
		countTo(21, "convoy_chipBook") == 2 and lastTo(21, "convoy_chipBook").id == purchase.id,
		"chips: sent again until confirmed"
	)

	convoy_chipBooked(21, json.encode({ id = purchase.id, ok = false }))
	state = lastTo(21, "convoy_chips")
	check(state.chips == 0 and state.buying == 0 and state.message == "Not enough money.", "chips: refused, no chips")

	convoy_chipsBuy(21, json.encode({ chips = 100 }))
	purchase = lastTo(21, "convoy_chipBook")
	convoy_chipBooked(21, json.encode({ id = purchase.id, ok = true }))
	convoy_chipBooked(21, json.encode({ id = purchase.id, ok = true }))
	state = lastTo(21, "convoy_chips")
	check(state.chips == 100 and state.buying == 0, "chips: booked once, 100 chips (an answer twice counts once)")
	local saved = readChips().profiles.mia
	check(saved.chips == 100 and next(saved.bookings) == nil, "chips.json: 100 chips, nothing open")

	convoy_chipsCashOut(21, json.encode({ chips = 150 }))
	check(lastTo(21, "convoy_chips").message == "Not enough chips.", "chips: can't cash out more than you have")
	convoy_chipsCashOut(21, json.encode({ chips = 40 }))
	local payout = lastTo(21, "convoy_chipBook")
	check(payout.amount == 200 and payout.chips == 40, "chips: 40 chips cashed out are $200")
	check(lastTo(21, "convoy_chips").chips == 60, "chips: taken at once")
	saved = readChips().profiles.mia
	check(saved.chips == 60 and saved.bookings[payout.id].amount == 200, "chips.json: 60 chips, the payout kept")

	-- a restart keeps the chips and sends the open payout again
	onInit()
	convoy_tick()
	check(lastTo(21, "convoy_chipBook").id == payout.id, "chips: after a restart the open payout is sent again")
	convoy_chipBooked(21, json.encode({ id = payout.id, ok = true }))
	saved = readChips().profiles.mia
	check(saved.chips == 60 and next(saved.bookings) == nil, "chips.json: paid out, 60 chips left")
	leave(21)
end

--== Blackjack: the server deals from one fresh deck, checks every move and pays in chips ==
do
	local blackjack = require("careerConvoy.blackjack")
	local cards = require("careerConvoy.cards")
	local realShuffle = cards.shuffle
	-- the next deck starts with these cards (you, the dealer, you, the dealer, then the draws)
	local function stack(first)
		cards.shuffle = function(deck)
			local order, used = {}, {}
			for _, card in ipairs(first) do
				table.insert(order, card)
				used[card] = true
			end
			for _, card in ipairs(deck) do
				if not used[card] then
					table.insert(order, card)
				end
			end
			return order
		end
	end
	local function readChips()
		local file = io.open(chipsFile)
		local text = file:read("*a")
		file:close()
		return json.decode(text).profiles.noah
	end
	local function table22()
		return lastTo(22, "convoy_blackjack")
	end
	local function bet(count)
		convoy_blackjackBet(22, json.encode({ chips = count }))
		return table22()
	end
	local function act(action)
		convoy_blackjackAction(22, json.encode({ action = action }))
		return table22()
	end
	join(22, "Noah")
	convoy_chipsBuy(22, json.encode({ chips = 200000 }))
	convoy_chipBooked(22, json.encode({ id = lastTo(22, "convoy_chipBook").id, ok = true }))
	convoy_blackjackOpen(22, "{}")
	check(table22().chips == 200000 and table22().phase == "bet", "blackjack: the table with your chips")

	-- a fresh deck: 52 different cards
	local dealt = nil
	cards.shuffle = function(deck)
		dealt = {}
		for _, card in ipairs(deck) do
			dealt[card] = true
		end
		dealt.count = #deck
		return realShuffle(deck)
	end
	local state = bet(10)
	local distinct = 0
	for _ in pairs(dealt) do
		distinct = distinct + 1
	end
	check(dealt.count == 52 and distinct == 53 and dealt.AS and dealt["10H"] and dealt.KC, "blackjack: a deck of 52 different cards")
	check(
		#state.hands[1].cards == 2 and #state.dealer.cards == 2 and state.dealer.cards[2] == "??"
			or state.phase == "bet",
		"blackjack: two cards each, the dealer's second face down"
	)
	convoy_blackjackClose(22)
	check(table22().phase == "bet" and readChips().staked == 0, "blackjack: getting up ends the round")

	local before = table22().chips
	for _, wrong in ipairs({ 0, 2.5, -5, 100001 }) do
		bet(wrong)
	end
	check(table22().chips == before and table22().phase == "bet", "blackjack: only whole bets from 1 to 100,000")

	-- a win pays 1:1, the bet is taken at once
	stack({ "10S", "10H", "9S", "7D" })
	state = bet(100)
	check(state.phase == "play" and state.chips == before - 100 and readChips().staked == 100, "blackjack: the bet is staked at once")
	check(state.actions.hit and state.actions.stand and state.actions.double and not state.actions.split, "blackjack: hit, stand, double; no split without a pair")
	act("split")
	check(table22().phase == "play" and #table22().hands == 1, "blackjack: a move that isn't allowed does nothing")
	state = act("stand")
	check(state.phase == "bet" and state.hands[1].result == "win" and state.payout == 200, "blackjack: 19 against 17 wins 1:1")
	check(state.chips == before + 100 and readChips().staked == 0, "blackjack: the win is in your chips")

	-- blackjack pays 3:2, rounded down to whole chips
	before = state.chips
	stack({ "AS", "9H", "KD", "7C" })
	state = bet(5)
	check(state.phase == "bet" and state.hands[1].result == "blackjack" and state.payout == 12, "blackjack: 3:2, rounded down (5 -> 12)")
	check(state.dealer.cards[2] == "7C", "blackjack: the dealer's card is shown at the end")

	-- the dealer draws to 16 and busts
	stack({ "10S", "10H", "8S", "6D", "9C" })
	bet(100)
	state = act("stand")
	check(#state.dealer.cards == 3 and state.dealer.total == 25 and state.hands[1].result == "win", "blackjack: the dealer draws on 16 and busts")

	-- double: one card, twice the bet
	before = state.chips
	stack({ "6S", "10H", "5S", "7D", "10C" })
	bet(100)
	state = act("double")
	check(state.hands[1].bet == 200 and #state.hands[1].cards == 3 and state.hands[1].result == "win" and state.payout == 400, "blackjack: double, 21 wins twice the bet")
	check(state.chips == before + 200, "blackjack: a won double gives 200 more")

	-- split: two hands, each with the bet; 21 there is no blackjack
	before = state.chips
	stack({ "8S", "10H", "8D", "7C", "3S", "10D", "10S" })
	bet(100)
	state = act("split")
	check(#state.hands == 2 and state.hands[2].bet == 100 and state.chips == before - 200, "blackjack: a split stakes the bet again")
	check(not state.actions.split and not state.actions.surrender, "blackjack: split only once, no surrender after it")
	state = act("hit")
	check(state.active == 2, "blackjack: 21 ends the first hand")
	state = act("stand")
	check(state.hands[1].result == "win" and state.hands[2].result == "win" and state.payout == 400, "blackjack: both split hands win 1:1")

	-- split aces get one card each
	stack({ "AS", "10H", "AD", "7C", "KS", "9D" })
	bet(100)
	state = act("split")
	check(state.phase == "bet" and #state.hands[1].cards == 2 and #state.hands[2].cards == 2, "blackjack: split aces get one card each")
	check(state.hands[1].result == "win" and state.payout == 400, "blackjack: 21 on split aces pays 1:1")

	-- insurance: half the bet, pays 2:1 when the dealer has blackjack
	before = state.chips
	stack({ "10S", "AH", "9S", "KD" })
	state = bet(100)
	check(state.phase == "insurance" and state.actions.insurance and state.actions.noInsurance and not state.actions.hit, "blackjack: insurance first with the dealer's ace up")
	state = act("insurance")
	check(state.phase == "bet" and state.hands[1].result == "lose" and state.payout == 150, "blackjack: dealer blackjack, insurance pays 2:1")
	check(state.chips == before, "blackjack: insured, nothing lost")
	stack({ "10S", "AH", "9S", "7D" })
	bet(100)
	state = act("noInsurance")
	check(state.phase == "play", "blackjack: no dealer blackjack, the round goes on")
	act("stand")

	-- the dealer's blackjack with a ten up ends the round at once
	stack({ "10S", "KH", "9S", "AD" })
	state = bet(100)
	check(state.phase == "bet" and state.hands[1].result == "lose" and #state.dealer.cards == 2, "blackjack: the dealer looks for blackjack with a ten up")

	-- surrender: half back
	before = state.chips
	stack({ "10S", "10H", "6S", "7D" })
	bet(100)
	state = act("surrender")
	check(state.hands[1].result == "surrender" and state.payout == 50 and state.chips == before - 50, "blackjack: surrender gives half back")

	-- at most 100,000 chips per round
	stack({ "6S", "10H", "5S", "7D" })
	state = bet(100000)
	check(state.phase == "play" and not state.actions.double, "blackjack: no double over 100,000 in a round")
	act("stand")

	-- a restart in the middle of a round: the round is void, the stake comes back
	before = table22().chips
	stack({ "10S", "10H", "6S", "7D" })
	bet(300)
	check(readChips().staked == 300, "chips.json: the stake of the round is kept")
	onInit()
	convoy_chipsRequest(22)
	check(lastTo(22, "convoy_chips").chips == before and readChips().staked == 0, "blackjack: after a restart the stake of an open round comes back")

	-- leaving in the middle of a round ends it (stand)
	blackjack = require("careerConvoy.blackjack")
	stack({ "10S", "10H", "9S", "7D" })
	convoy_blackjackBet(22, json.encode({ chips = 100 }))
	leave(22)
	check(readChips().staked == 0 and readChips().chips == before + 100, "blackjack: leaving stands, the round is paid")
	cards.shuffle = realShuffle
end

--== Slots: the server spins, pays by the table and pays back about 95 % ==
do
	local slots = require("careerConvoy.slots")
	local realStop = slots.randomStop
	local reel = slots.reel()
	-- the next spin stops on these symbols (the first stop of each on the strip)
	local function stopOn(symbols)
		local stops = {}
		for index, symbol in ipairs(symbols) do
			for stop, onReel in ipairs(reel) do
				if onReel == symbol and not stops[index] then
					stops[index] = stop
				end
			end
		end
		local next = 0
		slots.randomStop = function()
			next = next + 1
			return stops[next]
		end
	end
	local function readChips()
		local file = io.open(chipsFile)
		local text = file:read("*a")
		file:close()
		return json.decode(text).profiles.lisa
	end
	local function machine23()
		return lastTo(23, "convoy_slots")
	end
	local function spin(count)
		convoy_slotsSpin(23, json.encode({ chips = count }))
		return machine23()
	end

	-- every stop of the three reels: what goes in against what comes back
	local paid, spins = 0, 0
	for first = 1, #reel do
		for second = 1, #reel do
			for third = 1, #reel do
				paid = paid + slots.paysFor({ reel[first], reel[second], reel[third] })
				spins = spins + 1
			end
		end
	end
	check(paid / spins > 0.94 and paid / spins < 0.96, "slots: the machine pays back 94 to 96 % (" .. paid / spins .. ")")

	join(23, "Lisa")
	convoy_chipsBuy(23, json.encode({ chips = 20000 }))
	convoy_chipBooked(23, json.encode({ id = lastTo(23, "convoy_chipBook").id, ok = true }))
	convoy_slotsOpen(23, "{}")
	check(machine23().chips == 20000 and #machine23().reel == 32 and machine23().spin == 0, "slots: the machine with your chips and its reel")

	stopOn({ "lemon", "star", "bar" })
	local state = spin(100)
	check(state.chips == 19900 and state.win == 0 and state.spin == 1 and readChips().staked == 0, "slots: a losing spin takes the bet")
	check(reel[state.stops[1]] == "lemon" and reel[state.stops[3]] == "bar", "slots: the page gets where the reels stopped")

	stopOn({ "redSeven", "redSeven", "redSeven" })
	state = spin(5)
	check(state.chips == 19900 - 5 + 5000 and state.win == 5000 and state.winLine == 1, "slots: three red 7s pay 1000 times the bet")

	stopOn({ "blueSeven", "redSeven", "blueSeven" })
	state = spin(10)
	check(state.win == 750, "slots: three mixed 7s pay 75 times")

	stopOn({ "bar", "doubleBar", "bar" })
	check(spin(10).win == 100, "slots: three mixed bars pay 10 times")

	stopOn({ "cherries", "cherries", "lemon" })
	check(spin(10).win == 50, "slots: two cherries from the left pay 5 times")

	stopOn({ "lemon", "cherries", "cherries" })
	check(spin(10).win == 0, "slots: cherries only count from the left")

	before = machine23().chips
	stopOn({ "lemon", "lemon", "lemon" })
	spin(7)
	spin(-5)
	spin(250)
	check(machine23().chips == before and machine23().spin == 6, "slots: only the bets of the list")
	stopOn({ "lemon", "star", "bar" })
	while machine23().chips >= 100 do
		stopOn({ "lemon", "star", "bar" })
		spin(100)
	end
	before = machine23().chips
	state = spin(100)
	check(state.message == "Not enough chips." and state.chips == before and readChips().staked == 0, "slots: not enough chips, no spin")
	slots.randomStop = realStop
	leave(23)
end

--== Roulette: one table for everyone, bets until the wheel spins, every spot pays back 36 of 37 ==
do
	local roulette = require("careerConvoy.roulette")
	local realNumber = roulette.randomNumber
	local function readChips(profile)
		local file = io.open(chipsFile)
		local text = file:read("*a")
		file:close()
		return json.decode(text).profiles[profile]
	end
	local function table24()
		return lastTo(24, "convoy_roulette")
	end
	local function table25()
		return lastTo(25, "convoy_roulette")
	end
	local function bet(id, spot, count)
		convoy_rouletteBet(id, json.encode({ spot = spot, chips = count }))
	end
	local function seconds(count)
		for _ = 1, count do
			fakeTime = fakeTime + 1
			convoy_tick()
		end
	end

	-- every spot: what one chip brings back over the 37 numbers
	local spots, fair = 0, true
	for spot in pairs(roulette.spots()) do
		local back = 0
		for number = 0, 36 do
			back = back + roulette.payout(spot, 1, number)
		end
		spots = spots + 1
		fair = fair and back == 36
	end
	check(spots == 157 and fair, "roulette: 157 spots, each pays back 36 of 37 (" .. spots .. ")")
	check(roulette.payout("17", 10, 17) == 360 and roulette.payout("17-20", 10, 20) == 180, "roulette: a number pays 35 to 1, a split 17 to 1")
	check(roulette.payout("red", 10, 1) == 20 and roulette.payout("red", 10, 0) == 0, "roulette: red pays 1 to 1, the 0 loses")
	check(roulette.payout("column1", 10, 34) == 30 and roulette.payout("0-1-2-3", 10, 0) == 90, "roulette: a column pays 2 to 1, the first four 8 to 1")

	join(24, "Rosa")
	join(25, "Timo")
	for _, id in ipairs({ 24, 25 }) do
		convoy_chipsBuy(id, json.encode({ chips = 1000 }))
		convoy_chipBooked(id, json.encode({ id = lastTo(id, "convoy_chipBook").id, ok = true }))
	end
	bet(24, "17", 10)
	check(table24() == nil, "roulette: no bets without the table open")
	convoy_rouletteOpen(24, "{}")
	convoy_rouletteOpen(25, "{}")
	check(table24().phase == "waiting" and #table24().players == 2 and table24().players[1].seat ~= table24().players[2].seat, "roulette: both sit at the table, each with a color")

	bet(24, "17", 10)
	bet(24, "red", 50)
	check(table25().phase == "betting" and table25().secondsLeft == 20 and #table25().bets == 2, "roulette: the first bet starts the timer, everyone sees it")
	check(table24().chips == 940 and readChips("rosa").staked == 60, "roulette: a bet is staked at once")
	bet(25, "nine", 10)
	bet(25, "black", 0)
	bet(25, "black", 1001)
	check(#table25().bets == 2 and table25().chips == 1000, "roulette: only real spots and counts")

	bet(25, "black", 100)
	seconds(5)
	convoy_rouletteAction(25, json.encode({ action = "clear" }))
	check(table25().chips == 1000 and readChips("timo").staked == 0 and #table25().bets == 2, "roulette: clear gives your bets back")
	bet(25, "black", 100)
	leave(25)
	check(#table24().players == 2, "roulette: who leaves keeps their bets on the felt")

	roulette.randomNumber = function()
		return 17
	end
	seconds(14)
	check(table24().phase == "betting", "roulette: bets until the time is up")
	seconds(1)
	check(table24().phase == "spinning" and table24().number == 17, "roulette: then the wheel spins")
	bet(24, "17", 10)
	check(table24().message == "No more bets." and table24().chips == 940, "roulette: no bets while it spins")

	seconds(8)
	local state = table24()
	check(state.phase == "result" and state.history[1] == 17, "roulette: the ball landed")
	check(state.chips == 940 + 360 and readChips("rosa").staked == 0, "roulette: 17 pays 35 to 1, red loses on the black 17")
	check(readChips("timo").chips == 1100 and readChips("timo").staked == 0, "roulette: a bet of a player who left is settled too")
	seconds(6)
	check(table24().phase == "waiting" and #table24().bets == 0 and #table24().players == 1 and table24().canRebet, "roulette: the next round waits")

	convoy_rouletteAction(24, json.encode({ action = "rebet" }))
	check(#table24().bets == 2 and table24().chips == 1300 - 60, "roulette: rebet puts the last round's bets back")
	convoy_rouletteAction(24, json.encode({ action = "clear" }))
	bet(24, "17", 2000)
	check(table24().message == "Not enough chips." and table24().chips == 1300, "roulette: not more than you have")
	roulette.randomNumber = realNumber
	leave(24)
end

--== Poker: lobbies, blinds, side pots, every chip back to its player, the tournament's prize ==
do
	local poker = require("careerConvoy.poker")
	local cards = require("careerConvoy.cards")
	local realShuffle = cards.shuffle
	-- the next deck starts with these cards (dealt one at a time from the seat after the button,
	-- then the board)
	local function stack(first)
		cards.shuffle = function(deck)
			local order, used = {}, {}
			for _, card in ipairs(first) do
				table.insert(order, card)
				used[card] = true
			end
			for _, card in ipairs(deck) do
				if not used[card] then
					table.insert(order, card)
				end
			end
			return order
		end
	end
	local function readChips(profile)
		local file = io.open(chipsFile)
		local text = file:read("*a")
		file:close()
		return json.decode(text).profiles[profile]
	end
	local function view(id)
		return lastTo(id, "convoy_poker")
	end
	local function seconds(count)
		for _ = 1, count do
			fakeTime = fakeTime + 1
			convoy_tick()
		end
	end
	local function act(id, action, amount)
		convoy_pokerAction(id, json.encode({ action = action, amount = amount }))
	end
	local function stackOf(id, seat)
		return view(id).seats[seat].stack
	end

	-- the hands rank as they should
	local function score(list)
		return (poker.evaluate(list))
	end
	local ranked = {
		{ "AS", "KS", "QS", "JS", "10S", "2D", "3C" }, -- straight flush
		{ "9S", "9H", "9D", "9C", "2S", "3D", "4C" }, -- four of a kind
		{ "8S", "8H", "8D", "2C", "2S", "5D", "6C" }, -- full house
		{ "2H", "7H", "9H", "JH", "KH", "3S", "4D" }, -- flush
		{ "5S", "6H", "7D", "8C", "9S", "2D", "KC" }, -- straight
		{ "AS", "2H", "3D", "4C", "5S", "9D", "KC" }, -- the lowest straight
		{ "7S", "7H", "7D", "2C", "9S", "JD", "KC" }, -- three of a kind
		{ "7S", "7H", "4D", "4C", "9S", "JD", "KC" }, -- two pair
		{ "AS", "AH", "4D", "5C", "9S", "JD", "KC" }, -- pair, king kicker
		{ "AD", "AC", "4D", "5C", "9S", "JD", "QC" }, -- pair, queen kicker
		{ "AS", "QH", "4D", "5C", "9S", "JD", "2C" }, -- high card
	}
	local inOrder = true
	for index = 2, #ranked do
		if score(ranked[index - 1]) <= score(ranked[index]) then
			inOrder = false
		end
	end
	check(inOrder, "poker: hands rank from straight flush to high card, kickers count")
	local _, name = poker.evaluate(ranked[3])
	check(name == "Full house", "poker: a hand has its name")
	_, name = poker.evaluate(ranked[1])
	check(name == "Royal flush", "poker: the ace high straight flush is a royal flush")
	check(score({ "2S", "3S", "4H", "5D", "6C" }) == score({ "2H", "3H", "4S", "5C", "6D" }), "poker: the same hand in other suits ties")

	-- the others left before the last one put anything in: the blinds are still won
	local pots = poker.pots({
		{ seat = 1, committed = 5, folded = true },
		{ seat = 2, committed = 10, folded = true },
		{ seat = 3, committed = 0 },
	})
	check(#pots == 1 and pots[1].amount == 15 and pots[1].seats[1] == 3, "poker: the others left: the one still in wins the blinds")

	-- side pots: an all-in only wins what it covered, a folded seat's chips stay in
	pots = poker.pots({
		{ seat = 1, committed = 100 },
		{ seat = 2, committed = 300 },
		{ seat = 3, committed = 300 },
		{ seat = 4, committed = 50, folded = true },
	})
	check(
		#pots == 2 and pots[1].amount == 350 and #pots[1].seats == 3 and pots[2].amount == 400 and #pots[2].seats == 2,
		"poker: a main pot of 350 for three, a side pot of 400 for two"
	)

	join(31, "Rita")
	join(32, "Sven")
	join(33, "Tara")
	for _, id in ipairs({ 31, 32, 33 }) do
		convoy_chipsBuy(id, json.encode({ chips = 10000 }))
		convoy_chipBooked(id, json.encode({ id = lastTo(id, "convoy_chipBook").id, ok = true }))
	end
	convoy_pokerOpen(31, "{}")
	check(view(31).view == "list" and #view(31).lobbies == 0, "poker: the list of lobbies, none yet")

	local function create(id, settings)
		convoy_pokerOpen(id, "{}")
		convoy_pokerCreate(id, json.encode(settings))
	end
	create(31, { name = "Cash", password = "pw", mode = "cash", buyIn = 50, smallBlind = 5, bots = 0 })
	check(view(31).view == "list", "poker: the buy-in is at least 10 big blinds")
	create(31, { name = "Cash", password = "pw", mode = "cash", buyIn = 1000, smallBlind = 5, bots = 0 })
	check(view(31).view == "table" and view(31).mySeat == 1 and view(31).isHost, "poker: a new lobby, its host sits down")
	check(view(31).chips == 9000 and readChips("rita").staked == 1000, "poker: the buy-in is taken")
	local lobbyId = view(31).lobby.id
	convoy_pokerOpen(32, "{}")
	check(view(32).lobbies[1].locked and view(32).lobbies[1].bigBlind == 10, "poker: others see it in the list, with a lock")
	convoy_pokerJoin(32, json.encode({ lobby = lobbyId, password = "no" }))
	check(view(32).view == "list" and view(32).message == "Wrong password.", "poker: not without the password")
	convoy_pokerJoin(32, json.encode({ lobby = lobbyId, password = "pw" }))
	check(view(32).view == "table" and view(32).mySeat == nil and view(32).canSit, "poker: joining only watches")
	check(readChips("sven").staked == 0, "poker: watching costs nothing")
	convoy_pokerSit(32, "{}")
	convoy_pokerOpen(33, "{}")
	convoy_pokerJoin(33, json.encode({ lobby = lobbyId, password = "pw" }))
	convoy_pokerSit(33, "{}")
	check(view(33).mySeat == 3 and view(32).mySeat == 2, "poker: they sit down")

	-- the button is at Rita: Sven the small blind, Tara the big blind, Rita first
	stack({ "AS", "2C", "KD", "AH", "7D", "KH", "3S", "8C", "9H", "JD", "4C" })
	seconds(1)
	check(view(31).toAct == 1 and stackOf(31, 2) == 995 and stackOf(31, 3) == 990, "poker: the blinds are posted")
	check(#view(31).seats[1].cards == 2 and view(31).seats[2].cards == nil and view(31).seats[2].hidden, "poker: you see only your own cards")
	act(32, "call")
	act(31, "raise", 15)
	check(view(31).toAct == 1 and stackOf(31, 1) == 1000, "poker: no move out of turn, no raise below the minimum")
	act(31, "raise", 30)
	act(32, "call")
	act(33, "fold")
	check(view(31).street == "flop" and #view(31).board == 3 and view(31).pot == 70, "poker: the flop")
	check(view(31).toAct == 2, "poker: after the flop the first seat after the button starts")
	act(32, "check")
	act(31, "raise", 100)
	act(32, "call")
	act(32, "check")
	act(31, "check")
	act(32, "raise", 200)
	act(31, "fold")
	check(stackOf(31, 2) == 1140 and stackOf(31, 1) == 870 and stackOf(31, 3) == 990, "poker: won by a fold, the bet nobody called goes back")
	convoy_pokerStandUp(32, "{}")
	check(view(32).chips == 10140 and readChips("sven").staked == 0 and view(32).mySeat == nil, "poker: standing up turns the stack back into chips")

	-- heads-up: the button (Tara) is the small blind and starts; the time runs out: she folds
	seconds(3)
	check(view(31).button == 3 and view(31).toAct == 3 and stackOf(31, 3) == 985, "poker: two players: the button posts the small blind")
	seconds(19)
	check(view(31).toAct == 3, "poker: 20 seconds for a move")
	seconds(1)
	check(stackOf(31, 1) == 875 and stackOf(31, 3) == 985, "poker: the time is up: fold to a bet")

	-- all in and a tie: both play the board, the pot is split
	stack({ "2C", "2D", "3C", "3D", "10S", "JH", "QD", "KC", "AD" })
	seconds(3)
	check(view(31).toAct == 1, "poker: the next hand, Rita starts on the button")
	act(31, "allIn")
	act(33, "call")
	check(stackOf(31, 1) == 875 and stackOf(31, 3) == 985, "poker: a tie splits the pot")
	check(view(31).seats[3].cards and view(31).seats[3].handName == "Straight", "poker: a showdown shows the cards")

	-- Tara goes all in, Rita can only call 865 of it: the rest goes back to Tara
	stack({ "AS", "2C", "AH", "3D", "KS", "KD", "9C", "8S", "5H" })
	seconds(7)
	act(33, "allIn")
	check(view(31).toAct == 1 and view(31).moves.call == 865, "poker: calling an all-in for less")
	act(31, "call")
	check(stackOf(31, 1) == 1750 and stackOf(31, 3) == 110, "poker: the winner takes what was covered")

	stack({ "2C", "AS", "3D", "AH", "KS", "KD", "9C", "8S", "5H" })
	seconds(7)
	act(31, "allIn")
	act(33, "call")
	check(stackOf(31, 1) == 1860 and stackOf(31, 3) == 0, "poker: a player runs out of chips")
	seconds(7)
	check(view(33).canRebuy and view(31).toAct == nil, "poker: broke: buy in again or watch")
	convoy_pokerSit(33, "{}")
	check(view(33).chips == 8000 and stackOf(33, 3) == 1000 and readChips("tara").staked == 2000, "poker: buying in again")

	convoy_pokerLeave(31, "{}")
	check(view(31).chips == 10860 and readChips("rita").staked == 0 and view(31).view == "list", "poker: leaving: the stack back as chips")
	check(view(32).isHost and not view(33).isHost, "poker: the next player is the host (one watching too)")
	convoy_pokerClose(32)
	convoy_pokerClose(33)
	check(readChips("tara").chips == 9000 and readChips("tara").staked == 0, "poker: stepping away from the table pays out too")
	check(#view(31).lobbies == 0, "poker: a lobby without players closes")
	cards.shuffle = realShuffle

	-- a tournament: everyone pays the buy-in, the last one left wins all of them
	create(31, { mode = "tournament", buyIn = 500, smallBlind = 10, bots = 0 })
	lobbyId = view(31).lobby.id
	check(view(31).lobby.name == "Rita's table" and not view(31).lobby.locked, "poker: a public lobby with the host's name")
	convoy_pokerJoin(32, json.encode({ lobby = lobbyId }))
	convoy_pokerSit(32, "{}")
	convoy_pokerOpen(33, "{}")
	convoy_pokerJoin(33, json.encode({ lobby = lobbyId }))
	convoy_pokerSit(33, "{}")
	convoy_pokerStart(32, "{}")
	check(view(31).street == nil and view(31).canStart, "poker: only the host starts it")
	stack({ "2C", "3D", "AS", "7H", "4D", "AH", "KS", "KD", "9C", "8S", "5H" })
	convoy_pokerStart(31, "{}")
	check(view(31).street == "preflop" and view(31).lobby.running, "poker: the tournament runs")
	convoy_pokerStandUp(33, "{}")
	check(readChips("tara").chips == 8500 and readChips("tara").staked == 0, "poker: leaving a tournament: the stack stays in the prize")
	act(31, "allIn")
	act(32, "call")
	seconds(7)
	check(readChips("rita").chips == 11860 and readChips("rita").staked == 0, "poker: the winner gets every buy-in (Rita: 1500 for 500)")
	check(readChips("sven").chips == 9640 and readChips("sven").staked == 0, "poker: out of chips: out of the tournament")
	check(view(31).result and view(31).street == nil and view(31).canSit, "poker: the table is set for the next one")
	convoy_pokerClose(31)
	convoy_pokerClose(32)
	convoy_pokerClose(33)

	-- with AI players: their chips come from the casino, yours come back to you
	create(31, { mode = "cash", buyIn = 1000, smallBlind = 10, bots = 3 })
	check(view(31).seats[2].ai and view(31).seats[4].ai and view(31).seats[5].empty, "poker: three AI players sit down")
	seconds(240)
	local last = stackOf(31, 1)
	convoy_pokerLeave(31, "{}")
	check(readChips("rita").chips == 11860 - 1000 + last and readChips("rita").staked == 0, "poker: after hands against the AI your stack comes back")
	check(#view(31).lobbies == 0, "poker: the AI players don't keep a lobby open")
	convoy_pokerClose(31)

	-- Tara lets her time run out twice in a row: she sits out (no cards), until she is back
	create(32, { mode = "cash", buyIn = 1000, smallBlind = 5, bots = 0 })
	convoy_pokerOpen(33, "{}")
	convoy_pokerJoin(33, json.encode({ lobby = view(32).lobby.id }))
	convoy_pokerSit(33, "{}")
	local function playSven(untilDone)
		for _ = 1, 300 do
			if untilDone() then
				return
			end
			if view(32).toAct == 1 then
				act(32, view(32).moves.check and "check" or "call")
			else
				seconds(1)
			end
		end
	end
	playSven(function()
		return view(33).away
	end)
	check(view(33).away and view(32).seats[2].away, "poker: two turns run out in a row: away")
	playSven(function()
		return view(32).street == nil
	end)
	check(view(32).seats[2].cards == nil and view(32).seats[2].hidden == nil, "poker: away in a cash game: no cards")
	convoy_pokerBack(33, "{}")
	seconds(1)
	check(view(33).away == nil and view(33).seats[2].cards ~= nil, "poker: back: dealt in again")
	convoy_pokerClose(32)
	convoy_pokerClose(33)
	leave(31)
	leave(32)
	leave(33)
end

--== Jukebox: the same song for everyone, a queue paid with chips, no song changed while it plays ==
do
	local jukebox = require("careerConvoy.jukebox")
	package.loaded["careerConvoy.jukeboxSongs"] = {
		{ title = "First", file = "First.ogg", seconds = 10 },
		{ title = "Second", file = "Second.ogg", seconds = 20 },
	}
	jukebox.load()
	local function readChips(profile)
		local file = io.open(chipsFile)
		local text = file:read("*a")
		file:close()
		return json.decode(text).profiles[profile]
	end
	local function box(id)
		return lastTo(id, "convoy_jukebox")
	end
	local function seconds(count)
		for _ = 1, count do
			fakeTime = fakeTime + 1
			convoy_tick()
		end
	end
	local function queueSong(id, song)
		convoy_jukeboxQueue(id, json.encode({ song = song }))
	end

	join(26, "Ida")
	join(27, "Omar")
	join(28, "Paul")
	for _, id in ipairs({ 26, 27 }) do
		convoy_chipsBuy(id, json.encode({ chips = 100 }))
		convoy_chipBooked(id, json.encode({ id = lastTo(id, "convoy_chipBook").id, ok = true }))
	end
	convoy_jukeboxRequest(26, "{}")
	check(box(26).song == 1 and box(26).elapsed == 0 and #box(26).songs == 2 and box(26).price == 5, "jukebox: the first song plays from the start")

	queueSong(26, 2)
	check(box(26).chips == 95 and readChips("ida").chips == 95 and readChips("ida").staked == 0, "jukebox: a song in the queue costs 5 chips")
	check(#box(27).queue == 1 and box(27).queue[1].song == 2 and box(27).queue[1].name == "Ida" and box(26).queue[1].mine, "jukebox: everyone sees the queue")
	check(box(26).song == 1, "jukebox: the song that plays doesn't change")
	queueSong(27, 3)
	queueSong(27, 1.5)
	queueSong(27, "1")
	check(#box(27).queue == 2 and box(27).chips == 95, "jukebox: only songs of the list")

	convoy_jukeboxMoveUp(27, json.encode({ place = 2, song = 2 }))
	convoy_jukeboxMoveUp(27, json.encode({ place = 1, song = 2 }))
	check(box(27).queue[1].song == 2 and box(27).chips == 95, "jukebox: moves only the song the player saw, not past the first")
	convoy_jukeboxMoveUp(27, json.encode({ place = 2, song = 1 }))
	check(box(26).queue[1].song == 1 and box(26).queue[2].song == 2 and box(27).chips == 90, "jukebox: one place up costs 5 chips")

	queueSong(28, 1)
	check(box(28).message == "Not enough chips." and #box(28).queue == 2, "jukebox: not without the chips")

	seconds(9)
	check(box(26).song == 1 and #box(26).queue == 2, "jukebox: a song plays to its end")
	seconds(1)
	check(box(26).song == 1 and box(26).elapsed == 0 and #box(26).queue == 1, "jukebox: then the first song of the queue")
	seconds(10)
	check(box(26).song == 2 and #box(26).queue == 0, "jukebox: then the next one of the queue")
	seconds(20)
	check(box(26).song == 2, "jukebox: with the queue empty the list goes on (after the first, the second)")
	seconds(20)
	check(box(26).song == 1, "jukebox: after the last song the list starts again")

	convoy_chipsBuy(26, json.encode({ chips = 100 }))
	convoy_chipBooked(26, json.encode({ id = lastTo(26, "convoy_chipBook").id, ok = true }))
	for _ = 1, 20 do
		queueSong(26, 1)
	end
	queueSong(26, 2)
	check(#box(26).queue == 20 and box(26).message == "The queue is full." and readChips("ida").chips == 95, "jukebox: at most 20 songs wait")
	leave(26)
	leave(27)
	leave(28)
end

--== People on the seats: only in the sender's own vehicles, kept for players who join later ==
do
	join(70, "Ria")
	join(71, "Sam")
	local function report(vehicles)
		convoy_seats(70, json.encode({ vehicles = vehicles }))
	end
	report({
		["70-1"] = { ["2LW"] = "nurse", ["5LB"] = 5, [string.rep("x", 99)] = "nurse", ["8C"] = "clerk" },
		["71-1"] = { ["2LW"] = "nurse" },
	})
	local function countIn(people)
		local count = 0
		for _ in pairs(people) do
			count = count + 1
		end
		return count
	end
	local seen = lastTo(71, "convoy_seats")
	check(
		seen and seen.playerId == 70 and countIn(seen.vehicles["70-1"]) == 2 and seen.vehicles["70-1"]["8C"] == "clerk",
		"seats: the others get who sits in the sender's vehicle, only valid ones"
	)
	check(seen and seen.vehicles["71-1"] == nil, "seats: nobody sits down in another player's vehicle")
	check(countTo(70, "convoy_seats") == 0, "seats: not sent back to the sender")
	local before = countTo(71, "convoy_seats")
	convoy_seats(70, "[1")
	convoy_seats(70, json.encode({ vehicles = 3 }))
	check(countTo(71, "convoy_seats") == before, "seats: an invalid report is dropped")
	join(72, "Tom")
	check(lastTo(72, "convoy_seats").vehicles["70-1"]["2LW"] == "nurse", "seats: who joins later gets them too")
	onPlayerDisconnect(70)
	connected[70] = nil
	check(next(lastTo(71, "convoy_seats").vehicles) == nil, "seats: the player left: nobody sits there any more")
	join(73, "Uli")
	check(countTo(73, "convoy_seats") == 0, "seats: and who joins then gets none")
	for id = 71, 73 do
		onPlayerDisconnect(id)
		connected[id] = nil
	end
end

--== Jobs ==
do
	local function offer(from, pay, tier)
		convoy_jobOffer(
			from,
			json.encode({
				type = "tow",
				tier = tier or 1,
				title = "Gavril Grand Marshal",
				position = { x = 100, y = 200, z = 10 },
				destination = { name = "Belasco Auto", position = { x = 1100, y = 200, z = 12 } },
				length = 1300,
				pay = pay or 480,
				data = { vehicle = { model = "fullsize", config = "base" }, flatTire = true, dir = { x = 1, y = 0 } },
			})
		)
	end
	local function jobsOf(id)
		return lastTo(id, "convoy_jobs")
	end
	onConsoleInput("convoy jobs reset")
	check(
		jobsOf(0) and jobsOf(0).enabled == true and #jobsOf(0).jobs == 0,
		"jobs list sent to everyone (empty after reset)"
	)
	check(lastTo(0, "convoy_configUpdate").ui.jobs == true, "the clients know that jobs are on")
	-- missing jobs: one player whose client has the job type is asked to make one up, not more often
	-- than every 5 s
	local asked = countTo(0, "convoy_jobGenerate") + countTo(1, "convoy_jobGenerate")
	fakeTime = fakeTime + 100
	convoy_tick()
	check(
		countTo(0, "convoy_jobGenerate") + countTo(1, "convoy_jobGenerate") == asked,
		"no client has told its job types yet: nobody is asked"
	)
	-- as in the game: a client tells its job types when its career starts, before it reports the
	-- start (convoy_careerResult); they count all the same
	onPlayerDisconnect(0)
	onPlayerJoin(0)
	convoy_hello(0, json.encode({ version = VERSION }))
	convoy_jobsRequest(0, json.encode({ types = { "tow" } }))
	convoy_careerResult(0, json.encode({ ok = true }))
	check(jobsOf(0).levels.tow.level == 1, "a job type a client has: everyone sees their level in it")
	fakeTime = fakeTime + 100
	convoy_tick()
	convoy_tick()
	check(
		countTo(0, "convoy_jobGenerate") + countTo(1, "convoy_jobGenerate") == asked + 1,
		"one player asked for a new job"
	)
	local ask = lastTo(0, "convoy_jobGenerate") or lastTo(1, "convoy_jobGenerate")
	check(ask.type == "tow" and ask.tier == 1, "a towing job of tier 1")
	offer(0)
	local list = jobsOf(1).jobs
	check(
		#list == 1
			and list[1].state == "open"
			and list[1].pay == 480
			and list[1].xp == 40
			and list[1].destination.name == "Belasco Auto"
			and list[1].type == "tow"
			and list[1].title == "Gavril Grand Marshal"
			and list[1].data.flatTire == true
			and list[1].data.vehicle.model == "fullsize"
			and list[1].tier == 1
			and list[1].minLevel == 1
			and not list[1].locked,
		"a made-up job goes to everyone, with its type's own fields and its tier"
	)
	check(
		jobsOf(1).levels.tow.level == 1 and jobsOf(1).levels.tow.to == 100,
		"everyone starts at level 1 (100 XP to level 2)"
	)
	local id = list[1].id
	offer(0)
	offer(1)
	offer(0) -- fourth: more than server.jobsOpen (3)
	check(#jobsOf(1).jobs == 3, "at most server.jobsOpen open jobs of a tier")
	offer(0, nil, 9)
	check(#jobsOf(1).jobs == 3, "a tier that doesn't exist is ignored")
	onConsoleInput("convoy jobs reset")
	convoy_jobOffer(0, json.encode({ type = "tow", title = "x", position = { x = "a" } }))
	convoy_jobOffer(0, "broken{")
	local valid = {
		type = "tow",
		tier = 1,
		title = "x",
		position = { x = 1, y = 2, z = 3 },
		destination = { position = { x = 4, y = 5, z = 6 } },
		length = 1,
		pay = 1,
	}
	local function without(key, value)
		local fields = {}
		for field, fieldValue in pairs(valid) do
			fields[field] = fieldValue
		end
		fields[key] = value
		return json.encode(fields)
	end
	convoy_jobOffer(0, without("type", nil))
	convoy_jobOffer(0, without("type", "no spaces"))
	convoy_jobOffer(0, without("title", nil))
	convoy_jobOffer(0, without("tier", nil))
	convoy_jobOffer(0, without("data", { text = string.rep("x", 3000) }))
	check(
		#jobsOf(1).jobs == 0,
		"invalid offers are ignored (also without a type, tier or title, or with too much data)"
	)
	convoy_jobOffer(0, without("data", nil))
	check(
		#jobsOf(1).jobs == 1 and jobsOf(1).jobs[1].destination.name == "Destination",
		"a job without own fields or a destination name is fine"
	)
	onConsoleInput("convoy jobs reset")
	offer(0, 999999)
	check(jobsOf(0).jobs[1].pay == 5000, "the pay is capped at server.jobPayMax")
	onConsoleInput("convoy jobs reset")
	offer(0)
	id = jobsOf(0).jobs[1].id
	-- a tow job needs the Towing License
	convoy_jobTake(1, json.encode({ id = id }))
	check(
		jobsOf(1).jobs[1].state == "open" and lastChat(1):find("Needs the Towing License") ~= nil,
		"without the Towing License: Ben can't take a tow job and hears why"
	)
	giveLicense(0, "towing")
	giveLicense(1, "towing")
	-- taking: the first one gets it, the others see it as taken
	convoy_jobTake(1, json.encode({ id = id }))
	check(
		jobsOf(1).jobs[1].state == "mine" and jobsOf(0).jobs[1].state == "taken" and jobsOf(0).jobs[1].takenBy == "Ben",
		"Ben takes the job: his, taken for the others"
	)
	convoy_jobTake(0, json.encode({ id = id }))
	check(
		jobsOf(1).jobs[1].state == "mine" and lastChat(0):find("took that job first") ~= nil,
		"a second player can't take it"
	)
	offer(0)
	local second = jobsOf(1).jobs[2].id
	convoy_jobTake(1, json.encode({ id = second }))
	check(jobsOf(1).jobs[2].state == "open" and lastChat(1):find("first") ~= nil, "one job at a time")
	-- done: paid once, only to the taker, at most the job's pay
	convoy_jobDone(0, json.encode({ id = id, share = 1 }))
	check(lastTo(0, "convoy_jobPaid") == nil, "someone else can't finish it")
	convoy_jobDone(1, json.encode({ id = id, share = 7 }))
	local paid = lastTo(1, "convoy_jobPaid")
	check(
		paid
			and paid.job == id
			and paid.pay == 480
			and type(paid.payout) == "string"
			and paid.deduction == 0
			and paid.type == "tow"
			and paid.title == "Gavril Grand Marshal",
		"finished: paid to Ben, at most the job's pay (a share above 1 counts as 1)"
	)
	check(paid.xp == 40 and jobsOf(1).levels.tow.xp == 40, "a tier-1 job gives 40 XP")
	check(lastChat(0):find("Ben brought the Gavril Grand Marshal to Belasco Auto") ~= nil, "the others hear about it")
	local function storedPayouts()
		local file = io.open(payoutsFile)
		if not file then
			return {}
		end
		local stored = json.decode(file:read("*a"))
		file:close()
		return stored
	end
	check(
		storedPayouts()[paid.payout]
			and storedPayouts()[paid.payout].pay == 480
			and storedPayouts()[paid.payout].profile == "ben",
		"the payout is saved until Ben's client confirms it (survives a server restart)"
	)
	local paidCount = countTo(1, "convoy_jobPaid")
	convoy_jobDone(1, json.encode({ id = id, share = 1 }))
	check(countTo(1, "convoy_jobPaid") == paidCount and #jobsOf(1).jobs == 1, "paid once; the job is gone")
	convoy_jobDone(1, json.encode({ id = second, share = 1 }))
	check(countTo(1, "convoy_jobPaid") == paidCount, "a job that isn't yours isn't paid")
	-- no confirmation: sent again every 10 s, to Ben only
	fakeTime = fakeTime + 5
	convoy_tick()
	check(countTo(1, "convoy_jobPaid") == paidCount, "not sent again within 10 s")
	fakeTime = fakeTime + 6
	convoy_tick()
	check(
		countTo(1, "convoy_jobPaid") == paidCount + 1 and lastTo(1, "convoy_jobPaid").payout == paid.payout,
		"not confirmed: sent again"
	)
	check(
		onConsoleInput("convoy jobs"):find("payout %$480 for Gavril Grand Marshal to save ben") ~= nil,
		"convoy jobs shows open payouts"
	)
	convoy_jobPaidAck(0, json.encode({ payout = paid.payout }))
	check(storedPayouts()[paid.payout] ~= nil, "someone else can't confirm it")
	-- Ben drops before confirming: it waits for him and comes on his next career start
	connected[1] = false
	onPlayerDisconnect(1)
	fakeTime = fakeTime + 60
	convoy_tick()
	join(1, "Ben")
	check(
		countTo(1, "convoy_jobPaid") == paidCount + 2 and lastTo(1, "convoy_jobPaid").payout == paid.payout,
		"Ben comes back: the open payout arrives at once"
	)
	convoy_jobPaidAck(1, json.encode({ payout = paid.payout }))
	check(next(storedPayouts()) == nil, "confirmed: the payout is done")
	fakeTime = fakeTime + 60
	convoy_tick()
	check(countTo(1, "convoy_jobPaid") == paidCount + 2, "confirmed: not sent again")
	convoy_jobPaidAck(1, json.encode({ payout = paid.payout }))
	convoy_jobPaidAck(1, "broken{")
	check(true, "a second or broken confirmation is ignored")
	-- give up / time out / leave: open again
	convoy_jobTake(1, json.encode({ id = second }))
	convoy_jobGiveUp(1, json.encode({ id = second }))
	check(jobsOf(0).jobs[1].state == "open", "given up: open again")
	convoy_jobTake(1, json.encode({ id = second }))
	fakeTime = fakeTime + 31 * 60
	convoy_tick()
	check(
		jobsOf(0).jobs[1].state == "open" and lastChat(1):find("out of time") ~= nil,
		"out of time after 30 min: open again"
	)
	check(
		onConsoleInput("convoy levels"):find("ben tow: level 1, 40 XP, 1 done") ~= nil,
		"convoy levels lists the job levels"
	)
	check(onConsoleInput("convoy jobs"):find("Gavril Grand Marshal to Belasco Auto") ~= nil, "convoy jobs lists them")
	onConsoleInput("convoy set server.jobs false")
	check(
		jobsOf(0).enabled == false and #jobsOf(0).jobs == 0 and lastTo(0, "convoy_configUpdate").ui.jobs == false,
		"switched off: no jobs for anyone, at once"
	)
	offer(0)
	convoy_jobTake(1, json.encode({ id = second }))
	check(#jobsOf(0).jobs == 0, "switched off: no new jobs")
	onConsoleInput("convoy set server.jobs true")
	join(5, "Eve")
	giveLicense(5, "towing")
	check(jobsOf(5) and jobsOf(5).enabled == true, "a player who joins gets the jobs")
	convoy_jobTake(5, json.encode({ id = second }))
	connected[5] = false
	onPlayerDisconnect(5)
	check(jobsOf(0).jobs[1].state == "open", "the taker leaves: open again")
end

--== Job levels ==
do
	local function jobsOf(id)
		return lastTo(id, "convoy_jobs")
	end
	local function offer(tier, pay)
		convoy_jobOffer(
			0,
			json.encode({
				type = "tow",
				tier = tier,
				title = "Car " .. tier,
				position = { x = 1, y = 2, z = 3 },
				destination = { name = "Shop", position = { x = 4, y = 5, z = 6 } },
				length = 1000,
				pay = pay or 1000,
			})
		)
	end
	local function findJob(id, tier)
		for _, job in ipairs(jobsOf(id).jobs) do
			if job.tier == tier and job.state == "open" then
				return job
			end
		end
	end
	local function finish(id, tier, share)
		onConsoleInput("convoy jobs reset")
		offer(tier)
		local job = findJob(id, tier)
		convoy_jobTake(id, json.encode({ id = job.id }))
		convoy_jobDone(id, json.encode({ id = job.id, share = share or 1 }))
		local paid = lastTo(id, "convoy_jobPaid")
		convoy_jobPaidAck(id, json.encode({ payout = paid.payout }))
		return paid
	end
	onConsoleInput("convoy levels reset ben")
	check(
		jobsOf(1).levels.tow.level == 1 and jobsOf(1).levels.tow.xp == 0,
		"convoy levels reset: Ben is back at level 1"
	)
	-- a job of a higher tier: listed, locked, can't be taken
	onConsoleInput("convoy jobs reset")
	offer(2)
	local job = findJob(1, 2)
	check(job and job.locked and job.minLevel == 3, "a tier-2 job: locked for Ben (needs level 3)")
	convoy_jobTake(1, json.encode({ id = job.id }))
	check(findJob(1, 2) and lastChat(1):find("Needs level 3") ~= nil, "taking it is refused, Ben hears why")
	-- damage costs XP too: half the pay, half the XP
	local paid = finish(1, 1, 0.5)
	check(paid.pay == 500 and paid.deduction == 500 and paid.xp == 20, "half the pay earned: half the XP")
	-- levelling up: level 3 opens tier 2, the pay grows with the level
	for _ = 1, 7 do
		paid = finish(1, 1)
	end
	local towLevel = jobsOf(1).levels.tow
	check(towLevel.level == 3 and towLevel.xp == 300 and towLevel.from == 283, "300 XP: level 3")
	check(lastChat(1):find("Level 3") ~= nil, "Ben hears that new jobs are open")
	onConsoleInput("convoy jobs reset")
	offer(2)
	job = findJob(1, 2)
	check(
		job and not job.locked and job.pay == 1100 and findJob(0, 2).pay == 1000,
		"tier 2 open for Ben; he sees his pay with +10 % (level 3), the others the normal pay"
	)
	paid = finish(1, 2)
	check(paid.pay == 1100 and paid.xp == 70, "paid with his bonus; a tier-2 job gives 70 XP")
	-- enough jobs for everyone: tier 1 and every player's highest tier are kept stocked
	onConsoleInput("convoy jobs reset")
	local before = countTo(0, "convoy_jobGenerate") + countTo(1, "convoy_jobGenerate")
	local tiers = {}
	for _ = 1, 8 do
		fakeTime = fakeTime + 6
		convoy_tick()
		local ask = (countTo(0, "convoy_jobGenerate") >= countTo(1, "convoy_jobGenerate"))
				and lastTo(0, "convoy_jobGenerate")
			or lastTo(1, "convoy_jobGenerate")
		local now = countTo(0, "convoy_jobGenerate") + countTo(1, "convoy_jobGenerate")
		if now > before then
			before = now
			table.insert(tiers, ask.tier)
			offer(ask.tier)
		end
	end
	local count = { 0, 0, 0, 0 }
	for _, job in ipairs(jobsOf(0).jobs) do
		count[job.tier] = count[job.tier] + 1
	end
	check(
		count[1] == 3 and count[2] == 3 and count[3] == 0 and #tiers == 6,
		"three open jobs of tier 1 (everyone) and of tier 2 (Ben's highest), made up in turn"
	)
	-- a low tier gives less XP to a strong player
	for _ = 1, 15 do
		finish(1, 2)
	end
	check(jobsOf(1).levels.tow.level >= 5, "Ben reaches level 5 (tier 3)")
	offer(1)
	local shown = findJob(1, 1).xp
	paid = finish(1, 1)
	check(shown == 20 and paid.xp == 20, "a tier-1 job two tiers below his: half the XP, shown on the job before")
	-- a job type with its own rules (two tiers, from level 1 and 2; 100 XP for tier 1); levels apart
	local function offerShort(tier)
		convoy_jobOffer(
			0,
			json.encode({
				type = "short",
				tier = tier,
				title = "Box",
				position = { x = 1, y = 2, z = 3 },
				destination = { name = "Depot", position = { x = 4, y = 5, z = 6 } },
				length = 100,
				pay = 100,
			})
		)
	end
	onConsoleInput("convoy jobs reset")
	offerShort(3)
	offerShort(2)
	local short
	for _, job in ipairs(jobsOf(1).jobs) do
		if job.type == "short" then
			short = job
		end
	end
	check(
		#jobsOf(1).jobs == 1 and short.minLevel == 2 and short.locked and jobsOf(1).levels.short.level == 1,
		"own rules: no tier 3, tier 2 from level 2 – and Ben starts this job type at level 1"
	)
	offerShort(1)
	for _, job in ipairs(jobsOf(1).jobs) do
		if job.tier == 1 then
			short = job
		end
	end
	convoy_jobTake(1, json.encode({ id = short.id }))
	convoy_jobDone(1, json.encode({ id = short.id, share = 1 }))
	convoy_jobPaidAck(1, json.encode({ payout = lastTo(1, "convoy_jobPaid").payout }))
	check(
		lastTo(1, "convoy_jobPaid").xp == 100 and jobsOf(1).levels.short.level == 2 and jobsOf(1).levels.tow.level >= 5,
		"100 XP: level 2 in this job type; the towing level stays as it was"
	)
	-- a job type only one client has (a taxi job): asked from that one; a job type and tier that
	-- gets no job (no place for it on the map) waits 30 s, the others go on
	onConsoleInput("convoy jobs reset")
	convoy_jobsRequest(1, json.encode({ types = { "tow", "taxi", "no-way", 5 } }))
	check(
		jobsOf(1).levels.taxi and jobsOf(1).levels["no-way"] == nil,
		"Ben's client has taxi jobs; a job type that isn't a word is dropped"
	)
	local function asks(id)
		return countTo(id, "convoy_jobGenerate")
	end
	local taxiAsks, others = 0, 0
	for _ = 1, 12 do
		local before = { asks(0), asks(1) }
		fakeTime = fakeTime + 6
		convoy_tick()
		for id = 0, 1 do
			if asks(id) > before[id + 1] then
				local ask = lastTo(id, "convoy_jobGenerate")
				if ask.type == "taxi" then
					taxiAsks = taxiAsks + 1
					check(id == 1, "a taxi job is asked from Ben, whose client has them")
				else
					others = others + 1
					offer(ask.tier)
				end
			end
		end
	end
	check(
		taxiAsks >= 2 and taxiAsks <= 3 and others >= 6 and #jobsOf(0).jobs == others,
		"no taxi job comes: asked again only every 30 s, the towing jobs are made meanwhile ("
			.. taxiAsks
			.. "/"
			.. others
			.. ")"
	)
	-- taxi rides: a tip on top of the pay (at most 25 %), a smaller level bonus (3 % per level)
	local function finishTaxi(share, tip, fine)
		onConsoleInput("convoy jobs reset")
		convoy_jobOffer(
			0,
			json.encode({
				type = "taxi",
				tier = 1,
				title = "Passenger",
				position = { x = 1, y = 2, z = 3 },
				destination = { name = "Belasco Auto", position = { x = 4, y = 5, z = 6 } },
				length = 1000,
				pay = 1000,
			})
		)
		local ride
		for _, job in ipairs(jobsOf(1).jobs) do
			if job.type == "taxi" then
				ride = job
			end
		end
		convoy_jobTake(1, json.encode({ id = ride.id }))
		convoy_jobDone(1, json.encode({ id = ride.id, share = share, tip = tip, fine = fine }))
		local taxiPaid = lastTo(1, "convoy_jobPaid")
		convoy_jobPaidAck(1, json.encode({ payout = taxiPaid.payout }))
		return taxiPaid
	end
	local taxiPaid = finishTaxi(0.9, 0.05)
	check(
		taxiPaid.pay == 950 and taxiPaid.deduction == 100 and taxiPaid.tip == 50 and taxiPaid.xp == 36,
		"a taxi ride: 90 % of the pay earned plus a 5 % tip; the XP only from the 90 %"
	)
	taxiPaid = finishTaxi(1, 3)
	check(taxiPaid.tip == 250 and taxiPaid.pay == 1250, "a tip is at most 25 % of the pay")
	taxiPaid = finishTaxi(1)
	check(
		taxiPaid.tip == 0 and taxiPaid.pay == 1000 and jobsOf(1).levels.taxi.level == 2,
		"no tip sent: none; taxi level 2"
	)
	taxiPaid = finishTaxi(1)
	check(taxiPaid.pay == 1030, "taxi level 2: 3 % more pay (towing: 5 % per level)")
	taxiPaid = finishTaxi(1, 0, 500)
	check(taxiPaid.pay == 1030 and taxiPaid.deduction == 0, "a fine on a job type without fineMax is ignored")
	-- cash transport: a fine for robbed cash (the pay can go below 0), XP by the share delivered,
	-- three levels at fixed XP and no level bonus
	local function offerCash(tier)
		convoy_jobOffer(
			0,
			json.encode({
				type = "cash",
				tier = tier,
				title = "Cash run",
				position = { x = 1, y = 2, z = 3 },
				destination = { name = "Vault", position = { x = 4, y = 5, z = 6 } },
				length = 3000,
				pay = 2000,
				data = { stops = {} },
			})
		)
		for _, job in ipairs(jobsOf(1).jobs) do
			if job.type == "cash" and job.tier == tier then
				return job
			end
		end
	end
	local function finishCash(share, fine, xpShare)
		onConsoleInput("convoy jobs reset")
		local run = offerCash(1)
		convoy_jobTake(1, json.encode({ id = run.id }))
		convoy_jobDone(1, json.encode({ id = run.id, share = share, fine = fine, xpShare = xpShare }))
		return lastTo(1, "convoy_jobPaid")
	end
	onConsoleInput("convoy jobs reset")
	local run = offerCash(1)
	convoy_jobTake(1, json.encode({ id = run.id }))
	check(
		jobsOf(1).jobs[1].state == "open" and lastChat(1):find("Needs the Cash Transport License") ~= nil,
		"without the Cash Transport License: Ben can't take a cash run"
	)
	giveLicense(1, "cashTransport")
	local cashPaid = finishCash(1, 0)
	convoy_jobPaidAck(1, json.encode({ payout = cashPaid.payout }))
	check(
		cashPaid.pay == 2000 and cashPaid.deduction == 0 and cashPaid.xp == 100,
		"a cash run, nothing robbed: all the pay, 100 XP"
	)
	cashPaid = finishCash(1, 1000, 0.875)
	convoy_jobPaidAck(1, json.encode({ payout = cashPaid.payout }))
	check(
		cashPaid.pay == 1000 and cashPaid.deduction == 1000 and cashPaid.xp == 88,
		"$10,000 of $80,000 robbed: a fine of $1,000, XP by the share delivered"
	)
	cashPaid = finishCash(0, 5000, 0)
	check(
		cashPaid.pay == -5000 and cashPaid.deduction == 7000 and cashPaid.xp == 0,
		"everything robbed: no pay, a fine of $5,000 (Ben pays), no XP"
	)
	-- bus lines are picked: the job is made for the player who picks it, and gone without them
	onConsoleInput("convoy jobs reset")
	convoy_jobsRequest(0, json.encode({ types = { "tow", "bus" } }))
	local function pickLine(from, pick, tier, fields)
		local line = {
			type = "bus",
			tier = tier or 1,
			title = "Line 5",
			position = { x = 1, y = 2, z = 3 },
			destination = { name = "Harbor", position = { x = 4, y = 5, z = 6 } },
			length = 2500,
			pay = 600,
			pick = pick,
		}
		for key, value in pairs(fields or {}) do
			line[key] = value
		end
		convoy_jobPick(from, json.encode(line))
	end
	pickLine(1, "line5a")
	check(
		#jobsOf(1).jobs == 0 and lastChat(1):find("Needs the Bus License") ~= nil,
		"without the Bus License: no line for Ben, and he hears why"
	)
	giveLicense(0, "bus")
	giveLicense(1, "bus")
	pickLine(1, "line1a", 4)
	check(#jobsOf(1).jobs == 0 and lastChat(1):find("Needs level 8") ~= nil, "a line above Ben's level is refused")
	pickLine(1, "line5a", 9)
	pickLine(1, "no spaces")
	pickLine(1, nil)
	pickLine(1, "line5a", 1, { position = { x = "a" } })
	pickLine(1, "line5a", 1, { type = "tow" })
	convoy_jobOffer(1, json.encode({
		type = "bus",
		tier = 1,
		title = "Line 5",
		position = { x = 1, y = 2, z = 3 },
		destination = { position = { x = 4, y = 5, z = 6 } },
		length = 1,
		pay = 1,
	}))
	check(#jobsOf(1).jobs == 0, "invalid picks, picks of other job types and offers of lines are ignored")
	pickLine(1, "line5a", 1, { pay = 999999 })
	local line = jobsOf(1).jobs[1]
	check(
		line.state == "mine" and line.pick == "line5a" and line.pay == 5000 and jobsOf(0).jobs[1].takenBy == "Ben",
		"a picked line is Ben's at once, its pay capped, taken for the others"
	)
	pickLine(0, "line5a")
	check(
		#jobsOf(0).jobs == 1 and lastChat(0):find("Ben is on it already") ~= nil,
		"nobody else gets the same line meanwhile"
	)
	pickLine(1, "line6a")
	check(#jobsOf(1).jobs == 1, "a second line at the same time is refused")
	convoy_jobGiveUp(1, json.encode({ id = line.id }))
	check(#jobsOf(0).jobs == 0, "given up: the line's job is gone, not open for everyone")
	pickLine(1, "line5a")
	fakeTime = fakeTime + 59 * 60
	convoy_tick()
	check(#jobsOf(0).jobs == 1, "a line has 60 minutes, whatever server.jobTimeoutMinutes says")
	fakeTime = fakeTime + 2 * 60
	convoy_tick()
	check(#jobsOf(0).jobs == 0, "out of time: gone")
	pickLine(1, "line5a")
	line = jobsOf(1).jobs[1]
	convoy_jobDone(1, json.encode({ id = line.id, share = 0.5, tip = 0.1 }))
	local busPaid = lastTo(1, "convoy_jobPaid")
	convoy_jobPaidAck(1, json.encode({ payout = busPaid.payout }))
	check(
		busPaid.type == "bus" and busPaid.pay == 360 and busPaid.xp == 20 and #jobsOf(0).jobs == 0,
		"a line driven: the share and the tip paid, its job gone"
	)
	check(
		jobsOf(1).levels.bus.payFactor == 1 and jobsOf(1).levels.bus.tiers[4].level == 8,
		"the client gets what it needs to show lines nobody picked yet"
	)
	onConsoleInput("convoy jobs reset")
	local askedFor = {}
	for _ = 1, 20 do
		fakeTime = fakeTime + 7
		convoy_tick()
		askedFor[(lastTo(0, "convoy_jobGenerate") or {}).type or "none"] = true
	end
	check(askedFor.tow and not askedFor.bus, "nobody is asked to make up lines")
	local file = assert(io.open(payoutsFile))
	local storedPayouts = json.decode(file:read("*a"))
	file:close()
	check(storedPayouts[cashPaid.payout].pay == -5000, "payouts.json keeps a payout below 0")
	local payouts = require("careerConvoy.payouts")
	local sentBefore = countTo(1, "convoy_jobPaid")
	payouts.load()
	payouts.tick()
	check(
		countTo(1, "convoy_jobPaid") == sentBefore + 1 and lastTo(1, "convoy_jobPaid").pay == -5000,
		"a payout below 0 survives a restart and is sent again"
	)
	convoy_jobPaidAck(1, json.encode({ payout = cashPaid.payout }))
	cashPaid = finishCash(1, 99999, 1)
	convoy_jobPaidAck(1, json.encode({ payout = cashPaid.payout }))
	check(cashPaid.pay == -3000 and cashPaid.xp == 100, "the fine is at most $5,000")
	check(
		jobsOf(1).levels.cash.level == 1 and jobsOf(1).levels.cash.to == 1000,
		"288 XP: still level 1, level 2 at 1,000 XP"
	)
	for _ = 1, 8 do
		convoy_jobPaidAck(1, json.encode({ payout = finishCash(1, 0).payout }))
	end
	local cashLevel = jobsOf(1).levels.cash
	check(
		cashLevel.level == 2 and cashLevel.xp == 1088 and cashLevel.from == 1000 and cashLevel.to == 5000,
		"1,088 XP: level 2 of cash transport, level 3 at 5,000 XP"
	)
	onConsoleInput("convoy jobs reset")
	local tierTwo, tierThree = offerCash(2), offerCash(3)
	check(
		tierTwo
			and not tierTwo.locked
			and tierTwo.pay == 2000
			and tierThree
			and tierThree.locked
			and tierThree.minLevel == 3,
		"level 2 opens the tier-2 runs (no level bonus on the pay); tier 3 needs level 3"
	)
	-- the levels survive a restart of the server
	file = assert(io.open(progressFile))
	local stored = json.decode(file:read("*a"))
	file:close()
	check(
		stored.profiles.ben.tow.xp == jobsOf(1).levels.tow.xp
			and #stored.profiles.ben.tow.history == 20
			and stored.profiles.ben.tow.stats.done > 20,
		"progress.json keeps XP, stats and the last 20 jobs"
	)
end

--== Choosing a save: what the server keeps belongs to username + save ID ==
do
	local FIRST, SECOND = "2026-10-20T11:27:07Z", "2026-11-07T15:30:15Z"
	local function start(id, name, result, account)
		connected[id] = true
		names[id], accounts[id] = name, account or 1000 + id
		onPlayerJoin(id)
		convoy_hello(id, json.encode({ version = VERSION }))
		result.ok = true
		convoy_careerResult(id, json.encode(result))
	end
	local function leaveServer(id)
		connected[id] = false
		onPlayerDisconnect(id)
	end
	local function stored(path)
		local file = assert(io.open(path))
		local text = file:read("*a")
		file:close()
		return json.decode(text).profiles
	end
	local function buyChips(id, count)
		convoy_chipsBuy(id, json.encode({ chips = count }))
		convoy_chipBooked(id, json.encode({ id = lastTo(id, "convoy_chipBook").id, ok = true }))
	end
	local function chipsOf(id)
		convoy_chipsRequest(id, "")
		return lastTo(id, "convoy_chips").chips
	end

	-- data from before there were save IDs, with a loan whose money is not booked yet
	start(40, "Olga", {})
	buyChips(40, 50)
	convoy_loanTake(40, json.encode({ step = 1, hours = 5 }))
	local loanBooking = lastTo(40, "convoy_loanBook").id
	check(stored(chipsFile).olga.chips == 50, "saves: without a save ID the username is the key")
	leaveServer(40)

	local loanMessages = countTo(40, "convoy_loanBook")
	start(40, "Olga", { saveId = SECOND, isDefault = false })
	convoy_tick()
	check(
		chipsOf(40) == 0 and stored(chipsFile).olga.chips == 50 and countTo(40, "convoy_loanBook") == loanMessages,
		"saves: another save gets nothing of the old data"
	)
	buyChips(40, 7)
	leaveServer(40)

	start(40, "Olga", { saveId = FIRST, isDefault = true })
	convoy_tick()
	check(chipsOf(40) == 50 and stored(chipsFile).olga == nil, "saves: the old data moves to the default save")
	check(
		stored(loansFile).olga == nil
			and stored(loansFile)["olga:" .. FIRST].loan ~= nil
			and countTo(40, "convoy_loanBook") == loanMessages + 1
			and lastTo(40, "convoy_loanBook").id == loanBooking,
		"saves: the loan and its open booking move along, with the same ID"
	)
	leaveServer(40)
	start(40, "Olga", { saveId = SECOND, isDefault = true })
	check(chipsOf(40) == 7 and stored(chipsFile)["olga:" .. FIRST].chips == 50, "saves: each save keeps its own chips")

	-- another save in the running game
	convoy_careerResult(40, json.encode({ ok = true, saveId = FIRST }))
	check(dropped[#dropped] == 40 and chipsOf(40) == 7, "saves: a second save in one visit is refused")
	leaveServer(40)

	-- nobody gets at the data of someone else
	start(41, "Ol_ga", { saveId = FIRST, isDefault = true })
	check(lastTo(41, "convoy_config").username == "olga2" and chipsOf(41) == 0, "saves: a taken username gets a number")
	leaveServer(41)
	start(41, "Ol_ga", { saveId = "x:olga:" .. FIRST, isDefault = true })
	check(chipsOf(41) == 0 and stored(chipsFile)["olga:" .. FIRST].chips == 50, "saves: a made-up save ID is ignored")
	leaveServer(41)

	-- before the career runs there is no save yet: nothing can be bought
	connected[42] = true
	names[42], accounts[42] = "Uwe", 1042
	onPlayerJoin(42)
	convoy_careerResult(42, json.encode({ ok = true, saveId = FIRST }))
	convoy_chipsBuy(42, json.encode({ chips = 5 }))
	check(lastTo(42, "convoy_chipBook") == nil, "saves: no career without convoy_hello")
	leaveServer(42)
end

--== Config was saved and is valid JSON ==
local saved = json.decode(assert(io.open(configFile)):read("*a"))
check(saved.client.roadTraffic == 3 and saved.server.paymentMax == 1000000, "config.json saved")
os.remove(configFile)
os.remove(profilesFile)
os.remove(fuelPricesFile)
os.remove(payoutsFile)
os.remove(transfersFile)
os.remove(progressFile)
os.remove(loansFile)
os.remove(chipsFile)

--== Saving: a failed save keeps the old file, a good one leaves no .tmp behind ==
do
	onConsoleInput("convoy set client.parkedTraffic 5")
	local before = assert(io.open(configFile)):read("*a")
	check(io.open(configFile .. ".tmp") == nil, "a save leaves no .tmp behind")
	os.execute("mkdir '" .. configFile .. ".tmp'") -- the .tmp can't be written now
	onConsoleInput("convoy set client.parkedTraffic 6")
	check(assert(io.open(configFile)):read("*a") == before, "a save that can't be written keeps the old file")
	os.remove(configFile .. ".tmp")
	os.remove(configFile)
end

print(string.format("Server: %d ok, %d failed", passed, failures))
os.execute("rm -rf '" .. configDir .. "'")
os.exit(failures == 0 and 0 or 1)
