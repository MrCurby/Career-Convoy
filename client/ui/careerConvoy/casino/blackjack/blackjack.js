// Career-Convoy :: the casino's blackjack table (the HTML page)
//
// Only shows the table and sends what the player clicks: the server deals and checks every move
// (Resources/Server/.../blackjack.lua). The page runs in a frame of the Career-Convoy menu window
// and talks to it by postMessage (see app.js there):
//   in   {type: 'state', state, guideSeen}   guideSeen: the player closed the guide before (else it
//                                  opens by itself); the table: chips, roundMax, round (counts the
//                                  rounds), phase ("bet", "insurance", "play"),
//                                  dealer {cards, total}, hands [{cards, bet, total, soft, doubled,
//                                  result, back}], active, insurance, payout, actions {hit: true, ...}
//   out  {type: 'ready'}  {type: 'bet', chips}  {type: 'action', action}  {type: 'close'}
//        {type: 'guideSeen'} (the guide was closed: it no longer opens by itself)
// Cards are codes like "AS" or "10H" ("??": the dealer's card face down). Every round has a fresh
// deck, so within a round a code is one card on the table: each card is one element, found by its
// code (a new round number clears the felt first). A new
// table is played out step by step (CARD_DELAY apart): cards fly from the shoe to their place,
// the dealer's card turns over, and the result shows when the last card lies.

