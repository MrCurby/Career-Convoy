// Career-Convoy :: the casino's poker tables (the page; the game runs on the server, its poker.lua)
//
// The state from the server (see casino.js for how it comes) is one of two views:
//   list:  chips, lobbies [{id, name, locked, mode, buyIn, smallBlind, bigBlind, seated, seats,
//          running, host}], and the limits for a new table: lobbiesMax, seatCount, buyInMax,
//          buyInBigBlinds, smallBlindMax
//   table: chips, lobby (as in the list), isHost, seats [{empty} or {name, ai, you, stack, bet,
//          cards, hidden, folded, allIn, last, won, handName, waiting, away}], mySeat, button,
//          smallSeat, bigSeat, board, street, pot, handCount, toAct, secondsLeft, turnTime, moves
//          {fold, check, call, raiseMin, raiseMax, allIn}, result, winningCards, myHand (what your
//          cards make), away (you), blindsUpIn, nextBlinds, prize, playersLeft (a tournament),
//          canSit, canRebuy, canStart
// The page draws the view it gets; the seats sit around the table with yours at the bottom. It
// sends {type: 'action', action, value, text}: create (text: the settings as JSON), join (value:
// the lobby, text: its password), sit, standUp, start, back, leave, fold, check, call, raise
// (value: the bet to raise to), allIn. A move picked ahead (Check / Fold, Call any) is sent once
// it is your turn. A note from the server (state.message) shows in the banner. Sounds
// (casino.play): cards, chips, your turn, a win.

