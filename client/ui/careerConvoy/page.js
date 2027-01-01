// Career-Convoy :: what every page over the screen needs (a page loads it before its own script)
//
// A page (ui/careerConvoy/<path>/index.html, opened by pages.lua) runs in a frame of the
// Career-Convoy menu window and talks to it by postMessage (app.js there): its data comes in
// ({type: 'message', message}); the page sends {type: 'ready'} once it is loaded, {type: 'typing',
// typing} (a text field got or lost the keyboard: the game then lets keys through to it) and
// {type: 'call', name, values}: a call of its owner's onCall (pages.lua).
//
//   page.start(onMessage)   call it once: onMessage(message) gets what the owner sends; the ✕ in the bar
//                           (#closeButton) closes the page
//   page.call(name, ...)    asks the owner for something, with up to three values: numbers, switches or
//                           texts of at most 400 characters
//   page.close()            closes the page
//   page.list(value)        a list from Lua or the server: an empty one arrives as an object
//   page.formatted(count)   12500 -> "12,500"
// The look every page shares (the bar, its buttons): page.css.

var page = (function () {
	function post(message) {
		if (window.parent && window.parent !== window) window.parent.postMessage(message, '*');
	}

	function call(name) {
		post({type: 'call', name: name, values: Array.prototype.slice.call(arguments, 1)});
	}

	function close() {
		call('close');
	}

	function list(value) {
		return Array.isArray(value) ? value : [];
	}

	function formatted(count) {
		return Number(count || 0).toLocaleString('en-US');
	}

	function isTextField(element) {
		return element.tagName === 'TEXTAREA' || (element.tagName === 'INPUT' && /^(text|number|password|search)$/.test(element.type));
	}

	function start(onMessage) {
		window.addEventListener('message', function (event) {
			var data = event.data || {};
			if (data.type === 'message' && data.message) onMessage(data.message);
		});
		document.getElementById('closeButton').addEventListener('click', close);
		document.addEventListener('focusin', function (event) {
			if (isTextField(event.target)) post({type: 'typing', typing: true});
		});
		document.addEventListener('focusout', function (event) {
			if (isTextField(event.target)) post({type: 'typing', typing: false});
		});
		post({type: 'ready'});
	}

	return {start: start, call: call, close: close, list: list, formatted: formatted};
})();
