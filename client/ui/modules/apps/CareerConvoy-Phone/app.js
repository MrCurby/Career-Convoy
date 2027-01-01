// Career-Convoy Phone: a tab at the right screen edge (key F4) that takes the phone out.
// The phone shows the server time, the number of players, the connection and the apps that
// Career-Convoy extensions registered (lua/ge/extensions/careerConvoy/phone.lua). Built-in app
// screens: Jobs (jobs.lua with its job types: towJobs.lua, taxiJobs.lua), Tow (rope and winch, tow.lua), Straps (ratchet straps,
// straps.lua), Fuel (gas station prices, fuel.lua), Bank (balance, money history, sending money and
// loans: bank.lua, loans.lua), Garage (your cars, spaces, the Dealer and Import Licenses: garage.lua), Apps (install and
// remove apps, kept by phone.lua)
// and Settings (wallpaper, app icons, the speed limit sign and whether the welcome dialog shows at
// start, kept on this PC).
// The home screen has, below the clock, how long until day or night (with a bar for the part
// of it that is over), and the app icons.
//
// Data: guihook "CareerConvoyPhone" {enabled, apps} from phone.lua, "CareerConvoyState" (time,
// players, connection, fuel prices) from menu.lua every second, "CareerConvoyTow" from tow.lua,
// "CareerConvoyStraps" from straps.lua, "CareerConvoyBank" from bank.lua and "CareerConvoyGarage" from
// garage.lua while their app is open,
// "CareerConvoyJobs" (jobs and your job) from jobs.lua, "CareerConvoyPhoneToggle" from the key, "CareerConvoyPhoneAway" (a game menu
// is open: the phone goes away, the key does not take it out there), "CareerConvoyPhoneCall" (a
// call rings, phone.lua ring: the phone comes out and shows it until it is answered).
// menu.lua only sends "CareerConvoyState" while someone looks: the phone reports "phone" (out)
// and "fuel" (Fuel app open) with careerConvoy_menu.uiVisible on every change and every 2 s.
// Opening the phone collapses the menu and the other way round (window event
// "careerConvoyPanelOpen").
//
// Files: app.json registers the BeamNG UI app; phone.html is the template (the phone's shell),
// apps/<name>.html the screens of the built-in apps, shared/ the parts they share (segment-select.html:
// a row of buttons to pick one, directive convoyPhoneSegmentSelect below; remote.html: the rope remote),
// app.css the styles. phone.html must have exactly one root element (replace: true below), with
// nothing before it. The other directives below: convoyPhoneIcon (an icon by its name) and
// convoyPhoneSymbol (an icon or a letter, by a name from Lua).
//
// Note: only var/function at the top level – the game evaluates app.js again in the same
// scope when the apps are reloaded.

var careerConvoyPhoneApp = angular.module('beamng.apps');

careerConvoyPhoneApp.directive('careerConvoyPhone', [function () {
	return {
		templateUrl: '/ui/modules/apps/CareerConvoy-Phone/phone.html',
		replace: true,
		restrict: 'EA',
		scope: true
	};
}]);

// An icon of ui/careerConvoy/icons.svg (loaded into the page by phone.html), by its name:
// <convoy-phone-icon name="car"></convoy-phone-icon>, or a name from Lua: <convoy-phone-icon name="{{ app.icon }}"></convoy-phone-icon>.
// Its size comes from app.css (.convoy-phone-icon and the place it is in); it is drawn in the text color.
careerConvoyPhoneApp.directive('convoyPhoneIcon', [function () {
	return {
		restrict: 'E',
		replace: true,
		template: function (element, attrs) {
			var name = attrs.name || '';
			var href = name.indexOf('{{') >= 0 ? 'ng-attr-href="#convoy-icon-' + name + '"' : 'href="#convoy-icon-' + name + '"';
			return '<svg class="convoy-phone-icon" aria-hidden="true"><use ' + href + '/></svg>';
		}
	};
}]);

// Whether ui/careerConvoy/icons.svg has an icon of this name. Looked up once per name, as soon as
// icons.svg is on the page (before that a name is not kept: the icon may still come).
var careerConvoyPhoneIconFoundByName = {};
function careerConvoyPhoneHasIcon(name) {
	if (typeof name !== 'string' || name === '') return false;
	if (careerConvoyPhoneIconFoundByName.hasOwnProperty(name)) return careerConvoyPhoneIconFoundByName[name];
	var found = !!document.getElementById('convoy-icon-' + name);
	if (found || document.querySelector('svg.convoy-icons')) careerConvoyPhoneIconFoundByName[name] = found;
	return found;
}

// An icon or a short text, by a name from Lua: <convoy-phone-symbol name="{{ app.icon }}"></convoy-phone-symbol>
// shows the icon of that name if icons.svg has it, else the name as text (an app that registered a
// letter, e.g. "T"). The icon is sized like <convoy-phone-icon> (it gets the same class); the text
// takes the font of the place it is in. It is drawn again when the name changes and when icons.svg
// has loaded ("convoyPhoneIconsLoaded", sent by the phone).
careerConvoyPhoneApp.directive('convoyPhoneSymbol', [function () {
	var SVG_NAMESPACE = 'http://www.w3.org/2000/svg';
	return {
		restrict: 'E',
		link: function (scope, element, attrs) {
			function render() {
				var name = attrs.name || '';
				element.empty();
				if (!careerConvoyPhoneHasIcon(name)) {
					element.text(name);
					return;
				}
				var icon = document.createElementNS(SVG_NAMESPACE, 'svg');
				icon.setAttribute('class', 'convoy-phone-icon');
				icon.setAttribute('aria-hidden', 'true');
				var use = document.createElementNS(SVG_NAMESPACE, 'use');
				use.setAttribute('href', '#convoy-icon-' + name);
				icon.appendChild(use);
				element.append(icon);
			}
			attrs.$observe('name', render);
			scope.$on('convoyPhoneIconsLoaded', render);
		}
	};
}]);

// A button you hold (the remote's arrows): <button convoy-phone-hold="nudge(1,0,0)" convoy-phone-hold-end="nudgeStop()">.
// convoy-phone-hold runs when it is pressed with the mouse or with Enter / Space while it has the
// focus; convoy-phone-hold-end when it is let go, the mouse leaves it or it loses the focus.
careerConvoyPhoneApp.directive('convoyPhoneHold', ['$parse', function ($parse) {
	var HOLD_KEYS = {'Enter': true, ' ': true, 'Spacebar': true};
	return {
		restrict: 'A',
		link: function (scope, element, attrs) {
			var onPress = $parse(attrs.convoyPhoneHold), onRelease = $parse(attrs.convoyPhoneHoldEnd);
			var held = false;
			function press() {
				if (held) return;
				held = true;
				scope.$apply(function () { onPress(scope); });
			}
			function release() {
				if (!held) return;
				held = false;
				scope.$apply(function () { onRelease(scope); });
			}
			element.on('mousedown', press);
			element.on('mouseup mouseleave blur', release);
			element.on('keydown', function (event) {
				if (!HOLD_KEYS[event.key]) return;
				event.preventDefault();
				press();
			});
			element.on('keyup', function (event) {
				if (HOLD_KEYS[event.key]) release();
			});
			scope.$on('$destroy', release);
		}
	};
}]);

