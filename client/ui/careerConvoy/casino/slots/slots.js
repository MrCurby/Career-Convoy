// Career-Convoy :: the casino's slot machine (the HTML page)
//
// Only shows the machine and sends the bet: the server spins and pays (Resources/Server/.../
// slots.lua). Talking to the menu window, the bar, the guide and the banner: ../casino.js.
//   in   the machine: chips, bets (the bets there are), reel (the strip of one reel, the server's),
//        pays [{line: [3 symbols], pays}] (highest first), spin (counts the spins), stops (where
//        each reel stopped, 1..#reel, in the middle row), bet, win (chips back), winLine (which of
//        pays won)
//   out  {type: 'bet', chips}  a spin
// Each reel shows the server's strip, LOOPS times over: a new spin turns it from the last loop
// down to the first (the symbols run down), each reel REEL_TIMES[n] long, and stops with the
// symbol the server chose in the middle row. The win shows once the last reel stands.
// Auto: AUTO spins one after the other with the same bet, until a big win (BIG_WIN times the
// bet), the chips run out or Stop. Sounds (casino.play): the reels tick while they turn, each one
// clunks when it stops, then a jingle for a win.

(function () {
	var LOOPS = 4;
	var REEL_TIMES = [1300, 1750, 2200]; // ms each reel turns
	var TICK_TIME = 75; // ms between two ticks of the turning reels
	var AUTO_PAUSE = 650; // ms between auto spins
	var BIG_WIN = 50; // an auto spin with this many times the bet stops auto
	var BANNER_WIN = 10; // a win of this many times the bet shows the banner
	var WORDS = {anySeven: 'ANY 7', anyBar: 'ANY BAR'};

	var strips = Array.prototype.slice.call(document.querySelectorAll('.strip'));
	var machine = null; // the last state the server sent
	var reelLength = 0;
	var tops = [0, 0, 0]; // each reel: the cell in its top row now
	var shownSpin = null; // the spin the reels show
	var spinning = false;
	var waitingForSpin = false; // a bet was sent, the spin hasn't come yet
	var betIndex = 0;
	var autoLeft = 0;

	//== Symbols ==============================================================

	function seven(color) {
		return '<text x="50" y="84" text-anchor="middle" font-family="Georgia, serif" font-weight="900" font-size="92" ' +
			'fill="' + color + '" stroke="#2a0d0d" stroke-width="4" paint-order="stroke">7</text>';
	}

	function barBlock(centerY) {
		return '<rect x="8" y="' + (centerY - 13) + '" width="84" height="26" rx="5" fill="#16181d"/>' +
			'<text x="50" y="' + (centerY + 7.5) + '" text-anchor="middle" font-family="Arial, sans-serif" font-weight="900" ' +
			'font-size="21" fill="#fdfcf7" letter-spacing="2">BAR</text>';
	}

	var SYMBOLS = {
		redSeven: seven('#d3192f'),
		blueSeven: seven('#1d5fc9'),
		bar: barBlock(50),
		doubleBar: barBlock(33) + barBlock(67),
		cherries: '<path d="M30 64 C38 40 52 22 70 12 M70 12 C66 34 68 50 70 62" stroke="#2e7d32" stroke-width="5" fill="none" stroke-linecap="round"/>' +
			'<path d="M70 12 C78 10 88 14 92 22 C82 24 74 20 70 12Z" fill="#43a047"/>' +
			'<circle cx="30" cy="70" r="18" fill="#c8102e"/><circle cx="70" cy="70" r="18" fill="#c8102e"/>' +
			'<circle cx="24" cy="63" r="5" fill="#ff8a95"/><circle cx="64" cy="63" r="5" fill="#ff8a95"/>',
		star: '<polygon points="50,6 62,38 96,38 68,58 79,92 50,72 21,92 32,58 4,38 38,38" fill="#f2b705" stroke="#9a6b00" stroke-width="3" stroke-linejoin="round"/>',
		diamond: '<polygon points="50,6 88,40 50,94 12,40" fill="#2a8fd8" stroke="#0d4f86" stroke-width="3" stroke-linejoin="round"/>' +
			'<polygon points="50,6 64,40 50,94 36,40" fill="#7cc4f5"/><path d="M12 40 H88" stroke="#0d4f86" stroke-width="3"/>',
		lemon: '<path d="M8 50 C14 22 40 14 62 18 C76 20 88 30 94 46 C88 74 60 86 38 82 C22 78 12 66 8 50Z" fill="#f4d22e" stroke="#b48d00" stroke-width="3"/>' +
			'<ellipse cx="38" cy="38" rx="12" ry="6" fill="#fff4a8" transform="rotate(-20 38 38)"/>'
	};

	function symbolSvg(name) {
		return '<svg viewBox="0 0 100 100" aria-label="' + name + '">' + (SYMBOLS[name] || '') + '</svg>';
	}

	//== The reels ============================================================

	function cellHeight() {
		return parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--cell'));
	}

	function setTop(reelIndex, top, time) {
		var strip = strips[reelIndex];
		strip.style.transition = time ? 'transform ' + time + 'ms cubic-bezier(0.12, 0.62, 0.3, 1.04)' : 'none';
		strip.style.transform = 'translateY(' + (-top * cellHeight()) + 'px)';
		tops[reelIndex] = top;
	}

	// The cell in the top row when `stop` (1..reelLength) is in the middle row, in loop `loop`.
	function topFor(stop, loop) {
		return ((stop - 2 + reelLength) % reelLength) + loop * reelLength;
	}

	function buildReels(reel) {
		reelLength = reel.length;
		var cells = '';
		for (var loop = 0; loop < LOOPS; loop++) {
			reel.forEach(function (symbol) { cells += '<div class="cell">' + symbolSvg(symbol) + '</div>'; });
		}
		// two more, so the last loop's rows below the top are filled too
		cells += '<div class="cell">' + symbolSvg(reel[0]) + '</div><div class="cell">' + symbolSvg(reel[1]) + '</div>';
		strips.forEach(function (strip, reelIndex) {
			strip.innerHTML = cells;
			setTop(reelIndex, topFor(1 + reelIndex * 7, 0), 0);
		});
	}

	// Turn the reels to `stops`, then `done`.
	function spinTo(stops, done) {
		spinning = true;
		updateControls();
		document.getElementById('payline').className = 'payline';
		markWinLine(null);
		var ticking = setInterval(function () { casino.play('tick'); }, TICK_TIME);
		strips.forEach(function (strip, reelIndex) {
			// from the same place in the last loop down to the stop in the first
			setTop(reelIndex, tops[reelIndex] % reelLength + (LOOPS - 1) * reelLength, 0);
			void strip.offsetWidth;
			strip.classList.add('spinning');
			setTop(reelIndex, topFor(stops[reelIndex], 0), REEL_TIMES[reelIndex]);
			setTimeout(function () { strip.classList.remove('spinning'); }, REEL_TIMES[reelIndex] - 250);
			setTimeout(function () { casino.play('stop'); }, REEL_TIMES[reelIndex] - 120);
		});
		setTimeout(function () { clearInterval(ticking); }, REEL_TIMES[REEL_TIMES.length - 1] - 200);
		setTimeout(function () {
			spinning = false;
			done();
		}, REEL_TIMES[REEL_TIMES.length - 1] + 80);
	}

	//== The paytable =========================================================

	function payCell(name) {
		if (name === 'any') return '<div class="pay-symbol blank"></div>';
		if (WORDS[name]) return '<div class="pay-symbol word">' + WORDS[name] + '</div>';
		return '<div class="pay-symbol">' + symbolSvg(name) + '</div>';
	}

	function showPaytable() {
		var bet = currentBet();
		document.getElementById('payRows').innerHTML = machine.pays.map(function (win) {
			return '<div class="pay-row">' + win.line.map(payCell).join('') +
				'<div class="pay-amount">' + casino.formatted(win.pays * bet) + '</div></div>';
		}).join('');
	}

	function markWinLine(winLine) {
		document.querySelectorAll('.pay-row').forEach(function (row, rowIndex) {
			row.classList.toggle('won', winLine === rowIndex + 1);
		});
	}

	//== Bet, spin and auto ===================================================

	function currentBet() {
		return machine ? machine.bets[betIndex] : 0;
	}

	function showChips(count) {
		document.getElementById('chips').textContent = casino.formatted(count);
	}

	function updateControls() {
		var bets = machine ? machine.bets : [];
		var chips = machine ? machine.chips : 0;
		var running = spinning || waitingForSpin;
		var auto = autoLeft > 0;
		document.getElementById('bet').textContent = casino.formatted(currentBet());
		document.getElementById('betDown').disabled = running || auto || betIndex <= 0;
		document.getElementById('betUp').disabled = running || auto || betIndex >= bets.length - 1;
		document.getElementById('spinButton').disabled = running || auto || !machine || currentBet() > chips;
		document.querySelectorAll('[data-auto]').forEach(function (button) {
			button.disabled = running || !machine || currentBet() > chips;
		});
		document.getElementById('autoButtons').hidden = auto;
		var stop = document.getElementById('stopButton');
		stop.hidden = !auto;
		stop.textContent = 'Stop (' + autoLeft + ')';
	}

	function spin() {
		if (!machine || spinning || waitingForSpin || currentBet() > machine.chips) {
			autoLeft = 0;
			updateControls();
			return;
		}
		waitingForSpin = true;
		casino.play('click');
		casino.hideBanner();
		document.getElementById('win').textContent = '0';
		showChips(machine.chips - currentBet());
		updateControls();
		casino.post({type: 'bet', chips: currentBet()});
	}

	function changeBet(step) {
		betIndex = Math.max(0, Math.min(machine.bets.length - 1, betIndex + step));
		casino.play('chip');
		showPaytable();
		updateControls();
	}

	// The reels stand: show what the spin won, then the next auto spin.
	function showWin() {
		var win = machine.win || 0;
		var bet = machine.bet || 1;
		showChips(machine.chips);
		document.getElementById('win').textContent = casino.formatted(win);
		if (win > 0) {
			document.getElementById('payline').className = 'payline won';
			markWinLine(machine.winLine);
		}
		if (win >= bet * 250) casino.showBanner('Jackpot! +' + casino.formatted(win));
		else if (win >= bet * BANNER_WIN) casino.showBanner('Big win! +' + casino.formatted(win));
		if (win >= bet * BANNER_WIN) casino.play('bigWin');
		else if (win > 0) casino.play('win');
		if (autoLeft > 0) {
			autoLeft--;
			if (win >= bet * BIG_WIN) autoLeft = 0;
			if (autoLeft > 0) setTimeout(spin, AUTO_PAUSE + (win > 0 ? 500 : 0));
		}
		updateControls();
	}

	function receive(state) {
		var first = !machine;
		machine = state;
		if (first) {
			buildReels(state.reel);
			// the bet of the last spin, else the smallest
			var lastBet = state.bets.indexOf(state.bet);
			betIndex = lastBet >= 0 ? lastBet : 0;
		}
		showPaytable();
		if (first || state.spin === shownSpin || !state.stops) {
			// nothing new to turn (the first state, or a spin that was refused)
			if (first && state.stops) {
				state.stops.forEach(function (stop, reelIndex) { setTop(reelIndex, topFor(stop, 0), 0); });
			}
			shownSpin = state.spin;
			waitingForSpin = false;
			if (!first) autoLeft = 0;
			showChips(state.chips);
			updateControls();
			return;
		}
		shownSpin = state.spin;
		waitingForSpin = false;
		spinTo(state.stops, showWin);
	}

	document.getElementById('betDown').addEventListener('click', function () { changeBet(-1); });
	document.getElementById('betUp').addEventListener('click', function () { changeBet(1); });
	document.getElementById('spinButton').addEventListener('click', spin);
	document.querySelectorAll('[data-auto]').forEach(function (button) {
		button.addEventListener('click', function () {
			autoLeft = Number(button.dataset.auto);
			spin();
		});
	});
	document.getElementById('stopButton').addEventListener('click', function () {
		casino.play('click');
		autoLeft = 0;
		updateControls();
	});
	document.addEventListener('keydown', function (event) {
		if (event.code === 'Space' && document.getElementById('guide').hidden) {
			event.preventDefault();
			if (autoLeft === 0) spin();
		}
	});
	window.addEventListener('resize', function () {
		strips.forEach(function (strip, reelIndex) { setTop(reelIndex, tops[reelIndex], 0); });
	});

	updateControls();
	casino.start(receive);
})();
