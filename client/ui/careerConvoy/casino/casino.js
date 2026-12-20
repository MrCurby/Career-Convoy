// Career-Convoy :: what every casino game page needs (each game's page loads it before its own)
//
// A game page runs in a frame of the Career-Convoy menu window and talks to it by postMessage
// (see app.js there): the game's state comes in ({type: 'state', state, guideSeen, volume}); the
// page sends {type: 'ready'} once it is loaded, {type: 'close'} (the ✕ in the bar),
// {type: 'guideSeen'} (the guide was closed: it no longer opens by itself), {type: 'volume',
// volume} (the speaker button), {type: 'typing', typing} (a text field got or lost the keyboard:
// the game then lets keys through to it) and its own moves ({type: 'bet', chips}, {type: 'action', action,
// value, text}: value a number, text a short text).
// The page has a bar with #volumeButton, #helpButton and #closeButton, a guide #guide with
// #guideClose and a banner #banner. casino.start(onState) wires them up: onState(state) gets every
// state; the guide opens by itself with the first one if the player hasn't closed it before, and a
// note from the server (state.message: "Not enough chips.") shows in the banner for a moment.
//
// Lists from the server: casino.list(value) (the server sends an empty one as an object).
//
// Chips: casino.CHIP_VALUES, the chips there are; chipElement(value) one of them, chipsOf(count) the
// chips that make up a count (the look: ../casino.css).
//
// Playing cards: cardElement(code) a card face down ("AS", "10H"; null: none yet), setCardFace(element,
// code) what it shows (the look: ../casino.css).
//
// Sounds: casino.play(name) plays one of SOUNDS, made right here with the browser's Web Audio (no
// sound files). The speaker button steps through VOLUME_ORDER (loud, quiet, off); the menu window
// keeps the choice for every casino game (casinoVolume in state.json).

