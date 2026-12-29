// Career-Convoy menu (the window with the steering wheel): Time, Traffic, Options and Players tabs.
// Everything set here goes to the server and applies to ALL players immediately.
//
// Time tab: the server's time and whether it is day or night.
// Every player can change the time (±1 h, morning/noon/evening/night) and the length of
// day and night; the server applies that for everyone immediately. − and + walk through the same
// round values for day and night (LENGTHS: 1, 5, 10, ... 600 min), in bigger steps the longer it
// gets; a length between two of them (set in the config) goes to the next one.
// "Clock" is one group of three: Run, Pause (stops the clock for everyone at the current time) and
// Real time (the time follows the real clock in the server's time zone; the other time buttons are hidden then, they
// would work against it).
// Traffic tab: a small table – driving/parked cars per player and the server's limit – and the AI
// driving style; below it what this player gets.
// Options tab: switches for collision with cars/players on foot, synced traffic lights, status on
// name tags.
// Players tab: Navigate (route to the player), Watch (camera), Go (teleport, only if the
// server allows it). Player names are passed to Lua as JSON strings.
// Fuel prices are an app on the phone (CareerConvoy-Phone, same data and styles).
// Key F7 (can be changed under Options → Controls → BeamMP) collapses/expands the menu.
// Numbers (settings and lengths) are only sent once you stop clicking for a moment (SEND_DELAY),
// so that not every click triggers a notification for everyone (and the server, which takes one
// time change per second and player, doesn't drop the clicks in between).
// The tab at the right edge collapses and expands the window (like the BeamMP player
// list); the state is remembered in the game's browser storage.
//
// Data arrives every second via the guihook "CareerConvoyState" from
// lua/ge/extensions/careerConvoy/menu.lua (state) – only while someone looks: the window reports
// "menu" visible with careerConvoy_menu.uiVisible on every expand/collapse and every 2 s while
// expanded (see menu.lua). Clicks go via bngApi.engineLua to
// careerConvoy_environment (time: uiSetHour / uiShiftHour / uiSetPaused / uiSetRealtime / uiSetLengths),
// careerConvoy_menu (settings) and careerConvoy_players (Players tab).
//
// Note: only var/function at the top level – the game evaluates app.js again in the same
// scope when the apps are reloaded.

var careerConvoyMenuApp = angular.module('beamng.apps');

careerConvoyMenuApp.directive('careerConvoyMenu', [function () {
	return {
		templateUrl: '/ui/modules/apps/CareerConvoy-Menu/app.html',
		replace: true,
		restrict: 'EA',
		scope: true
	};
}]);

