// Career-Convoy Bus Bar: shows while you sit in a bus: the line you drive, what to do now, the stops
// done, the people on board, and buttons for the doors, kneeling and the line map.
// Data: guihook "CareerConvoyBusBar" from busBar.lua (see there; only when it changes). The buttons
// call careerConvoy_busBar.uiDoors / uiKneel / uiLines.
// The app's frame lets clicks through ("interactive": "no" in app.json), only the bar takes them
// (app.css): without a bus nothing is in the way.
//
// Note: only var/function at the top level – the game evaluates app.js again in the same scope
// when the apps are reloaded.

var careerConvoyBusBarApp = angular.module('beamng.apps');

careerConvoyBusBarApp.directive('careerConvoyBusBar', [function () {
	return {
		templateUrl: '/ui/modules/apps/CareerConvoy-BusBar/app.html',
		replace: true,
		restrict: 'EA',
		scope: true
	};
}]);

careerConvoyBusBarApp.controller('CareerConvoyBusBar', ['$scope', function ($scope) {
	$scope.bar = {};
	$scope.stops = []; // the numbers of the line's stops, 1 to the last

	function lua(command) {
		bngApi.engineLua('if careerConvoy_busBar then careerConvoy_busBar.' + command + '() end');
	}

	$scope.$on('CareerConvoyBusBar', function (event, data) {
		$scope.$evalAsync(function () {
			$scope.bar = data && data.shown ? data : {};
			var count = $scope.bar.line ? $scope.bar.line.stops : 0;
			if (count !== $scope.stops.length) {
				$scope.stops = [];
				for (var number = 1; number <= count; number++) $scope.stops.push(number);
			}
		});
	});

	$scope.known = function (state) { return state === true || state === false; };
	$scope.toggleDoors = function () { lua('uiDoors'); };
	$scope.toggleKneel = function () { lua('uiKneel'); };
	$scope.openLines = function () { lua('uiLines'); };

	// the bar as it is now (Lua sends it only when it changes)
	lua('uiRequest');
}]);