var casino = (function () {
	var VOLUMES = {loud: 0.8, quiet: 0.3, off: 0};
	var VOLUME_ORDER = ['loud', 'quiet', 'off'];
	var NOTE_TIME = 3500; // ms a note from the server shows
	var SPEAKER = '<path d="M3 9h4l5-4v14l-5-4H3z" fill="currentColor"/>';
	var VOLUME_ICONS = {
		loud: SPEAKER + '<path d="M15 8.5a4.5 4.5 0 0 1 0 7M17.5 6a8 8 0 0 1 0 12" stroke="currentColor" stroke-width="2" fill="none" stroke-linecap="round"/>',
		quiet: SPEAKER + '<path d="M15 8.5a4.5 4.5 0 0 1 0 7" stroke="currentColor" stroke-width="2" fill="none" stroke-linecap="round"/>',
		off: SPEAKER + '<path d="M15 9l6 6M21 9l-6 6" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>'
	};
	var VOLUME_TITLES = {loud: 'Sound: loud', quiet: 'Sound: quiet', off: 'Sound: off'};

	var volume = 'loud';
	var audio = null; // the AudioContext, made with the first sound
	var output = null; // its gain: the volume

	function post(message) {
		if (window.parent && window.parent !== window) window.parent.postMessage(message, '*');
	}

	function formatted(count) {
		return Number(count || 0).toLocaleString('en-US');
	}

	//== Chips ================================================================

	var CHIP_VALUES = [1, 5, 25, 100, 500, 1000, 5000, 25000];

	// 25000 -> "25K"
	function shortValue(value) {
		return value >= 1000 ? (value / 1000) + 'K' : String(value);
	}

	function chipElement(value, tag) {
		var chip = document.createElement(tag || 'div');
		chip.className = 'chip value-' + value;
		chip.innerHTML = '<span>' + shortValue(value) + '</span>';
		return chip;
	}

	// The chips that make up `count`, biggest first (at most 12).
	function chipsOf(count) {
		var result = [];
		for (var index = CHIP_VALUES.length - 1; index >= 0; index--) {
			while (count >= CHIP_VALUES[index] && result.length < 12) {
				result.push(CHIP_VALUES[index]);
				count -= CHIP_VALUES[index];
			}
		}
		return result;
	}

	//== Playing cards ========================================================

	var SUITS = {S: '\u2660', H: '\u2665', D: '\u2666', C: '\u2663'};

	function faceHtml(code) {
		var rank = code.slice(0, -1);
		var suit = SUITS[code.slice(-1)] || '';
		var corner = '<span class="rank">' + rank + '</span><span class="suit">' + suit + '</span>';
		var middle = /[JQK]/.test(rank)
			? '<div class="pip face">' + rank + '<small>' + suit + '</small></div>'
			: '<div class="pip">' + suit + '</div>';
		return '<div class="corner top">' + corner + '</div>' + middle + '<div class="corner bottom">' + corner + '</div>';
	}

	// Shows card `code` ("AS", "10H"; null: none, the face stays empty) on a card's face.
	function setCardFace(element, code) {
		var face = element.querySelector('.card-face');
		face.className = 'card-face' + (/[HD]$/.test(code || '') ? ' red' : '');
		face.innerHTML = code ? faceHtml(code) : '';
	}

	// A card, face down (it turns over when it loses .face-down); the look: ../casino.css.
	function cardElement(code) {
		var element = document.createElement('div');
		element.className = 'card face-down';
		element.innerHTML = '<div class="card-inner"><div class="card-face"></div><div class="card-back"></div></div>';
		setCardFace(element, code);
		return element;
	}

	// A list from the server: the server sends an empty one as an object ({}), which becomes [].
	function list(value) {
		return Array.isArray(value) ? value : [];
	}

	//== The page =============================================================

	function openGuide(open) {
		document.getElementById('guide').hidden = !open;
	}

	function hideBanner() {
		document.getElementById('banner').className = 'banner';
	}

	// The banner over the game; kind: '' (gold), 'lose' or 'push'.
	function showBanner(text, kind) {
		var banner = document.getElementById('banner');
		banner.textContent = text;
		banner.className = 'banner shown ' + (kind || '');
	}

	//== Sounds ===============================================================

	function audioContext() {
		if (!audio) {
			var Context = window.AudioContext || window.webkitAudioContext;
			if (!Context) return null;
			audio = new Context();
			output = audio.createGain();
			output.connect(audio.destination);
		}
		output.gain.value = VOLUMES[volume];
		if (audio.state === 'suspended') audio.resume();
		return audio;
	}

	// A tone from `start` (s) for `length` s: options type (wave), gain, slideTo (Hz at the end).
	function tone(frequency, start, length, options) {
		var oscillator = audio.createOscillator();
		var envelope = audio.createGain();
		oscillator.type = options.type || 'sine';
		oscillator.frequency.setValueAtTime(frequency, start);
		if (options.slideTo) oscillator.frequency.exponentialRampToValueAtTime(options.slideTo, start + length);
		envelope.gain.setValueAtTime(0.0001, start);
		envelope.gain.exponentialRampToValueAtTime(options.gain || 0.2, start + 0.008);
		envelope.gain.exponentialRampToValueAtTime(0.0001, start + length);
		oscillator.connect(envelope);
		envelope.connect(output);
		oscillator.start(start);
		oscillator.stop(start + length + 0.02);
	}

	// A burst of noise through a band filter: options frequency (of the filter), sweepTo (the filter's
	// frequency at the end), sharpness (the filter's Q: high rings like a hard body; default 0.8),
	// gain, attack (s until it is loudest; else at once).
	function noise(start, length, options) {
		var samples = Math.ceil(audio.sampleRate * length);
		var buffer = audio.createBuffer(1, samples, audio.sampleRate);
		var data = buffer.getChannelData(0);
		for (var sample = 0; sample < samples; sample++) data[sample] = Math.random() * 2 - 1;
		var source = audio.createBufferSource();
		var filter = audio.createBiquadFilter();
		var envelope = audio.createGain();
		source.buffer = buffer;
		filter.type = 'bandpass';
		filter.frequency.setValueAtTime(options.frequency || 2000, start);
		if (options.sweepTo) filter.frequency.exponentialRampToValueAtTime(options.sweepTo, start + length);
		filter.Q.value = options.sharpness || 0.8;
		if (options.attack) {
			envelope.gain.setValueAtTime(0.0001, start);
			envelope.gain.exponentialRampToValueAtTime(options.gain || 0.3, start + options.attack);
		} else {
			envelope.gain.setValueAtTime(options.gain || 0.3, start);
		}
		envelope.gain.exponentialRampToValueAtTime(0.0001, start + length);
		source.connect(filter);
		filter.connect(envelope);
		envelope.connect(output);
		source.start(start);
	}

	// A small hard ball hitting wood: a sharp click and the short ring of the wood (loudness: gain).
	function woodClack(start, gain) {
		var body = 1900 + Math.random() * 500;
		noise(start, 0.012, {frequency: 4500, gain: gain});
		noise(start, 0.045, {frequency: body, sharpness: 18, gain: gain * 2.2});
		noise(start, 0.03, {frequency: body * 1.7, sharpness: 14, gain: gain * 1.2});
	}

	// Notes one after the other, `step` s apart.
	function melody(frequencies, start, step, options) {
		frequencies.forEach(function (frequency, index) {
			tone(frequency, start + index * step, options.length || step * 1.6, options);
		});
	}

	var SOUNDS = {
		click: function (now) { tone(1100, now, 0.04, {type: 'square', gain: 0.05}); },
		chip: function (now) {
			noise(now, 0.04, {frequency: 4000, gain: 0.35});
			tone(2600, now, 0.07, {type: 'triangle', gain: 0.12});
			tone(3400, now + 0.025, 0.06, {type: 'triangle', gain: 0.08});
		},
		// a card slid over felt: soft noise that swells and fades, lower towards the end
		card: function (now) { noise(now, 0.28, {frequency: 1400, sweepTo: 500, gain: 0.22, attack: 0.07}); },
		flip: function (now) { noise(now, 0.07, {frequency: 3200, gain: 0.25}); noise(now + 0.09, 0.06, {frequency: 2600, gain: 0.2}); },
		tick: function (now) { noise(now, 0.025, {frequency: 1500, gain: 0.18}); },
		// the ball hopping between the pockets: a hard click on wood
		bounce: function (now) { woodClack(now, 0.18); },
		stop: function (now) {
			tone(150, now, 0.14, {type: 'sine', gain: 0.5, slideTo: 70});
			noise(now, 0.05, {frequency: 900, gain: 0.35});
		},
		win: function (now) { melody([523, 659, 784, 1047], now, 0.08, {type: 'triangle', gain: 0.2}); },
		bigWin: function (now) {
			melody([523, 659, 784, 1047, 784, 1047, 1319], now, 0.09, {type: 'triangle', gain: 0.2});
			[523, 659, 784, 1047].forEach(function (frequency) { tone(frequency, now + 0.65, 0.9, {type: 'triangle', gain: 0.1}); });
		},
		lose: function (now) { tone(260, now, 0.3, {type: 'triangle', gain: 0.15, slideTo: 170}); }
	};

	function play(name) {
		if (volume === 'off' || !SOUNDS[name] || !audioContext()) return;
		SOUNDS[name](audio.currentTime + 0.01);
	}

	function showVolume() {
		var button = document.getElementById('volumeButton');
		button.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true">' + VOLUME_ICONS[volume] + '</svg>';
		button.title = VOLUME_TITLES[volume];
		if (output) output.gain.value = VOLUMES[volume];
	}

	//== Start ================================================================

	// A note from the server shows for a moment; a banner the game shows meanwhile stays.
	function showNote(text) {
		showBanner(text, 'push');
		setTimeout(function () {
			if (document.getElementById('banner').textContent === text) hideBanner();
		}, NOTE_TIME);
	}

	function isTextField(element) {
		return element.tagName === 'TEXTAREA' || (element.tagName === 'INPUT' && /^(text|number|password|search)$/.test(element.type));
	}

	function start(onState) {
		var firstState = true; // the first state says whether the guide opens and the volume
		window.addEventListener('message', function (event) {
			var message = event.data || {};
			if (message.type !== 'state' || !message.state) return;
			if (firstState) {
				firstState = false;
				if (!message.guideSeen) openGuide(true);
				if (VOLUMES[message.volume] !== undefined) volume = message.volume;
				showVolume();
			}
			onState(message.state);
			if (typeof message.state.message === 'string') showNote(message.state.message);
		});
		document.getElementById('volumeButton').addEventListener('click', function () {
			volume = VOLUME_ORDER[(VOLUME_ORDER.indexOf(volume) + 1) % VOLUME_ORDER.length];
			showVolume();
			play('click');
			post({type: 'volume', volume: volume});
		});
		document.getElementById('helpButton').addEventListener('click', function () { openGuide(true); });
		document.getElementById('guideClose').addEventListener('click', function () {
			openGuide(false);
			post({type: 'guideSeen'});
		});
		document.getElementById('closeButton').addEventListener('click', function () { post({type: 'close'}); });
		document.addEventListener('focusin', function (event) {
			if (isTextField(event.target)) post({type: 'typing', typing: true});
		});
		document.addEventListener('focusout', function (event) {
			if (isTextField(event.target)) post({type: 'typing', typing: false});
		});
		showVolume();
		post({type: 'ready'});
	}

	return {
		post: post, list: list, formatted: formatted, openGuide: openGuide, showBanner: showBanner, hideBanner: hideBanner,
		play: play, start: start, CHIP_VALUES: CHIP_VALUES, shortValue: shortValue, chipElement: chipElement, chipsOf: chipsOf,
		cardElement: cardElement, setCardFace: setCardFace
	};
})();
