-- Career-Convoy :: slots: the casino's slot machines (client side)
--
-- The game is an HTML page (ui/careerConvoy/casino/slots/), opened by casinoGames.lua when you
-- stand in front of a slot machine (casinoRoom.lua). The server spins and pays (its slots.lua);
-- the machine it sends goes to the page (casinoGames.receive), and this file sends the bet of a
-- spin to the server.
-- open(): step up to a machine; uiBet (a spin), uiClose: what the page asks for (via the menu window).
--
-- Messages: the server's slots.lua.

local slots = {}

local util

local GAME = "slots" -- the page's folder and this extension's name after careerConvoy_

local function games()
	return util.extension("careerConvoy_casinoGames")
end

--- Step up to a machine: the page opens and asks the server for the machine.
function slots.open()
	util.send("convoy_slotsOpen", {})
	games().open(GAME)
end

--- From the page: spin with this bet.
function slots.uiBet(count)
	count = tonumber(count)
	if count and count >= 1 and count == math.floor(count) then
		util.send("convoy_slotsSpin", { chips = count })
	end
end

--- From the page: step away.
function slots.uiClose()
	games().close(GAME)
end

--== Hooks =====================================================================

function slots.onExtensionLoaded()
	util = extensions.careerConvoy_util
	util.on("convoy_slots", function(data)
		games().receive(GAME, data)
	end)
end

slots.onInit = function()
	setExtensionUnloadMode(slots, "manual")
end

return slots
