-- Career-Convoy :: speedLimit: the speed limit of the road you drive on, shown as a sign
--
-- The limit comes from the game's road network: the road nearest to you (map.findClosestRoad) and
-- the speedLimit of its link (m/s). Off the road (farther than ROAD_MARGIN m beyond its edge) or on
-- a road without one there is no limit. Taxi jobs use it too (limitAt, TOLERANCE: speeding).
--
-- The sign is the UI app ui/modules/apps/CareerConvoy-SpeedLimit/ (cleanup.lua adds it to the
-- career layout once, bottom right). Every CHECK_EVERY s while you drive a vehicle (not on foot)
-- this sends it guihook CareerConvoySpeedLimit {kmh, mph, unit, over, taxi}, only when something changed:
--   kmh    the limit in km/h, rounded to 5 (nil: no sign)
--   mph    the limit in mph, rounded to 5
--   unit   "km/h" or "mph", by the game's setting for units (uiUnitLength: metric / imperial); the
--          player can pick the unit in the phone's Settings instead (the window chooses)
--   over   you drive faster than the limit x TOLERANCE (the sign warns; on a taxi ride the
--          passengers complain, then it costs pay)
--   taxi   your job is a taxi ride (the player can show the sign only then: phone, Settings)
-- Whether the sign shows at all is the player's choice (phone, Settings: off, taxi rides, always)
-- and is kept by the window.

local speedLimit = {}

local util

local CHECK_EVERY = 0.25 -- s between two looks at the road
local ROAD_MARGIN = 3 -- m beyond a road's edge that still count as on it
local MS_TO = { ["km/h"] = 3.6, mph = 2.23694 } -- m/s in each unit

speedLimit.TOLERANCE = 1.1 -- faster than the limit x this is speeding

local since = 0
local shown = nil -- what the sign shows: "kmh|mph|unit|over|taxi"

--- The speed limit (m/s) of the road at p ({x, y, z}), or nil (off the road, or a road without one).
function speedLimit.limitAt(position)
	local ok, limit = pcall(function()
		local firstNodeName, secondNodeName, distance = map.findClosestRoad(vec3(position.x, position.y, position.z))
		local nodes = firstNodeName and secondNodeName and map.getMap().nodes
		local firstNode, secondNode = nodes and nodes[firstNodeName], nodes and nodes[secondNodeName]
		if
			not (firstNode and secondNode)
			or (tonumber(distance) or math.huge) > (tonumber(firstNode.radius) or 0) + ROAD_MARGIN
		then
			return nil
		end
		local link = (firstNode.links or {})[secondNodeName] or (secondNode.links or {})[firstNodeName]
		return type(link) == "table" and tonumber(link.speedLimit) or nil
	end)
	return ok and limit and limit > 0 and limit or nil
end

--- The unit of the game's speedometer: "mph" with imperial units, else "km/h".
function speedLimit.unit()
	local ok, length = pcall(function()
		return settings.getValue("uiUnitLength")
	end)
	return ok and length == "imperial" and "mph" or "km/h"
end

-- The sign now: {kmh, mph, unit, over, taxi}, or {} (no sign: on foot, off the road, no limit known).
local function signNow()
	local vehicle = type(getPlayerVehicle) == "function" and getPlayerVehicle(0) or nil
	if not vehicle or util.modelOf(vehicle) == "unicycle" or not util.careerActive() then
		return {}
	end
	local position = util.plainVector(vehicle:getPosition())
	local limit = position and speedLimit.limitAt(position)
	if not limit then
		return {}
	end
	local unit = speedLimit.unit()
	local velocity = type(vehicle.getVelocity) == "function" and util.plainVector(vehicle:getVelocity())
	local speed = velocity and math.sqrt(velocity.x * velocity.x + velocity.y * velocity.y + velocity.z * velocity.z)
		or 0
	local jobs = util.extension("careerConvoy_jobs")
	local job = jobs and type(jobs.getActive) == "function" and jobs.getActive() or nil
	return {
		kmh = math.floor(limit * MS_TO["km/h"] / 5 + 0.5) * 5,
		mph = math.floor(limit * MS_TO.mph / 5 + 0.5) * 5,
		unit = unit,
		over = speed > limit * speedLimit.TOLERANCE,
		taxi = type(job) == "table" and type(job.type) == "table" and job.type.id == "taxi" and not job.paidAt,
	}
end

--== Hooks =====================================================================

function speedLimit.onUpdate(dtReal)
	since = since + (tonumber(dtReal) or 0)
	if since < CHECK_EVERY or not util.isMP() then
		return
	end
	since = 0
	local ok, sign = pcall(signNow)
	if not ok then
		sign = {}
	end
	local key = tostring(sign.kmh)
		.. "|"
		.. tostring(sign.mph)
		.. "|"
		.. tostring(sign.unit)
		.. "|"
		.. tostring(sign.over)
		.. "|"
		.. tostring(sign.taxi)
	if key ~= shown and guihooks and type(guihooks.trigger) == "function" then
		shown = key
		guihooks.trigger("CareerConvoySpeedLimit", sign)
	end
end

--- The window asks for the sign when it opens.
function speedLimit.uiRequest()
	shown = nil
end

function speedLimit.onBeamMPServerLeave()
	shown = nil
	if guihooks and type(guihooks.trigger) == "function" then
		guihooks.trigger("CareerConvoySpeedLimit", {})
	end
end

function speedLimit.onExtensionLoaded()
	util = extensions.careerConvoy_util
end

speedLimit.onInit = function()
	setExtensionUnloadMode(speedLimit, "manual")
end

return speedLimit