(function () {
	var SEAT_COUNT = 9;
	var SEAT_RADIUS = {x: 41, y: 33}; // % of the room: where the seats sit around its middle
	var BET_RADIUS = {x: 26, y: 17}; // % of the room: where their bets lie
	var YOUR_BET_RADIUS = {x: 26, y: 13}; // yours a little nearer the middle: your cards are bigger
	var MIDDLE_Y = 47; // % of the room: the middle of the table
	// degrees from the bottom, clockwise, of each place: the side seats sit apart from the ones above
	// them, so one's cards don't cover the other's last move
	var PLACE_ANGLES = [0, 40, 75, 125, 160, 200, 235, 285, 320];
	var DEAL_GAP = 0.14; // s between two cards dealt
	var DEAL_TIME = 0.35; // s a card flies
	var HAND_NAME_PAUSE = 0.5; // s from the last card lying to what your cards make showing
	var LOCK = '<svg class="lock" viewBox="0 0 24 24"><path fill="currentColor" d="M7 10V7a5 5 0 0 1 10 0v3h1a1 1 0 0 1 1 1v9a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1v-9a1 1 0 0 1 1-1zm2 0h6V7a3 3 0 0 0-6 0z"/></svg>';

	var state = null;
	var receivedAt = 0; // performance.now() the state came: the turn timer counts from it
	var createMode = 'cash';
	var createBots = 0;
	var joining = null; // the lobby whose password is asked
	var leaveAsked = 0; // performance.now() "Leave table" was clicked once (a running tournament asks twice)
	var preMove = null; // the move picked ahead: 'checkFold', 'callAny' or null
	var preMoveHand = null; // the hand it was picked in
	var noteTimer = null; // hides the server's last note
	var shown = {handCount: null, board: 0, betTotal: 0, toAct: null, result: null};
	// the table is drawn anew with every state, so the deal goes on from when it began: a card's
	// animation starts that much earlier (a negative delay)
	var deal = {handCount: null, startedAt: 0, order: []}; // order: the seats dealt to, from the button on
	var boardCameAt = {}; // a board card's code: performance.now() it begins to come

	function element(id) {
		return document.getElementById(id);
	}

	function post(action, value, text) {
		var message = {type: 'action', action: action};
		if (value !== undefined && value !== null) message.value = value;
		if (text !== undefined) message.text = text;
		casino.post(message);
	}

	function formatted(count) {
		return casino.formatted(count);
	}

	//== The list of lobbies ===================================================

	function lobbyRow(lobby) {
		var row = document.createElement('div');
		row.className = 'lobby-row';
		var full = lobby.seated >= lobby.seats || lobby.running;
		row.innerHTML =
			'<div>' + (lobby.locked ? LOCK : '') + '</div>' +
			'<div class="name"></div>' +
			'<div class="mode">' + (lobby.mode === 'tournament' ? 'Tournament' : 'Cash') + '</div>' +
			'<div>' + formatted(lobby.smallBlind) + ' / ' + formatted(lobby.bigBlind) + '</div>' +
			'<div>' + formatted(lobby.buyIn) + '</div>' +
			'<div class="' + (full ? 'full' : '') + '">' + lobby.seated + '/' + lobby.seats + '</div>' +
			'<button class="button">' + (full ? 'Watch' : 'Join') + '</button>';
		var name = row.querySelector('.name');
		name.textContent = lobby.name;
		if (lobby.running) name.insertAdjacentHTML('beforeend', '<small>Running</small>');
		else if (lobby.host) {
			var host = document.createElement('small');
			host.textContent = 'Host: ' + lobby.host;
			name.appendChild(host);
		}
		row.querySelector('button').addEventListener('click', function () {
			casino.play('click');
			if (lobby.locked) askPassword(lobby);
			else post('join', lobby.id, '');
		});
		return row;
	}

	function drawList() {
		var list = element('lobbyList');
		list.innerHTML = '';
		var lobbies = casino.list(state.lobbies);
		if (!lobbies.length) list.innerHTML = '<div class="empty-list">No tables yet.<br>Open a new one.</div>';
		lobbies.forEach(function (lobby) { list.appendChild(lobbyRow(lobby)); });
		element('newButton').disabled = lobbies.length >= state.lobbiesMax;
		checkCreate();
	}

	function askPassword(lobby) {
		joining = lobby;
		element('passwordFor').textContent = lobby.name;
		element('passwordInput').value = '';
		element('password').hidden = false;
		element('passwordInput').focus();
	}

	//== A new table ==========================================================

	function wholeNumber(id) {
		var value = Number(element(id).value);
		return isFinite(value) && value === Math.floor(value) ? value : NaN;
	}

	// The settings of the form, and whether they are fine.
	function checkCreate() {
		if (!state || state.view !== 'list') return false;
		var smallBlind = wholeNumber('createSmallBlind');
		var buyIn = wholeNumber('createBuyIn');
		var blindsOk = smallBlind >= 1 && smallBlind <= state.smallBlindMax;
		var least = blindsOk ? 2 * smallBlind * state.buyInBigBlinds : 0;
		var buyInOk = blindsOk && buyIn >= least && buyIn <= state.buyInMax;
		var enough = buyIn <= state.chips;
		element('bigBlindNote').textContent = blindsOk ? 'Big blind: ' + formatted(2 * smallBlind) : '1 to ' + formatted(state.smallBlindMax);
		element('bigBlindNote').className = blindsOk ? '' : 'problem';
		element('buyInNote').textContent = !buyInOk
			? formatted(least) + ' to ' + formatted(state.buyInMax)
			: (!enough ? 'You have ' + formatted(state.chips) + ' chips' : 'Your stack: ' + formatted(buyIn));
		element('buyInNote').className = buyInOk && enough ? '' : 'problem';
		element('createBots').textContent = createBots;
		var ok = buyInOk && enough;
		element('createOpen').disabled = !ok;
		return ok;
	}

	function openCreate(open) {
		element('createPanel').hidden = !open;
		element('newButton').hidden = open;
		if (open) checkCreate();
	}

	//== The table ============================================================

	// The angle of display place `place` (0: the bottom middle, then around clockwise; between two
	// places: between their angles), in radians.
	function angleOf(place) {
		var low = Math.floor(place) % SEAT_COUNT;
		var high = (low + 1) % SEAT_COUNT;
		var from = PLACE_ANGLES[low];
		var to = PLACE_ANGLES[high] + (high === 0 ? 360 : 0);
		return (from + (to - from) * (place - Math.floor(place))) * Math.PI / 180;
	}

	// Where display place `place` sits, in % of the room.
	function around(place, radius) {
		var angle = angleOf(place);
		return {x: 50 - radius.x * Math.sin(angle), y: MIDDLE_Y + radius.y * Math.cos(angle)};
	}

	function placeOf(seatIndex) {
		var bottom = state.mySeat || 1;
		return (seatIndex - bottom + SEAT_COUNT) % SEAT_COUNT;
	}

	function cardOf(code, faceUp) {
		var card = casino.cardElement(code);
		if (faceUp) card.classList.remove('face-down');
		return card;
	}

	// Each seat gets one card in turn from the seat after the button, then the second one.
	function dealOrder(seats) {
		var dealtTo = [];
		seats.forEach(function (seat, position) {
			if (casino.list(seat.cards).length || seat.hidden) dealtTo.push(position + 1);
		});
		return dealtTo.sort(function (first, second) {
			return (first - state.button - 1 + SEAT_COUNT) % SEAT_COUNT - (second - state.button - 1 + SEAT_COUNT) % SEAT_COUNT;
		});
	}

	// A new hand: its cards come from now on (one joining in the middle of a hand sees them lie).
	function startDeal(seats) {
		if (!state.street || state.handCount === deal.handCount) return;
		deal.handCount = state.handCount;
		deal.order = dealOrder(seats);
		deal.startedAt = state.street === 'preflop' ? performance.now() : -1e9;
		boardCameAt = {};
		if (state.street !== 'preflop') return;
		for (var count = 0; count < deal.order.length * 2; count++) {
			setTimeout(function () { casino.play('card'); }, count * DEAL_GAP * 1000);
		}
	}

	// Lets a card fly in from the middle of the table, starting in delay seconds (less than 0: it
	// is on its way already).
	function flyIn(card, delay, from) {
		if (delay < -DEAL_TIME) return;
		card.classList.add('flying');
		card.style.animationDelay = delay + 's';
		card.style.setProperty('--from-x', from.x + 'px');
		card.style.setProperty('--from-y', from.y + 'px');
	}

	function dealCard(card, seatIndex, round) {
		var turn = deal.order.indexOf(seatIndex);
		if (turn < 0) return;
		var room = element('seats');
		var spot = around(placeOf(seatIndex), SEAT_RADIUS);
		var delay = (round * deal.order.length + turn) * DEAL_GAP - (performance.now() - deal.startedAt) / 1000;
		flyIn(card, delay, {x: (50 - spot.x) / 100 * room.clientWidth, y: (MIDDLE_Y - spot.y) / 100 * room.clientHeight});
	}

	// What your cards make shows a moment after they lie: your second card and the board's newest.
	function showHandNameLater() {
		var handName = document.querySelector('.my-hand');
		if (!handName) return;
		var turn = Math.max(0, deal.order.indexOf(state.mySeat));
		var liesAt = deal.startedAt + ((deal.order.length + turn) * DEAL_GAP + DEAL_TIME) * 1000;
		casino.list(state.board).forEach(function (code) {
			if (boardCameAt[code] !== undefined) liesAt = Math.max(liesAt, boardCameAt[code] + DEAL_TIME * 1000);
		});
		handName.style.animationDelay = (liesAt - performance.now()) / 1000 + HAND_NAME_PAUSE + 's';
	}

	// At a showdown the cards that won shine and the others fade.
	function markWinning(card, code) {
		var winning = casino.list(state.winningCards);
		if (winning.length) card.classList.add(winning.indexOf(code) >= 0 ? 'best' : 'dim');
		return card;
	}

	// The pot's chips slide over to the seats that won it.
	function payOut(seats) {
		var room = element('flights');
		var roomBox = room.getBoundingClientRect();
		var potBox = element('pot').getBoundingClientRect();
		var from = {x: potBox.left + potBox.width / 2 - roomBox.left, y: potBox.top + potBox.height / 2 - roomBox.top};
		seats.forEach(function (seat, position) {
			if (!seat.won) return;
			var spot = around(placeOf(position + 1), SEAT_RADIUS);
			var to = {x: spot.x / 100 * roomBox.width, y: spot.y / 100 * roomBox.height};
			casino.chipsOf(seat.won).slice(0, 5).forEach(function (value, count) {
				var chip = casino.chipElement(value);
				chip.style.left = from.x + 'px';
				chip.style.top = from.y + 'px';
				room.appendChild(chip);
				var flight = chip.animate([
					{transform: 'translate(0, 0)', opacity: 1},
					{transform: 'translate(' + (to.x - from.x) + 'px, ' + (to.y - from.y) + 'px)', opacity: 1, offset: 0.9},
					{transform: 'translate(' + (to.x - from.x) + 'px, ' + (to.y - from.y) + 'px)', opacity: 0}
				], {duration: 700, delay: count * 90, easing: 'ease-in-out', fill: 'backwards'});
				flight.onfinish = function () { chip.remove(); };
			});
			setTimeout(function () { casino.play('chip'); }, 650);
		});
	}

	function secondsLeft() {
		if (state.secondsLeft === undefined || state.secondsLeft === null) return null;
		return Math.max(0, state.secondsLeft - (performance.now() - receivedAt) / 1000);
	}

	function seatElement(seat, seatIndex) {
		var box = document.createElement('div');
		var classes = ['seat'];
		if (seat.empty) classes.push('empty');
		if (seat.you) classes.push('you');
		if (seat.folded) classes.push('folded');
		if (state.toAct === seatIndex) classes.push('turn');
		if (seat.won) classes.push('winner');
		box.className = classes.join(' ');
		var spot = around(placeOf(seatIndex), SEAT_RADIUS);
		box.style.left = spot.x + '%';
		box.style.top = spot.y + '%';
		if (seat.empty) {
			box.innerHTML = '<div class="hand"></div><div class="plate">Empty</div>';
			return box;
		}
		var hand = document.createElement('div');
		hand.className = 'hand';
		var holeCards = casino.list(seat.cards).map(function (code) { return markWinning(cardOf(code, true), code); });
		if (seat.hidden) holeCards = [cardOf(null, false), cardOf(null, false)];
		holeCards.forEach(function (card, round) {
			dealCard(card, seatIndex, round);
			hand.appendChild(card);
		});
		box.appendChild(hand);
		var plate = document.createElement('div');
		plate.className = 'plate';
		var player = document.createElement('div');
		player.className = 'player';
		player.textContent = seat.name;
		if (seat.ai) player.insertAdjacentHTML('beforeend', '<span class="ai-tag">AI</span>');
		plate.appendChild(player);
		plate.insertAdjacentHTML('beforeend', '<div class="stack">' + formatted(seat.stack) + '</div>');
		if (state.toAct === seatIndex && secondsLeft() !== null) plate.insertAdjacentHTML('beforeend', '<div class="timer"><i></i></div>');
		box.appendChild(plate);
		var last = document.createElement('div');
		last.className = 'last';
		if (seat.won) {
			last.classList.add('won');
			last.textContent = '+' + formatted(seat.won) + (seat.handName ? ' \u00b7 ' + seat.handName : '');
		} else if (seat.handName) {
			last.textContent = seat.handName;
		} else if (seat.away) {
			last.textContent = 'Away';
		} else if (seat.you && state.myHand) {
			// what your cards make, under your name (above your cards your bet lies)
			last.classList.add('my-hand');
			last.textContent = state.myHand;
		} else if (seat.waiting) {
			last.textContent = 'Next hand';
		} else {
			last.textContent = seat.last || '';
		}
		box.appendChild(last);
		return box;
	}

	function betElement(amount, seatIndex) {
		var bet = document.createElement('div');
		bet.className = 'bet';
		var place = placeOf(seatIndex);
		var spot = around(place, place === 0 ? YOUR_BET_RADIUS : BET_RADIUS);
		bet.style.left = spot.x + '%';
		bet.style.top = spot.y + '%';
		var chip = casino.chipElement(casino.chipsOf(amount)[0] || 1);
		bet.appendChild(chip);
		bet.insertAdjacentHTML('beforeend', '<span>' + formatted(amount) + '</span>');
		return bet;
	}

	function markerElement(text, seatIndex, className) {
		var marker = document.createElement('div');
		marker.className = className;
		var place = placeOf(seatIndex) + 0.42;
		var spot = around(place, {x: (SEAT_RADIUS.x + BET_RADIUS.x) / 2, y: (SEAT_RADIUS.y + BET_RADIUS.y) / 2});
		marker.style.left = spot.x + '%';
		marker.style.top = spot.y + '%';
		marker.textContent = text;
		return marker;
	}

	function drawTable() {
		var seats = casino.list(state.seats);
		var layer = element('seats');
		layer.innerHTML = '';
		startDeal(seats);
		var betTotal = 0;
		seats.forEach(function (seat, position) {
			var seatIndex = position + 1;
			layer.appendChild(seatElement(seat, seatIndex));
			if (seat.bet) {
				layer.appendChild(betElement(seat.bet, seatIndex));
				betTotal += seat.bet;
			}
		});
		if (state.button) layer.appendChild(markerElement('D', state.button, 'dealer-button'));
		var board = element('board');
		board.innerHTML = '';
		var cards = casino.list(state.board);
		var now = performance.now();
		var coming = 0; // the board's cards new with this state come one after the other
		for (var slot = 0; slot < 5; slot++) {
			if (cards[slot]) {
				var card = markWinning(cardOf(cards[slot], true), cards[slot]);
				if (boardCameAt[cards[slot]] === undefined) boardCameAt[cards[slot]] = now + coming++ * DEAL_GAP * 1000;
				flyIn(card, (boardCameAt[cards[slot]] - now) / 1000, {x: 0, y: -60});
				board.appendChild(card);
			} else {
				var empty = document.createElement('div');
				empty.className = 'slot';
				board.appendChild(empty);
			}
		}
		showHandNameLater();
		var pot = element('pot');
		var mine = state.mySeat && seats[state.mySeat - 1] && seats[state.mySeat - 1].won;
		if (state.result) {
			pot.className = 'result' + (mine ? ' mine' : '');
			pot.textContent = state.result;
		} else {
			pot.className = 'pot';
			pot.innerHTML = state.pot ? 'Pot <b>' + formatted(state.pot) + '</b>' : '';
		}
		playSounds(cards.length, betTotal);
		if (state.result && state.result !== shown.result) {
			payOut(seats);
			if (mine) casino.play('win');
		}
		shown.result = state.result || null;
		drawTimer();
	}

	function playSounds(boardCount, betTotal) {
		if (boardCount > shown.board && state.handCount === shown.handCount) casino.play('card');
		else if (betTotal > shown.betTotal) casino.play('chip');
		if (state.toAct && state.toAct === state.mySeat && shown.toAct !== state.toAct) casino.play('tick');
		shown.handCount = state.handCount;
		shown.board = boardCount;
		shown.betTotal = betTotal;
		shown.toAct = state.toAct || null;
	}

	function drawTimer() {
		var timer = document.querySelector('.seat.turn .timer');
		var left = secondsLeft();
		if (!timer || left === null) return;
		var share = Math.min(1, left / (state.turnTime || 20));
		timer.style.setProperty('--left', (share * 100) + '%');
		timer.classList.toggle('hurry', left <= 5);
	}

	function mmss(seconds) {
		seconds = Math.max(0, Math.round(seconds));
		return Math.floor(seconds / 60) + ':' + ('0' + seconds % 60).slice(-2);
	}

	function drawBlinds() {
		var blindsInfo = element('blindsInfo');
		if (state.view !== 'table') {
			blindsInfo.textContent = '';
			return;
		}
		var lobby = state.lobby;
		var text = 'Blinds ' + formatted(lobby.smallBlind) + ' / ' + formatted(lobby.bigBlind);
		if (state.blindsUpIn !== undefined && state.blindsUpIn !== null) {
			text += ' \u00b7 up in ' + mmss(state.blindsUpIn - (performance.now() - receivedAt) / 1000);
		}
		if (state.prize) text += ' \u00b7 Prize ' + formatted(state.prize) + ' \u00b7 ' + state.playersLeft + ' left';
		blindsInfo.textContent = text;
	}

	//== Controls =============================================================

	function myBet() {
		var seat = state.mySeat && casino.list(state.seats)[state.mySeat - 1];
		return (seat && seat.bet) || 0;
	}

	function raiseValue() {
		var moves = state.moves;
		var value = Math.round(Number(element('raiseAmount').value));
		return Math.max(moves.raiseMin, Math.min(moves.raiseMax, isFinite(value) ? value : moves.raiseMin));
	}

	function setRaise(value) {
		var moves = state.moves;
		value = Math.max(moves.raiseMin, Math.min(moves.raiseMax, Math.round(value)));
		element('raiseAmount').value = value;
		element('raiseSlider').value = value;
		var word = moves.check && myBet() === 0 ? 'Bet ' : 'Raise to ';
		element('raiseButton').textContent = value === moves.raiseMax ? 'All in' : word + formatted(value);
	}

	// A raise to `share` of the pot (after calling) on top of the call.
	function potRaise(share) {
		var toCall = state.moves.call || 0;
		return myBet() + toCall + share * (state.pot + toCall);
	}

	function drawControls() {
		['listControls', 'moveControls', 'waitControls'].forEach(function (id) { element(id).classList.remove('shown'); });
		if (state.view === 'list') {
			element('listControls').classList.add('shown');
			return;
		}
		var moves = state.moves;
		if (moves) {
			element('moveControls').classList.add('shown');
			element('callButton').textContent = moves.check ? 'Check' : 'Call ' + formatted(moves.call);
			var canRaise = !!moves.raiseMin;
			['raiseSlider', 'raiseAmount', 'raiseButton', 'halfPotButton', 'potButton'].forEach(function (id) {
				element(id).hidden = !canRaise;
			});
			element('allInButton').hidden = !moves.allIn || canRaise;
			if (canRaise) {
				element('raiseSlider').min = moves.raiseMin;
				element('raiseSlider').max = moves.raiseMax;
				if (shown.raiseFor !== state.handCount + ':' + state.street + ':' + moves.raiseMin) {
					shown.raiseFor = state.handCount + ':' + state.street + ':' + moves.raiseMin;
					setRaise(moves.raiseMin);
				} else {
					setRaise(raiseValue());
				}
			}
			return;
		}
		element('waitControls').classList.add('shown');
		var lobby = state.lobby;
		var running = lobby.mode === 'tournament' && lobby.running;
		var seated = !!state.mySeat;
		var mine = seated && casino.list(state.seats)[state.mySeat - 1];
		var canPick = !!(mine && state.street && state.street !== 'over' && !state.away &&
			casino.list(mine.cards).length && !mine.folded && !mine.allIn);
		if (!canPick || preMoveHand !== state.handCount) preMove = null;
		element('checkFoldButton').hidden = !canPick;
		element('callAnyButton').hidden = !canPick;
		element('checkFoldButton').classList.toggle('chosen', preMove === 'checkFold');
		element('callAnyButton').classList.toggle('chosen', preMove === 'callAny');
		element('backButton').hidden = !state.away;
		element('startButton').hidden = !state.canStart;
		element('sitButton').hidden = !(state.canSit || state.canRebuy);
		element('sitButton').textContent = state.canRebuy ? 'Buy in again' : 'Sit down \u00b7 ' + formatted(lobby.buyIn);
		element('standButton').hidden = !seated || running;
		element('leaveButton').textContent = leaveAsked && performance.now() - leaveAsked < 3000 ? 'Really leave?' : 'Leave table';
		var text = '';
		var seats = casino.list(state.seats);
		if (state.away) text = 'You sit out.';
		else if (state.toAct && seats[state.toAct - 1]) text = seats[state.toAct - 1].name + ' is thinking\u2026';
		else if (state.canRebuy) text = 'Out of chips.';
		else if (!seated && state.canSit) text = 'Take a seat to play.';
		else if (lobby.mode === 'tournament' && !running) text = state.canStart ? 'Start when everyone sits.' : 'Waiting for the start.';
		else if (!state.street && seated) text = 'Waiting for players.';
		else if (!seated) text = 'Watching.';
		element('waitText').textContent = text;
	}

	// Your turn and a move picked ahead: it goes at once.
	function playPreMove() {
		var moves = state.moves;
		if (!moves || !preMove || preMoveHand !== state.handCount) return;
		var action = preMove === 'checkFold' ? (moves.check ? 'check' : 'fold') : (moves.check ? 'check' : 'call');
		preMove = null;
		post(action);
	}

	function pickAhead(move) {
		casino.play('click');
		preMove = preMove === move ? null : move;
		preMoveHand = state.handCount;
		drawControls();
	}

	//== A new state ==========================================================

	// A note from the server ("Wrong password.", "You win 6,000 chips!") shows for a moment.
	function showNote(text) {
		casino.showBanner(text, 'push');
		clearTimeout(noteTimer);
		noteTimer = setTimeout(casino.hideBanner, 3500);
	}

	function onState(newState) {
		state = newState;
		receivedAt = performance.now();
		if (state.message) showNote(state.message);
		element('chips').textContent = formatted(state.chips);
		var table = state.view === 'table';
		element('listView').hidden = table;
		element('tableView').hidden = !table;
		element('title').textContent = table ? state.lobby.name : 'Poker';
		if (table) {
			element('password').hidden = true;
			playPreMove();
			drawTable();
		} else {
			shown = {handCount: null, board: 0, betTotal: 0, toAct: null, result: null};
			drawList();
		}
		drawBlinds();
		drawControls();
	}

	//== Wiring ===============================================================

	element('newButton').addEventListener('click', function () { casino.play('click'); openCreate(true); });
	element('createCancel').addEventListener('click', function () { casino.play('click'); openCreate(false); });
	Array.prototype.forEach.call(element('createMode').querySelectorAll('button'), function (button) {
		button.addEventListener('click', function () {
			casino.play('click');
			createMode = button.getAttribute('data-mode');
			Array.prototype.forEach.call(element('createMode').querySelectorAll('button'), function (other) {
				other.classList.toggle('chosen', other === button);
			});
		});
	});
	element('botsLess').addEventListener('click', function () { createBots = Math.max(0, createBots - 1); casino.play('click'); checkCreate(); });
	element('botsMore').addEventListener('click', function () {
		createBots = Math.min(((state && state.seatCount) || SEAT_COUNT) - 1, createBots + 1);
		casino.play('click');
		checkCreate();
	});
	['createSmallBlind', 'createBuyIn'].forEach(function (id) { element(id).addEventListener('input', checkCreate); });
	element('createOpen').addEventListener('click', function () {
		if (!checkCreate()) return;
		casino.play('chip');
		post('create', null, JSON.stringify({
			name: element('createName').value,
			password: element('createPassword').value,
			mode: createMode,
			smallBlind: wholeNumber('createSmallBlind'),
			buyIn: wholeNumber('createBuyIn'),
			bots: createBots
		}));
		openCreate(false);
	});

	element('passwordCancel').addEventListener('click', function () { element('password').hidden = true; joining = null; });
	function joinWithPassword() {
		if (!joining) return;
		post('join', joining.id, element('passwordInput').value);
		element('password').hidden = true;
		joining = null;
	}
	element('passwordJoin').addEventListener('click', joinWithPassword);
	element('passwordInput').addEventListener('keydown', function (event) { if (event.key === 'Enter') joinWithPassword(); });

	element('foldButton').addEventListener('click', function () { post('fold'); });
	element('callButton').addEventListener('click', function () {
		post(state.moves && state.moves.check ? 'check' : 'call');
	});
	element('raiseSlider').addEventListener('input', function () { setRaise(Number(element('raiseSlider').value)); });
	element('raiseAmount').addEventListener('change', function () { setRaise(raiseValue()); });
	element('halfPotButton').addEventListener('click', function () { casino.play('click'); setRaise(potRaise(0.5)); });
	element('potButton').addEventListener('click', function () { casino.play('click'); setRaise(potRaise(1)); });
	element('raiseButton').addEventListener('click', function () {
		var value = raiseValue();
		post(value === state.moves.raiseMax ? 'allIn' : 'raise', value === state.moves.raiseMax ? null : value);
	});
	element('allInButton').addEventListener('click', function () { post('allIn'); });

	element('checkFoldButton').addEventListener('click', function () { pickAhead('checkFold'); });
	element('callAnyButton').addEventListener('click', function () { pickAhead('callAny'); });
	element('backButton').addEventListener('click', function () { casino.play('click'); post('back'); });
	element('startButton').addEventListener('click', function () { post('start'); });
	element('sitButton').addEventListener('click', function () { casino.play('chip'); post('sit'); });
	element('standButton').addEventListener('click', function () { post('standUp'); });
	element('leaveButton').addEventListener('click', function () {
		var running = state && state.lobby && state.lobby.running && state.mySeat;
		if (running && !(leaveAsked && performance.now() - leaveAsked < 3000)) {
			leaveAsked = performance.now();
			drawControls();
			setTimeout(function () { if (state) drawControls(); }, 3100);
			return;
		}
		leaveAsked = 0;
		post('leave');
	});

	// the turn timer and the blinds' countdown run on between two states
	setInterval(function () {
		if (!state || state.view !== 'table') return;
		drawTimer();
		drawBlinds();
	}, 250);

	casino.start(onState);
})();
