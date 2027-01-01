// Career-Convoy :: the map of the bus lines (the HTML page)
//
// Gets {tiles, lines, me, license, busy} from lineMap.lua (described there) and calls 'start' with the
// pick of a line. Left the map: an SVG in m on the map (the y axis turned around: north is up) with the
// map's pictures, the lines, the buses of the other players and, for the chosen line, its stops' names;
// drag it, zoom with the wheel or the buttons. Right a card per line; the chosen one shows its stops, the button for its other direction
// and "Start line". Lines above your level and those someone drives are grey. A line with two directions
// is one card and one line on the map: the direction shown is the last one chosen.

(function () {
	var MARGIN = 120; // m around the lines when the map shows them all (or the chosen one)
	var ZOOM_STEP = 1.25; // one turn of the wheel or press of a button
	var NARROWEST = 150, WIDEST = 8000; // m the map shows from left to right
	var STOP_SIZE = 5, ME_SIZE = 8, BUS_SIZE = 11, NAME_SIZE = 13; // pixels
	var NAME_GAP = 10; // pixels between a stop and its name
	var LINE_GAP = 5.5; // pixels between two lines on the same road
	// where a line is moved to beside the others: a direction few roads run in, so they stay apart
	var GAP_DIRECTION = {x: Math.cos(Math.PI / 8), y: Math.sin(Math.PI / 8)};
	var GREY = '#7d8590'; // a line you can't get now
	var NAMESPACE = 'http://www.w3.org/2000/svg';

	var state = null;
	var directions = {}; // line number -> the pick of the direction shown
	var chosen = null; // the number of the chosen line
	var view = null; // what the map shows: {x, y (the middle), width} in m
	var drawn = ''; // what the map was drawn from last (drawLines)

	function element(id) { return document.getElementById(id); }

	// calls `change` with every element of the page that fits `selector`
	function each(selector, change) { Array.prototype.forEach.call(document.querySelectorAll(selector), change); }

	function escaped(text) {
		return String(text).replace(/[&<>"']/g, function (character) { return '&#' + character.charCodeAt(0) + ';'; });
	}

	//== The lines ==============================================================

	// one line per number, in the direction shown
	function shownLines() {
		var numbers = [], byNumber = {};
		state.lines.forEach(function (line) {
			if (!byNumber[line.number]) numbers.push(line.number);
			if (!byNumber[line.number] || directions[line.number] === line.pick) byNumber[line.number] = line;
		});
		return numbers.map(function (number) { return byNumber[number]; }).sort(function (first, second) {
			return first.minLevel - second.minLevel || Number(first.number) - Number(second.number);
		});
	}

	function chosenLine() {
		return shownLines().filter(function (line) { return line.number === chosen; })[0] || null;
	}

	function choose(number) {
		chosen = chosen === number ? null : number;
		draw();
		showArea(chosen ? [chosenLine()] : shownLines());
	}

	// its own color, grey when your level or another driver keeps you from it (the chosen one never)
	function colorOf(line) {
		return (line.locked || line.state === 'taken') && line.number !== chosen ? GREY : line.color;
	}

	// black or white, whichever reads better on `color` ("#rrggbb")
	function inkOn(color) {
		var parts = [1, 3, 5].map(function (start) { return parseInt(String(color).substr(start, 2), 16) || 0; });
		return parts[0] * 0.3 + parts[1] * 0.59 + parts[2] * 0.11 > 140 ? '#14161b' : '#fff';
	}

	//== The map: what it shows ===================================================

	function mapSize() {
		var box = element('map').getBoundingClientRect();
		return {width: Math.max(1, box.width), height: Math.max(1, box.height), left: box.left, top: box.top};
	}

	function metersPerPixel() { return view.width / mapSize().width; }

	// Everything with a size in pixels is set again for the zoom.
	function applyView() {
		var size = mapSize(), scale = metersPerPixel();
		var height = size.height * scale;
		element('drawing').setAttribute('viewBox', [view.x - view.width / 2, view.y - height / 2, view.width, height].join(' '));
		each('.stop', function (stop) { stop.setAttribute('r', STOP_SIZE * scale); });
		each('.line', function (line) {
			var gap = Number(line.dataset.place) * LINE_GAP * scale;
			line.setAttribute('transform', 'translate(' + gap * GAP_DIRECTION.x + ' ' + gap * GAP_DIRECTION.y + ')');
		});
		each('.stop-name', function (name) {
			name.setAttribute('x', Number(name.dataset.x) + NAME_GAP * scale);
			name.setAttribute('font-size', NAME_SIZE * scale);
			name.style.strokeWidth = 4 * scale + 'px';
		});
		each('.bus circle', function (circle) { circle.setAttribute('r', BUS_SIZE * scale); });
		each('.bus text', function (number) { number.setAttribute('font-size', NAME_SIZE * scale); });
		element('me').setAttribute('r', ME_SIZE * scale);
	}

	// Shows all of `lines`.
	function showArea(lines) {
		var left = Infinity, right = -Infinity, top = Infinity, bottom = -Infinity;
		lines.forEach(function (line) {
			for (var index = 0; index < line.points.length; index += 2) {
				left = Math.min(left, line.points[index]);
				right = Math.max(right, line.points[index]);
				top = Math.min(top, -line.points[index + 1]);
				bottom = Math.max(bottom, -line.points[index + 1]);
			}
		});
		if (left > right) return;
		var size = mapSize();
		var width = Math.max(right - left + 2 * MARGIN, (bottom - top + 2 * MARGIN) * size.width / size.height);
		view = {x: (left + right) / 2, y: (top + bottom) / 2, width: Math.max(NARROWEST, Math.min(WIDEST, width))};
		applyView();
	}

	// Zooms by `factor`; the point at pixel (atX, atY) of the map stays where it is.
	function zoom(factor, atX, atY) {
		if (!view) return;
		var size = mapSize(), before = metersPerPixel();
		view.width = Math.max(NARROWEST, Math.min(WIDEST, view.width * factor));
		var change = before - metersPerPixel();
		view.x += (atX - size.width / 2) * change;
		view.y += (atY - size.height / 2) * change;
		applyView();
	}

	function zoomMiddle(factor) {
		var size = mapSize();
		zoom(factor, size.width / 2, size.height / 2);
	}

	//== The map: drawing it ======================================================

	function svgElement(name, attributes, parent) {
		var created = document.createElementNS(NAMESPACE, name);
		Object.keys(attributes).forEach(function (key) { created.setAttribute(key, attributes[key]); });
		parent.appendChild(created);
		return created;
	}

	function drawTiles() {
		var tiles = element('tiles');
		if (tiles.childNodes.length) return; // the map's pictures don't change
		page.list(state.tiles).forEach(function (tile) {
			svgElement('image', {href: tile.file, x: tile.left, y: -tile.top, width: tile.width, height: tile.height,
				preserveAspectRatio: 'none'}, tiles);
		});
	}

	function pathOf(points) {
		var path = '';
		for (var index = 0; index < points.length; index += 2) path += (index ? 'L' : 'M') + points[index] + ' ' + -points[index + 1];
		return path;
	}

	function drawLine(line, place, parent) {
		var group = svgElement('g', {'class': 'line' + (chosen === null ? '' : chosen === line.number ? ' chosen' : ' dim'),
			'data-place': chosen === line.number ? 0 : place}, parent);
		var path = pathOf(line.points);
		svgElement('path', {'class': 'edge', d: path}, group);
		svgElement('path', {'class': 'color', d: path, stroke: colorOf(line)}, group);
		line.stops.forEach(function (stop) { svgElement('circle', {'class': 'stop', cx: stop.x, cy: -stop.y}, group); });
		svgElement('path', {'class': 'touch', d: path}, group).addEventListener('click', function () {
			if (!dragged) choose(line.number);
		});
	}

	// The lines and the chosen one's names, only when something about them changed.
	function drawLines() {
		var lines = shownLines();
		var now = chosen + '|' + lines.map(function (line) { return line.pick + colorOf(line); }).join('|');
		if (now === drawn) return;
		drawn = now;
		var parent = element('lines'), names = element('names');
		parent.textContent = names.textContent = '';
		// on top: the chosen line, below it those you can get, then the grey ones
		function layer(line) { return line.number === chosen ? 2 : colorOf(line) === GREY ? 0 : 1; }
		lines.map(function (line, index) { return {line: line, place: index - (lines.length - 1) / 2}; })
			.sort(function (first, second) { return layer(first.line) - layer(second.line); })
			.forEach(function (entry) { drawLine(entry.line, entry.place, parent); });
		var line = chosenLine();
		if (line) line.stops.forEach(function (stop) {
			svgElement('text', {'class': 'stop-name', 'data-x': stop.x, y: -stop.y, dy: '0.35em'}, names).textContent = stop.name;
		});
	}

	// the buses of the other players, in both directions of every line
	function drawBuses() {
		var buses = element('buses');
		buses.textContent = '';
		state.lines.forEach(function (line) {
			if (!line.bus) return;
			var group = svgElement('g', {'class': 'bus'}, buses);
			svgElement('circle', {cx: line.bus.x, cy: -line.bus.y, fill: line.color}, group);
			svgElement('text', {x: line.bus.x, y: -line.bus.y, dy: '0.35em', fill: inkOn(line.color)}, group).textContent = line.number;
		});
	}

	function drawMe() {
		var me = element('me');
		me.style.display = state.me ? '' : 'none';
		if (!state.me) return;
		me.setAttribute('cx', state.me.x);
		me.setAttribute('cy', -state.me.y);
	}

	//== The list ===================================================================

	// why the line can't be started now, or '' when it can
	function obstacle(line) {
		if (line.state === 'mine') return 'You drive it';
		if (line.state === 'taken') return line.takenBy + ' drives it';
		if (state.license) return state.license + ' needed';
		if (line.locked) return 'Level ' + line.minLevel + ' needed';
		return state.busy ? 'Finish your job first' : '';
	}

	// a stop with its time in the timetable ("4 min" after the first one)
	function stopOf(stop) {
		return '<li>' + escaped(stop.name) + '<span class="stop-due">' + Math.round(stop.due / 60) + ' min</span></li>';
	}

	// "Start line", the way to the license you need, or why the line can't be started
	function mainButton(line, reason) {
		if (line.state === 'open' && state.license && state.hasOffice) {
			return '<button class="button main start" data-license="true">Get license</button>';
		}
		return '<button class="button main start" data-start="' + escaped(line.pick) + '"' + (reason ? ' disabled' : '') + '>' +
			escaped(reason || 'Start line') + '</button>';
	}

	function cardOf(line) {
		var isChosen = line.number === chosen, reason = obstacle(line), color = colorOf(line);
		var html = '<div class="card' + (isChosen ? ' chosen' : '') + (reason ? ' off' : '') + '" style="--line: ' + escaped(line.color) + '">' +
			'<button class="card-top" data-choose="' + escaped(line.number) + '">' +
			'<span class="badge" style="background: ' + escaped(color) + '; color: ' + inkOn(color) + '">' + escaped(line.number) + '</span>' +
			'<span class="card-text"><div class="card-destination">' + escaped(line.destination) + '</div>' +
			'<div class="card-facts">' + (reason && !isChosen ? escaped(reason)
				: line.stops.length + ' stops · ' + (line.length / 1000).toFixed(1) + ' km · +' + line.xp + ' XP') + '</div></span>' +
			'<span class="card-pay">$' + page.formatted(line.pay) + '</span></button>';
		if (isChosen) {
			html += '<div class="card-more">' +
				(line.reverse ? '<button class="button turn" data-turn="' + escaped(line.reverse) + '">⇄ Other direction</button>' : '') +
				'<ul class="stops">' + line.stops.map(stopOf).join('') + '</ul>' +
				mainButton(line, reason) + '</div>';
		}
		return html + '</div>';
	}

	var listHtml = '';
	function drawList() {
		var html = shownLines().map(cardOf).join('') || '<div class="empty">No bus lines here</div>';
		if (html === listHtml) return; // unchanged: a click or the scroll position isn't lost
		listHtml = html;
		element('list').innerHTML = html;
	}

	function draw() {
		drawTiles();
		drawLines();
		drawBuses();
		drawMe();
		drawList();
		if (view) applyView();
	}

	element('list').addEventListener('click', function (event) {
		var button = event.target.closest('button');
		if (!button || button.disabled) return;
		if (button.dataset.choose) choose(button.dataset.choose);
		if (button.dataset.turn) {
			directions[chosen] = button.dataset.turn;
			draw();
		}
		if (button.dataset.license) page.call('license');
		if (button.dataset.start) page.call('start', button.dataset.start);
	});

	//== Moving the map =============================================================

	var DRAG_FROM = 4; // pixels the mouse moves before it is a drag and no click
	var grabbed = null; // where the mouse went down: {pixelX, pixelY, x, y (the view then)}
	var dragged = false; // the last press moved the map
	element('map').addEventListener('mousedown', function (event) {
		dragged = false;
		if (view && !event.target.closest('button')) grabbed = {pixelX: event.clientX, pixelY: event.clientY, x: view.x, y: view.y};
	});
	window.addEventListener('mousemove', function (event) {
		if (!grabbed) return;
		var movedX = event.clientX - grabbed.pixelX, movedY = event.clientY - grabbed.pixelY;
		if (!dragged && Math.abs(movedX) + Math.abs(movedY) < DRAG_FROM) return;
		dragged = true;
		element('map').classList.add('dragging');
		view.x = grabbed.x - movedX * metersPerPixel();
		view.y = grabbed.y - movedY * metersPerPixel();
		applyView();
	});
	window.addEventListener('mouseup', function () {
		grabbed = null;
		element('map').classList.remove('dragging');
	});
	element('map').addEventListener('wheel', function (event) {
		event.preventDefault();
		var size = mapSize();
		zoom(event.deltaY > 0 ? ZOOM_STEP : 1 / ZOOM_STEP, event.clientX - size.left, event.clientY - size.top);
	});
	element('zoomIn').addEventListener('click', function () { zoomMiddle(1 / ZOOM_STEP); });
	element('zoomOut').addEventListener('click', function () { zoomMiddle(ZOOM_STEP); });
	element('showAll').addEventListener('click', function () { if (state) showArea(shownLines()); });
	window.addEventListener('resize', function () { if (view) applyView(); });

	page.start(function (message) {
		state = message;
		state.lines = page.list(state.lines);
		state.lines.forEach(function (line) {
			line.stops = page.list(line.stops);
			line.points = page.list(line.points);
		});
		draw();
		if (!view) showArea(shownLines());
	});
})();
