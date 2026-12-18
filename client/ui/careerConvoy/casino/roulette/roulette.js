// Career-Convoy :: the casino's roulette table (the HTML page)
//
// Only shows the table and sends what the player clicks: the server takes everyone's bets, spins
// and pays (Resources/Server/.../roulette.lua). Talking to the menu window, the bar, the chips, the
// guide and the banner: ../casino.js.
//   in   the table: chips, roundMax, betTime (s to bet from the first bet), phase ("waiting", "betting", "spinning", "result"),
//        secondsLeft (of the phase), spin (counts the spins), number (where the ball lands),
//        history (the last numbers, newest first), bets [{spot, chips, seat, mine}],
//        players [{seat, name, bet, win, you}], canRebet
//   out  {type: 'bet', chips, spot}  {type: 'action', action}  (clear, rebet)
// A spot is a set of numbers, named like the server names it: the numbers ("17", "17-20",
// "0-1-2-3") or a word ("red", "dozen1", "column1"). The board lies across: 0 on the left, then
// twelve columns of three numbers (3 on top), "2 to 1" on the right, the dozens and the even-money
// bets below. Where a click lands says the spot: on a number, on the line between two (split), on
// a crossing (corner), on the edge below a column of three (street) or below a line (six line).
// A new spin turns the wheel and the ball (CSS transitions) so the ball stops in the number's pocket
// when the server's spin time is up, hopping into it with a click on each hop; then the result shows.

