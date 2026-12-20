// Career-Convoy :: the casino's jukebox page: the song that plays, the queue and every song
//
// Only shows the jukebox and sends what the player clicks: the server keeps the songs and the
// queue and takes the chips (Resources/Server/.../jukebox.lua); the music itself plays in the menu
// window (app.js), also with this page closed. Talking to the menu window, the bar and the guide:
// ../casino.js.
//   in   the jukebox: songs [{title, file, seconds}], song (the number of the one that plays),
//        elapsed (s of it), queue [{song, name, mine}], chips, price, musicVolume (0 to 100, the
//        player's own)
//   out  {type: 'action', action: 'queue', value: song}  {type: 'action', action: 'moveUp', value: place}
//        {type: 'action', action: 'volume', value: 0 to 100}
// The time of the song runs on here between two states. The music slider sends while it is
// dragged, at most every VOLUME_STEP ms.

(function () {
	var VOLUME_STEP = 150; // ms

	var jukebox = null; // the state the server sent last
	var receivedAt = 0; // performance.now() when it came
	var volumeSent = 0; // performance.now() when the volume went out last
	var firstState = true;

	function timeOf(seconds) {
		seconds = Math.max(0, Math.floor(seconds));
		return Math.floor(seconds / 60) + ':' + ('0' + seconds % 60).slice(-2);
	}

	function escaped(text) {
		var element = document.createElement('span');
		element.textContent = text;
		return element.innerHTML;
	}

	// A button that costs chips: the label, then the price with a chip.
	function paidButton(label, action, value, title) {
		var affordable = jukebox.chips >= jukebox.price;
		return '<button class="button" data-action="' + action + '" data-value="' + value + '" title="' + title + '"' +
			(affordable ? '' : ' disabled') + '>' + label + ' <span class="price">' + jukebox.price + '<span class="balance-chip"></span></span></button>';
	}

	function showNow() {
		var song = jukebox && jukebox.songs[jukebox.song - 1];
		document.getElementById('bars').classList.toggle('playing', !!song);
		document.getElementById('nowTitle').textContent = song ? song.title : 'No songs yet';
		if (!song) {
			document.getElementById('progressFill').style.width = '0';
			document.getElementById('nowTime').innerHTML = '&nbsp;';
			return;
		}
		var played = Math.min(song.seconds, (jukebox.elapsed || 0) + (performance.now() - receivedAt) / 1000);
		document.getElementById('progressFill').style.width = (100 * played / song.seconds) + '%';
		document.getElementById('nowTime').textContent = timeOf(played) + ' / ' + timeOf(song.seconds);
	}

	function showQueue() {
		var rows = jukebox.queue.map(function (entry, index) {
			var song = jukebox.songs[entry.song - 1] || {title: '?'};
			var place = index + 1;
			return '<div class="row' + (entry.mine ? ' mine' : '') + '"><span class="place">' + place + '</span>' +
				'<div class="song"><b>' + escaped(song.title) + '</b><span>by ' + escaped(entry.name) + '</span></div>' +
				(place > 1 ? paidButton('&#9650;', 'moveUp', place, 'Move up') : '') + '</div>';
		});
		document.getElementById('queueRows').innerHTML = rows.length ? rows.join('') : '<div class="empty">Empty. The list plays on.</div>';
	}

	function showSongs() {
		var rows = jukebox.songs.map(function (song, index) {
			var number = index + 1;
			return '<div class="row' + (number === jukebox.song ? ' playing' : '') + '">' +
				'<div class="song"><b>' + escaped(song.title) + '</b><span>' + timeOf(song.seconds) + '</span></div>' +
				paidButton('Queue', 'queue', number, 'Queue') + '</div>';
		});
		document.getElementById('songRows').innerHTML = rows.length ? rows.join('') : '<div class="empty">No songs yet.</div>';
	}

	function showVolume(value) {
		document.getElementById('musicVolume').value = value;
		document.getElementById('musicVolumeValue').textContent = value + '%';
	}

	function receive(state) {
		state.songs = casino.list(state.songs);
		state.queue = casino.list(state.queue);
		jukebox = state;
		receivedAt = performance.now();
		document.getElementById('chips').textContent = casino.formatted(state.chips || 0);
		if (firstState) {
			firstState = false;
			showVolume(Math.round(Number(state.musicVolume) || 0));
		}
		showNow();
		showQueue();
		showSongs();
	}

	//== Clicks ================================================================

	document.querySelector('.lounge').addEventListener('click', function (event) {
		var button = event.target.closest('button[data-action]');
		if (!button || button.disabled) return;
		casino.play('chip');
		casino.post({type: 'action', action: button.dataset.action, value: Number(button.dataset.value)});
	});

	var slider = document.getElementById('musicVolume');
	function sendVolume(always) {
		var now = performance.now();
		if (!always && now - volumeSent < VOLUME_STEP) return;
		volumeSent = now;
		casino.post({type: 'action', action: 'volume', value: Number(slider.value)});
	}
	slider.addEventListener('input', function () {
		showVolume(slider.value);
		sendVolume(false);
	});
	slider.addEventListener('change', function () { sendVolume(true); });

	setInterval(function () { if (jukebox) showNow(); }, 500);
	casino.start(receive);
})();
