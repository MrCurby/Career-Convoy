-- Career-Convoy :: the Bank app on the phone (client)
--
-- Your money in one place:
--   balance  the career's money
--   history  the career's own money history (career_modules_playerAttributes, kept in the save):
--            every change of money – jobs, payments, fuel, repairs, cars, loans
--   send     money to another player: the same as /pay (the server's money.lua; the receiver
--            accepts on their phone)
--   loan     borrow and pay back (loans.lua, the server's loans.lua)
-- The state goes to the phone window as "CareerConvoyBank" while the app is open: every second
-- (the next rate counts down) and at once when the money changes. The history is read again only
-- when the money changed.

local bank = {}

local util

local HISTORY_MAX = 60 -- rows of the money history, the newest
local PUSH_EVERY = 1 -- s between updates while the app is open

local appOpen = false
local sincePush = 0
local history = nil -- the rows for the app, nil: read again

-- A label of the money history in the player's language: a text key, a key with values
-- ({txt, context}) or a text.
local function labelText(label)
	if type(label) == "table" then
		local locales = rawget(_G, "core_locales")
		if locales and type(locales.translateWithOrWithoutContext) == "function" then
			local ok, text = pcall(locales.translateWithOrWithoutContext, label)
			if ok and type(text) == "string" then
				return text
			end
		end
		return util.translate(label.txt) or tostring(label.txt or "?")
	end
	return util.translate(label) or tostring(label or "?")
end

-- The newest changes of money: [{label, amount, time (os.time)}].
local function readHistory()
	local attributes = rawget(_G, "career_modules_playerAttributes")
	if not attributes or type(attributes.getFinancialHistory) ~= "function" then
		return {}
	end
	local ok, rows = pcall(attributes.getFinancialHistory, HISTORY_MAX)
	if not ok or type(rows) ~= "table" then
		return {}
	end
	local list = {}
	for _, row in ipairs(rows) do
		local reward = type(row.rewards) == "table" and row.rewards[1]
		local amount = type(reward) == "table" and tonumber(reward.rewardAmount)
		if amount and amount ~= 0 then
			table.insert(list, { label = labelText(row.reason), amount = amount, time = tonumber(row.time) or 0 })
		end
	end
	return list
end

-- The players you can send money to: everyone else whose career runs.
local function receivers()
	local players = util.extension("careerConvoy_players")
	local ok, state = pcall(players and players.state)
	local names = {}
	if ok and type(state) == "table" then
		for _, player in ipairs(state.list or {}) do
			if not player.me and player.status ~= "loading" then
				table.insert(names, player.name)
			end
		end
	end
	return names
end

--- The state for the Bank app: {balance, history, players, canSend, loan (loans.state, nil until
--- the server sent it)}.
function bank.state()
	if not history then
		history = readHistory()
	end
	local config = util.config()
	local loans = util.extension("careerConvoy_loans")
	return {
		balance = util.money(),
		history = history,
		players = receivers(),
		canSend = not (config and type(config.ui) == "table" and config.ui.allowPayments == false),
		loan = loans and loans.state() or nil,
	}
end

--- Sends the state to the phone window, if the app is open.
function bank.push()
	sincePush = 0
	if appOpen and guihooks and type(guihooks.trigger) == "function" then
		guihooks.trigger("CareerConvoyBank", bank.state())
	end
end

local function setAppOpen(on)
	appOpen = on == true
	if appOpen then
		history = nil
		local loans = util.extension("careerConvoy_loans")
		if loans then
			loans.request()
		end
		bank.push()
	end
end

--- From the app: "Send" – `amount` dollars to the player `name` (the server checks it).
function bank.uiSend(name, amount)
	amount = tonumber(amount)
	if type(name) == "string" and amount and amount >= 1 and amount == math.floor(amount) then
		util.send("convoy_paySend", { to = name, amount = amount })
	end
end

--== Hooks =====================================================================

function bank.onUpdate(dtReal)
	if not appOpen then
		return
	end
	sincePush = sincePush + (tonumber(dtReal) or 0)
	if sincePush >= PUSH_EVERY then
		pcall(bank.push)
	end
end

-- The money changed (the game's hook): the history is read again.
function bank.onPlayerAttributesChanged(change)
	if type(change) == "table" and change.money then
		history = nil
		bank.push()
	end
end

-- Another career save: its own history.
function bank.onSetProfile()
	history = nil
end

function bank.onCareerActive(active)
	if active and util.isMP() then
		util.registerPhoneApp({
			id = "bank",
			title = "Bank",
			icon = "bank",
			color = "#7a4fd0",
			order = 25,
			onOpen = function()
				setAppOpen(true)
			end,
			onClose = function()
				setAppOpen(false)
			end,
		})
	end
end

function bank.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

bank.onInit = function()
	setExtensionUnloadMode(bank, "manual")
end

return bank