(function () {
	var POCKETS = [0, 32, 15, 19, 4, 21, 2, 25, 17, 34, 6, 27, 13, 36, 11, 30, 8, 23, 10, 5, 24, 16, 33, 1, 20, 14, 31, 9, 22, 18, 29, 7, 28, 12, 35, 3, 26];
	var RED = [1, 3, 5, 7, 9, 12, 14, 16, 18, 19, 21, 23, 25, 27, 30, 32, 34, 36];
	var SEAT_COLORS = ['#e74c3c', '#3498db', '#2ecc71', '#f1c40f', '#9b59b6', '#e67e22', '#1abc9c', '#ff6eb4'];
	var EDGE = 0.22; // of a cell: this close to its edge, a click is on the line
	var SPIN_TIME = 6500; // ms the wheel turns at most (the server waits a bit longer)
	var DROP_AT = 0.7; // of the spin: the ball falls into the pockets
	var BOUNCES = [0, 240, 190, 310, 160, 120, 140, 170, 210, 260]; // ms between the ball's hops into its pocket
	// the fields below the numbers: [spot, x, y, width, height (in cells), label]
	var OUTSIDE = [
		['dozen1', 1, 3, 4, 0.8, '1st 12'], ['dozen2', 5, 3, 4, 0.8, '2nd 12'], ['dozen3', 9, 3, 4, 0.8, '3rd 12'],
		['low', 1, 3.8, 2, 0.8, '1-18'], ['even', 3, 3.8, 2, 0.8, 'Even'], ['red', 5, 3.8, 2, 0.8, ''],
		['black', 7, 3.8, 2, 0.8, ''], ['odd', 9, 3.8, 2, 0.8, 'Odd'], ['high', 11, 3.8, 2, 0.8, '19-36'],
		['column3', 13, 0, 1, 1, '2 to 1'], ['column2', 13, 1, 1, 1, '2 to 1'], ['column1', 13, 2, 1, 1, '2 to 1']
	];
	var MARKER = 28; // px: a player's chips on the board (roulette.css .marker)
	var MARKER_SMALL = 22; // px: the same when several don't fit side by side in a spot (.marker.small)
	var BOARD_WIDTH = 14; // cells
	var BOARD_HEIGHT = 4.6;

	var board = document.getElementById('board');
	var wheelDisc = document.getElementById('wheelDisc');
	var ballTrack = document.getElementById('ballTrack');
	var ball = document.getElementById('ball');
	var formatted = casino.formatted;

	var table = null; // the last state the server sent
	var cell = 56; // px of one number on the board
	var chipValue = 1; // the chip the player bets with
	var cells = {}; // number or outside spot -> its element
	var markerLayer = null;
	var deadline = 0; // performance.now() the phase ends
	var shownSpin = null; // the spin the wheel shows
	var landed = true; // the ball lies in its pocket (the result may show)
	var wheelTurn = 0; // degrees the wheel and the ball are turned now
	var ballTurn = 0;
	var spinTimers = [];

	//== Numbers and spots ====================================================

	function colorOf(number) {
		if (number === 0) return 'green';
		return RED.indexOf(number) >= 0 ? 'red' : 'black';
	}

	// The number at column `column` (0..11) and row `row` (0 top .. 2).
	function numberAt(column, row) {
		return column * 3 + (3 - row);
	}

	function columnOf(number) {
		return Math.ceil(number / 3) - 1;
	}

	function rowOf(number) {
		return 2 - (number - 1) % 3;
	}

	function spotName(numbers) {
		return numbers.slice().sort(function (first, second) { return first - second; }).join('-');
	}

	function numbersOf(spot) {
		var numbers = [];
		var number;
		if (/^[0-9-]+$/.test(spot)) return spot.split('-').map(Number);
		for (number = 1; number <= 36; number++) {
			var third = Number(spot.slice(-1));
			if ((spot === 'red' && colorOf(number) === 'red') || (spot === 'black' && colorOf(number) === 'black') ||
				(spot === 'odd' && number % 2 === 1) || (spot === 'even' && number % 2 === 0) ||
				(spot === 'low' && number <= 18) || (spot === 'high' && number > 18) ||
				(/^dozen/.test(spot) && Math.ceil(number / 12) === third) ||
				(/^column/.test(spot) && (number - 1) % 3 + 1 === third)) {
				numbers.push(number);
			}
		}
		return numbers;
	}

	// The spot under a point of the board (in cells), or null.
	function spotAt(pointX, pointY) {
		if (pointY >= 3 + EDGE || pointX >= 13 || pointX < 1 - EDGE) {
			for (var index = 0; index < OUTSIDE.length; index++) {
				var field = OUTSIDE[index];
				if (pointX >= field[1] && pointX < field[1] + field[3] && pointY >= field[2] && pointY < field[2] + field[4]) return field[0];
			}
			return pointX < 1 && pointY < 3 ? '0' : null;
		}
		var column = Math.floor(pointX - 1);
		var across = pointX - 1 - column;
		var row = Math.min(2, Math.floor(pointY));
		var down = pointY - row;
		if (across > 1 - EDGE && column < 11) { column += 1; across -= 1; }
		if (column < 0) { column = 0; across -= 1; }
		if (down < EDGE && row > 0) { row -= 1; down += 1; }
		var onLeft = across < EDGE;
		var onBottom = down > 1 - EDGE;
		var number = numberAt(column, row);
		var numbers;
		if (onLeft && onBottom) {
			if (row < 2) numbers = column > 0 ? [numberAt(column - 1, row), number, numberAt(column - 1, row + 1), numberAt(column, row + 1)] : [0, number, numberAt(0, row + 1)];
			else numbers = column > 0 ? [number - 3, number - 2, number - 1, number, number + 1, number + 2] : [0, 1, 2, 3];
		} else if (onLeft) {
			numbers = column > 0 ? [numberAt(column - 1, row), number] : [0, number];
		} else if (onBottom) {
			numbers = row < 2 ? [number, numberAt(column, row + 1)] : [number, number + 1, number + 2];
		} else {
			numbers = [number];
		}
		return spotName(numbers);
	}

	// How wide a spot is on the board (px): an outside field as drawn, the others one cell.
	// The room for chips in a spot (px): its field, or one cell for the numbers and the lines
	// between them.
	function spotSize(spot) {
		for (var index = 0; index < OUTSIDE.length; index++) {
			if (OUTSIDE[index][0] === spot) return {width: OUTSIDE[index][3] * cell, height: OUTSIDE[index][4] * cell};
		}
		return {width: cell, height: cell};
	}

	// The distance between the chips of a spot in one direction (px): side by side if they fit in
	// its room, else closer, but overlapping by at most a quarter so the amounts stay readable.
	function closeStep(room, count, markerSize) {
		if (count < 2) return 0;
		return Math.max(markerSize * 0.75, Math.min(markerSize + 2, (room - 4 - markerSize) / (count - 1)));
	}

	// Where the chips of a spot lie on the board (in cells).
	function spotPlace(spot) {
		for (var index = 0; index < OUTSIDE.length; index++) {
			if (OUTSIDE[index][0] === spot) return {x: OUTSIDE[index][1] + OUTSIDE[index][3] / 2, y: OUTSIDE[index][2] + OUTSIDE[index][4] / 2};
		}
		var numbers = numbersOf(spot);
		var others = numbers.filter(function (number) { return number > 0; });
		if (numbers.length === 1 && numbers[0] === 0) return {x: 0.5, y: 1.5};
		if (numbers[0] === 0) {
			if (numbers.length === 4) return {x: 1, y: 3};
			return {x: 1, y: others.reduce(function (sum, number) { return sum + rowOf(number) + 0.5; }, 0) / others.length};
		}
		if (numbers.length === 3) return {x: columnOf(numbers[0]) + 1.5, y: 3};
		if (numbers.length === 6) return {x: columnOf(numbers[0]) + 2, y: 3};
		return {
			x: numbers.reduce(function (sum, number) { return sum + columnOf(number) + 1.5; }, 0) / numbers.length,
			y: numbers.reduce(function (sum, number) { return sum + rowOf(number) + 0.5; }, 0) / numbers.length
		};
	}

	//== The board ============================================================

	function addCell(key, className, left, top, width, height, html) {
		var element = document.createElement('div');
		element.className = 'cell ' + className;
		element.style.left = (left * cell) + 'px';
		element.style.top = (top * cell) + 'px';
		element.style.width = (width * cell) + 'px';
		element.style.height = (height * cell) + 'px';
		element.innerHTML = html;
		board.appendChild(element);
		cells[key] = element;
	}

	function buildBoard() {
		var side = document.getElementById('boardSide');
		cell = Math.max(30, Math.min(58, Math.floor(side.clientWidth / BOARD_WIDTH)));
		document.documentElement.style.setProperty('--cell', cell + 'px');
		board.innerHTML = '';
		cells = {};
		board.style.width = (BOARD_WIDTH * cell) + 'px';
		board.style.height = (BOARD_HEIGHT * cell) + 'px';
		addCell(0, 'zero', 0, 0, 1, 3, '0');
		for (var number = 1; number <= 36; number++) {
			addCell(number, 'number', columnOf(number) + 1, rowOf(number), 1, 1, '<span class="' + colorOf(number) + '">' + number + '</span>');
		}
		OUTSIDE.forEach(function (field) {
			var label = field[5];
			if (field[0] === 'red' || field[0] === 'black') label = '<span class="diamond ' + field[0] + '"></span>';
			addCell(field[0], 'outside', field[1], field[2], field[3], field[4], label);
		});
		markerLayer = document.createElement('div');
		markerLayer.className = 'markers';
		board.appendChild(markerLayer);
		showBets();
	}

	function pointOf(event) {
		var box = board.getBoundingClientRect();
		return {x: (event.clientX - box.left) / cell, y: (event.clientY - box.top) / cell};
	}

	function highlight(spot) {
		Object.keys(cells).forEach(function (key) { cells[key].classList.remove('covered'); });
		if (!spot) return;
		if (cells[spot] && !/^[0-9]+$/.test(spot)) cells[spot].classList.add('covered');
		numbersOf(spot).forEach(function (number) { cells[number].classList.add('covered'); });
	}

	//== Chips on the board ===================================================

	function showBets() {
		if (!markerLayer) return;
		markerLayer.innerHTML = '';
		if (!table) return;
		var piles = {}; // spot -> seat -> {chips, mine}
		var order = [];
		table.bets.forEach(function (bet) {
			if (!piles[bet.spot]) { piles[bet.spot] = {}; order.push(bet.spot); }
			var pile = piles[bet.spot][bet.seat] || (piles[bet.spot][bet.seat] = {chips: 0, mine: bet.mine});
			pile.chips += bet.chips;
		});
		var result = landed && table.phase === 'result' ? table.number : null;
		order.forEach(function (spot) {
			var place = spotPlace(spot);
			var won = result !== null && numbersOf(spot).indexOf(result) >= 0;
			var seats = Object.keys(piles[spot]);
			// the players' chips side by side in the spot (smaller if they don't fit), in a small
			// block of rows when one row isn't enough; they overlap a little rather than leave it
			var size = spotSize(spot);
			var small = seats.length * (MARKER + 2) > size.width - 4;
			var markerSize = small ? MARKER_SMALL : MARKER;
			var perRow = Math.min(seats.length, Math.max(Math.floor((size.width - 4) / (markerSize + 2)), Math.ceil(Math.sqrt(seats.length))));
			var rows = Math.ceil(seats.length / perRow);
			var stepAcross = closeStep(size.width, perRow, markerSize);
			var stepDown = closeStep(size.height, rows, markerSize);
			seats.forEach(function (seat, index) {
				var pile = piles[spot][seat];
				var row = Math.floor(index / perRow);
				var inRow = Math.min(perRow, seats.length - row * perRow);
				var element = document.createElement('div');
				element.className = 'marker' + (small ? ' small' : '') + (pile.mine ? ' mine' : '') + (result === null ? '' : won ? ' won' : ' lost');
				element.style.left = (place.x * cell + (index % perRow - (inRow - 1) / 2) * stepAcross) + 'px';
				element.style.top = (place.y * cell + (row - (rows - 1) / 2) * stepDown) + 'px';
				element.style.background = SEAT_COLORS[(seat - 1) % SEAT_COLORS.length];
				element.textContent = casino.shortValue(pile.chips);
				element.title = formatted(pile.chips);
				markerLayer.appendChild(element);
			});
		});
	}

	function myBets() {
		var total = 0;
		((table && table.bets) || []).forEach(function (bet) { if (bet.mine) total += bet.chips; });
		return total;
	}

	function mayBet() {
		return table && (table.phase === 'waiting' || table.phase === 'betting');
	}

	//== The wheel ============================================================

	function buildWheel() {
		var size = 280;
		var middle = size / 2;
		var step = 360 / POCKETS.length;
		var parts = ['<svg viewBox="0 0 ' + size + ' ' + size + '">',
			'<circle cx="' + middle + '" cy="' + middle + '" r="139" fill="#5a3418" stroke="#2a160a" stroke-width="2"/>',
			'<circle cx="' + middle + '" cy="' + middle + '" r="122" fill="#3a2110"/>'];
		// x and y of a point `radius` from the middle, `degrees` clockwise from the top
		function coordinates(radius, degrees) {
			var radians = (degrees - 90) * Math.PI / 180;
			return {x: (middle + radius * Math.cos(radians)).toFixed(2), y: (middle + radius * Math.sin(radians)).toFixed(2)};
		}
		function point(radius, degrees) {
			var place = coordinates(radius, degrees);
			return place.x + ' ' + place.y;
		}
		POCKETS.forEach(function (number, index) {
			var from = index * step - step / 2;
			var to = from + step;
			var fill = {red: '#c0392b', black: '#1b1d22', green: '#138a4c'}[colorOf(number)];
			parts.push('<path d="M ' + point(116, from) + ' A 116 116 0 0 1 ' + point(116, to) + ' L ' + point(78, to) + ' A 78 78 0 0 0 ' + point(78, from) + ' Z" fill="' + fill + '" stroke="#d9b36a" stroke-width="0.8"/>');
			var label = coordinates(104, index * step);
			parts.push('<text x="' + label.x + '" y="' + label.y + '" fill="#fff" font-size="10" font-weight="700" text-anchor="middle" dominant-baseline="central" transform="rotate(' + (index * step) + ' ' + label.x + ' ' + label.y + ')">' + number + '</text>');
		});
		parts.push('<circle cx="' + middle + '" cy="' + middle + '" r="78" fill="#7a4a22" stroke="#d9b36a" stroke-width="2"/>');
		parts.push('<circle cx="' + middle + '" cy="' + middle + '" r="44" fill="#a06a35"/>');
		for (var spoke = 0; spoke < 4; spoke++) {
			var inner = coordinates(10, spoke * 90);
			var outer = coordinates(40, spoke * 90);
			parts.push('<line x1="' + inner.x + '" y1="' + inner.y + '" x2="' + outer.x + '" y2="' + outer.y + '" stroke="#f2c14e" stroke-width="5" stroke-linecap="round"/>');
		}
		parts.push('<circle cx="' + middle + '" cy="' + middle + '" r="12" fill="#f2c14e"/></svg>');
		wheelDisc.innerHTML = parts.join('');
	}

	function turnTo(wheelDegrees, ballDegrees, milliseconds) {
		var easing = 'cubic-bezier(0.15, 0.55, 0.25, 1)';
		wheelDisc.style.transition = milliseconds ? 'transform ' + milliseconds + 'ms ' + easing : 'none';
		ballTrack.style.transition = milliseconds ? 'transform ' + milliseconds + 'ms ' + easing : 'none';
		wheelDisc.style.transform = 'rotate(' + wheelDegrees + 'deg)';
		ballTrack.style.transform = 'rotate(' + ballDegrees + 'deg)';
		wheelTurn = wheelDegrees;
		ballTurn = ballDegrees;
	}

	// The ball on the outer track (rolling) or in the pockets.
	function ballIn(pocket, milliseconds) {
		ball.style.transition = milliseconds ? 'top ' + milliseconds + 'ms ease-in' : 'none';
		ball.style.top = pocket ? '34px' : '10px';
	}

	function clearSpinTimers() {
		spinTimers.forEach(clearTimeout);
		spinTimers = [];
	}

	// The ball lies in the pocket of `number` (no animation).
	function restOn(number) {
		clearSpinTimers();
		var pocket = POCKETS.indexOf(number) * 360 / POCKETS.length;
		turnTo(wheelTurn % 360, (wheelTurn % 360) + pocket, 0);
		ballIn(true, 0);
		ball.classList.remove('hidden');
	}

	// The wheel turns and the ball lands in `number`'s pocket after `milliseconds`.
	function spinTo(number, milliseconds) {
		clearSpinTimers();
		var pocket = POCKETS.indexOf(number) * 360 / POCKETS.length;
		turnTo(wheelTurn % 360, ballTurn % 360, 0);
		ballIn(false, 0);
		ball.classList.remove('hidden');
		void wheelDisc.offsetWidth; // the start lies before the transition
		var wheelEnd = wheelTurn + 720 + Math.random() * 90;
		var ballEnd = wheelEnd + pocket;
		while (ballEnd > ballTurn - 1440) ballEnd -= 360;
		turnTo(wheelEnd, ballEnd, milliseconds);
		spinTimers.push(setTimeout(function () { ballIn(true, milliseconds * (1 - DROP_AT) * 0.6); }, milliseconds * DROP_AT));
		// the ball hops over the frets into its pocket
		var at = milliseconds * DROP_AT;
		BOUNCES.forEach(function (gap, index) {
			at += gap;
			if (at < milliseconds) spinTimers.push(setTimeout(function () { casino.play('bounce'); }, at));
		});
		spinTimers.push(setTimeout(function () {
			landed = true;
			showResult();
		}, milliseconds));
	}

	//== The table ============================================================

	function showStatus() {
		var ring = document.getElementById('statusRing');
		var text = document.getElementById('statusText');
		var left = Math.max(0, (deadline - performance.now()) / 1000);
		var phase = table ? table.phase : 'waiting';
		ring.classList.toggle('hidden', phase !== 'betting');
		ring.classList.toggle('hurry', left <= 5);
		ring.style.setProperty('--left', (100 * Math.min(1, left / table.betTime)) + '%');
		document.getElementById('statusTime').textContent = Math.ceil(left);
		if (phase === 'betting') text.textContent = 'Place your bets';
		else if (phase === 'spinning' || (phase === 'result' && !landed)) text.textContent = 'No more bets';
		else if (phase === 'result') text.innerHTML = '<span class="status-number ' + colorOf(table.number) + '">' + table.number + '</span>';
		else text.textContent = 'Place your bets';
	}

	function showHistory() {
		var history = (table && table.history) || [];
		// while the ball rolls, the newest number isn't known yet on the page
		if (table && table.phase === 'result' && !landed) history = history.slice(1);
		document.getElementById('history').innerHTML = history.map(function (number) {
			return '<span class="' + colorOf(number) + '">' + number + '</span>';
		}).join('');
	}

	function showPlayers() {
		document.getElementById('players').innerHTML = ((table && table.players) || []).map(function (player) {
			var name = String(player.name || '').replace(/[<>&"]/g, '');
			var won = landed && table.phase === 'result' && player.win > 0 ? ' <span class="won">+' + formatted(player.win) + '</span>' : '';
			return '<div class="player' + (player.you ? ' you' : '') + '"><span class="dot" style="background:' + SEAT_COLORS[(player.seat - 1) % SEAT_COLORS.length] + '"></span>' +
				name + (player.bet ? ' <b>' + formatted(player.bet) + '</b>' : '') + won + '</div>';
		}).join('');
	}

	function showResult() {
		showStatus();
		showHistory();
		showPlayers();
		showBets();
		updateControls();
		if (!table || table.phase !== 'result') return;
		var me = table.players.filter(function (player) { return player.you; })[0];
		if (!me || !me.bet) return;
		if (me.win > 0) {
			casino.showBanner('You win ' + formatted(me.win));
			casino.play(me.win >= me.bet * 10 ? 'bigWin' : 'win');
		} else {
			casino.play('lose');
		}
	}

	function updateControls() {
		var chipsLeft = (table && table.chips) || 0;
		var roomLeft = ((table && table.roundMax) || 100000) - myBets();
		document.getElementById('chips').textContent = formatted(chipsLeft);
		document.querySelectorAll('#chipRack .chip').forEach(function (chip) {
			var value = Number(chip.dataset.value);
			chip.disabled = !mayBet() || value > chipsLeft || value > roomLeft;
			chip.classList.toggle('selected', value === chipValue);
		});
		document.getElementById('clearButton').disabled = !table || table.phase !== 'betting' || myBets() === 0;
		document.getElementById('rebetButton').disabled = !mayBet() || !table.canRebet || myBets() > 0;
		board.style.cursor = mayBet() ? 'pointer' : 'default';
	}

	function receive(state) {
		state.history = casino.list(state.history);
		state.bets = casino.list(state.bets);
		state.players = casino.list(state.players);
		var before = table; // the state before this one (null: the page just opened)
		table = state;
		deadline = performance.now() + (state.secondsLeft || 0) * 1000;
		var newSpin = state.spin !== shownSpin && (state.phase === 'spinning' || state.phase === 'result');
		if (newSpin) {
			shownSpin = state.spin;
			var left = state.phase === 'spinning' ? Math.min(SPIN_TIME, state.secondsLeft * 1000 - 300) : 0;
			if (left > 1000) {
				landed = false;
				casino.hideBanner();
				spinTo(state.number, left);
			} else {
				landed = true;
				restOn(state.number);
			}
		} else if (state.phase === 'waiting' || state.phase === 'betting') {
			if (before && before.phase === 'result') casino.hideBanner();
			landed = true;
		}
		if (!before && state.history && state.history.length && !newSpin) restOn(state.history[0]);
		if (landed && before && before.phase !== 'result' && state.phase === 'result') {
			showResult();
			return;
		}
		showStatus();
		showHistory();
		showPlayers();
		showBets();
		updateControls();
	}

	//== Clicks ===============================================================

	board.addEventListener('mousemove', function (event) {
		var point = pointOf(event);
		highlight(mayBet() ? spotAt(point.x, point.y) : null);
	});
	board.addEventListener('mouseleave', function () { highlight(null); });
	board.addEventListener('click', function (event) {
		var point = pointOf(event);
		var spot = spotAt(point.x, point.y);
		var rackChip = document.querySelector('#chipRack .chip.selected');
		if (!spot || !mayBet() || !rackChip || rackChip.disabled) return;
		casino.play('chip');
		casino.post({type: 'bet', chips: chipValue, spot: spot});
	});

	casino.CHIP_VALUES.forEach(function (value) {
		var chip = casino.chipElement(value, 'button');
		chip.dataset.value = value;
		chip.title = formatted(value);
		chip.addEventListener('click', function () {
			chipValue = value;
			casino.play('click');
			updateControls();
		});
		document.getElementById('chipRack').appendChild(chip);
	});
	document.getElementById('clearButton').addEventListener('click', function () {
		casino.play('click');
		casino.post({type: 'action', action: 'clear'});
	});
	document.getElementById('rebetButton').addEventListener('click', function () {
		casino.play('chip');
		casino.post({type: 'action', action: 'rebet'});
	});

	setInterval(function () { if (table && table.phase === 'betting') showStatus(); }, 250);
	window.addEventListener('resize', buildBoard);
	buildWheel();
	buildBoard();
	ball.classList.add('hidden');
	updateControls();
	casino.start(receive);
})();
