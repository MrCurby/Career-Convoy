-- Career-Convoy :: licenses: the license office and the licenses you own
--
--   licenses  the license office: a career marker (map, big map); its card opens the license shop
-- (gameplay_rawPois), so it looks and works like the career's own spots: a dot and ring on the
-- ground with a floating icon, an entry on the big map and the minimap, and the game's card with
-- a "Buy licenses" button when you walk in. The button opens the license shop, a dialog of the
-- Career-Convoy menu window (shown by welcome.lua).
-- The server keeps the licenses, their prices and who owns which; to buy one, it asks this client
-- to debit the price (again until it answers). Each purchase is booked once (money.book: the ids go
-- into the career save), so it never costs twice.
-- has(id): whether you own a license. get(id): its entry from the server. byJobType(): the
-- licenses jobs need, for the Jobs app (a job type with a license you don't own is greyed out
-- there; the server refuses its jobs). The Dealer License: see garage.lua.
-- uiRoute(): the route to the license office.
--
-- Messages: the server's licenses.lua.

local licenses = {}

local util, money

-- the license office per map
local OFFICES = {
	west_coast_usa = { x = -500.092, y = 566.508, z = 93.279 },
}
local POI = "careerConvoyLicenseOffice" -- id and type of the point of interest
local ICON = "poi_entrance_round" -- marker and big map pin (the game's icon atlas)
local LIST_ICON = "doorIn" -- big map list (the UI's icon font, other names than the atlas)
local NAME = "License Office"
local SHOP = "licenses" -- the dialog's kind

local list = nil -- the shop from the server (convoy_licenses), nil until it arrived

local function welcome()
	return util.extension("careerConvoy_welcome")
end

--- A license from the server ({id, name, price, jobType, owned, buying}), or nil until it sent them.
function licenses.get(id)
	for _, license in ipairs(list or {}) do
		if license.id == id then
			return license
		end
	end
	return nil
end

--- Whether you own a license (id, e.g. "towing").
function licenses.has(id)
	local license = licenses.get(id)
	return license ~= nil and license.owned == true
end

--- The licenses jobs need, by job type: {[jobType] = {name, owned}}; empty until the server sent them.
function licenses.byJobType()
	local out = {}
	for _, license in ipairs(list or {}) do
		if type(license.jobType) == "string" then
			out[license.jobType] = { name = license.name, owned = license.owned == true }
		end
	end
	return out
end

--- From the Jobs app: the route to the license office of this map.
function licenses.uiRoute()
	local level = type(getCurrentLevelIdentifier) == "function" and getCurrentLevelIdentifier() or nil
	local office = level and OFFICES[level]
	if office then
		util.setRoute("licenses", office)
	end
end

--== The shop ======================================================================

--- The shop as a dialog of the menu window.
function licenses.shopDialog()
	local items = {}
	local cash = util.money()
	for _, license in ipairs(list or {}) do
		local item = { head = license.name }
		if license.owned then
			item.text, item.owned = "Owned", true
		elseif license.buying then
			item.text = "Buying…"
		else
			item.text, item.buy = util.dollars(license.price), license.id
			item.disabled = cash ~= nil and cash < license.price
		end
		table.insert(items, item)
	end
	return {
		kind = SHOP,
		title = NAME,
		intro = list == nil and "Loading…" or nil,
		items = items,
		buttons = { { label = "Close", action = "ok", primary = true } },
	}
end

local function showShop()
	local welcomeApp = welcome()
	if welcomeApp then
		welcomeApp.open(licenses.shopDialog())
	end
end

function licenses.openShop()
	util.send("convoy_licensesRequest", {})
	showShop()
end

--- From the window: "Buy" next to a license.
function licenses.uiBuy(id)
	if type(id) == "string" then
		util.send("convoy_licenseBuy", { license = id })
	end
end

local function receiveLicenses(data)
	local message = util.decode(data)
	if not message or type(message.list) ~= "table" then
		return
	end
	list = message.list
	local jobs = util.extension("careerConvoy_jobs")
	if jobs then
		jobs.refreshApp()
	end
	local garage = util.extension("careerConvoy_garage")
	if garage then
		garage.push()
	end
	local welcomeApp = welcome()
	if welcomeApp and welcomeApp.isOpen(SHOP) then
		showShop()
	end
	if type(message.message) == "string" then
		util.toast("warning", message.message)
	end
end

-- The server asks to pay for a license: booked once per id (money.book), refused without enough money.
local function receiveCharge(data)
	local message = util.decode(data)
	local price = message and tonumber(message.price)
	if not message or type(message.id) ~= "string" then
		return
	end
	if not price or price < 0 or price ~= math.floor(price) then
		util.send("convoy_licenseChargeResult", { id = message.id, ok = false, reason = "Invalid price." })
		return
	end
	local label = type(message.name) == "string" and message.name:sub(1, 64) or "License"
	local ok, reason = money.book("license", message.id, -price, label, true)
	if ok == nil then
		return -- career not running: no answer, the server sends it again
	end
	util.send(
		"convoy_licenseChargeResult",
		{ id = message.id, ok = ok, reason = reason and "Not enough money." or nil }
	)
end

--== The marker ====================================================================

-- The game caches its points of interest; clearing makes it ask again (shows or hides ours).
local function refreshPois()
	local pois = rawget(_G, "gameplay_rawPois")
	if pois and type(pois.clear) == "function" then
		pois.clear()
	end
end

-- The game collects the points of interest of a map (markers, big map, minimap).
function licenses.onGetRawPoiListForLevel(level, elements)
	local office = OFFICES[level]
	if not office or not util.isMP() or not util.careerActive() then
		return
	end
	local position = vec3(office.x, office.y, office.z)
	table.insert(elements, {
		id = POI,
		clusterType = "missionMarker",
		data = { type = POI, id = POI, date = 0 },
		markerInfo = {
			missionMarker = { pos = position, rot = quat(0, 0, 0, 1), icon = ICON },
			bigmapMarker = {
				pos = position,
				icon = ICON,
				cardIcon = LIST_ICON,
				name = NAME,
				description = "Buy licenses here.",
				previews = {},
			},
		},
	})
end

-- You stand in the marker: the game's card with a button.
function licenses.onActivityAcceptGatherData(elemData, activityData)
	for _, element in ipairs(elemData) do
		if element.type == POI then
			table.insert(activityData, {
				icon = ICON,
				heading = NAME,
				preheadings = { "Licenses" },
				sorting = { type = POI, id = POI },
				buttonLabel = "Buy licenses",
				buttonFun = licenses.openShop,
			})
		end
	end
end

--== Hooks =====================================================================

function licenses.onCareerActive()
	refreshPois()
end

function licenses.onBeamMPServerLeave()
	list = nil
	refreshPois()
end

function licenses.onExtensionLoaded()
	util = extensions.careerConvoy_util
	money = extensions.careerConvoy_money
	util.on("convoy_licenses", receiveLicenses)
	util.on("convoy_licenseCharge", receiveCharge)
end

licenses.onInit = function()
	setExtensionUnloadMode(licenses, "manual")
end

return licenses