(function () {
	var CHIP_VALUES = [1, 5, 25, 100, 500, 1000, 5000, 25000];
	var CARD_DELAY = 420; // ms between two cards
	var TURN_TIME = 650; // ms after the last card until totals and results show (it has turned over)
	var CARD_GAP = 30; // px between the cards of a hand (they lie over each other)
	var HIDDEN = '??';
	var SUITS = {S: '♠', H: '♥', D: '♦', C: '♣'};
	var RESULT_TEXT = {win: 'Win', lose: 'Lose', push: 'Push', bust: 'Bust', blackjack: 'Blackjack', surrender: 'Surrender'};

	var felt = document.getElementById('felt');
	var cardLayer = document.getElementById('cards');
	var handInfoLayer = document.getElementById('handInfos');
	var shoe = document.getElementById('shoe');

	var table = null; // the last state the server sent
	var shown = {dealer: [], hands: []}; // the codes of the cards on the felt now, as they lie
	var shownRound = null; // the round those cards are of
	var cardElements = {}; // code -> element (the dealer's face-down card: HIDDEN)
	var steps = []; // what is still to be played out: functions, CARD_DELAY apart
	var busy = false;
	var waiting = null; // a state that came while steps were running
	var firstTable = true; // the first table after the page opened lies there at once
	var bet = 0; // the bet being put together
	var lastBet = 0;
	var guideChecked = false; // the first table said whether the guide opens by itself

	//== Talking to the menu window ===========================================

	function post(message) {
		if (window.parent && window.parent !== window) window.parent.postMessage(message, '*');
	}

	window.addEventListener('message', function (event) {
		var message = event.data || {};
		if (message.type !== 'state' || !message.state) return;
		if (!guideChecked) {
			guideChecked = true;
			if (!message.guideSeen) openGuide(true);
		}
		receive(message.state);
	});

	//== Small helpers ========================================================

	function formatted(count) {
		return Number(count || 0).toLocaleString('en-US');
	}

	function shortValue(value) {
		return value >= 1000 ? (value / 1000) + 'K' : String(value);
	}

	function chipElement(value, tag) {
		var chip = document.createElement(tag || 'div');
		chip.className = 'chip value-' + value;
		chip.innerHTML = '<span>' + shortValue(value) + '</span>';
		return chip;
	}

	// The chips that make up `count`, biggest first.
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

	function cardSize() {
		var style = getComputedStyle(document.documentElement);
		return {width: parseFloat(style.getPropertyValue('--card-width')), height: parseFloat(style.getPropertyValue('--card-height'))};
	}

	//== Where things lie =====================================================

	function dealerTop() {
		return 38;
	}

	function handsTop() {
		return felt.clientHeight * 0.53;
	}

	// The middle (x) of hand `index` of `count` hands.
	function handMiddle(index, count) {
		if (count < 2) return felt.clientWidth / 2;
		return felt.clientWidth * (index === 0 ? 0.32 : 0.68);
	}

	// The place of card `index` of a row of `count` cards around `middle`.
	function cardPlace(middle, top, index, count) {
		var size = cardSize();
		var width = size.width + (count - 1) * CARD_GAP;
		return {x: middle - width / 2 + index * CARD_GAP, y: top};
	}

	function shoePlace() {
		var feltBox = felt.getBoundingClientRect();
		var shoeBox = shoe.getBoundingClientRect();
		return {x: shoeBox.right - feltBox.left - cardSize().width - 6, y: shoeBox.top - feltBox.top + 6};
	}

	function moveTo(element, place, turn) {
		element.style.transform = 'translate(' + place.x + 'px, ' + place.y + 'px) rotate(' + (turn || 0) + 'deg)';
	}

	// Every card on the felt to its place (the ones that moved slide there).
	function layout() {
		shown.dealer.forEach(function (code, index) {
			moveTo(cardElements[code], cardPlace(felt.clientWidth / 2, dealerTop(), index, shown.dealer.length));
		});
		shown.hands.forEach(function (codes, handIndex) {
			codes.forEach(function (code, index) {
				var place = cardPlace(handMiddle(handIndex, shown.hands.length), handsTop(), index, codes.length);
				// a doubled hand's last card lies across
				var doubled = table && table.hands[handIndex] && table.hands[handIndex].doubled && index === 2;
				moveTo(cardElements[code], doubled ? {x: place.x + 10, y: place.y + 14} : place, doubled ? 90 : 0);
			});
		});
		placeHandInfos();
	}

	//== Cards ================================================================

	function faceHtml(code) {
		var rank = code.slice(0, -1);
		var suit = SUITS[code.slice(-1)] || '';
		var corner = '<span class="rank">' + rank + '</span><span class="suit">' + suit + '</span>';
		var middle = /[JQK]/.test(rank)
			? '<div class="pip face">' + rank + '<small>' + suit + '</small></div>'
			: '<div class="pip">' + suit + '</div>';
		return '<div class="corner top">' + corner + '</div>' + middle + '<div class="corner bottom">' + corner + '</div>';
	}

	function setFace(element, code) {
		var face = element.querySelector('.card-face');
		face.className = 'card-face' + (/[HD]$/.test(code) ? ' red' : '');
		face.innerHTML = code === HIDDEN ? '' : faceHtml(code);
	}

	// A new card in the shoe, face down; it is dealt by the next layout().
	function newCard(code) {
		var element = document.createElement('div');
		element.className = 'card face-down';
		element.innerHTML = '<div class="card-inner"><div class="card-face"></div><div class="card-back"></div></div>';
		setFace(element, code);
		moveTo(element, shoePlace());
		cardLayer.appendChild(element);
		cardElements[code] = element;
		// read it once, so the move to its place animates
		void element.offsetWidth;
		return element;
	}

	function turnUp(element) {
		element.classList.remove('face-down');
	}

	//== Playing a new table out ==============================================

	function contains(list, code) {
		return list.indexOf(code) !== -1;
	}

	function allShownCodes() {
		var codes = shown.dealer.slice();
		shown.hands.forEach(function (hand) { codes = codes.concat(hand); });
		return codes;
	}

	// A list from the server (an empty one may come as an object).
	function list(value) {
		return Array.isArray(value) ? value : [];
	}

	function normalized(state) {
		state.dealer = state.dealer || {};
		state.dealer.cards = list(state.dealer.cards);
		state.hands = list(state.hands);
		state.hands.forEach(function (hand) { hand.cards = list(hand.cards); });
		state.actions = state.actions || {};
		return state;
	}

	// Clear the felt: the cards fly off to the right and are removed.
	function sweep() {
		var codes = Object.keys(cardElements);
		if (!codes.length) return;
		steps.push(function () {
			codes.forEach(function (code, index) {
				var element = cardElements[code];
				setTimeout(function () {
					moveTo(element, {x: felt.clientWidth + 40, y: felt.clientHeight * 0.1}, 25);
					element.classList.add('gone');
				}, index * 40);
				setTimeout(function () { element.remove(); }, 900 + index * 40);
			});
			cardElements = {};
			shown = {dealer: [], hands: []};
			handInfoLayer.innerHTML = '';
			hideBanner();
		});
	}

	// Deal `code` to the dealer (index) or to hand `handIndex`.
	function dealStep(code, handIndex, faceDown) {
		steps.push(function () {
			var element = newCard(code);
			if (handIndex === null) shown.dealer.push(code);
			else {
				while (shown.hands.length <= handIndex) shown.hands.push([]);
				shown.hands[handIndex].push(code);
			}
			layout();
			if (!faceDown) setTimeout(function () { turnUp(element); }, 120);
		});
	}

	function plan(state) {
		var stateHands = state.hands;
		var dealerCards = state.dealer.cards;
		var newRound = state.round !== shownRound && stateHands.length > 0;
		// what lies on the felt before this table (nothing of a new round)
		var before = newRound ? [] : allShownCodes();
		var dealerBefore = newRound ? [] : shown.dealer.slice();
		if (newRound) {
			shownRound = state.round;
			sweep();
			// you, the dealer, you, the dealer (face down)
			for (var round = 0; round < 2; round++) {
				if (stateHands[0].cards[round]) dealStep(stateHands[0].cards[round], 0, false);
				if (dealerCards[round]) dealStep(round === 1 ? HIDDEN : dealerCards[round], null, round === 1);
			}
		}
		// a split: the second card moves over to the new hand
		if (stateHands.length > 1 && shown.hands.length === 1 && !newRound) {
			steps.push(function () {
				var moved = shown.hands[0].pop();
				shown.hands.push([moved]);
				layout();
			});
		}
		// your new cards, hand by hand
		stateHands.forEach(function (hand, handIndex) {
			hand.cards.forEach(function (code) {
				var lies = newRound ? (handIndex === 0 && hand.cards.indexOf(code) < 2) : contains(before, code);
				if (!lies) dealStep(code, handIndex, false);
			});
		});
		// the dealer turns the card over, then draws
		var hole = dealerCards[1];
		if (hole && hole !== HIDDEN) {
			steps.push(function () {
				var element = cardElements[HIDDEN];
				if (!element) return;
				delete cardElements[HIDDEN];
				cardElements[hole] = element;
				shown.dealer[1] = hole;
				setFace(element, hole);
				turnUp(element);
			});
		}
		dealerCards.forEach(function (code, index) {
			if (index >= 2 && !contains(dealerBefore, code)) dealStep(code, null, false);
		});
	}

	function runSteps() {
		if (!steps.length) {
			busy = false;
			showTable();
			if (waiting) {
				var next = waiting;
				waiting = null;
				receive(next);
			}
			return;
		}
		busy = true;
		updateControls();
		steps.shift()();
		setTimeout(runSteps, steps.length ? CARD_DELAY : TURN_TIME);
	}

	// The first table after the page opened: lay it out at once.
	function layAtOnce(state) {
		cardLayer.innerHTML = '';
		cardElements = {};
		shown = {dealer: [], hands: []};
		shownRound = state.round;
		state.dealer.cards.forEach(function (code) {
			var element = newCard(code);
			if (code !== HIDDEN) turnUp(element);
			shown.dealer.push(code);
		});
		state.hands.forEach(function (hand, handIndex) {
			shown.hands.push([]);
			hand.cards.forEach(function (code) {
				turnUp(newCard(code));
				shown.hands[handIndex].push(code);
			});
		});
		layout();
	}

	function receive(state) {
		state = normalized(state);
		if (busy) {
			waiting = state;
			return;
		}
		table = state;
		if (firstTable) {
			firstTable = false;
			layAtOnce(state);
			showTable();
			if (state.phase !== 'bet' || !state.hands.length) hideBanner();
			return;
		}
		plan(state);
		runSteps();
	}

	//== What the player sees between the steps ===============================

	function totalText(total, soft) {
		return soft && total < 21 ? (total - 10) + ' / ' + total : String(total);
	}

	function placeHandInfos() {
		var hands = (table && table.hands) || [];
		handInfoLayer.innerHTML = '';
		shown.hands.forEach(function (codes, handIndex) {
			var hand = hands[handIndex];
			if (!hand) return;
			var handInfo = document.createElement('div');
			handInfo.className = 'hand-handInfo' + (table.phase === 'play' && hands.length > 1 && table.active === handIndex + 1 ? ' active' : '');
			handInfo.style.left = handMiddle(handIndex, shown.hands.length) + 'px';
			handInfo.style.top = (handsTop() + cardSize().height + 14) + 'px';
			var complete = !busy && codes.length === hand.cards.length;
			var total = document.createElement('span');
			total.className = 'total' + (complete && hand.total > 21 ? ' bust' : '') + (complete && hand.result === 'blackjack' ? ' blackjack' : '');
			total.textContent = complete ? totalText(hand.total, hand.soft) : '';
			var stake = document.createElement('span');
			stake.className = 'bet';
			stake.textContent = formatted(hand.bet);
			handInfo.appendChild(chipElement(chipsOf(hand.bet)[0] || 1));
			handInfo.appendChild(stake);
			handInfo.appendChild(total);
			if (complete && hand.result) {
				var result = document.createElement('span');
				result.className = 'result ' + hand.result;
				result.textContent = RESULT_TEXT[hand.result] || hand.result;
				handInfo.appendChild(result);
			}
			handInfoLayer.appendChild(handInfo);
		});
	}

	function hideBanner() {
		document.getElementById('banner').className = 'banner';
	}

	function showBanner(text, kind) {
		var banner = document.getElementById('banner');
		banner.textContent = text;
		banner.className = 'banner shown ' + (kind || '');
	}

	// The round's end: what came back against what was bet.
	function showResult() {
		var staked = (table.insurance || 0);
		table.hands.forEach(function (hand) { staked += hand.bet; });
		var back = table.payout || 0;
		if (table.hands.length === 1 && table.hands[0].result === 'blackjack') showBanner('Blackjack! +' + formatted(back - staked));
		else if (back > staked) showBanner('You win +' + formatted(back - staked));
		else if (back === staked) showBanner('Push', 'push');
		else showBanner('Dealer wins', 'lose');
	}

	function showTable() {
		if (!table) return;
		var dealerTotal = document.getElementById('dealerTotal');
		var dealerComplete = shown.dealer.length === table.dealer.cards.length && shown.dealer.length > 0;
		dealerTotal.textContent = dealerComplete ? String(table.dealer.total) : '';
		dealerTotal.className = 'total' + (dealerComplete && table.dealer.total > 21 ? ' bust' : '');
		placeHandInfos();
		if (table.phase === 'bet' && table.payout !== undefined && table.payout !== null && table.hands.length) showResult();
		updateControls();
	}

	//== Betting and the buttons ==============================================

	function chipsLeft() {
		return Math.max(0, ((table && table.chips) || 0) - bet);
	}

	function betLimit() {
		return Math.min((table && table.chips) || 0, (table && table.roundMax) || 100000);
	}

	function showBet() {
		var stack = document.getElementById('betStack');
		stack.innerHTML = '';
		chipsOf(bet).slice(0, 8).reverse().forEach(function (value, index) {
			var chip = chipElement(value);
			chip.style.top = (-index * 4) + 'px';
			stack.appendChild(chip);
		});
		document.getElementById('betAmount').textContent = bet ? formatted(bet) : 'Place a bet';
		document.getElementById('chips').textContent = formatted(chipsLeft());
	}

	function updateControls() {
		var phase = table ? table.phase : 'bet';
		var actions = (table && table.actions) || {};
		var betting = phase === 'bet';
		document.getElementById('betControls').classList.toggle('shown', betting);
		document.getElementById('playControls').classList.toggle('shown', phase === 'play');
		document.getElementById('insuranceControls').classList.toggle('shown', phase === 'insurance');
		document.getElementById('betSpot').classList.toggle('hidden', !betting || busy || shown.hands.length > 0);
		document.querySelectorAll('#chipRack .chip').forEach(function (chip) {
			chip.disabled = busy || bet + Number(chip.dataset.value) > betLimit();
		});
		document.getElementById('clearButton').disabled = busy || bet === 0;
		document.getElementById('rebetButton').disabled = busy || lastBet === 0 || lastBet > betLimit() || bet === lastBet;
		document.getElementById('dealButton').disabled = busy || bet < 1;
		document.querySelectorAll('[data-action]').forEach(function (button) {
			button.disabled = busy || !actions[button.dataset.action];
		});
		if (phase === 'insurance' && table.hands[0]) {
			document.getElementById('insuranceQuestion').textContent = 'Insurance for ' + formatted(Math.floor(table.hands[0].bet / 2)) + '?';
		}
		showBet();
	}

	// The last round's cards leave the felt when the next bet is put together.
	function clearFelt() {
		if (!shown.hands.length || !table || table.phase !== 'bet') return;
		sweep();
		table.hands = [];
		table.dealer = {cards: [], total: 0};
		table.payout = null;
		runSteps();
	}

	function addChip(value) {
		if (busy || bet + value > betLimit()) return;
		bet += value;
		clearFelt();
		updateControls();
	}

	CHIP_VALUES.forEach(function (value) {
		var chip = chipElement(value, 'button');
		chip.dataset.value = value;
		chip.title = formatted(value);
		chip.addEventListener('click', function () { addChip(value); });
		document.getElementById('chipRack').appendChild(chip);
	});

	document.getElementById('clearButton').addEventListener('click', function () {
		bet = 0;
		updateControls();
	});
	document.getElementById('rebetButton').addEventListener('click', function () {
		if (busy) return;
		bet = Math.min(lastBet, betLimit());
		clearFelt();
		updateControls();
	});
	document.getElementById('dealButton').addEventListener('click', function () {
		if (bet < 1 || busy) return;
		lastBet = bet;
		post({type: 'bet', chips: bet});
		bet = 0;
		hideBanner();
		updateControls();
	});
	document.querySelectorAll('[data-action]').forEach(function (button) {
		button.addEventListener('click', function () {
			if (!busy && !button.disabled) post({type: 'action', action: button.dataset.action});
		});
	});

	//== The guide and getting up =============================================

	function openGuide(open) {
		document.getElementById('guide').hidden = !open;
	}
	document.getElementById('helpButton').addEventListener('click', function () { openGuide(true); });
	document.getElementById('guideClose').addEventListener('click', function () {
		openGuide(false);
		post({type: 'guideSeen'});
	});
	document.getElementById('closeButton').addEventListener('click', function () { post({type: 'close'}); });

	window.addEventListener('resize', layout);
	updateControls();
	post({type: 'ready'});
})();