// The arrow keys in a row of choices (role="radiogroup", the buttons role="radio"): left picks the
// one before, right the one after (around the end), and the focus moves along. Only the chosen one
// can be reached with Tab (tabindex 0, the others -1), as in any radio group.
//   event    the keydown on the button with the focus
//   options  [{id}], the choices in the order of their buttons
//   index    the index of the button with the focus
//   choose   called with the id of the new choice
function careerConvoyPhoneArrowChoice(event, options, index, choose) {
	var step = {'ArrowLeft': -1, 'Left': -1, 'ArrowRight': 1, 'Right': 1}[event.key];
	if (!step || !options || !options.length) return;
	event.preventDefault();
	var next = (index + step + options.length) % options.length;
	choose(options[next].id);
	var buttons = event.currentTarget.parentNode.querySelectorAll('[role="radio"]');
	if (buttons[next]) buttons[next].focus();
}

// A row of buttons to pick one (Fuel: the order, Tow: the winch's strength); the chosen one is
// orange, the arrow keys pick the one before or after (careerConvoyPhoneArrowChoice).
// <convoy-phone-segment-select label="Strength %" options="list" selected="id" on-select="set(id)">
//   label      optional, a name in front of the buttons
//   options    [{id, name, icon?}] – keep it the same array between updates (a new array on every
//              call makes AngularJS check again and again until it gives up)
//   selected   the id of the chosen option
//   on-select  called with the id of the button that was clicked
careerConvoyPhoneApp.directive('convoyPhoneSegmentSelect', [function () {
	return {
		restrict: 'E',
		replace: true,
		templateUrl: '/ui/modules/apps/CareerConvoy-Phone/shared/segment-select.html',
		scope: {
			label: '@',
			options: '=',
			selected: '=',
			onSelect: '&'
		},
		link: function (scope) {
			// the button Tab reaches: the chosen one, or the first while none of them is chosen
			scope.focusable = function (option, index) {
				if (option.id === scope.selected) return true;
				return index === 0 && !(scope.options || []).some(function (other) { return other.id === scope.selected; });
			};
			scope.arrowKey = function (event, index) {
				careerConvoyPhoneArrowChoice(event, scope.options, index, function (id) { scope.onSelect({id: id}); });
			};
		}
	};
}]);

