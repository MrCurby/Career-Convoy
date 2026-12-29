-- Career-Convoy :: choosing the save on join, before the career starts (client)
--
-- For now only a test: a dialog with one button shows whether players can see and click it before
-- the career runs. The list of saves comes next.
-- The dialog is part of the Career-Convoy menu, which is only in the career layout. BeamMP shows
-- its own layout until the career starts, so the career layout is switched on early; the career
-- start sets it again anyway.
-- Without a click the career starts after ANSWER_TIMEOUT, so nobody is stuck.

local saveChoice = {}

local util

local ANSWER_TIMEOUT = 60 -- s
local DIALOG = "saveChoice"

local open = nil -- {since, onChosen}: the dialog waits for a click

local function finish(reason)
	local choice = open
	if not choice then
		return
	end
	open = nil
	util.log("I", "saveChoice", string.format("%s after %.1f s", reason, os.clockhp() - choice.since))
	choice.onChosen()
end

--- Shows the dialog and calls onChosen() once it is answered. Returns false if it can't be shown.
function saveChoice.ask(onChosen)
	local welcome = util.extension("careerConvoy_welcome")
	if not welcome or not core_gamestate or type(core_gamestate.setGameState) ~= "function" then
		return false
	end
	core_gamestate.setGameState(nil, "career")
	open = { since = os.clockhp(), onChosen = onChosen }
	welcome.open({
		kind = DIALOG,
		title = "Choose your save",
		intro = "Ready to play?",
		items = {},
		buttons = { { label = "Start", action = "start", primary = true } },
	}, function()
		finish("button pressed")
	end)
	util.log("I", "saveChoice", "dialog opened before the career start")
	return true
end

--== Hooks =====================================================================

function saveChoice.onUpdate()
	if open and os.clockhp() - open.since > ANSWER_TIMEOUT then
		local welcome = util.extension("careerConvoy_welcome")
		if welcome then
			welcome.close(DIALOG)
		end
		finish("no answer")
	end
end

function saveChoice.onBeamMPServerLeave()
	open = nil
end

function saveChoice.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

saveChoice.onInit = function()
	setExtensionUnloadMode(saveChoice, "manual")
end

return saveChoice
