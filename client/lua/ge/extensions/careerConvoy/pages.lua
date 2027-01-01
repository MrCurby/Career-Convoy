-- Career-Convoy :: pages: HTML pages over the screen, for any feature that needs a big window
--
-- A page is a folder in ui/careerConvoy/ with an index.html ("casino/slots"). The Career-Convoy menu
-- window shows it in a frame over the screen and passes messages both ways (guihook
-- CareerConvoyPage: {path, message, large}, nothing: closed). One page at a time; the minimap is
-- hidden meanwhile.
-- Whoever needs a page (casinoGames.lua: the casino's games) opens it:
--   open(path, page)  page = {
--       message()          what the page gets, a table (nil: nothing yet); asked again on refresh
--       onCall(name, ...)  the page asks for something (page.call in page.js): numbers, switches
--                          and short texts
--       onClose()          optional: the page was closed by the player (the cross) or by another page
--                          that opened; not after close()
--       keepControls       optional, true: the player can still walk and drive meanwhile (default: the
--                          game's action filter blocks that, as its own menus do)
--       large              optional, true: the page takes nearly the whole screen }
--   refresh(path)     the page gets message() again, if it is the open one
--   close(path)       closes it, if it is the open one
--   isOpen(path)
-- uiCall, uiRequest: what the menu window asks. The page's side: ui/careerConvoy/page.js, its look:
-- page.css there.

local pages = {}

local util

-- what is blocked while a page is open: walking (its own keys), getting in or out, driving
local BLOCKED_GROUP = "careerConvoyPage"
local BLOCKED_ACTIONS = {
	"walkUp", "walkDown", "walkLeft", "walkRight", "walkUpDown", "walkLeftRight",
	"sprintHold", "crouchToggle", "jump", "toggleWalkingMode",
	"accelerate", "brake", "accelerate_brake", "steer_left", "steer_right", "steering",
}

local openPath, openPage = nil, nil -- the page that is open
local controlsBlocked = false

-- Blocks or frees walking and driving (only when that changes: every refresh comes through here).
local function blockControls(blocked)
	local filter = core_input_actionFilter
	if blocked == controlsBlocked or not filter then
		return
	end
	controlsBlocked = blocked
	filter.setGroup(BLOCKED_GROUP, BLOCKED_ACTIONS)
	filter.addAction(0, BLOCKED_GROUP, blocked)
end

local function trigger()
	if not (guihooks and type(guihooks.trigger) == "function") then
		return
	end
	blockControls(openPage ~= nil and not openPage.keepControls)
	util.showMinimap(openPage == nil)
	if not openPage then
		guihooks.trigger("CareerConvoyPage", nil)
		return
	end
	guihooks.trigger("CareerConvoyPage", {
		path = openPath,
		message = openPage.message(),
		large = openPage.large == true,
	})
end

-- The open page goes; its owner hears of it.
local function dismiss()
	local page = openPage
	openPath, openPage = nil, nil
	if page and page.onClose then
		page.onClose()
	end
end

--- Opens the page at `path` (see the top of this file); another page that is open closes.
function pages.open(path, page)
	if openPath ~= path then
		dismiss()
	end
	openPath, openPage = path, page
	trigger()
end

--- The page at `path` gets its message again, if it is open.
function pages.refresh(path)
	if openPath == path then
		trigger()
	end
end

--- Closes the page at `path`, if it is open.
function pages.close(path)
	if openPath == path then
		openPath, openPage = nil, nil
		trigger()
	end
end

function pages.isOpen(path)
	return openPath == path
end

--- From the menu window: the page at `path` calls `name` with up to three values.
function pages.uiCall(path, name, first, second, third)
	if openPath ~= path then
		return
	end
	if name == "close" then
		dismiss()
		trigger()
		return
	end
	local function decoded(value)
		return type(value) == "string" and util.decodedText(value) or value
	end
	openPage.onCall(name, decoded(first), decoded(second), decoded(third))
end

--- From the menu window (it was rebuilt): show the open page again.
function pages.uiRequest()
	if openPage then
		trigger()
	end
end

--== Hooks =====================================================================

function pages.onBeamMPServerLeave()
	if openPage then
		openPath, openPage = nil, nil
		trigger()
	end
end

function pages.onExtensionUnloaded()
	blockControls(false)
end

function pages.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

pages.onInit = function()
	setExtensionUnloadMode(pages, "manual")
end

return pages