careerConvoyMenuApp.controller('CareerConvoyMenu', ['$scope', '$element', '$sce', function ($scope, $element, $sce) {
	// the day/night lengths − and + step through (minutes; the server allows 1..600)
	var LENGTHS = [1, 5, 10, 15, 20, 25, 30, 40, 50, 60, 75, 90, 105, 120, 150, 180, 210, 240,
		300, 360, 420, 480, 540, 600];

	// BeamNG may throw an app away without ending it (e.g. it rebuilds the UI a few times while
	// joining a server): its scope lives on and still gets every guihook, and its dialog host on
	// <body> stays: a dialog came twice and had to be closed twice. So an app that is no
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

	// the mod was called SharedCareer: what is kept under the old key names moves over once
	['careerConvoyMenuCollapsed', 'careerConvoyMenuTab'].forEach(function (key) {
		var old = key.replace(/^careerConvoy/, 'sharedCareer');
		try {
			if (window.localStorage.getItem(key) === null && window.localStorage.getItem(old) !== null) {
				window.localStorage.setItem(key, window.localStorage.getItem(old));
			}
			window.localStorage.removeItem(old);
		} catch (error) {}
	});
	var STORAGE_KEY = "careerConvoyMenuCollapsed";

	$scope.state = null;
	// Collapsed (only the tab at the edge visible)? Remembered per player.
	$scope.collapsed = false;
	try { $scope.collapsed = window.localStorage.getItem(STORAGE_KEY) === "1"; } catch (error) {}

	// Tells Lua whether the expanded menu is visible (it only sends the state while someone looks).
	function reportVisible(visible) {
		bngApi.engineLua('if careerConvoy_menu then careerConvoy_menu.uiVisible("menu", ' + (visible ? 'true' : 'false') + ') end');
	}

	// Menu and phone sit at the right edge: when one opens, the other one closes
	// (window event "careerConvoyPanelOpen"). Every change is announced (window event
	// "careerConvoyMenuShown", true = open): the speed limit sign hides while the menu is open.
	function setCollapsed(value) {
		$scope.collapsed = value;
		try { window.localStorage.setItem(STORAGE_KEY, value ? "1" : "0"); } catch (error) {}
		reportVisible(!value);
		try { window.dispatchEvent(new CustomEvent("careerConvoyMenuShown", {detail: !value})); } catch (error) {}
		if (!value) {
			try { window.dispatchEvent(new CustomEvent("careerConvoyPanelOpen", {detail: "menu"})); } catch (error) {}
		}
	}
	$scope.toggleCollapsed = function () { setCollapsed(!$scope.collapsed); };
	function onOtherOpened(event) {
		if (event && event.detail !== "menu" && !$scope.collapsed) {
			$scope.$evalAsync(function () { setCollapsed(true); });
		}
	}
	window.addEventListener("careerConvoyPanelOpen", onOtherOpened);
	$scope.$on('$destroy', function () { window.removeEventListener("careerConvoyPanelOpen", onOtherOpened); });

	// active tab, remembered as well
	var TAB_KEY = "careerConvoyMenuTab";
	$scope.tab = "time";
	try { $scope.tab = window.localStorage.getItem(TAB_KEY) || "time"; } catch (error) {}
	if (["time", "traffic", "options", "players"].indexOf($scope.tab) < 0) $scope.tab = "time";
	$scope.setTab = function (tab) {
		$scope.tab = tab;
		try { window.localStorage.setItem(TAB_KEY, tab); } catch (error) {}
	};

	// A text field has the keyboard (setCEFTyping, as the game's own text fields do), so typing
	// doesn't drive the car.
	var keyboardTaken = false;
	function setTyping(typing) {
		if (keyboardTaken === typing) return;
		keyboardTaken = typing;
		bngApi.engineLua('setCEFTyping(' + typing + ')');
	}
	$scope.setTyping = setTyping;
	$scope.$on('$destroy', function () { setTyping(false); });

	// Dialog (guihook "CareerConvoyDialog" from welcome.lua): welcome or a message from the server
	$scope.dialog = null;
	// Attach the dialog host to <body> (Angular bindings are kept) and remove it again when the
	// window closes. If that fails, it stays in the window – then it works as before.
	// Move it only after linking (otherwise it messes up Angular's node list).
	var dialogHost = null;
	setTimeout(function () {
		try {
			var host = $element[0].querySelector('.convoy-menu-dialog-host');
			if (!host || $scope.$$destroyed) return;
			document.body.appendChild(host);
			dialogHost = host;
		} catch (error) {}
	}, 0);
	$scope.$on('$destroy', function () {
		if (dialogHost && dialogHost.parentNode) dialogHost.parentNode.removeChild(dialogHost);
	});
	// The same dialog only once: if the menu is on the page more than once (e.g. twice in the
	// player's layout), every copy gets the guihook. The one that shows a dialog last lies in front;
	// it tells the others (window event "careerConvoyDialogShown"), and a copy with a dialog of the
	// same kind behind it closes that without a word (no button is sent to Lua).
	var me = {};
	function onOtherDialog(event) {
		var detail = event && event.detail;
		if (!detail || detail.from === me || !$scope.dialog || $scope.dialog.kind !== detail.kind) return;
		$scope.$evalAsync(function () { $scope.dialog = null; });
	}
	window.addEventListener("careerConvoyDialogShown", onOtherDialog);
	$scope.$on('$destroy', function () { window.removeEventListener("careerConvoyDialogShown", onOtherDialog); });
	onHook('CareerConvoyDialog', function (event, data) {
		$scope.$evalAsync(function () {
			$scope.dialog = data || null;
			showSaves();
			if (!$scope.dialog) return;
			try {
				window.dispatchEvent(new CustomEvent("careerConvoyDialogShown", {detail: {from: me, kind: $scope.dialog.kind}}));
			} catch (error) {}
		});
	});
	$scope.dialogButton = function (button) {
		var dialog = $scope.dialog;
		$scope.dialog = null;
		if (!dialog || !button) return;
		bngApi.engineLua('if careerConvoy_welcome then careerConvoy_welcome.uiDialogButton(' +
			JSON.stringify(String(dialog.kind || "")) + ', ' + JSON.stringify(String(button.action || "")) + ') end');
	};

	// A casino game (guihook "CareerConvoyGame" from casinoGames.lua: {game, state, guideSeen, volume},
	// or nothing to close it): its own page (ui/careerConvoy/casino/<game>/index.html) in a frame over
	// the screen, in the dialog host. The page and this window talk by postMessage: the game's state
	// goes in ({type: 'state', state, guideSeen, volume}); the player's clicks come out ({type: 'bet',
	// chips, spot (roulette)}, {type: 'action', action, value (a number: the jukebox, poker), text (poker:
	// a name, a password; sent percent-encoded, so it is safe in Lua)}, {type: 'close'}) and go on to
	// careerConvoy_<game>,
	// {type: 'guideSeen'} and {type: 'volume', volume} to careerConvoy_casinoGames; {type: 'ready'}:
	// the page loaded; {type: 'typing', typing}: a text field has the keyboard (setCEFTyping, as the
	// game's own text fields do; off again when the page closes).
	$scope.game = null;
	$scope.gameUrl = null;
	var gameState = null;
	var guideSeen = false;
	var gameVolume = 'loud';
	function gameFrame() {
		return (dialogHost || $element[0]).querySelector('.convoy-menu-game');
	}
	function postToGame() {
		var frame = gameFrame();
		if (frame && frame.contentWindow && gameState) frame.contentWindow.postMessage({type: 'state', state: gameState, guideSeen: guideSeen, volume: gameVolume}, '*');
	}
	onHook('CareerConvoyGame', function (event, data) {
		$scope.$evalAsync(function () {
			if (!data || !/^[a-z]+$/.test(String(data.game))) {
				$scope.game = null;
				gameState = null;
				setTyping(false);
				return;
			}
			if ($scope.game !== data.game) {
				$scope.game = data.game;
				$scope.gameUrl = $sce.trustAsResourceUrl('/ui/careerConvoy/casino/' + data.game + '/index.html');
			}
			gameState = data.state || null;
			guideSeen = data.guideSeen === true;
			gameVolume = data.volume || 'loud';
			setTimeout(postToGame, 0);
		});
	});
	function onGameMessage(event) {
		var frame = gameFrame();
		var message = event.data || {};
		if (!frame || event.source !== frame.contentWindow || !$scope.game) return;
		var call = null;
		if (message.type === 'ready') postToGame();
		else if (message.type === 'bet') call = 'uiBet(' + Number(message.chips) + (/^[a-z0-9-]+$/.test(String(message.spot)) ? ', ' + JSON.stringify(message.spot) : '') + ')';
		else if (message.type === 'action' && /^[a-zA-Z]+$/.test(String(message.action))) {
			var value = isFinite(message.value) && message.value !== null ? String(Number(message.value)) : 'nil';
			var text = typeof message.text === 'string' ? ', "' + encodeURIComponent(message.text.slice(0, 400)) + '"' : '';
			call = 'uiAction(' + JSON.stringify(message.action) + ', ' + value + text + ')';
		}
		else if (message.type === 'close') call = 'uiClose()';
		if (call) bngApi.engineLua('if careerConvoy_' + $scope.game + ' then careerConvoy_' + $scope.game + '.' + call + ' end');
		if (message.type === 'typing') setTyping(message.typing === true);
		if (message.type === 'guideSeen') bngApi.engineLua('if careerConvoy_casinoGames then careerConvoy_casinoGames.uiGuideSeen(' + JSON.stringify($scope.game) + ') end');
		if (message.type === 'volume' && /^(loud|quiet|off)$/.test(String(message.volume))) {
			gameVolume = message.volume;
			bngApi.engineLua('if careerConvoy_casinoGames then careerConvoy_casinoGames.uiVolume(' + JSON.stringify(message.volume) + ') end');
		}
	}
	window.addEventListener('message', onGameMessage);
	$scope.$on('$destroy', function () {
		window.removeEventListener('message', onGameMessage);
		setTyping(false);
	});

	// The casino's jukebox (jukebox.lua): its music plays here, so it goes on with the jukebox
	// closed. Guihook "CareerConvoyMusic" {src, position (s into the song), title} is the song that
	// plays now (nothing: none); it starts at `position` and only jumps there again when it is more
	// than MUSIC_DRIFT s off. "CareerConvoyMusicVolume" {volume (0 to 1), muffled}: how loud, and
	// muffled (outside, through the walls) only the low notes come through (MUFFLED_FREQUENCY).
	// The game's browser can't stream a music file to an <audio> element (its local:// pages
	// can't), so the whole file is loaded like any other file and decoded with Web Audio; only the
	// song that plays is kept.
	var MUSIC_DRIFT = 1.5;
	var MUFFLED_FREQUENCY = 600; // Hz
	// Hz the songs are decoded at: their own rate; at the sound card's (up to 192,000) a song of
	// 5 minutes would take half a gigabyte
	var MUSIC_RATE = 44100;
	var music = null; // {context, filter, gain}, made with the first song
	var musicVolume = {volume: 0, muffled: false};
	var song = null; // {src, buffer, source (what plays it now), startedAt (the context's time at its start)}
	var loadingSong = null; // the src that is being loaded
	function musicOutput() {
		if (music) return music;
		var context = new (window.AudioContext || window.webkitAudioContext)({sampleRate: MUSIC_RATE});
		var filter = context.createBiquadFilter();
		filter.type = 'lowpass';
		var gain = context.createGain();
		filter.connect(gain);
		gain.connect(context.destination);
		music = {context: context, filter: filter, gain: gain};
		applyMusicVolume();
		return music;
	}
	function applyMusicVolume() {
		if (!music) return;
		var now = music.context.currentTime;
		music.gain.gain.setTargetAtTime(musicVolume.volume, now, 0.15);
		music.filter.frequency.setTargetAtTime(musicVolume.muffled ? MUFFLED_FREQUENCY : 20000, now, 0.15);
	}
	function stopSong() {
		if (!song || !song.source) return;
		song.source.stop();
		song.source.disconnect();
		song.source = null;
	}
	// The song (loaded) from `position` s on.
	function startSong(position) {
		var output = musicOutput();
		stopSong();
		if (output.context.state === 'suspended') output.context.resume();
		if (position >= song.buffer.duration) return;
		var source = output.context.createBufferSource();
		source.buffer = song.buffer;
		source.connect(output.filter);
		source.start(0, position);
		song.source = source;
		song.startedAt = output.context.currentTime - position;
	}
	function loadSong(file, position) {
		var asked = performance.now();
		loadingSong = file;
		var request = new XMLHttpRequest();
		request.open('GET', file);
		request.responseType = 'arraybuffer';
		function failed(why) {
			console.warn('Career-Convoy jukebox: ' + file + ' ' + why);
			if (loadingSong === file) loadingSong = null;
		}
		request.onload = function () {
			if (loadingSong !== file) return;
			if (!request.response || !request.response.byteLength) return failed('came empty');
			musicOutput().context.decodeAudioData(request.response, function (buffer) {
				if (loadingSong !== file) return;
				loadingSong = null;
				stopSong();
				song = {src: file, buffer: buffer, source: null, startedAt: 0};
				startSong(position + (performance.now() - asked) / 1000);
			}, function () { failed("can't be decoded"); });
		};
		request.onerror = function () { failed("can't be loaded"); };
		request.send();
	}
	onHook('CareerConvoyMusic', function (event, data) {
		if (!data || typeof data.src !== 'string' || !/^\/ui\/careerConvoy\/casino\/jukebox\/music\/[^\/]+$/.test(data.src)) {
			loadingSong = null;
			stopSong();
			song = null;
			return;
		}
		var position = Math.max(0, Number(data.position) || 0);
		if (song && song.src === data.src) {
			var playing = music.context.currentTime - song.startedAt;
			if (!song.source || Math.abs(playing - position) > MUSIC_DRIFT) startSong(position);
			else if (music.context.state === 'suspended') music.context.resume();
		} else if (loadingSong !== data.src) {
			stopSong();
			song = null;
			loadSong(data.src, position);
		}
	});
	onHook('CareerConvoyMusicVolume', function (event, data) {
		musicVolume = {volume: Math.max(0, Math.min(1, Number(data && data.volume) || 0)), muffled: !!(data && data.muffled)};
		applyMusicVolume();
	});
	$scope.$on('$destroy', function () {
		stopSong();
		song = null;
		loadingSong = null;
		if (music) music.context.close();
		music = null;
	});

	// choosing the save on join (saveChoice.lua): the list, or a form with a name (a new save, or
	// another name for one). Lua sends the dialog again after a rename, or with a message when the
	// name doesn't work: then the form stays as it is.
	$scope.saveForm = {mode: 'list', selected: null, folder: null, name: ''};
	function saveChoice(command) {
		bngApi.engineLua('if careerConvoy_saveChoice then careerConvoy_saveChoice.' + command + ' end');
	}
	function luaText(text) { return '"' + encodeURIComponent(String(text)) + '"'; }
	function showSaves() {
		var saves = $scope.dialog && $scope.dialog.saves;
		if (!saves) {
			if ($scope.saveForm.mode !== 'list') setTyping(false);
			$scope.saveForm.mode = 'list';
			return;
		}
		saveChoice('uiShown()');
		if (saves.message && $scope.saveForm.mode !== 'list') return;
		setTyping(false);
		$scope.saveForm.selected = saves.selected;
		if ($scope.hasSaves()) $scope.saveForm.mode = 'list';
		else $scope.newSave();
	}
	$scope.hasSaves = function () {
		var saves = $scope.dialog && $scope.dialog.saves;
		return !!(saves && saves.list && saves.list.length);
	};
	function openSaveForm(mode, folder, name) {
		$scope.dialog.saves.message = null;
		$scope.saveForm.mode = mode;
		$scope.saveForm.folder = folder;
		$scope.saveForm.name = name;
	}
	$scope.newSave = function () { openSaveForm('new', null, $scope.dialog.saves.newName); };
	$scope.renameSave = function (save, event) {
		event.stopPropagation();
		openSaveForm('rename', save.folder, save.name);
	};
	$scope.closeSaveForm = function () {
		setTyping(false);
		$scope.saveForm.mode = 'list';
	};
	$scope.confirmSaveForm = function () {
		var form = $scope.saveForm;
		if (form.mode === 'new') saveChoice('uiCreate(' + luaText(form.name) + ')');
		else saveChoice('uiRename(' + luaText(form.folder) + ', ' + luaText(form.name) + ')');
	};
	$scope.playSave = function () { saveChoice('uiPlay(' + luaText($scope.saveForm.selected) + ')'); };
	$scope.saveMoney = function (save) { return '$' + Number(save.money).toLocaleString('en-US'); };
	$scope.saveCars = function (save) { return save.cars + (save.cars === 1 ? ' car' : ' cars'); };
	// the day it was last played, DD-MM-YYYY in the player's time zone (the save has it in UTC)
	$scope.saveDate = function (save) {
		var date = new Date(save.date);
		if (isNaN(date)) return '';
		function twoDigits(number) { return ('0' + number).slice(-2); }
		return twoDigits(date.getDate()) + '-' + twoDigits(date.getMonth() + 1) + '-' + date.getFullYear();
	};

	// license shop (licenses.lua): "Buy" next to a license; the dialog stays open and Lua updates it
	$scope.buy = function (item) {
		bngApi.engineLua('if careerConvoy_licenses then careerConvoy_licenses.uiBuy(' +
			JSON.stringify(String(item.buy)) + ') end');
	};

	// the casino's cashier (chips.lua): pick an amount, then buy or cash out; Lua updates the dialog
	$scope.cashierAmounts = [10, 100, 1000, 10000, 100000];
	$scope.cashier = {amount: 100};
	$scope.canBuy = function () {
		var cashier = $scope.dialog && $scope.dialog.cashier;
		if (!cashier || cashier.buying) return false;
		return cashier.cash === null || cashier.cash === undefined || cashier.cash >= $scope.cashier.amount * cashier.price;
	};
	$scope.cashierBuy = function () {
		bngApi.engineLua('if careerConvoy_chips then careerConvoy_chips.uiBuy(' + Number($scope.cashier.amount) + ') end');
	};
	$scope.cashierCashOut = function (amount) {
		bngApi.engineLua('if careerConvoy_chips then careerConvoy_chips.uiCashOut(' + Number(amount) + ') end');
	};

	// cash bag (cashJobs.lua): a bundle (at the vault: a bag, with its amount) is grabbed with the
	// mouse and dropped onto the right side; each one dropped there goes to Lua, which sends the bag
	// again (or closes it when it is done)
	var BAG_TILES_MAX = 20; // tiles shown at once; more: a count next to them
	$scope.bagTiles = function () {
		var bag = $scope.dialog && $scope.dialog.bag;
		if (!bag) return [];
		if (bag.amounts) return bag.amounts.slice(0, BAG_TILES_MAX);
		return new Array(Math.max(0, Math.min(bag.left, BAG_TILES_MAX)));
	};
	var dragged = null; // {ghost, overlay}
	function moveGhost(event) {
		if (!dragged) return;
		dragged.ghost.style.left = event.clientX + 'px';
		dragged.ghost.style.top = event.clientY + 'px';
	}
	function dropBundle(event) {
		document.removeEventListener('mousemove', moveGhost);
		document.removeEventListener('mouseup', dropBundle);
		if (!dragged) return;
		var overlay = dragged.overlay;
		if (dragged.ghost.parentNode) dragged.ghost.parentNode.removeChild(dragged.ghost);
		dragged = null;
		var target = overlay && overlay.querySelector('.convoy-menu-bag-to');
		var rect = target && target.getBoundingClientRect();
		if (!rect || event.clientX < rect.left || event.clientX > rect.right || event.clientY < rect.top || event.clientY > rect.bottom) return;
		$scope.$evalAsync(function () {
			var bag = $scope.dialog && $scope.dialog.bag;
			if (bag && bag.left > 0) bag.left -= 1;
			if (bag && bag.amounts) bag.amounts.shift();
		});
		bngApi.engineLua('if careerConvoy_cashJobs then careerConvoy_cashJobs.uiBagDragged() end');
	}
	$scope.grab = function (event) {
		if (event.button !== 0 || dragged) return;
		event.preventDefault();
		var overlay = event.currentTarget.closest('.convoy-menu-overlay');
		var ghost = event.currentTarget.cloneNode(true);
		ghost.setAttribute('class', 'convoy-menu-bag-item convoy-menu-bag-ghost');
		(overlay || document.body).appendChild(ghost);
		dragged = {ghost: ghost, overlay: overlay};
		moveGhost(event);
		document.addEventListener('mousemove', moveGhost);
		document.addEventListener('mouseup', dropBundle);
	};
	$scope.$on('$destroy', function () {
		document.removeEventListener('mousemove', moveGhost);
		document.removeEventListener('mouseup', dropBundle);
	});

	// click on the steering-wheel logo: show the welcome dialog again
	$scope.showWelcome = function () {
		bngApi.engineLua('if careerConvoy_welcome then careerConvoy_welcome.show(true) end');
	};

	//== Players tab ==
	var STATUS_TEXT = {mission: "Mission", walking: "On foot", loading: "Loading"};
	$scope.statusText = function (status) { return STATUS_TEXT[status] || ""; };
	function players(command) {
		bngApi.engineLua('if careerConvoy_players then careerConvoy_players.' + command + ' end');
	}
	function quote(name) { return JSON.stringify(String(name)); }
	$scope.navigate = function (name) { players('uiNavigate(' + quote(name) + ')'); };
	$scope.stopNavigate = function () { players('uiStopNavigate()'); };
	$scope.watch = function (name) { players('uiWatch(' + quote(name) + ')'); };
	$scope.back = function () { players('uiBack()'); };
	$scope.teleport = function (name) { players('uiTeleport(' + quote(name) + ')'); };

	// menu key (default F7, see menu.lua): collapse/expand
	onHook('CareerConvoyToggle', function () {
		$scope.$evalAsync(function () { $scope.toggleCollapsed(); });
	});

	//== Settings (Traffic / Options tabs) ==
	var SEND_DELAY = 600;   // ms of quiet after the last click, then send
	var PENDING_MAX = 4;    // s: afterwards show the server value again if nothing came back
	var pending = {};       // key -> {value, age, timer}

	function field(key) { return key.split('.')[1]; }

	$scope.canEdit = function () {
		return !!($scope.state && $scope.state.settings && $scope.state.settings.canEdit);
	};

	$scope.value = function (key) {
		if (pending[key]) return pending[key].value;
		var settings = ($scope.state && $scope.state.settings) || {};
		return settings[field(key)];
	};

	function sendSetting(key, value) {
		var luaValue = (typeof value === "boolean") ? (value ? "true" : "false") : Number(value);
		bngApi.engineLua('if careerConvoy_menu then careerConvoy_menu.uiSetSetting("' + key + '", ' + luaValue + ') end');
	}

	function setPending(key, value, delay) {
		var entry = pending[key] || {};
		if (entry.timer) clearTimeout(entry.timer);
		entry.value = value; entry.age = 0;
		entry.timer = setTimeout(function () { entry.timer = null; sendSetting(key, entry.value); }, delay);
		pending[key] = entry;
	}

	$scope.step = function (key, delta, minimum, maximum) {
		if (!$scope.canEdit()) return;
		var current = Number($scope.value(key)) || 0;
		setPending(key, Math.max(minimum, Math.min(maximum, current + delta)), SEND_DELAY);
	};

	// Options tab: one switch each. `invert`: the setting says the opposite of the label
	// (ghost = no collision).
	$scope.OPTIONS = [
		{key: 'client.remoteVehicleGhost', label: "Collision with other players' cars", invert: true},
		{key: 'client.remoteUnicycleGhost', label: 'Collision with players on foot', invert: true},
		{key: 'server.trafficSignalSync', label: 'Synced traffic lights'},
		{key: 'client.showPlayerStatus', label: 'Player status on name tags'},
	];
	$scope.optionOn = function (option) { return option.invert ? !$scope.value(option.key) : !!$scope.value(option.key); };

	$scope.toggle = function (key) {
		if (!$scope.canEdit()) return;
		setPending(key, !$scope.value(key), 0);
	};

	$scope.setAggression = function (level) {
		if (!$scope.canEdit()) return;
		setPending('client.trafficAggression', level, 0);
	};

	$scope.aggression = function () {
		var value = Number($scope.value('client.trafficAggression'));
		if (!value) return "game";
		if (value < 0.22) return "careful";
		if (value < 0.4) return "normal";
		return "fast";
	};

	// Traffic table: the setting per player and the server's limit for a row ('road' / 'parked')
	$scope.trafficKey = function (kind) { return kind === 'road' ? 'client.roadTraffic' : 'client.parkedTraffic'; };
	$scope.totalKey = function (kind) { return kind === 'road' ? 'server.roadTrafficTotal' : 'server.parkedTrafficTotal'; };

	// "You: 5 driving, 8 parked · 3 online" – what this player gets now (the server limit shared,
	// at most the cars loaded at the join); "· rejoin for more" only when the share is bigger
	$scope.trafficNote = function () {
		var settings = ($scope.state && $scope.state.settings) || {};
		var more = false;
		function gets(share, pool) {
			if (typeof share !== "number") return "?";
			if (typeof pool !== "number") return share;
			if (share > pool) more = true;
			return Math.min(share, pool);
		}
		var text = "You: " + gets(settings.shareRoad, settings.poolRoad) + " driving, " + gets(settings.shareParked, settings.poolParked) +
			" parked · " + (settings.players || 1) + " online";
		return more ? text + " · rejoin for more" : text;
	};
	// lengths that were just set but not confirmed by the server yet: {day, night, age, timer}
	$scope.pending = null;

	// the next value of LENGTHS above (direction 1) or below (-1) `minutes`; at the ends it stays
	function nextLength(minutes, direction) {
		var index;
		if (direction > 0) {
			for (index = 0; index < LENGTHS.length; index++) if (LENGTHS[index] > minutes) return LENGTHS[index];
			return LENGTHS[LENGTHS.length - 1];
		}
		for (index = LENGTHS.length - 1; index >= 0; index--) if (LENGTHS[index] < minutes) return LENGTHS[index];
		return LENGTHS[0];
	}

	// 50 -> "50 min", 90 -> "1 h 30", 120 -> "2 h"
	$scope.lengthText = function (minutes) {
		if (minutes < 60) return minutes + " min";
		var hours = Math.floor(minutes / 60), restMinutes = minutes % 60;
		return hours + " h" + (restMinutes ? " " + pad(restMinutes) : "");
	};

	function pad(number) { return (number < 10 ? "0" : "") + number; }

	$scope.clock = function () {
		var state = $scope.state;
		if (!state || typeof state.hour !== "number") return "--:--";
		var total = Math.floor(state.hour * 60 + 0.5) % (24 * 60);
		return pad(Math.floor(total / 60)) + ":" + pad(total % 60);
	};

	$scope.phaseText = function () {
		var state = $scope.state;
		if (!state || typeof state.hour !== "number") return "";
		var phase = state.isDay ? "Day" : "Night";
		if (state.paused) return phase + " · paused";
		if (state.realtime) return phase + " · real time";
		if (!state.running) return phase + " · stopped";
		if (typeof state.secondsToSwitch !== "number") return phase;
		var minutesLeft = Math.max(0, Math.round(state.secondsToSwitch / 60));
		return phase + " · " + (state.isDay ? "night" : "day") + " in " + (minutesLeft < 1 ? "< 1" : minutesLeft) + " min";
	};

	$scope.lengths = function () {
		var state = $scope.state || {};
		var pendingLengths = $scope.pending;
		return {
			day: pendingLengths ? pendingLengths.day : (state.dayMinutes || 0),
			night: pendingLengths ? pendingLengths.night : (state.nightMinutes || 0)
		};
	};

	// time controls: lua/ge/extensions/careerConvoy/environment.lua
	function timeControl(command) {
		bngApi.engineLua('if careerConvoy_environment then careerConvoy_environment.' + command + ' end');
	}

	$scope.shift = function (delta) {
		if (!$scope.state || !$scope.state.canControl) return;
		timeControl('uiShiftHour(' + Number(delta) + ')');
	};

	$scope.setHour = function (hour) {
		if (!$scope.state || !$scope.state.canControl) return;
		timeControl('uiSetHour(' + Number(hour) + ')');
	};

	// "run", "pause" or "real" (real time)
	$scope.clockMode = function () {
		var state = $scope.state || {};
		if (state.realtime) return "real";
		return state.paused ? "pause" : "run";
	};

	// Pause also ends real time (the server stops the clock at the real time).
	$scope.setClockMode = function (mode) {
		if (!$scope.state || !$scope.state.canControl) return;
		var current = $scope.clockMode();
		if (mode === current) return;
		if (mode === "real") timeControl('uiSetRealtime(true)');
		else if (mode === "pause") timeControl('uiSetPaused(true)');
		else if (current === "real") timeControl('uiSetRealtime(false)');
		else timeControl('uiSetPaused(false)');
	};

	// direction 1 (+) or -1 (−); sent once the clicks stop (SEND_DELAY)
	$scope.changeLength = function (which, direction) {
		if (!$scope.state || !$scope.state.canControl) return;
		var current = $scope.lengths();
		var pendingLengths = $scope.pending || {day: current.day, night: current.night};
		if (pendingLengths.timer) clearTimeout(pendingLengths.timer);
		pendingLengths[which] = nextLength(Number(pendingLengths[which]) || 0, direction);
		pendingLengths.age = 0;
		pendingLengths.timer = setTimeout(function () {
			pendingLengths.timer = null;
			timeControl('uiSetLengths(' + pendingLengths.day + ',' + pendingLengths.night + ')');
		}, SEND_DELAY);
		$scope.pending = pendingLengths;
	};

	onHook('CareerConvoyState', function (event, data) {
		$scope.$evalAsync(function () {
			$scope.state = data || null;
			// the server confirmed settings: remove pending values that are correct now
			var settings = (data && data.settings) || {};
			Object.keys(pending).forEach(function (key) {
				var entry = pending[key];
				if (!entry.timer && settings[field(key)] === entry.value) delete pending[key];
			});
			// the server confirmed (or rejected) the new lengths: show the server's values again
			if ($scope.pending && !$scope.pending.timer && data && data.dayMinutes === $scope.pending.day && data.nightMinutes === $scope.pending.night) {
				$scope.pending = null;
			}
		});
	});

	// if the server doesn't apply a change, show the real value again after 3 s;
	// every 2 s: still visible (keeps the state coming, see reportVisible)
	var ticks = 0;
	var pendingTimer = setInterval(function () {
		ticks++;
		if (ticks % 2 === 0 && !$scope.collapsed) reportVisible(true);
		if ($scope.pending && !$scope.pending.timer) {
			$scope.pending.age = ($scope.pending.age || 0) + 1;
			if ($scope.pending.age > 3) $scope.$evalAsync(function () { $scope.pending = null; });
		}
		Object.keys(pending).forEach(function (key) {
			var entry = pending[key];
			if (entry.timer) return;
			entry.age = (entry.age || 0) + 1;
			if (entry.age > PENDING_MAX) $scope.$evalAsync(function () { delete pending[key]; });
		});
	}, 1000);
	$scope.$on('$destroy', function () { clearInterval(pendingTimer); reportVisible(false); });

	reportVisible(!$scope.collapsed);
	bngApi.engineLua('if careerConvoy_menu then careerConvoy_menu.uiRequest() end');
	// fetch an open dialog (e.g. if it arrived while the main menu had hidden the apps)
	bngApi.engineLua('if careerConvoy_welcome then careerConvoy_welcome.uiRequestDialog() end');
	// and an open casino game
	bngApi.engineLua('if careerConvoy_casinoGames then careerConvoy_casinoGames.uiRequest() end');
	bngApi.engineLua('if careerConvoy_jukebox then careerConvoy_jukebox.uiRequest() end');
}]);