careerConvoyPhoneApp.controller('CareerConvoyPhone', ['$scope', '$element', '$timeout', function ($scope, $element, $timeout) {
	$scope.enabled = true;
	$scope.open = false;
	$scope.apps = [];
	$scope.homeApps = []; // the installed apps: the ones on the home screen
	$scope.currentApp = null;
	$scope.time = null;
	$scope.connected = false;

	// BeamNG may throw an app away without ending it (e.g. it rebuilds the UI a few times while
	// joining a server): its scope lives on and still gets every guihook, and its phone on <body>
	// stays: F4 opened two phones, and closing one left the other. So an app that is no
	// longer on the page ends itself ($destroy cleans up; looked at every second) and until then
	// ignores guihooks (onHook). It must not end itself during a guihook: that breaks Angular's
	// $broadcast, and the apps after it never get the message.
	function alive() {
		try {
			if (document.documentElement.contains($element[0])) return true;
		} catch (error) { return true; }
		return false;
	}
	var aliveTimer = setInterval(function () { if (!alive()) $scope.$destroy(); }, 1000);
	$scope.$on('$destroy', function () { clearInterval(aliveTimer); });
	function onHook(name, handler) {
		$scope.$on(name, function (event, data) { if (alive()) handler(event, data); });
	}

	// icons.svg is on the page: icons by a name from Lua (convoy-phone-symbol) can be drawn now
	$scope.$on('$includeContentLoaded', function (event, source) {
		if (String(source).indexOf('icons.svg') >= 0) $scope.$broadcast('convoyPhoneIconsLoaded');
	});

	function lua(command) {
		bngApi.engineLua('if careerConvoy_phone then careerConvoy_phone.' + command + ' end');
	}

	// attach the phone to <body> after linking (like the menu's dialog host), remove it on close
	var host = null;
	setTimeout(function () {
		try {
			host = $element[0].querySelector('.convoy-phone-host');
			if (host && !$scope.$$destroyed) document.body.appendChild(host);
			updatePhoneScale();
		} catch (error) {}
	}, 0);
	$scope.$on('$destroy', function () {
		if (host && host.parentNode) host.parentNode.removeChild(host);
	});

	// The phone gets smaller in a small window: with the space below it, it takes at most
	// PHONE_HEIGHT_SHARE of the window's height, so the game stays in view above it; never larger than
	// its size in app.css (--convoy-phone-height). Scaled from its bottom right corner (app.css).
	var PHONE_HEIGHT_SHARE = 0.75;
	function cssPixels(name) { return parseFloat(window.getComputedStyle($element[0]).getPropertyValue(name)) || 0; }
	function updatePhoneScale() {
		if (!host) return;
		var needed = cssPixels('--convoy-phone-height') + cssPixels('--convoy-phone-bottom');
		var scale = needed > 0 ? Math.min(1, window.innerHeight * PHONE_HEIGHT_SHARE / needed) : 1;
		host.style.setProperty('--convoy-phone-scale', String(scale));
	}
	window.addEventListener('resize', updatePhoneScale);
	$scope.$on('$destroy', function () { window.removeEventListener('resize', updatePhoneScale); });

	// Tells Lua what is visible: the phone, and the Fuel app on it (see menu.lua uiVisible).
	function reportView(view, visible) {
		bngApi.engineLua('if careerConvoy_menu then careerConvoy_menu.uiVisible("' + view + '", ' + (visible ? 'true' : 'false') + ') end');
	}
	function fuelOpen() { return $scope.open && !!$scope.currentApp && $scope.currentApp.id === 'fuel'; }
	function reportViews() {
		reportView('phone', $scope.open);
		reportView('fuel', fuelOpen());
	}
	var viewTimer = setInterval(function () { if ($scope.open) reportViews(); }, 2000);
	$scope.$on('$destroy', function () {
		clearInterval(viewTimer);
		reportView('phone', false);
		reportView('fuel', false);
	});

	function closeApp() {
		if ($scope.currentApp) lua('uiCloseApp(' + JSON.stringify(String($scope.currentApp.id)) + ')');
		$scope.currentApp = null;
		$scope.jobsType = null;
		$scope.bankPage = null;
		reportView('fuel', false);
	}
	function setOpen(value) {
		$scope.open = value;
		if (!value) closeApp();
		reportViews();
		if (value) {
			try { window.dispatchEvent(new CustomEvent("careerConvoyPanelOpen", {detail: "phone"})); } catch (error) {}
		}
	}
	$scope.toggle = function () { setOpen(!$scope.open); };
	function onOtherOpened(event) {
		if (event && event.detail !== "phone" && $scope.open) $scope.$evalAsync(function () { setOpen(false); });
	}
	window.addEventListener("careerConvoyPanelOpen", onOtherOpened);
	$scope.$on('$destroy', function () { window.removeEventListener("careerConvoyPanelOpen", onOtherOpened); });

	$scope.openApp = function (app) {
		closeApp();
		$scope.currentApp = app;
		lua('uiOpenApp(' + JSON.stringify(String(app.id)) + ')');
		if (fuelOpen()) reportView('fuel', true);
	};
	$scope.goHome = function () { closeApp(); };
	// the back button in the app bar: from a page inside an app (a job type in Jobs, Send or Loan in
	// Bank) back to the app's start page, else to the home screen
	function appId() { return $scope.currentApp && $scope.currentApp.id; }
	$scope.canGoBackInApp = function () { return (appId() === 'jobs' && !!$scope.jobsType) || (appId() === 'bank' && !!$scope.bankPage); };
	$scope.goBack = function () {
		if (!$scope.canGoBackInApp()) closeApp();
		else if (appId() === 'bank') $scope.bankPage = null;
		else $scope.jobsType = null;
	};
	// Jobs, Tow, Straps, Fuel, Bank and Garage need the server. Instead of their screen the phone shows
	// "Loading…" until it knows whether it is connected and the app's first data has come, and "No connection"
	// without the server (phone.html): 'loading', 'offline', or null when the app's screen shows.
	var SERVER_APPS = {jobs: true, tow: true, straps: true, fuel: true, bank: true, garage: true};
	var stateArrived = false; // the first "CareerConvoyState" came: the phone knows whether it is connected
	var dataArrived = {}; // by app id: its first data came
	$scope.appStatus = function () {
		var id = $scope.currentApp && $scope.currentApp.id;
		if (!SERVER_APPS[id]) return null;
		if (!stateArrived) return 'loading';
		if (!$scope.connected) return 'offline';
		return dataArrived[id] ? null : 'loading';
	};
	// the screen of the open app, if it is a built-in one with its own (apps/<id>.html); else null
	var APP_SCREENS = ['jobs', 'tow', 'straps', 'fuel', 'bank', 'garage', 'apps', 'settings'];
	$scope.appScreen = function () {
		var id = $scope.currentApp && $scope.currentApp.id;
		return APP_SCREENS.indexOf(id) >= 0 ? '/ui/modules/apps/CareerConvoy-Phone/apps/' + id + '.html' : null;
	};
	$scope.appTitle = function () {
		if (!$scope.currentApp) return '';
		if (!$scope.canGoBackInApp()) return $scope.currentApp.title;
		return appId() === 'bank' ? BANK_PAGE_TITLES[$scope.bankPage] : $scope.jobTypeName();
	};
	$scope.homeBar = function () {
		if ($scope.currentApp) closeApp(); else setOpen(false);
	};

	//== Tow app (lua/ge/extensions/careerConvoy/tow.lua) ==
	$scope.tow = {allowed: true, attached: false, nearby: []};
	$scope.towCall = function (command) {
		bngApi.engineLua('if careerConvoy_tow then careerConvoy_tow.' + command + ' end');
	};
	$scope.meters = function (distance) { return typeof distance === 'number' ? distance.toFixed(1) + ' m' : '–'; };
	$scope.strainText = function (strain) {
		strain = strain || 0;
		if (strain < 0.6) return 'Easy';
		if (strain < 0.9) return 'Working hard';
		return 'At the limit';
	};
	// the winch's load while it hauls in, as 10 segments, green -> amber -> orange, red at the limit;
	// stopped the drum is locked (the rope holds like a tow rope), paying out it gives way
	$scope.winchText = function () {
		var tow = $scope.tow;
		if (tow.winch === 1) return $scope.strainText(tow.strain);
		return tow.winch === -1 ? 'Paying out' : 'Locked';
	};
	$scope.winchSegs = new Array(10);
	// the colors are the phone's (app.css)
	$scope.segStyle = function (segment) {
		var strain = $scope.tow.winch === 1 ? ($scope.tow.strain || 0) : 0;
		if (strain * 10 <= segment) return {};
		if (strain >= 0.95) return {'background': 'var(--convoy-phone-danger)'};
		return {'background': segment < 5 ? 'var(--convoy-phone-ok)' : segment < 8 ? 'var(--convoy-phone-warn)' : 'var(--convoy-phone-accent)'};
	};
	// the rope's load (share of its breaking load), in words
	$scope.ropeState = function () {
		var tow = $scope.tow;
		if (tow.slack) return {text: 'Slack', cls: 'convoy-phone-rope-slack'};
		var ropeLoad = tow.ropeLoad || 0;
		if (ropeLoad < 0.4) return {text: 'OK', cls: 'convoy-phone-rope-ok'};
		if (ropeLoad < 0.7) return {text: 'High load', cls: 'convoy-phone-rope-high'};
		return {text: 'Near breaking!', cls: 'convoy-phone-rope-critical'};
	};
	// the rope strip at the top: the rope sags while slack and is straight when taut
	$scope.ropePath = function () {
		return $scope.tow.slack ? 'M0 13 Q50 29 100 13' : 'M0 13 L100 13';
	};
	// marks run along the rope while the winch turns (not while it is stuck at its limit)
	$scope.ropeRunning = function () {
		var tow = $scope.tow;
		return tow.winch === -1 || (tow.winch === 1 && !(tow.strain >= 0.95));
	};

	//== Straps app (lua/ge/extensions/careerConvoy/straps.lua) ==
	$scope.straps = {allowed: true, step: 0, straps: []};
	$scope.strapsCall = function (command) {
		bngApi.engineLua('if careerConvoy_straps then careerConvoy_straps.' + command + ' end');
	};
	// a strap's load as a colored dot: green, yellow, red near breaking; grey when slack
	$scope.strapDot = function (strap) {
		if (strap.slack) return 'convoy-phone-dot-slack';
		if (strap.load < 0.4) return 'convoy-phone-dot-ok';
		return strap.load < 0.7 ? 'convoy-phone-dot-high' : 'convoy-phone-dot-critical';
	};
	onHook('CareerConvoyStraps', function (event, data) {
		$scope.$evalAsync(function () {
			if (!data) return;
			if (!Array.isArray(data.straps)) data.straps = [];
			$scope.straps = data;
			dataArrived.straps = true;
		});
	});
	//== The remote for a rope's loose end (shared/remote.html, ropeRemote.lua): in the Tow and Straps apps ==
	// its buttons go to the open app; a held button is let go in the app it was pressed in
	var REMOTE_CALLS = {tow: $scope.towCall, straps: $scope.strapsCall};
	var nudging = null;
	$scope.nudge = function (forward, right, up) {
		nudging = $scope.currentApp && REMOTE_CALLS[$scope.currentApp.id];
		if (nudging) nudging('uiNudge(' + forward + ',' + right + ',' + up + ')');
	};
	$scope.nudgeStop = function () {
		if (nudging) { nudging('uiNudgeStop()'); nudging = null; }
	};
	$scope.remoteToView = function () {
		var call = $scope.currentApp && REMOTE_CALLS[$scope.currentApp.id];
		if (call) call('uiToView()');
	};

	//== Fuel app (lua/ge/extensions/careerConvoy/fuel.lua, data with "CareerConvoyState") ==
	// the mod was called SharedCareer: what is kept under the old key names moves over once
	['careerConvoyFuelSort', 'careerConvoyPhoneWallpaper', 'careerConvoyPhoneIcons', 'careerConvoySpeedSign', 'careerConvoySpeedUnit'].forEach(function (key) {
		var old = key.replace(/^careerConvoy/, 'sharedCareer');
		try {
			if (window.localStorage.getItem(key) === null && window.localStorage.getItem(old) !== null) {
				window.localStorage.setItem(key, window.localStorage.getItem(old));
			}
			window.localStorage.removeItem(old);
		} catch (error) {}
	});
	var SORT_KEY = "careerConvoyFuelSort";
	$scope.fuel = null;
	$scope.fuelSorts = [{id: 'gasoline', name: 'Gasoline'}, {id: 'diesel', name: 'Diesel'}, {id: 'distance', name: 'Nearest'}];
	$scope.fuelSort = "gasoline";
	try { $scope.fuelSort = window.localStorage.getItem(SORT_KEY) || "gasoline"; } catch (error) {}
	$scope.setFuelSort = function (sortId) {
		$scope.fuelSort = sortId;
		try { window.localStorage.setItem(SORT_KEY, sortId); } catch (error) {}
	};
	// the fuel whose price is large (gasoline for "Nearest"), and the other one, small with its name
	$scope.mainFuel = function () { return $scope.fuelSort === 'diesel' ? 'diesel' : 'gasoline'; };
	$scope.otherFuel = function () { return $scope.mainFuel() === 'diesel' ? 'gasoline' : 'diesel'; };
	$scope.fuelName = function (fuelType) {
		for (var index = 0; index < $scope.fuelSorts.length; index++) if ($scope.fuelSorts[index].id === fuelType) return $scope.fuelSorts[index].name;
		return fuelType;
	};
	$scope.stations = function () {
		var fuel = $scope.fuel;
		if (!fuel || !fuel.stations) return [];
		var list = fuel.stations.slice();
		var sort = $scope.fuelSort;
		list.sort(function (first, second) {
			if (sort === 'distance') {
				return (first.distance === undefined ? 1e12 : first.distance) - (second.distance === undefined ? 1e12 : second.distance);
			}
			var firstPrice = first.fuels[sort] ? first.fuels[sort].price : 1e12, secondPrice = second.fuels[sort] ? second.fuels[sort].price : 1e12;
			return firstPrice - secondPrice;
		});
		return list;
	};
	// whether a station sells fuel cheaper after a delivery (its price is green)
	$scope.fuelDiscounted = function () {
		var fuel = $scope.fuel;
		return !!fuel && Array.isArray(fuel.stations) && fuel.stations.some(function (station) {
			return ['gasoline', 'diesel'].some(function (fuelType) { return !!station.fuels && !!station.fuels[fuelType] && station.fuels[fuelType].discount > 0; });
		});
	};
	$scope.formatPrice = function (fuelPrice) { return "$" + Number(fuelPrice.price).toFixed(2) + "/" + fuelPrice.unit; };
	// a share (0..1) as a ring's background (.convoy-phone-ring): your level on the way to the next, a car on its way
	$scope.ringFill = function (share) {
		var deg = Math.round(360 * Math.max(0, Math.min(1, Number(share) || 0)));
		return 'conic-gradient(var(--convoy-phone-info) ' + deg + 'deg, var(--convoy-phone-control) ' + deg + 'deg)';
	};
	$scope.formatDistance = function (meters) { return meters < 1000 ? Math.round(meters) + " m" : (meters / 1000).toFixed(1) + " km"; };
	function fuelLua(command) { bngApi.engineLua('if careerConvoy_fuel then careerConvoy_fuel.' + command + ' end'); }
	$scope.navigate = function (id) { fuelLua('uiNavigate(' + JSON.stringify(String(id)) + ')'); };
	$scope.stopNavigate = function () { fuelLua('uiStopNavigate()'); };

	//== Apps app: install and remove apps (phone.lua uiInstall, kept in state.json) ==
	$scope.setInstalled = function (app, install) {
		lua('uiInstall(' + JSON.stringify(String(app.id)) + ', ' + (install ? 'true' : 'false') + ')');
	};

	//== Settings app: the phone's settings, kept on this PC (localStorage, or by Lua in state.json) ==
	// SETTINGS_SECTIONS lists them in the order apps/settings.html shows them: a section per topic, a
	// setting per row. A new setting is one entry in it:
	//   id       its name in $scope.settings (the chosen option's id; true / false for a switch)
	//   name     what the row says
	//   kind     how it is picked: 'choice' (a row of buttons), 'wallpaper' or 'icons' (pictures),
	//            'switch' (on or off; each kind a block in apps/settings.html)
	//   key      the localStorage key it is kept under
	//   lua      instead of key, for a setting Lua keeps: the function that sets it
	//            ("<extension>.<function>"); its value comes with "CareerConvoyPhone"
	//   event    optional: a window event that tells others of a change (the speed limit sign,
	//            CareerConvoy-SpeedLimit/app.js, reads its settings from the same keys)
	//   options  [{id, name}], the first one is the default (not for a switch)
	// A wallpaper is a file ui/careerConvoy/wallpapers/<id>.svg; an icon theme is a class
	// convoy-phone-app-icon-<id> in app.css ("Colors": each app in the color it registered with).
	var WALLPAPERS = [{id: 'ember', name: 'Ember'}, {id: 'dusk', name: 'Dusk'}, {id: 'night-road', name: 'Night road'},
		{id: 'contours', name: 'Contours'}, {id: 'hazard', name: 'Hazard'}, {id: 'carbon', name: 'Carbon'}];
	var ICON_THEMES = [{id: 'beamng', name: 'BeamNG'}, {id: 'colors', name: 'Colors'}, {id: 'dark', name: 'Dark'},
		{id: 'glass', name: 'Glass'}];
	$scope.SETTINGS_SECTIONS = [
		{title: 'Phone', settings: [
			{id: 'wallpaper', name: 'Wallpaper', kind: 'wallpaper', key: 'careerConvoyPhoneWallpaper', options: WALLPAPERS},
			{id: 'icons', name: 'App icons', kind: 'icons', key: 'careerConvoyPhoneIcons', options: ICON_THEMES}
		]},
		{title: 'Speed limit sign', settings: [
			{id: 'sign', name: 'Show', kind: 'choice', key: 'careerConvoySpeedSign', event: 'careerConvoySpeedSign',
				options: [{id: 'off', name: 'Off'}, {id: 'taxi', name: 'Taxi rides'}, {id: 'always', name: 'Always'}]},
			// "BeamNG": the unit of the game's own settings
			{id: 'unit', name: 'Unit', kind: 'choice', key: 'careerConvoySpeedUnit', event: 'careerConvoySpeedUnit',
				options: [{id: 'game', name: 'BeamNG'}, {id: 'kmh', name: 'km/h'}, {id: 'mph', name: 'mph'}]}
		]},
		{title: 'Welcome', settings: [
			// the same choice as "Don't show again" in the welcome dialog (welcome.lua, state.json)
			{id: 'welcomeAtStart', name: 'Show at start', kind: 'switch', lua: 'careerConvoy_welcome.uiShowAtStart'}
		]}
	];
	// the option's id if the setting has it, else its first (a stored id that is gone, nothing stored)
	function optionId(setting, id) {
		for (var index = 0; index < setting.options.length; index++) if (setting.options[index].id === id) return id;
		return setting.options[0].id;
	}
	$scope.settings = {};
	$scope.SETTINGS_SECTIONS.forEach(function (section) {
		section.settings.forEach(function (setting) {
			if (setting.lua) {
				$scope.settings[setting.id] = true; // until Lua sends it
				return;
			}
			var stored = null;
			try { stored = window.localStorage.getItem(setting.key); } catch (error) {}
			$scope.settings[setting.id] = optionId(setting, stored);
		});
	});
	$scope.setSetting = function (setting, id) {
		if (setting.lua) {
			$scope.settings[setting.id] = id === true;
			bngApi.engineLua('if ' + setting.lua.split('.')[0] + ' then ' + setting.lua + '(' + (id === true ? 'true' : 'false') + ') end');
			return;
		}
		$scope.settings[setting.id] = optionId(setting, id);
		try { window.localStorage.setItem(setting.key, $scope.settings[setting.id]); } catch (error) {}
		if (setting.event) {
			try { window.dispatchEvent(new CustomEvent(setting.event, {detail: $scope.settings[setting.id]})); } catch (error) {}
		}
	};
	// the arrow keys in a setting's pictures (wallpapers, icon themes) pick the one before or after
	$scope.settingArrowKey = function (event, setting, index) {
		careerConvoyPhoneArrowChoice(event, setting.options, index, function (id) { $scope.setSetting(setting, id); });
	};
	// a wallpaper as a background (default: the chosen one)
	$scope.wallpaperStyle = function (id) {
		return {'background-image': 'url(/ui/careerConvoy/wallpapers/' + (id || $scope.settings.wallpaper) + '.svg)'};
	};
	// an app icon in an icon theme (default: the chosen one): its class, and its own color in "Colors"
	$scope.appIconClass = function (theme) { return 'convoy-phone-app-icon-' + (theme || $scope.settings.icons); };
	$scope.appIconStyle = function (app, theme) {
		return (theme || $scope.settings.icons) === 'colors' && app ? {'background': app.color} : {};
	};

	//== Jobs app (lua/ge/extensions/careerConvoy/jobs.lua) ==
	// What a job shows (icon, tags, steps, the texts of what to do now) comes from its job type
	// (towJobs.lua, taxiJobs.lua, cashJobs.lua, busJobs.lua); this window only lays it out.
	$scope.jobs = {enabled: false, sections: [], open: 0, active: null, licenses: {}};
	// The app has two pages: its start page, a list with a card per job type, and the page of one
	// job type (its jobs). jobsType is the open job type, null on the start page; the back button
	// in the app bar leads from a job type back to the start page (goBack).
	// The cards: towing first, then one for every other job type, as soon as Lua sends it.
	// Built once per update from Lua, not on every call (ng-repeat).
	function jobTypesOf(sections) {
		var list = [{id: 'tow', name: 'Towing', icon: 'tow'}];
		var added = {tow: true};
		for (var index = 0; index < sections.length; index++) {
			var section = sections[index];
			if (!section.type || added[section.type]) continue;
			if (section.type === 'tow') { list[0].name = section.name || list[0].name; continue; }
			list.push({id: section.type, name: section.name || section.type, icon: section.icon || 'jobs'});
			added[section.type] = true;
		}
		return list;
	}
	$scope.jobsType = null;
	$scope.jobTypes = jobTypesOf([]);
	$scope.openJobType = function (jobType) { if (jobType) $scope.jobsType = jobType.id; };
	$scope.jobTypeName = function () {
		for (var index = 0; index < $scope.jobTypes.length; index++) {
			if ($scope.jobTypes[index].id === $scope.jobsType) return $scope.jobTypes[index].name;
		}
		return $scope.jobsType || '';
	};
	// whether your job is of this job type (default: the open one)
	$scope.jobsActiveIn = function (type) {
		var active = $scope.jobs.active;
		return !!active && (active.type || 'tow') === (type || $scope.jobsType);
	};
	// what Lua sent about a job type (default: the open one): its level, jobs, switch and page; {} without it
	function jobSection(type) {
		type = type || $scope.jobsType;
		return $scope.jobs.sections.filter(function (section) { return section.type === type; })[0] || {};
	}
	// the open jobs of a job type (default: the open one)
	$scope.jobsOpenIn = function (type) { return Number(jobSection(type).open) || 0; };
	// your level in a job type ({level, share, toGo}), or null
	$scope.jobTypeLevel = function (type) { return jobSection(type).level || null; };
	// the line on a job type's card: "Your job", "License needed", "3 open"
	$scope.jobTypeText = function (jobType) {
		if ($scope.jobsActiveIn(jobType.id)) return 'Your job';
		if ($scope.jobLicenseMissing(jobType.id)) return 'License needed';
		var open = $scope.jobsOpenIn(jobType.id);
		return open ? open + ' open' : 'No jobs';
	};
	// the license a job type's jobs need ({name, owned}), or null when they need none (default: the open one)
	$scope.jobLicense = function (type) { return $scope.jobs.licenses[type || $scope.jobsType] || null; };
	// without it the job type's jobs are locked (dim, with a lock) and can't be taken (the server refuses them too)
	$scope.jobLicenseMissing = function (type) { var license = $scope.jobLicense(type); return !!license && !license.owned; };
	// the "On duty" switch of a job type (default: the open one): true/false, null if it has none
	$scope.jobDuty = function (type) {
		var duty = jobSection(type).duty;
		return typeof duty === 'boolean' ? duty : null;
	};
	$scope.setDuty = function (on) {
		$scope.jobsCall('uiDuty(' + JSON.stringify(String($scope.jobsType)) + ', ' + (on ? 'true' : 'false') + ')');
	};
	// the open job type's own page over the screen ({label, icon}), or null
	$scope.jobTypePage = function () { return jobSection().page || null; };
	$scope.openJobTypePage = function () { $scope.jobsCall('uiOpenPage(' + JSON.stringify(String($scope.jobsType)) + ')'); };
	$scope.licenseRoute = function () {
		bngApi.engineLua('if careerConvoy_licenses then careerConvoy_licenses.uiRoute() end');
	};
	$scope.jobsCall = function (command) {
		bngApi.engineLua('if careerConvoy_jobs then careerConvoy_jobs.' + command + ' end');
	};
	// a job from the list; one with a pick (a bus line) is made by taking it
	$scope.takeJob = function (type, job) {
		$scope.jobsCall(job.pick ? 'uiPick(' + JSON.stringify(type) + ', ' + JSON.stringify(job.pick) + ')' : 'uiTake(' + job.id + ')');
	};
	// "Give up" asks first: the first click turns it into a red "Sure?", only a second one within
	// GIVE_UP_SECONDS gives your job up; else it turns back
	var GIVE_UP_SECONDS = 3;
	var giveUpTimer = null;
	$scope.giveUpAsked = false;
	$scope.giveUp = function () {
		$timeout.cancel(giveUpTimer);
		if ($scope.giveUpAsked) {
			$scope.giveUpAsked = false;
			$scope.jobsCall('uiGiveUp()');
			return;
		}
		$scope.giveUpAsked = true;
		giveUpTimer = $timeout(function () { $scope.giveUpAsked = false; }, GIVE_UP_SECONDS * 1000);
	};
	$scope.$on('$destroy', function () { $timeout.cancel(giveUpTimer); });
	$scope.money = function (amount) {
		var dollars = Math.round(Number(amount) || 0);
		return (dollars < 0 ? '-$' : '$') + Math.abs(dollars).toLocaleString('en-US');
	};
	// the XP a job gives, under its pay ('' without any)
	$scope.xpText = function (amount) { var xp = Math.round(Number(amount) || 0); return xp > 0 ? '+' + xp + ' XP' : ''; };
	// your level in a job type, in words ("Level 4 · 200 XP to level 5")
	$scope.levelText = function (level) {
		if (!level) return '';
		if (level.toGo === undefined || level.toGo === null) return 'Level ' + level.level + ' · top level';
		return 'Level ' + level.level + ' · ' + level.toGo + ' XP to level ' + (level.level + 1);
	};
	// the levels you can't take yet are folded into one row each; a click opens one (by job type and level)
	var lockedLevelsOpen = {};
	$scope.lockedLevelOpen = function (type, minLevel) { return lockedLevelsOpen[type + ':' + minLevel] === true; };
	$scope.toggleLockedLevel = function (type, minLevel) {
		lockedLevelsOpen[type + ':' + minLevel] = !$scope.lockedLevelOpen(type, minLevel);
	};
	$scope.jobCountText = function (count) { return count + (count === 1 ? ' job' : ' jobs'); };
	// a job's tags in one line, for the list ("Engine failure · Flat tire")
	$scope.tagLine = function (job) {
		return job.tags.map(function (tag) { return tag.text; }).join(' · ');
	};
	// the step of your job (0-based, into its steps); the last one is "paid"
	$scope.jobStep = function () {
		var activeJob = $scope.jobs.active;
		return activeJob ? (activeJob.step || 0) : 0;
	};
	$scope.jobPaid = function () { return !!$scope.jobs.active && $scope.jobs.active.phase === 'paid'; };
	// the pay of your job as it is now (less after damage or a rough ride), if the job type says
	$scope.jobPayNow = function () {
		var activeJob = $scope.jobs.active;
		if (!activeJob) return 0;
		return typeof activeJob.payNow === 'number' ? activeJob.payNow : activeJob.pay;
	};
	$scope.jobPayDropped = function () {
		var activeJob = $scope.jobs.active;
		return !!activeJob && typeof activeJob.payNow === 'number' && activeJob.payNow < activeJob.pay;
	};
	// the rating of your job so far (1..5 stars), or null if its job type gives none
	$scope.STAR_SLOTS = [1, 2, 3, 4, 5];
	$scope.jobStars = function () {
		var activeJob = $scope.jobs.active;
		return activeJob && typeof activeJob.stars === 'number' ? activeJob.stars : null;
	};
	$scope.jobText = function () {
		var activeJob = $scope.jobs.active;
		if (!activeJob) return '';
		if (activeJob.phase === 'paid') return 'Done – paid';
		if (activeJob.phase === 'checking') return 'Handing over…';
		return activeJob.text || '';
	};
	// short, for the job strip above the Tow and Straps apps
	$scope.jobStepText = function () {
		var activeJob = $scope.jobs.active;
		return activeJob ? (activeJob.short || '') : '';
	};
	// the job strip above the Tow and Straps apps, while you are on the way to the shop
	$scope.jobStripShown = function () {
		var id = $scope.currentApp && $scope.currentApp.id;
		return (id === 'tow' || id === 'straps') && !!$scope.jobs.active && !$scope.jobPaid();
	};
	// the job strip leads to the page of your job's type
	$scope.openJobs = function () {
		var app = appById('jobs');
		if (!app) return;
		$scope.openApp(app);
		if ($scope.jobs.active) $scope.jobsType = $scope.jobs.active.type || 'tow';
	};
	onHook('CareerConvoyJobs', function (event, data) {
		$scope.$evalAsync(function () {
			if (!data) return;
			var active = data.active || null;
			if (active) {
				if (!Array.isArray(active.steps)) active.steps = [];
				if (!Array.isArray(active.tags)) active.tags = [];
			}
			var sections = Array.isArray(data.sections) ? data.sections : [];
			sections.forEach(function (section) {
				if (!Array.isArray(section.groups)) section.groups = [];
				section.groups.forEach(function (group) {
					if (!Array.isArray(group.jobs)) group.jobs = [];
					// a job without tags: its empty Lua table arrives as {}
					group.jobs.forEach(function (job) { if (!Array.isArray(job.tags)) job.tags = []; });
				});
			});
			// licenses by job type; an empty Lua table arrives as []
			var licenses = data.licenses && typeof data.licenses === 'object' && !Array.isArray(data.licenses) ? data.licenses : {};
			$scope.jobs = {enabled: data.enabled === true, sections: sections, open: Number(data.open) || 0, active: active,
				licenses: licenses};
			$scope.jobTypes = jobTypesOf(sections);
			dataArrived.jobs = true;
		});
	});

	//== Bank app (lua/ge/extensions/careerConvoy/bank.lua, loans.lua) ==
	// Three pages: the start page (bankPage null), 'send' and 'loan'; the back button leads from
	// Send and Loan to the start page (goBack).
	$scope.bank = {balance: null, history: [], players: [], canSend: true, loan: null};
	$scope.bankDays = []; // the history by day, newest first: [{name, entries}], built once per update
	$scope.bankPage = null;
	var BANK_PAGE_TITLES = {send: 'Send money', loan: 'Loan'};
	$scope.openBankPage = function (page) { $scope.bankPage = page; };
	function bankLua(command) { bngApi.engineLua('if careerConvoy_bank then careerConvoy_bank.' + command + ' end'); }
	function loansLua(command) { bngApi.engineLua('if careerConvoy_loans then careerConvoy_loans.' + command + ' end'); }
	// an amount with its sign: "+$500", "-$1,150"
	$scope.signedMoney = function (amount) { return (amount > 0 ? '+' : '') + $scope.money(amount); };
	// "Today", "Yesterday", else the date ("Mon, Dec 14")
	function dayName(date) {
		var today = new Date();
		var yesterday = new Date(today.getFullYear(), today.getMonth(), today.getDate() - 1);
		if (date.toDateString() === today.toDateString()) return 'Today';
		if (date.toDateString() === yesterday.toDateString()) return 'Yesterday';
		return date.toLocaleDateString('en-US', {weekday: 'short', month: 'short', day: 'numeric'});
	}
	function bankDaysOf(history) {
		var days = [];
		history.forEach(function (entry) {
			var name = dayName(new Date((Number(entry.time) || 0) * 1000));
			var last = days[days.length - 1];
			if (!last || last.name !== name) days.push(last = {name: name, entries: []});
			last.entries.push(entry);
		});
		return days;
	}

	// Send: to one of the players, an amount (typed, or added with the buttons below it)
	$scope.SEND_STEPS = [100, 1000, 10000];
	$scope.bankSend = {to: null, amount: null};
	$scope.addToAmount = function (step) { $scope.bankSend.amount = (Number($scope.bankSend.amount) || 0) + step; };
	function sendAmount() {
		var amount = Number($scope.bankSend.amount);
		return amount >= 1 && Math.floor(amount) === amount ? amount : null;
	}
	$scope.sendTooMuch = function () {
		var amount = sendAmount();
		return amount !== null && typeof $scope.bank.balance === 'number' && amount > $scope.bank.balance;
	};
	$scope.canSendMoney = function () {
		return $scope.bank.players.indexOf($scope.bankSend.to) >= 0 && sendAmount() !== null && !$scope.sendTooMuch();
	};
	$scope.sendMoney = function () {
		if (!$scope.canSendMoney()) return;
		bankLua('uiSend(' + JSON.stringify(String($scope.bankSend.to)) + ', ' + sendAmount() + ')');
		$scope.bankSend = {to: null, amount: null};
		$scope.bankPage = null;
	};

	// Loan: yours (what is left, Pay off), or a new one (a step, then in how many hours)
	$scope.bankLoan = {step: 1, hours: null};
	$scope.loanHourOptions = []; // [{id, name}] for the segment select, built only when the hours change
	function loanNow() { return $scope.bank.loan && $scope.bank.loan.loan; }
	$scope.loanPaidShare = function () {
		var loan = loanNow();
		return loan && loan.total > 0 ? Math.max(0, Math.min(1, 1 - loan.left / loan.total)) : 0;
	};
	// the next rate: the rate, the last one what is left
	$scope.nextRate = function () { var loan = loanNow(); return loan ? Math.min(loan.rate, loan.left) : 0; };
	$scope.minutesText = function (seconds) {
		var minutes = Math.ceil((Number(seconds) || 0) / 60);
		return minutes <= 1 ? '1 min' : minutes + ' min';
	};
	$scope.newLoanShown = function () { return !!$scope.bank.loan && $scope.bank.loan.enabled && !loanNow(); };
	$scope.loanLocked = function () { return $scope.bank.loan.steps.some(function (step) { return !step.open; }); };
	// a new loan's rate: its total in that many hours, rounded up (like the server)
	$scope.newLoanRate = function () {
		var step = $scope.bank.loan && $scope.bank.loan.steps[$scope.bankLoan.step - 1];
		if (!step || !step.open || !$scope.bankLoan.hours) return 0;
		return Math.ceil(step.total / $scope.bankLoan.hours);
	};
	$scope.takeLoan = function () {
		if ($scope.newLoanRate()) loansLua('uiTake(' + $scope.bankLoan.step + ', ' + $scope.bankLoan.hours + ')');
	};
	$scope.payOffLoan = function () { loansLua('uiPayOff()'); };

	onHook('CareerConvoyBank', function (event, data) {
		$scope.$evalAsync(function () {
			if (!data) return;
			// an empty Lua table arrives as {}
			var history = Array.isArray(data.history) ? data.history : [];
			var loan = data.loan && typeof data.loan === 'object' ? data.loan : null;
			if (loan) {
				loan.steps = Array.isArray(loan.steps) ? loan.steps : [];
				loan.hours = Array.isArray(loan.hours) ? loan.hours : [];
				var hoursKey = loan.hours.join(',');
				if ($scope.loanHourOptions.map(function (option) { return option.id; }).join(',') !== hoursKey) {
					$scope.loanHourOptions = loan.hours.map(function (hours) { return {id: hours, name: hours + ' h'}; });
				}
				// the middle one at first, and never one the server doesn't offer
				if (loan.hours.indexOf($scope.bankLoan.hours) < 0) $scope.bankLoan.hours = loan.hours[Math.floor(loan.hours.length / 2)] || null;
				var chosen = loan.steps[$scope.bankLoan.step - 1];
				if (!chosen || !chosen.open) $scope.bankLoan.step = 1;
			}
			$scope.bank = {balance: typeof data.balance === 'number' ? data.balance : null, history: history,
				players: Array.isArray(data.players) ? data.players : [], canSend: data.canSend !== false, loan: loan};
			$scope.bankDays = bankDaysOf(history);
			if (!$scope.bank.canSend && $scope.bankPage === 'send') $scope.bankPage = null;
			dataArrived.bank = true;
		});
	});

	//== Garage app (lua/ge/extensions/careerConvoy/garage.lua) ==
	$scope.garage = {cars: [], calling: false, sending: false, spaces: null, market: [], balance: null};
	function garageLua(command) { bngApi.engineLua('if careerConvoy_garage then careerConvoy_garage.' + command + ' end'); }
	// the tab: your cars or the shop (spaces, licenses); kept for the next time
	var GARAGE_TAB_KEY = "careerConvoyGarageTab";
	$scope.garageTabs = [{id: 'cars', name: 'Cars'}, {id: 'shop', name: 'Shop'}];
	$scope.garageTab = 'cars';
	try { $scope.garageTab = window.localStorage.getItem(GARAGE_TAB_KEY) === 'shop' ? 'shop' : 'cars'; } catch (error) {}
	$scope.setGarageTab = function (tabId) {
		$scope.garageTab = tabId;
		try { window.localStorage.setItem(GARAGE_TAB_KEY, tabId); } catch (error) {}
	};
	// the share of your spaces that is taken, for the bar
	$scope.spacesShare = function () {
		var spaces = $scope.garage.spaces;
		return spaces && spaces.total > 0 ? Math.max(0, Math.min(1, spaces.used / spaces.total)) : 0;
	};
	// how many spaces are taken: "3 cars · 22 free" (no free space: "Full")
	$scope.spacesUsage = function () {
		var spaces = $scope.garage.spaces;
		if (!spaces) return '';
		var free = Math.max(0, spaces.total - spaces.used);
		return spaces.used + (spaces.used === 1 ? ' car · ' : ' cars · ') + (free > 0 ? free + ' free' : 'Full');
	};
	// how many spaces you have once the next ones are bought (also if the game doesn't count the bought ones yet)
	$scope.spacesAfterBuying = function () {
		var spaces = $scope.garage.spaces;
		if (!spaces || !spaces.next) return 0;
		var now = typeof spaces.own === 'number' ? spaces.own + (spaces.bought || 0) : spaces.total;
		return now + spaces.next.spaces;
	};
	// whether your money is too little for this price (unknown money: not too little, the server checks)
	$scope.garageTooExpensive = function (price) {
		var balance = $scope.garage.balance;
		return typeof price === 'number' && typeof balance === 'number' && balance < price;
	};
	$scope.buyLicense = function (license) {
		if (!license.needs && !$scope.garageTooExpensive(license.price)) garageLua('uiBuyLicense(' + JSON.stringify(String(license.id)) + ')');
	};
	$scope.buySpaces = function () {
		var nextSpaces = $scope.garage.spaces && $scope.garage.spaces.next;
		if (nextSpaces && !$scope.garageTooExpensive(nextSpaces.price)) garageLua('uiBuySpaces(' + Number(nextSpaces.step) + ')');
	};
	// where a car is, below its name: "Coming · 2 min" (called), "Storing…", "To the shop…", "You drive it", "Parked · 1.2 km", "On its way · 2 min",
	// "At the shop · 2 min", "Stored"
	$scope.carPlace = function (car) {
		if (car.calling) return car.calling.left > 0 ? 'Coming · ' + $scope.minutesText(car.calling.left) : 'Arriving…';
		if (car.sending === 'garage') return 'Storing…';
		if (car.sending === 'shop') return 'To the shop…';
		if (car.state === 'driving') return 'You drive it';
		if (car.state === 'out') return typeof car.distance === 'number' ? 'Parked · ' + $scope.formatDistance(car.distance) : 'Parked';
		if (car.state === 'delivery') return 'On its way · ' + $scope.minutesText(car.seconds);
		if (car.state === 'repair') return 'At the shop · ' + $scope.minutesText(car.seconds);
		return 'Stored';
	};
	$scope.findCar = function (car) { garageLua('uiFind(' + Number(car.id) + ')'); };
	$scope.stopFindCar = function () { garageLua('uiStopFind()'); };
	$scope.callCar = function (car) { garageLua('uiCall(' + Number(car.id) + ')'); };
	$scope.cancelCall = function () { garageLua('uiCancelCall()'); };
	$scope.storeCar = function (car) { garageLua('uiStore(' + Number(car.id) + ')'); };
	// one car is open at a time (tap it): its buttons show; the repair opens in its place
	$scope.openCarId = null;
	$scope.repairingCar = null;
	$scope.carOpen = function (car) { return $scope.openCarId === car.id; };
	$scope.toggleCar = function (car) {
		$scope.openCarId = $scope.carOpen(car) ? null : car.id;
		$scope.repairingCar = null;
	};
	$scope.carHasActions = function (car) {
		return car.state === 'out' || !!car.calling || (car.state === 'driving' && car.damaged) || (!!car.callPrice && !car.damaged && !$scope.garage.calling && !$scope.garage.sending)
			|| (!$scope.garage.sending && (car.canStore || !!car.repairs));
	};
	// the repair: by insurance (if the car is insured) or private, each with its speeds (garage.lua)
	$scope.repairKinds = [{id: 'insurance', name: 'Insurance'}, {id: 'private', name: 'Private'}];
	$scope.repairKind = {id: 'insurance'};
	$scope.hasInsuredRepair = function (car) { return (car.repairs || []).some(function (choice) { return choice.insured; }); };
	$scope.setRepairKind = function (kindId) { $scope.repairKind.id = kindId; };
	$scope.openRepair = function (car) {
		$scope.repairingCar = car.id;
		$scope.repairKind.id = $scope.hasInsuredRepair(car) ? 'insurance' : 'private';
	};
	$scope.closeRepair = function () { $scope.repairingCar = null; };
	$scope.repairsShown = function (car) {
		var insured = $scope.repairKind.id === 'insurance' && $scope.hasInsuredRepair(car);
		return (car.repairs || []).filter(function (choice) { return choice.insured === insured; });
	};
	$scope.repairCar = function (car, choice) {
		if (!choice.canPay) return;
		garageLua('uiRepair(' + Number(car.id) + ', ' + JSON.stringify(String(choice.id)) + ')');
		$scope.repairingCar = null;
	};
	// how far a car on its way is: 0 when you called it, 1 when it is there
	$scope.callShare = function (car) { return car.calling && car.calling.wait > 0 ? 1 - car.calling.left / car.calling.wait : 1; };
	onHook('CareerConvoyGarage', function (event, data) {
		$scope.$evalAsync(function () {
			if (!data) return;
			// an empty Lua table arrives as {}
			$scope.garage = {cars: Array.isArray(data.cars) ? data.cars : [], calling: data.calling === true, sending: data.sending === true, spaces: data.spaces || null,
				market: Array.isArray(data.market) ? data.market : [], balance: typeof data.balance === 'number' ? data.balance : null};
			dataArrived.garage = true;
		});
	});

	//== Calls (phone.lua ring): the phone comes out and shows the call until it is answered ==
	$scope.call = null;
	var callTookPhoneOut = false; // the call took the phone out: it goes away again unless accepted
	function endCallView(accepted, call) {
		$scope.call = null;
		var app = accepted && call && call.open ? appById(call.open.app) : null;
		if (app) {
			$scope.openApp(app);
			if (call.open.page) $scope.jobsType = call.open.page;
		} else if (callTookPhoneOut) {
			setOpen(false);
		}
		callTookPhoneOut = false;
	}
	$scope.answerCall = function (accept) {
		var call = $scope.call;
		if (!call) return;
		lua('uiAnswer(' + (accept ? 'true' : 'false') + ')');
		endCallView(accept, call);
	};
	onHook('CareerConvoyPhoneCall', function (event, data) {
		$scope.$evalAsync(function () {
			var call = data && data.call && typeof data.call === 'object' ? data.call : null;
			if (call) {
				if (!$scope.call) {
					callTookPhoneOut = !$scope.open;
					if (!$scope.open) setOpen(true);
				}
				$scope.call = call;
			} else if ($scope.call) {
				endCallView(false, null); // rang out, or the caller hung up
			}
		});
	});

	onHook('CareerConvoyTow', function (event, data) {
		$scope.$evalAsync(function () {
			if (!data) return;
			if (!Array.isArray(data.nearby)) data.nearby = [];
			if (!Array.isArray(data.strengths)) data.strengths = [];
			// the strengths as options of the segment select, built once per update; the "%" is in its label
			// (5 strengths with "%" each don't fit in one row)
			data.strengthOptions = data.strengths.map(function (strength) { return {id: strength, name: String(strength)}; });
			$scope.tow = data;
			dataArrived.tow = true;
		});
	});

	function pad(number) { return (number < 10 ? '0' : '') + number; }
	$scope.clock = function () {
		var hours = $scope.time;
		if (typeof hours !== 'number' || isNaN(hours)) return '--:--';
		var total = Math.floor(((hours % 24) + 24) % 24 * 60);
		return pad(Math.floor(total / 60)) + ':' + pad(total % 60);
	};
	// below the big clock: "Night in 23 min", "Day · paused", ...
	$scope.dayText = function () {
		var timeInfo = $scope.timeInfo;
		if (!$scope.connected) return 'Not connected';
		if (!timeInfo || typeof timeInfo.isDay !== 'boolean') return 'Career-Convoy';
		var phase = timeInfo.isDay ? 'Day' : 'Night';
		if (timeInfo.paused) return phase + ' · paused';
		if (typeof timeInfo.secondsToSwitch !== 'number') return phase + ' on the server';
		var minutesLeft = Math.max(0, Math.round(timeInfo.secondsToSwitch / 60));
		return (timeInfo.isDay ? 'Night' : 'Day') + ' in ' + (minutesLeft < 1 ? '< 1' : minutesLeft) + ' min';
	};
	// share of the current day or night that is over (0..1), or null
	$scope.phaseProgress = function () {
		var timeInfo = $scope.timeInfo;
		if (!$scope.connected || !timeInfo || typeof timeInfo.isDay !== 'boolean' || typeof $scope.time !== 'number'
			|| typeof timeInfo.dayStart !== 'number' || typeof timeInfo.nightStart !== 'number') return null;
		var start = timeInfo.isDay ? timeInfo.dayStart : timeInfo.nightStart, end = timeInfo.isDay ? timeInfo.nightStart : timeInfo.dayStart;
		var length = ((end - start) % 24 + 24) % 24;
		if (length <= 0) return null;
		return Math.max(0, Math.min(1, ((($scope.time - start) % 24 + 24) % 24) / length));
	};
	$scope.playerCount = function () { return $scope.players; };

	function appById(id) {
		for (var index = 0; index < $scope.apps.length; index++) if ($scope.apps[index].id === id) return $scope.apps[index];
		return null;
	}

	onHook('CareerConvoyPhone', function (event, data) {
		$scope.$evalAsync(function () {
			if (!data) return;
			$scope.enabled = data.enabled !== false;
			$scope.apps = Array.isArray(data.apps) ? data.apps : [];
			$scope.homeApps = $scope.apps.filter(function (app) { return app.installed !== false; });
			$scope.settings.welcomeAtStart = data.welcomeAtStart !== false;
			if (!$scope.enabled) setOpen(false);
		});
	});
	onHook('CareerConvoyPhoneToggle', function () {
		$scope.$evalAsync(function () { if ($scope.enabled) setOpen(!$scope.open); });
	});
	onHook('CareerConvoyPhoneAway', function () {
		$scope.$evalAsync(function () { if ($scope.open) setOpen(false); });
	});
	onHook('CareerConvoyState', function (event, data) {
		$scope.$evalAsync(function () {
			if (!data) return;
			$scope.time = typeof data.hour === 'number' ? data.hour : null;
			$scope.timeInfo = {isDay: data.isDay, paused: data.paused === true, secondsToSwitch: data.secondsToSwitch,
				dayStart: data.dayStart, nightStart: data.nightStart};
			$scope.connected = data.connected === true;
			stateArrived = true;
			var list = data.players && Array.isArray(data.players.list) ? data.players.list : null;
			$scope.players = list ? list.length : '–';
			// fuel is false while the Fuel app is closed: keep the last list until fresh prices arrive
			// (null: no gas stations on this map)
			if (data.fuel !== false) {
				$scope.fuel = data.fuel || null;
				dataArrived.fuel = true;
			}
		});
	});

	lua('uiRequest()');
	reportViews();
}]);
