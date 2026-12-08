-- Career-Convoy :: node grabber in the career (client.allowNodeGrabber)
--
-- The career only allows the node grabber while walking. In a vehicle or in the free camera it
-- blocks it (career.lua, updateNodegrabberBlocking: input filter group
-- 'careerNodeGrabberActions'). With client.allowNodeGrabber = true this extension lifts exactly
-- that block again, right after the career sets it.
--
-- How: every change of the input filter fires the hook onActionFilterUpdated. The filter is
-- rebuilt from all groups that are still blocked (core/input/actionFilter.lua, updateFilters),
-- so lifting only the career's group keeps every other block in place – e.g. the vehicle
-- certification test (career/modules/vehiclePerformance.lua) still blocks the node grabber.
--
-- Switching it off again (or leaving the server) restores the career's own rule: blocked
-- unless walking.
--
-- Grabbing another vehicle from inside one: the game switches to the free camera
-- (server/commands.lua, onNodegrabStart -> setFreeCamera()) and passes no player on to
-- core_camera.resetCamera. In BeamNG.drive 0.40 that ends in be:getPlayerVehicleID(nil), a "Fatal Lua Error".
-- The career never gets there (it blocks the grabber in a vehicle), so this extension, which lifts
-- that block, gives resetCamera player 0 (you) when none is given.
--
-- Strength: the career's grab force is limited inside the engine (C++), not in Lua. Tested with
-- Career-Convoy 0.8.10: passing up to 10x the strength to be.nodeGrabber:setStrength changed nothing, and the
-- single-player career is just as weak. So this extension only lifts the block, it can't make
-- the grabber stronger.

local nodeGrabber = {}

local util

local CAREER_GROUP = "careerNodeGrabberActions"
local GRAB_ACTION = "nodegrabberGrab"

local busy = false -- we change the filter ourselves: ignore the hook it fires
local lifted = false -- we lifted the career's block at least once
local left = false -- left the server: stay out until the next career start

local function filter()
	local actionFilter = extensions.core_input_actionFilter
	if
		type(actionFilter) == "table"
		and type(actionFilter.addAction) == "function"
		and type(actionFilter.isActionBlocked) == "function"
	then
		return actionFilter
	end
	return nil
end

local function allowed()
	local config = util and util.config()
	return config ~= nil and config.allowNodeGrabber == true
end

-- the career's own rule (career.lua): blocked in a vehicle or in the free camera
local function careerWouldBlock()
	local freeCam = core_camera
		and type(core_camera.getActiveGlobalCameraName) == "function"
		and core_camera.getActiveGlobalCameraName()
	local walking = gameplay_walk and type(gameplay_walk.isWalking) == "function" and gameplay_walk.isWalking()
	return freeCam ~= nil or not walking
end

local function setCareerBlock(blocked)
	local actionFilter = filter()
	if not actionFilter then
		return
	end
	busy = true
	local ok, errorMessage = pcall(actionFilter.addAction, 0, CAREER_GROUP, blocked)
	busy = false
	if not ok then
		util.log("E", "nodeGrabber", "could not change the input filter: " .. tostring(errorMessage))
	end
end

-- core_camera.resetCamera with player 0 (you) when the caller gives none (see the top)
local function makeResetCamera(original)
	return function(player, ...)
		return original(player or 0, ...)
	end
end

--- Lifts the career's block if the server allows the node grabber.
function nodeGrabber.update()
	if left or not util.isMP() or not allowed() or not util.careerActive() then
		return
	end
	util.replace(core_camera, "resetCamera", makeResetCamera)
	local actionFilter = filter()
	if not actionFilter or not actionFilter.isActionBlocked(GRAB_ACTION) then
		return
	end
	setCareerBlock(false)
	if not lifted then
		lifted = true
		util.log("I", "nodeGrabber", "node grabber allowed in the career (server setting allowNodeGrabber)")
	end
end

--- Puts the career's own rule back (setting switched off, leaving the server).
local function restore()
	if not lifted then
		return
	end
	lifted = false
	if util.careerActive() and careerWouldBlock() then
		setCareerBlock(true)
	end
end

--== Hooks =====================================================================

function nodeGrabber.onActionFilterUpdated()
	if busy then
		return
	end
	nodeGrabber.update()
end

-- new settings from the server (called by join.lua)
function nodeGrabber.onConfigChanged()
	if allowed() then
		nodeGrabber.update()
	else
		restore()
	end
end

function nodeGrabber.onCareerActive(active)
	if active then
		left = false
		nodeGrabber.update()
	end
end

-- Leaving: other extensions still change the input filter while they clean up (e.g. join.lua
-- lifts its console block), which fires onActionFilterUpdated – `left` keeps us out of that.
function nodeGrabber.onBeamMPServerLeave()
	left = true
	restore()
end

function nodeGrabber.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

nodeGrabber.onInit = function()
	setExtensionUnloadMode(nodeGrabber, "manual")
end

return nodeGrabber
