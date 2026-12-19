# Development

- [Repository layout](#repository-layout)
- [Building and testing](#building-and-testing)
- [Releasing a new version](#releasing-a-new-version) (step by step: [Making a release](releasing.md))
- [How it works](#how-it-works)
- [Known limitations](#known-limitations)
- [Project status](#project-status)

**Language: English only.** Everything in this repository is English: code comments, strings, logs, UI texts, test descriptions, tool output and docs. `tests/language_check.py` runs as part of `tools/test.sh` and fails on German text, so no release is built until it is fixed.

## Repository layout

```
client/                          client mod (packed into Resources/Client/CareerConvoy.zip)
  lua/ge/extensions/careerConvoy/  game-engine Lua, one file per area (see below)
  lua/vehicle/extensions/auto/     vehicle Lua, loaded by the game in every vehicle:
                                   careerConvoyVehicle (ghost, traffic AI), careerConvoyRope (ropes
                                   and straps), careerConvoyTowJobs (the broken-down car),
                                   careerConvoySyncGuard (BeamMP's position sync during a pause and
                                   with invalid values)
  scripts/careerConvoy/            mod entry point (loads the extensions)
  ui/modules/apps/                 the three UI apps: CareerConvoy-Menu (the menu with the steering
                                   wheel), CareerConvoy-Phone (phone with the Jobs, Tow, Straps,
                                   Fuel, Bank and Settings apps) and CareerConvoy-SpeedLimit (the
                                   speed limit sign)
  ui/careerConvoy/icons.svg        every icon of the UI apps, in one file (see "Icons" below)
  ui/careerConvoy/wallpapers/      the phone's wallpapers (Settings app), one SVG each
  ui/careerConvoy/casino/          the casino games, an HTML page each (blackjack/, slots/,
                                   roulette/, poker/, jukebox/ with its music files in
                                   jukebox/music/),
                                   shown by the menu window in a frame; casino.js and casino.css:
                                   what every page shares
  levels/west_coast_usa/…          enlarged garage-computer zones (generated, see tools/zones) and
                                   the models of the signs, the billboard posters and the casino room
                                   (art/shapes/careerConvoy/, generated, see tools/signs and
                                   tools/casino)
Resources/Server/CareerConvoy/   server plugin: main.lua wires up the modules in lua/careerConvoy/
tests/                           tests for money, saved data and server settings, the language check
tools/                           build, test, package, release and server scripts
docs/                            documentation
.github/workflows/release.yml    releases: the "Run workflow" button, and the Discord post
.github/workflows/dev-build.yml  dev builds of every branch but main (pre-releases "build-<branch>")
.github/workflows/tests.yml      checks of a pull request into main (tests, version)
stylua.toml                      Lua formatting (StyLua)
.vscode/                         VS Code: StyLua formats Lua on save; recommended extensions
```

## Building and testing

You need `luajit`, `lua5.3`, `python3` and `zip`. On Fedora: `sudo dnf install luajit lua5.3 python3 zip`. On Debian/Ubuntu: `sudo apt install luajit lua5.3 python3 zip`.

```bash
tools/test.sh      # syntax check, all tests, the English-only language check and the naming check
tools/build.sh     # build Resources/Client/CareerConvoy.zip from client/
tools/package.sh 0.35.0  # tests + build + release package CareerConvoy-0.35.0.zip
tools/package.sh --dev   # the same as a dev build, CareerConvoy-<last release>-dev.<commit>.zip
tools/version.sh         # the last release's version; "patch", "minor", "major": the next one
tools/version_check.sh   # the version in the code stays "dev"; a change of tools/server.sh
                         # raises its SCRIPT_REVISION (PR check)
tools/release_notes.sh   # notes of the next release: the pull requests since the last one
tools/discord_release.sh # post a release to the Discord releases channel (release workflow)
```

The tests rebuild the BeamNG and BeamMP APIs as mocks. `tests/client_test.lua` plays through the career start (with the save profile per account) and money from `/pay` and loans; `tests/server_test.lua` covers payments, loans, settings from the console and the menu, saves per account, fuel prices, licenses, jobs and job levels, and saving the server's files; `tests/config_update_test.lua` checks that server settings survive an update.

### What gets tests

Mocks only check our own idea of the game, so features are checked **in the game**. Tests only
guard what breaks silently: money, saved data, server settings and their migration, and messages
the server must check. No tests for UI, texts, drawing or features still being tried out. A test
that fails after an intended change is changed or deleted.

### Lua formatting

All Lua code is formatted with [StyLua](https://github.com/JohnnyMorganz/StyLua) as set in `stylua.toml` (tabs, lines up to 120 characters, double quotes). In VS Code, install the recommended "StyLua" extension: `.vscode/settings.json` makes it format a Lua file on save. Without VS Code: `stylua .` formats everything.

Neither `tools/test.sh` nor the pull request check tests the formatting.

StyLua puts only one space before a comment at the end of a line, so comments are not lined up in columns. To keep a hand-made layout (a table laid out as a grid, for example), put `-- stylua: ignore start` and `-- stylua: ignore end` around it.

## Branches: a branch per change, then main

- **Every change gets its own branch** (from `main`), named `<type>/<topic>`: `feat/`, `fix/`, `refactor/`, `docs/`, `ci/` or `chore/`, e.g. `fix/rope-after-reset` (see `CLAUDE.md`). Every push to a branch other than `main` runs `.github/workflows/dev-build.yml`: all tests, then `tools/package.sh --dev`, which stamps the version `<last release>-dev.<commit>` into the package (the code itself always says `"dev"`). The zip replaces the branch's GitHub pre-release `build-<branch>`. A test server installs the newest dev build with `./server.sh update --dev`, or one branch's with `./server.sh update --dev=<branch>` (see [Test server](server-setup.md#test-server-dev-builds)).
- **`main`** collects the changes for the next release. Once a change works in the game, open a pull request into `main`. `.github/workflows/tests.yml` checks it: all tests, and `tools/version_check.sh` – the version in the code stays `"dev"`.
- When a branch is deleted (after its pull request was merged), the workflow removes its dev build. Turn on "Automatically delete head branches" in the repository settings, so this happens by itself.
- Nothing is pushed to `main` directly; a ruleset for `main` (require a pull request and the checks "tests" and "version", block force pushes) makes sure of it.

## Releasing a new version

Step by step, for everyone: **[Making a release](releasing.md)**. In short: on GitHub, **Actions → Release → Run workflow**, pick patch, minor or major, run. How it works inside:

- **Version:** the code says `VERSION = "dev"` (the client's `util.lua`, the server's `main.lua`); the releases are the tags `v<x.y.z>`. `tools/version.sh` gives the next version after the last tag (or checks an exact one), and `tools/package.sh <version>` stamps it into the package only. Client and server versions in a package always match; players with a mismatching cached mod see a dialog.
- **The run** (`.github/workflows/release.yml`): stops with a note if `client/`, `Resources/` and `tools/server.sh` are unchanged since the last tag; otherwise runs all tests, builds `CareerConvoy-<version>.zip` and creates release `v<version>` on the commit of `main`. If a test fails, nothing is released.
- **Notes:** title and text of every pull request merged into `main` since the last release (`tools/release_notes.sh`). Write every pull request text for players and server owners: `.github/pull_request_template.md` gives the sections (short bullet points), and its hints (HTML comments) are left out.
- **Discord:** the same notes are posted to the releases channel (`tools/discord_release.sh`), through the webhook in the repository secret `DISCORD_RELEASE_WEBHOOK` (Settings → Secrets and variables → Actions; the webhook comes from Edit Channel → Integrations → Webhooks). Without the secret, nothing is posted.
- **Review first:** the release is created as a draft and not posted. Publishing it by hand fires the `release: published` event; the workflow's job `discord` then posts the release's text. A release the workflow publishes itself fires no event (events of the workflow's own token start no workflows), so nothing is posted twice.
- `tests/config_update_test.lua` compares with the last release tag (`v*`); the `build-*` tags of dev builds don't count.

**Changing a default:** just change it in `DEFAULTS` in the server's `config.lua`. Existing servers pick up the new default automatically, unless someone changed that value (see [How settings survive updates](configuration.md#how-settings-survive-updates)).

**Renaming or removing a setting:** add it to `RENAMED` (new name → old name) or `REMOVED` in the server's `config.lua`. Servers keep the old value under `_retired` either way, and a rename takes it from there. `tests/config_update_test.lua` compares `DEFAULTS` with the last release (git tag) and fails if a setting is gone without an entry or changed its type, so this can't be forgotten.

## How it works

### Features: one name on client and server

The mod is split into features. A feature that needs the server has a file of **the same name** on
both sides: `client/lua/ge/extensions/careerConvoy/<name>.lua` and
`Resources/Server/CareerConvoy/lua/careerConvoy/<name>.lua`. Its messages are described in one
place: the header of the server file (`MESSAGES`, with `in` from a client and `out` to a client);
the client file points there.

| Feature | Client | Server | UI | Messages |
|---|---|---|---|---|
| Joining, career start | `join.lua` | `join.lua` | – | `convoy_hello`, `convoy_config`, `convoy_careerResult` |
| Settings | `menu.lua` | `settings.lua` (`config.lua`) | Menu: Traffic, Options | `convoy_configUpdate`, `convoy_setSetting` |
| Players | `players.lua` | `players.lua` | Menu: Players | `convoy_status`, `convoy_players` |
| Traffic, traffic lights | `traffic.lua` | `traffic.lua` | Menu: Traffic | `convoy_traffic`, `convoy_signals` |
| Visible and hidden cars | `vehicles.lua` | `vehicles.lua` | – | `convoy_vehicleReport`, `convoy_vehicleStatesRequest`, `convoy_vehicleStates` |
| Couplings | `couplings.lua` | `couplings.lua` | – | `convoy_couplings` |
| Glitches in the log | `instability.lua` | `instability.lua` | – | `convoy_glitch` |
| Time of day | `environment.lua` | `environment.lua` | Menu: Time | `convoy_time`, `convoy_timeControl` |
| Fuel prices | `fuel.lua` | `fuel.lua` | Phone: Fuel | `convoy_fuelDelivered`, `convoy_fuelPrices` |
| Money transfers | `money.lua` | `money.lua` | Phone: Bank, call | `convoy_paySend`, `convoy_payFunds`, `convoy_payFundsResult`, `convoy_payOffer`, `convoy_payAnswer`, `convoy_payOfferEnd`, `convoy_payDebit`, `convoy_payDebitResult`, `convoy_payCredit`, `convoy_payCreditAck` |
| Loans | `loans.lua` | `loans.lua` | Phone: Bank | `convoy_loanRequest`, `convoy_loanTake`, `convoy_loanPayOff`, `convoy_loan`, `convoy_loanBook`, `convoy_loanBooked` |
| Jobs | `jobs.lua`, `towJobs.lua`, `taxiJobs.lua`, `cashJobs.lua` | `jobs.lua`, `levels.lua`, `payouts.lua` | Phone: Jobs | `convoy_jobsRequest`, `convoy_jobs`, `convoy_jobGenerate`, `convoy_jobOffer`, `convoy_jobTake`, `convoy_jobGiveUp`, `convoy_jobDone`, `convoy_jobPaid`, `convoy_jobPaidAck` |
| Casino chips | `chips.lua`, `casinoRoom.lua` | `chips.lua` | Menu: cashier | `convoy_chipsRequest`, `convoy_chipsBuy`, `convoy_chipsCashOut`, `convoy_chips`, `convoy_chipBook`, `convoy_chipBooked` |
| Blackjack | `blackjack.lua`, `casinoGames.lua`, `casinoRoom.lua` | `blackjack.lua`, `cards.lua`, `chips.lua` | Menu: game page | `convoy_blackjackOpen`, `convoy_blackjackBet`, `convoy_blackjackAction`, `convoy_blackjackClose`, `convoy_blackjack` |
| Slots | `slots.lua`, `casinoGames.lua`, `casinoRoom.lua` | `slots.lua`, `chips.lua` | Menu: game page | `convoy_slotsOpen`, `convoy_slotsSpin`, `convoy_slots` |
| Roulette | `roulette.lua`, `casinoGames.lua`, `casinoRoom.lua` | `roulette.lua`, `chips.lua` | Menu: game page | `convoy_rouletteOpen`, `convoy_rouletteBet`, `convoy_rouletteAction`, `convoy_rouletteClose`, `convoy_roulette` |
| Poker | `poker.lua`, `casinoGames.lua`, `casinoRoom.lua` | `poker.lua`, `cards.lua`, `chips.lua` | Menu: game page | `convoy_pokerOpen`, `convoy_pokerCreate`, `convoy_pokerJoin`, `convoy_pokerSit`, `convoy_pokerStandUp`, `convoy_pokerStart`, `convoy_pokerAction`, `convoy_pokerBack`, `convoy_pokerLeave`, `convoy_pokerClose`, `convoy_poker` |
| Jukebox | `jukebox.lua`, `casinoGames.lua`, `casinoRoom.lua` | `jukebox.lua`, `jukeboxSongs.lua`, `chips.lua` | Menu: game page, music | `convoy_jukeboxRequest`, `convoy_jukeboxQueue`, `convoy_jukeboxMoveUp`, `convoy_jukebox` |
| Licenses | `licenses.lua` | `licenses.lua` | Menu: license shop | `convoy_licensesRequest`, `convoy_licenses`, `convoy_licenseBuy`, `convoy_licenseCharge`, `convoy_licenseChargeResult` |
| Dialogs | `welcome.lua` | `util.lua` (`util.dialog`) | Menu: dialog | `convoy_dialog` |

Only on the client: `protect`, `garage`, `sendRate`, `nodeGrabber`, `rope`, `ropeRemote`, `tow`,
`straps`, `phone`, `bank`, `speedLimit`, `buildingSigns`, `signLights`, `casinoRoom`, `cleanup` (see `modScript.lua`).
Only on the server, the shared core: `util`, `config`, `profiles`, `commands`.

### Server modules

BeamMP runs every `.lua` file right in the plugin folder, all in one Lua state, and finds `require("careerConvoy.<name>")` in the plugin's `lua/` folder. So `main.lua` is the only file there; it only wires up the modules in `lua/careerConvoy/`. Every module is built the same way:

1. a header: what it does, then `MESSAGES` (every message it sends or receives, with its fields);
2. its own functions (what other modules use is in the module's table);
3. after `--== Called by main.lua ===`, the parts `main.lua` uses, all optional.

The module's table is named like the module (`local fuel = {}` … `return fuel`), and the other modules use the same name (`local fuel = require("careerConvoy.fuel")`), so a name reads the same everywhere. No one-letter names or short forms, also not for loop variables or parameters.

| Part | What it is |
|---|---|
| `load()` | at start (`onInit`): read the module's file in `config/`; `config` loads first |
| `tick()` | every second (`convoy_tick`) |
| `leave(player_id)` | the player left: forget them. `players` goes last (the others still need the name and profile), then everyone gets their new traffic share |
| `consoleCommands` | `convoy <name> ...`: `{name, help = {{syntax, what}}, run(words) -> answer}`; `commands.lua` builds `convoy help` from them |
| `chatCommands` | `/<name> ...`: `{name, syntax, what, run(player_id, rest)}`; `commands.lua` builds `/convoyhelp` from them |
| `timers` | `{event = seconds}`: the event of `events` runs that often |
| `events` | handlers for BeamMP and client events (`convoy_jobTake`, `onPlayerJoin` ...): `main.lua` makes each a global of that name and registers it |

Helpers every module uses are in `util.lua` (logging, JSON, messages to one player, the files in `config/`) and `players.lua` (`sendToPlaying`, `sendToConnected`, `sendToOthers`; `readFromPlaying` reads a message only from a player whose career runs). A new module goes into `MODULES` in `main.lua`; a hot reload of `main.lua` then loads it again too.

### Client extensions

Every file in `client/lua/ge/extensions/careerConvoy/` is a BeamNG extension (`extensions.careerConvoy_<name>`), loaded by `modScript.lua`. Every one is built the same way:

1. a header: what it does; a feature module then says where its messages are described (`-- Messages: the server's fuel.lua.`);
2. its table, named like the file (`local fuel = {}` … `return fuel`), then the other extensions it uses under their own names (`local util, rope`), its constants and its state;
3. its own functions, in sections (`--== The shop ===`);
4. after `--== Hooks ===`, the game's hooks it uses (`onUpdate`, `onCareerActive`, `onBeamMPServerLeave` …; a hook that only serves one part of the file may stay with that part), then `onExtensionLoaded` (looks up `util` and the other extensions, registers its messages with `util.on`) and last `onInit` (`setExtensionUnloadMode(<name>, "manual")`).

Helpers every extension uses are in `util.lua` (logging, messages to the server, toasts, `util.extension(name)` to look up another extension without loading it, phone apps, vehicle speed and BeamMP ids, replacing game functions safely). The same naming rule as on the server: no one-letter names or short forms, `tests/naming_check.py` checks it.

### What the mod fixes, and where

One line per problem. Each file starts with a comment that explains the details.

| Problem with the career in multiplayer | Solution | File |
|---|---|---|
| Starting the career **deletes all other players' cars** | During `activateCareer`, `removeAll` and the "safe list" skip remote vehicles | `protect.lua` |
| One broken career module blocks all others (for example insurance) | Every `onCareerActive` handler runs inside `xpcall` during the start | `protect.lua` |
| The career has to start automatically on join | The server sends settings; the client starts the profile in *Open World* mode | `join.lua` |
| Joining hangs forever in a loading screen | Hanging loading screens are released after 60 s and the result is reported to the server | `join.lua` |
| BeamNG 0.40 sometimes lands in the main menu after joining | After the career start the mod switches back to the driving screen once | `welcome.lua` |
| The career hides and shows cars (garage, dealer, hidden traffic reserve), but others don't see it | Every client reports its own cars' visibility every second (also cars hidden before BeamMP gave them a server id); the server sends the changes to everyone | `vehicles.lua` |
| Your name tag above every one of your traffic cars | Traffic and parked cars are marked and their name tags hidden | `vehicles.lua` |
| Your police or traffic "takes over" other players | Remote cars get `ignoreTraffic` | `vehicles.lua` |
| Your traffic and parked cars appear on top of other players, or vanish right next to them | Other players' own vehicles (not their traffic) get the game's `trafficClearRadius` (40 m): traffic spawn points, traffic respawns and parking spots keep that distance | `vehicles.lua` |
| Other players' vehicles blow up after someone pauses ("Instability detected") and wreck cars next to them | On a pause BeamMP sets the game speed to 0, and `positionVE` divides by it. The guard keeps the last real speed and skips `positionVE` while paused | `careerConvoySyncGuard.lua` |
| BeamMP's sync pushes invalid values (NaN, infinite) into other players' vehicles; they blow up and wreck the cars next to them | Nothing of BeamMP checks the numbers. `velocityVE`'s corrections and `positionGE.setPositionRotationVelocity` (setting a car in place) drop a call with a value that is not a finite number, or for a car that is already broken | `careerConvoySyncGuard.lua`, `instability.lua` |
| Other players' parked cars and traffic blow up ("Instability detected") and wreck the cars next to them | BeamMP sends every own car's position up to 50 times a second and holds each copy to it with forces while the last packet is younger than 0.1 s, also a parked car standing still. `positionGE.sendVehiclePosRot` drops positions of your parked cars standing still (once a second), of traffic far from every other player (twice a second) and of hidden cars (none); in between BeamMP leaves the copy to the game's physics. Like Mileage's send rate | `sendRate.lua`, `vehicles.lua` (`trafficKind`) |
| A physics glitch goes unnoticed: which cars blew up, and whose | BeamMP cleans up after a glitch itself (`onInstabilityDetected`: physics reset, which puts your car back where it was spawned, in the career the garage). Career-Convoy leaves that as it is and shows one toast per glitch that hits one of your cars, naming the other players whose cars blew up in the same moment; the log lists every vehicle with what happened just before (speed, last spawn, reset or placement by BeamMP, coupled, nearest other player and whether it was hidden, game speed). Glitches of your own vehicles also go to the server log (`convoy_glitch`), and so does every reset of a car that is not traffic (`onVehicleReset`, with its position) | `instability.lua`, server |
| A trailer or dolly follows the truck but hangs uncoupled on other PCs | BeamMP sends a coupling only once. Every client reports its own couplings (`convoy_couplings`), and the others retry missing ones with BeamMP's `couplerVE.toggleCouplerState` until they hold | `couplings.lua`, server |
| **Duplicate cars** when tuning, changing parts or painting | BeamMP rebuilds the wrong car, so `getPlayerVehicle(0)` points at the right one for that call | `garage.lua` |
| Other players on foot are invisible | A visible BeamMP unicycle variant | `garage.lua` |
| You have to stand exactly in front of a garage computer | Enlarged computer zones on West Coast USA (generated from the original level file), plus a range boost while playing on other maps | `levels/…`, `tools/zones/`, `garage.lua` |
| Traffic costs a lot of performance on every PC | Traffic spawns as simplified vehicles, and BeamMP sends that model to everyone | `join.lua`, `traffic.lua` |
| A mission start deletes all your traffic and parked cars and spawns them again at its end. BeamMP builds other players' new cars only once you slow down (its spawn queue), so while you drive their new traffic is missing on your PC, and on its owner's PC you crash into it | On a server the cars are hidden for the mission instead (`gameplay_traffic.freezeState` / `unfreezeState` with `despawnVehicles` / `respawnVehicles` off) and shown again at its end; the visibility sync hides them for everyone | `traffic.lua`, `vehicles.lua` |
| A mod car in someone's traffic is missing for players without the mod | The server turns off mod cars in the traffic (`trafficAllowMods`) | `join.lua`, server |
| More parked cars than set (all of the pool, reserve too) after the career start | The game builds the parked cars' pool only once they have spawned and then ignores the amount set before; `onParkingVehiclesActivated` sets it again | `traffic.lua` |
| Too much traffic with many players | The server splits a total limit across all players | `traffic.lua`, server |
| BeamMP refuses cars over its limit (`MaxCars`, per player) and deletes them at once: traffic goes missing, a car out of the garage vanishes. All of a player's traffic counts, the hidden reserve too | The server reads the limit (`MP.Get(MP.Settings.MaxCars)`) and fits every share 10 cars below it: both kinds of traffic shrink alike, the reserve gets what is left (the client takes it from the share). The log says when traffic is reduced and which `MaxCars` would fit; a refused car (`postVehicleSpawn`) is logged and the player is told | server, `traffic.lua` |
| Traffic AI drives too close and rams players | Lower aggression and grip estimate, larger safety gap and sight range (set inside `ai.lua` through upvalues, no game files edited). Police excluded | `traffic.lua`, `careerConvoyVehicle.lua` |
| Everybody has a different time of day | The server runs the clock, and the pause-menu environment controls are locked | `environment.lua`, server |
| Different traffic light cycles | The server syncs the signal timer | `traffic.lua`, server |
| Finding friends on the map | Players tab: navigate, watch, optional teleport, status on name tags | `players.lua` |
| Fuel prices differ per player, and deliveries have no effect on the world | Shared base prices, deliveries lower prices for everyone | `fuel.lua`, server |
| Settings can only be changed in the console | The Career-Convoy menu syncs every change to all players | `ui/…/CareerConvoy-Menu`, `menu.lua`, `environment.lua` (time) |
| New players don't know the features | Welcome dialog with "Don't show again" | `welcome.lua` |
| Keys bound while the mod was called SharedCareer: the game reports "Couldn't find action sharedCareerMenu" on every start | Once per PC the old actions in `settings/inputmaps/*.diff` get the new names; a binding that is only the default key is dropped | `cleanup.lua` |
| Leaving a server: BeamMP removes the mod and reloads Lua, and the game tries to load every Career-Convoy extension again (about 30 error lines) | The extensions are kept out of the game's list for a Lua reload (`extensions.disableSerialization`); BeamMP runs `modScript.lua` again on every join | `modScript.lua` |
| The game logs "Dealership has no doors" for every facility without doors, again with every new job | The middle of a facility's doors is worked out by the mod, without the game's error line | `util.lua` (`facilityDoor`) |
| Red "Unknown app" boxes after switching from Mileage | Mileage apps are removed from the players' layouts, with a backup first | `cleanup.lua` |
| The career blocks the node grabber in a vehicle and in the free camera | After every input filter change (hook `onActionFilterUpdated`) only the career's group `careerNodeGrabberActions` is lifted; other blocks (certification test) stay | `nodeGrabber.lua` |
| Grabbing another vehicle from inside one ends in a "Fatal Lua Error" (`getPlayerVehicleID`): the game switches to the free camera and passes no player on to `core_camera.resetCamera` | `resetCamera` gets player 0 when none is given | `nodeGrabber.lua` |
| The career's node grabber is too weak to move heavy vehicles (engine limit) | Own ropes with physics. The vehicle Lua pulls the nodes around the grip at the physics rate (`onPhysicsStep`, `applyForceVector`): a stiff, pull-only rope with a winch motor that stalls at the pull limit and a rope that snaps on a hard jolt. A vehicle holds several ropes at once, each under the rope id the GE side gave it. `rope.lua` keeps them all, talks to the vehicles and draws them; the Tow app (`tow.lua`) and the Straps app (`straps.lua`) use it. A rope's loose end (the Tow app's anchor, a strap added by hand) is moved with one remote: `ropeRemote.lua` (moving it, where it would hook on) and the phone's `shared/remote.html` | `rope.lua`, `ropeRemote.lua`, `tow.lua`, `careerConvoyRope.lua` |
| Towing on the rope: the anchor on another vehicle | Nothing hooks on by itself. Your vehicles near the anchor name their tow hitches and the point where it would hook on (`anchorNear` → `onAnchorNear`: a hitch within 0.7 m, else the nearest sturdy node within 0.5 m); the Tow app shows it as a ring and offers "Hook on" (`anchorHook` → `onAnchorNode`). Then the anchor moves with that vehicle, at the speed of its node (from its movement, so turning counts), and the rope's pull goes back to it (`onRopePull` → `anchorPull`) | `rope.lua`, `tow.lua`, `careerConvoyRope.lua` |
| A car on a trailer slides off | Straps: ropes of kind STRAP from the car to the vehicle below, pulled tight by 1.2 cm when hooked on and softer than a winch line. "Tighten" hauls them in like a very weak winch (winch 1 at 0.1 m/s, stalling at 25 % of the car's weight); a strap never pays out. A strap pulls only once it is hooked on; by hand, its end is moved with the remote (`ropeRemote.lua`). A strap's pull reaches the trailer a few frames late (through the GE side), which rocked it, with four straps more and more: for straps `rope.lua` smooths that pull and the anchor's speed, so only the steady load gets through. "Strap down" asks the car for four sturdy, low corners (`strapCorners`) and your vehicles near it for the nearest sturdy node below each (`hookBelow`). The Tow app's "Strap down" (`straps.strapOnto`) asks only the vehicle the tow rope is hooked on | `straps.lua`, `rope.lua`, `careerConvoyRope.lua` |
| A rope must never pull a vehicle that was reset or teleported back to its old anchor, or drag a torn-off part | The vehicle drops the rope on a reset, a jump or a torn-off tie node (`onRopeLost`); the GE side also releases it after a reset and when the vehicle stops reporting | `careerConvoyRope.lua`, `rope.lua` |
| The rope end stuttered (the vehicle reports its grip only 10 times per second) | The GE side draws the rope end from the tie node's position every frame | `rope.lua` |
| A vehicle wrapped around a lamp post can't be pulled free, and the career's "Tow to road" costs $75 | "To the road" in the Tow app uses the game's own `spawn.teleportToLastRoad`, free, while the vehicle stands still and isn't chased by the police | `tow.lua` |
| One place for Career-Convoy apps | The phone with an app registry (`phone.registerApp`); the UI app is only a tab at the screen edge | `phone.lua`, `ui/…/CareerConvoy-Phone` |
| Sending money to other players | "Send" in the Bank app or `/pay`: the receiver accepts on the phone, then a two-step transfer that books each step exactly once, also after a crash, reconnect or server restart (`config/transfers.json`; the clients keep the ids they booked in the career save) | `money.lua`, server |
| Jobs for everyone | The server keeps one job list and asks a client to make up each job. What all jobs share (taking, giving up, the route, the Jobs app, levels, a pay that arrives exactly once, also after a crash or reconnect: `config/payouts.json`, `convoy_jobPaid` / `convoy_jobPaidAck`) is in `jobs.lua`; each kind of job is a job type, see [Job types](#job-types) | `jobs.lua`, server, `ui/…/CareerConvoy-Phone` |
| Job licenses that a client can't make up | The server keeps the licenses, their prices and who owns which (`config/licenses.json`, per profile). The License Office is a career marker on the map; buying one asks the buyer's client to debit the price (`convoy_licenseCharge` / `convoy_licenseChargeResult`), and `convoy_jobTake` refuses jobs of a type whose license you don't own | `licenses.lua`, server |
| Job levels per player, but one job list for everyone | The server keeps every player's XP per job type (`config/progress.json`) and decides: which tiers you can take, your pay, the XP. It keeps tier 1 and every online player's highest tier stocked. See [Job levels](#job-levels) | server, `jobs.lua` |
| Towing jobs (a job type) | A roadside spot (only a side with nothing in the way and ground at the road's height, so never inside a tunnel wall), an old car and a repair shop; the taker spawns the broken-down car (`jobBreakDown`), new damage lowers the pay. A crash: the car is spawned in the air, tilted (nose, tail, side, corner or roof first), and falls at the crash's speed, so the game's physics wrecks it (spawned with `safeSpawn = false`: the game's safe spawn would turn it onto its wheels and put it on the ground); it breaks down once it lies still. Faults use the game's own damage: engines `disable()`, gearboxes `onBreak()`, a friction clutch's `damageLockTorqueCoef`, the engine thermals' `applyDeformGroupDamageRadiator` / `applyDeformGroupDamageOilpan` (leaks), glass and lights through their deform groups | `towJobs.lua`, `careerConvoyTowJobs.lua` |
| The speed limit of the road you drive on | `speedLimit.limitAt(pos)`: the nearest road (`map.findClosestRoad`) and its link's `speedLimit` (m/s), nil off the road. The UI app CareerConvoy-SpeedLimit shows it as a sign, rounded to 5, in km/h or mph (Lua sends both; the unit is the game's `uiUnitLength` unless the player picks one in the phone's Settings); taxi jobs use the same limit for speeding. When it shows is the player's choice in the phone's Settings (off by default, taxi rides, always; localStorage and a window event), and it hides while the menu is open | `speedLimit.lua`, `ui/…/CareerConvoy-SpeedLimit` |
| Calls on the phone | `phone.ring(def)`: the phone comes out with the call (Accept / Decline) for 15 s; `onAnswer(accepted, missed)`, `hangUp(id)`; "Accept" opens the app and page the call names. Taxi jobs ring for the nearest ride while you are on duty (`taxiJobs.lua`, "Calls"), with pauses after a call and off duty after two missed calls | `phone.lua`, `taxiJobs.lua`, `ui/…/CareerConvoy-Phone` |
| Taxi jobs (a job type) | 1..5 passengers at a roadside spot (`job.data.passengers`, at random by the tier's chances: a higher tier makes a group more likely; 15 % more pay for every one after the first) and as the place to go a street for 75 % of the rides (another roadside spot as far away as the tier says, named after a facility within 400 m: "Near …", else "Street in town" / "Country road") or else a facility of the map. The pickup is in town for 60 % of the rides, the place for 75 %, each on its own, on a map with a town (`jobs.hasTown`, `jobs.inTown`: road junctions dense, 30 % of the most anywhere on the map in a 600 m square; `jobs.randomRoadside(town)`). The ride's length comes first: a place as far away as the tier says beats the street/facility and town choice; a spot with none at that distance: another spot. Each passenger is the game's figure (`TSStatic` of `vehicles/simple_traffic/traffic_character.dae`, side by side, facing the road: `job.data.face`), only on your PC; no vehicle is spawned. Stopping next to them in a vehicle (not the unicycle) with a seat for each (`gameplay_seatOccupants.getSeats`: not the driver's, not taken) makes it the taxi: the figures go and dummies sit down (`setDummyOccupant`, 89 kg each), spread evenly over the rear seats (`spreadSeats`), the front passenger seat only when the rear is full; seated again if the game takes one out; out at the place. A vehicle without occupant seats can't be counted: anyone gets in, unseen. Calls only ring for rides the vehicle has seats for (can't be counted: rides for one); the Jobs app lists every ride. A smooth ride: a jolt is the taxi's speed on the ground (not its direction: turning is fine) or up/down changing faster than 9 m/s², measured over 0.5 s so bumps and curbs don't count (hard braking, a crash, a hard landing); speeding is more than 10 % over the road's speed limit (`map.findClosestRoad`, the link's `speedLimit`): after 2 s the passengers complain (free), after 7 s it costs, then both again every 10 s; jolts, speeding, new damage (`map.objects[id].damage`) and a reset lower the pay and the passenger's stars; 4 or 5 stars earn a tip (`convoy_jobDone {tip}`, paid with the payout) | `taxiJobs.lua` |
| Cash transport jobs (a job type) | 2..6 stops by tier (`job.data.stops`): the map's fixed places (`PLACES`: casino, jewelry store) and its gas stations and dealerships, at least 100 m apart, each next one the nearest; then the map's vault (`PLACES`, West Coast USA only). The van: the vehicle you sit in when you take the run (on foot: the next one of yours you get into), a toast says to keep it. At a stop: the van parked within 25 m of a 2 m field, you on foot in the field (`util.walkingPosition`; walking in shows one toast: press F or park closer), the key F (`MPKeybindsGE`, `careerConvoyCashBag`) opens the cash bag: a dialog of the menu window (`welcome.open(dialog, onButton)`, `welcome.close(kind)`; `dialog.bag`) where every bundle is dragged with the mouse onto the bag (`cashJobs.uiBagDragged`, $1,000, $20,000 a stop, one bag per stop: `activeJob.bags`); at the vault every bag is dragged into the vault (`dialog.bag.amounts`). Robbers: from $40,000 on board a roll every 20 s (10..30 %, at most 2 attacks): 1..2 Gavril Roamers spawned 150..300 m away on a road (`jobs.roadPointsBetween`), out of the van's sight if a ray finds such a point, the game's AI in mode `chase` with the van as target; standing still (below 1 km/h) 10 s within 5 m of one costs $10,000 (out of the bag loaded last); 300 m away for 20 s or at the vault: they flee (`ai.setMode("flee")`) and are deleted once out of your sight. The run fails at once (handed over) when all the cash is robbed or the van is gone with cash on board; the van gone before any cash: `jobs.giveUp(activeJob, message)`, free. The pay: `convoy_jobDone {share, fine, xpShare}` – a fine of 10 % of the robbed cash (at most $5,000, the server's `fineMax`), all robbed: share 0 and a fine of $5,000, the XP by the share delivered | `cashJobs.lua`, `welcome.lua`, `ui/…/CareerConvoy-Menu` |

### Job types

The Jobs app knows nothing about towing or taxis: `jobs.lua` is the core, and each kind of job is a job type in a file of its own. `taxiJobs.lua` is the short example to follow, `towJobs.lua` the big one. A new job type is:

1. **A file** `client/lua/ge/extensions/careerConvoy/<name>Jobs.lua`, loaded in `modScript.lua` after `jobs`. In `onExtensionLoaded` it calls `jobs.registerType(<name>Jobs)`.
2. **What it brings** (the list is at the top of `jobs.lua`): `id`, `name` (its section in the Jobs app, and "<name> job" in the money history), `icon`, `steps`, optionally `branch` (the career branch whose XP it also gives), `deduction` and `bonus` (the one short hint in the pay's toast, which shows the total: `bonus` with the tip's amount when there is one, default "Tip"; else `deduction` when pay was held back, default "Damage"), and the functions `generate(tier)`, `tags`, `start`, `step`, `status`, `stop`, optionally `iconOf`, `draw`, `vehicleReset` and `isOnDuty` / `setOnDuty` (an "On duty" switch on its page; taxi: calls). Don't use the game's hook names (`onUpdate`, `onVehicleResetted`, …) for them: the game calls those on every extension.
3. **Making one up:** `jobs.lua` has the helpers both job types use: `randomRoadside()` (a place beside a normal road, never inside a tunnel wall), `farFromVehicles(pos, m)`, `facilityPlaces(kinds)` (the map's garages, gas stations, …), `pickDestination(places, from, minimum, maximum)`, `roadLength(from, to)` and `roadPointsBetween(from, minimum, maximum)` (points on normal roads at that distance); for the markers in `draw`: `drawMarker(pos, color)` and `drawDropOff(pos, radius, name, waitLeft, title)`.
4. **Its own fields** go into `job.data` (at most 2 KB as JSON). The server checks only what every job has (`type`, `title`, `position`, `destination`, `length`, `pay`) and passes `data` on.
5. **When the job is done**, `step` calls `jobs.handOver(activeJob, share, tip, fine, xpShare)` (or `jobs.giveUp(activeJob, message)` when the job can't go on: no pay, open again for everyone): how much of the pay was earned (0..1, less after damage, for example), optionally a tip on top (a share of the pay, at most 25 %; taxi: by the passenger's stars), a fine ($ the job costs on top, at most the job type's `fineMax` on the server, 0 unless its rules set one; cash transport: cash lost to robbers) and the share of the XP (default: the share). The server turns it into the player's pay and XP (from the XP share, not the tip) and pays it once; with a fine the pay can be below 0, and the client then debits it. While the job runs, `status` may give `share` (the pay as it is now) and `stars` (a rating, 1..5): the Jobs app shows them live.
6. **Tiers:** `generate(tier)` makes a job of tier 1 (easy) to 4 (hard). A harder tier should be harder to do and pay more (`pay` is the pay at level 1). Levels, unlocking, the level bonus and the XP come from the core and the server. Every job type levels on its own, by the same rules unless it needs others (see [Job levels](#job-levels)).
7. **An icon** in the Jobs app: `icon` names an icon of `icons.svg` (see [Icons](#icons)); a new one goes there. A name that isn't there is shown as text. Optionally `iconOf(job)` gives a job an icon of its own (towing jobs: the kind of vehicle – `car`, `suv`, `pickup`, `van`, `bus`, `truck`, kept in `job.data.kind`); `nil` falls back to `icon`.
8. **Its card** on the Jobs app's start page comes by itself as soon as Lua sends the job type. Its look (the livery colors and band) is `.convoy-phone-jobtype-<id>` in the phone's `app.css`; without one it is blue.
9. **A license** (optional): an entry with its `jobType` in `FOR_SALE` in the server's `licenses.lua`; the server then refuses its jobs to players without it.

The server needs no other change for a new job type: each client tells it its job types (`convoy_jobsRequest {types}`), the server asks only those clients for jobs of a type, and keeps levels per job type from then on. A client that doesn't know a job's type (an older mod version) lists it but doesn't start it. `server.jobsOpen` counts per job type.

### Job levels

The server is the referee for levels (the server's `levels.lua`): the job list is shared, so who may take which job can't come from a client. A client's save keeps only a copy to show (`career/careerConvoyJobLevels.json`, written with the career).

Every job type levels on its own: towing level 8 doesn't help in a new job type, which starts at level 1. The rules are `RULES` in the server's `levels.lua`, the same for every job type. A job type that needs other rules (other tiers, faster levels) gets an entry in `RULES_BY_TYPE` with only the values that differ, for example `delivery = {tierLevel = {1, 4, 7}, tierXp = {50, 90, 140}}`; taxi jobs have `taxi = {bonus = 0.03}` (a smaller level bonus: a ride is easier than a tow, and a smooth one earns a tip); cash transport has three levels at fixed XP, one tier each, no level bonus and a fine of up to $5,000 (`cash = {levelXps = {0, 1000, 5000}, maxLevel = 3, tierLevel = {1, 2, 3}, tierXp = {100, 100, 100}, bonus = 0, fineMax = 5000}`). They stay on the server, so a client can't change them.

- **progress.json:** per profile and job type `{xp, level, stats = {done, givenUp, earned, deducted, bestTier}, history}` (the last 20 jobs). The level follows from the XP: `xpBase × (level − 1)^1.5` XP for a level (xpBase 100), or the job type's own list `levelXps` (the XP each level starts at), at most `maxLevel` (10).
- **Fines:** `fineMax` ($, default 0): the most `convoy_jobDone`'s fine may take off a job's pay; the pay can go below 0 (`payouts.json` keeps it, the client debits it).
- **Tiers:** tier t from level `tierLevel[t]` = 1, 3, 5, 8. A job of a higher tier is listed with `locked = true` and `convoy_jobTake` refuses it; a tier a job type doesn't have is refused in `convoy_jobOffer`.
- **Pay:** the job's pay (at level 1) + `bonus` (5 %) per level above 1, worked out per player in `convoy_jobs` and at the payout.
- **XP:** `tierXp[tier]` (40, 70, 110, 160) × the share earned; `lowTierXp` (half) for a job two or more tiers below the player's highest. Every job in the list carries the XP it gives that player (`xp`, like `pay`), so the Jobs app shows them under the pay. The payout carries the XP; the client adds it to the career's BeamXP and the job type's branch, if the career has them.
- **The Jobs app** opens on a start page with a card per job type (open jobs, your level); a card opens that job type's page: your level in it (a ring), and its jobs in groups by the level they need: yours first, the locked ones at the bottom. The back button in the app bar leads back to the start page.
- **Enough jobs for everyone:** `wantedTiers` lists, per job type a client online has, tier 1 and the highest tier of every player online; the emptiest one is asked for next (`convoy_jobGenerate {type, tier}`, every 5 s while one is missing, from a client that has the type), up to `server.jobsOpen` each. A job type and tier that got no job after it was asked for (no place for it on this map) waits 30 s, so the others don't wait for it.

### Join flow

```
Client                                    Server
  map loaded ── convoy_hello ──────────────────▶
             ◀── convoy_config + convoy_vehicleStates ── (settings, traffic share)
  start career (protected)
  ── convoy_careerResult {ok} ─────────────────▶
  own cars: visible, traffic ── convoy_vehicleReport (every second) ─▶ to all other players
```

### Money transfer

```
/pay Ben 500 ─▶ server checks ─▶ Anna: convoy_payFunds ─▶ enough money? (nothing debited)
                                ◀── convoy_payFundsResult ──
                server ─▶ Ben: convoy_payOffer ─▶ the phone rings 30 s ─▶ convoy_payAnswer (accept?)
                ── only kept in memory up to here: declined, missed or someone left ─▶ over ──
                server ─▶ Anna: convoy_payDebit ─▶ Anna debits, saves ─▶ convoy_payDebitResult
                server ─▶ Ben: convoy_payCredit ─▶ Ben credits, saves ─▶ convoy_payCreditAck
                (Ben gone after the debit, or the credit surely not booked ─▶ refund to Anna)
```

"Send" in the Bank app (`convoy_paySend`) starts the same as `/pay`. From the debit on, the transfer is kept in `config/transfers.json` by profile. Each client books a transfer id at most once (`money.book`) and keeps the ids it booked (or refused) in the career save, written together with the money (`careerConvoyPayments.json`). When an answer doesn't come within 30 s, a player leaves or the server restarts, the server doesn't guess: it asks that client with `check = true` whether it booked the id. A check never books, and an id it didn't know is refused for good. So a credit only happens while both play, and a refund only when the credit surely didn't happen.

### Loans

```
Take loan ─▶ convoy_loanTake {step, hours} ─▶ server: step open, no loan yet?
             server keeps the loan and a booking +$5,000 in config/loans.json ─▶ convoy_loanBook
             client books it once, saves ─▶ convoy_loanBooked ─▶ the booking is gone
every hour of play (career running on the server): a booking −rate, the same way (also below $0)
Pay off ─▶ a booking −rest with payOff: the client refuses it without the money; ok ─▶ loan done
```

`loans.lua` on the server keeps per profile the loan (`left`, `rate`, the seconds played since the last rate), the steps that are open and the open bookings, all in `config/loans.json`, so a change of the loan and its booking are saved in one write. The bookings are handled by `bookings.lua`, which loans and casino chips share: a booking is sent every 10 s and at once when the player is back, until the client confirms it. The client books it with `money.receiveBooking` (here kind `loan`, the ids in the same `careerConvoyPayments.json` as transfers), so it is booked exactly once. While a pay-off waits for its answer, no rate is taken. Paying a loan back (by rates or at once) opens the next step.

### Casino chips

```
Cashier rug in the casino ─▶ the cashier (a dialog of the menu window) ─▶ convoy_chipsRequest
Buy ─▶ convoy_chipsBuy {chips} ─▶ server: a booking −chips × $5 in config/chips.json ─▶ convoy_chipBook
       client books it once (refused without the money) ─▶ convoy_chipBooked ─▶ ok: the chips are yours
Cash out ─▶ convoy_chipsCashOut {chips} ─▶ server: chips taken at once, a booking +chips × $5
```

`chips.lua` on the server keeps per profile the chips and the open bookings in `config/chips.json`, apart from the money (bookings as for loans, `bookings.lua`). Chips are whole, cost $5 each and can't be given to another player; changing is not limited. One purchase at a time. The client's `chips.lua` books with `money.receiveBooking` (kind `chips`) and shows the cashier; `casinoRoom.lua` opens it when you stand on the rug in front of the cashier's windows, marked only by lines around it (`cashier` in `casino_room.json`: two corners of the rug). It opens blackjack the same way from a square at each of the table's five stools (`blackjack` in `casino_room.json`: the stools, from `casino_interior.blackjack_seats`), the roulette table from a square at each of its seven stools (`roulette`, from `casino_interior.roulette_seats_in_room`), the poker lobbies from a square at each of the poker table's nine stools (`poker`, from `casino_interior.poker_seats_in_room`), the slot machine from a square at the stool of each of the four machines (`slots`, from `casino_interior.slot_machine_stools_in_room`), and the jukebox from a square in front of it (`jukebox`, from `casino_interior.JUKEBOX_SPOT`).

### Blackjack

```
Stool at the blackjack table ─▶ convoy_blackjackOpen ─▶ convoy_blackjack (the table) ─▶ the game page
Deal ─▶ convoy_blackjackBet {chips} ─▶ server: the chips staked at once, a fresh shuffled deck, 4 cards
Hit, Stand, … ─▶ convoy_blackjackAction {action} ─▶ server: checks the move, plays the dealer, pays
Close or leave ─▶ convoy_blackjackClose ─▶ server: stands on every hand, the dealer plays, pays
```

One player per table (only you see your game; the five stools are five zones of the same game). The server's `blackjack.lua` deals and checks every move; the page only shows the table and sends clicks. Rules: one fresh deck of 52 per round (`cards.lua`, shared with poker: shuffled with Fisher-Yates, so no card twice), the dealer stands on all 17 and peeks with an ace or a ten up, blackjack pays 3:2, double on the first two cards, split once (split aces get one card each), insurance (half the bet, pays 2:1) when the dealer shows an ace, surrender (half back) as the first move. Payouts are whole chips, rounded down; a round takes at most 100,000 chips, double, split and insurance included. The chips of a round are staked at once (`chips.stake`, `staked` in `config/chips.json`) and paid at its end (`chips.settle`); a round the server didn't finish (a restart) gives its stake back on load. The hidden dealer card goes to the client as `"??"` until it is turned. Leaving the server or closing the page stands on what is left.

The page is `ui/careerConvoy/casino/blackjack/index.html` (with `blackjack.css`, `blackjack.js`). It deals the cards one by one from the shoe (CSS transforms, keyed by their code: a card is one element within a round), turns the dealer's card over and shows the result once the last card lies.

### Casino game pages

Every casino game is an HTML page, `ui/careerConvoy/casino/<game>/index.html`. The client's `casinoGames.lua` keeps which page is open (one at a time) and the last state the server sent for each game (`casinoGames.receive`, called by the game's own module on its server message); it passes it to the menu window (guihook `CareerConvoyGame` {game, state, guideSeen, volume}, nothing: closed), which shows the page in a frame and talks to it by postMessage: the state in, the player's clicks (`bet`, `action`, `close`) out to `careerConvoy_<game>.uiBet`, `uiAction` (`action` {action, value, text} becomes `uiAction(action, value, text)`: value a number (the jukebox's volume, poker's raise), text a short text (poker's lobby settings and password), sent percent-encoded so nothing in it can break the Lua call), `uiClose`, and `guideSeen` and `volume` to `casinoGames.uiGuideSeen`, `uiVolume`. While a page is open the player can't walk, jump or drive (`casinoGames.lua` blocks those actions with the game's `core_input_actionFilter`, as its own menus do). A text field on the page that gets the keyboard sends `typing`, and the menu window calls the game's `setCEFTyping(true)` (false when it loses it or the page closes), as the game's own text fields do; otherwise the keys go to the game, not the field. The game's module (`blackjack.lua`, `slots.lua`, `roulette.lua`, `poker.lua`, `jukebox.lua`) only sends the moves to the server; roulette's bet also names its spot (`bet` {chips, spot} becomes `uiBet(chips, spot)`). `casino/casino.js` and `casino/casino.css` hold what every page shares: the bar (title, chips, sound, ? and ✕), the buttons, the chips to bet with (`casino.CHIP_VALUES`, `chipElement`, `chipsOf`), playing cards (`casino.cardElement`, `setCardFace`), `casino.list` for the lists in a state (the server sends an empty one as `{}`), the banner (also for a note from the server, `state.message`; with the page closed the note is a toast instead), the guide, which opens by itself until the player closed it once (`casinoGuidesSeen.<game>` in `state.json`), and the sounds: made in the page with Web Audio (`casino.play(name)`: chips, cards, reels, wins; no sound files), loud, quiet or off with the speaker button, one choice for all games (`casinoVolume` in `state.json`). A new game is a new folder there with its own client and server module.

### Slots

```
In front of a slot machine ─▶ convoy_slotsOpen ─▶ convoy_slots (the machine) ─▶ the game page
Spin ─▶ convoy_slotsSpin {chips} ─▶ server: the bet staked, three random stops, the win paid at once
```

The server's `slots.lua` spins and pays; the page only shows it. Three reels, one line (the middle row); every reel is the same strip of 32 symbols (`REEL`) and stops at random. `PAYS` lists the wins, highest first (any 7, any bar; cherries count from the left), and the first that matches pays the bet times its number. Strip and wins are set to pay back about 95 % (the server test goes through all 32,768 stops and checks 94 to 96 %). The page gets the strip and the wins from the server, so it shows exactly what is played, and which line won (`winLine`). Bets: 1 to 100 in steps (`BETS`). The page (`slots/slots.js`) turns the reels down to the server's stops one after the other; Auto spins 10, 25 or 50 times and stops on a win of 50 times the bet, when the chips run out, or with Stop.

### Roulette

```
Stool at the roulette table ─▶ convoy_rouletteOpen ─▶ convoy_roulette (the table) to everyone sitting there
Click on the board ─▶ convoy_rouletteBet {spot, chips} ─▶ server: staked at once; the first bet starts the timer
Clear, Rebet ─▶ convoy_rouletteAction {action} ─▶ server: your bets back, or your last round's bets again
Timer up (tick) ─▶ the number is drawn, the wheel turns ─▶ the ball lands: every player's bets are paid
```

One table for everyone: the server's `roulette.lua` keeps one round, and everyone with the page open (`convoy_rouletteOpen` until `convoy_rouletteClose` or leaving) gets it after every change, with their own chips and which bets are theirs. A European wheel (0 to 36). A bet lies on a spot, a set of numbers (`SPOTS`, 157 of them: named by their numbers like `"17-20"`, or a word like `"red"`, `"dozen1"`, `"column1"`); it pays 36 / (numbers) times the bet, so every spot pays back 36 of 37 (the server test checks each). The round waits until the first bet, then gives `BET_TIME` (20) s for everyone, spins (`SPIN_TIME`, the number is drawn at once and sent, the page turns the wheel to it), shows the result (`RESULT_TIME`) and waits again (`roulette.tick` moves it on). Bets are staked at once and settled when the ball lands, also for players who closed the page or left; a player's bets of one round are at most 100,000 chips. Each player at the table (up to 8) gets a seat, which is the color of their chips on the board.

The page (`roulette/roulette.js`) lays out the board in cells and finds the spot under the mouse: a number, the line between two (split), a crossing (corner), the edge below a column of three (street) or below a line (six line); the covered numbers light up. The guide holds the payouts (there is no room on the board).

### Poker

```
Stool at the poker table ─▶ convoy_pokerOpen ─▶ convoy_poker (the list of lobbies) ─▶ the game page
New table ─▶ convoy_pokerCreate {name, password, mode, buyIn, smallBlind, bots} ─▶ server: a lobby, you sit down
Join ─▶ convoy_pokerJoin {lobby, password} ─▶ server: you watch the table
Sit down ─▶ convoy_pokerSit ─▶ server: a free seat, the buy-in staked; you play from the next hand
Fold, Check, Call, Raise, All in ─▶ convoy_pokerAction {action, amount} ─▶ server: checks it, deals on, pays
Tick ─▶ a turn ran out (check, else fold), the AI's moves, the next hand ─▶ convoy_poker to the lobby
I'm back ─▶ convoy_pokerBack ─▶ server: you play again after sitting out
Stand up, Leave table, close ─▶ convoy_pokerStandUp / Leave / Close ─▶ server: your stack back as chips
```

Texas Hold'em, no limit, in lobbies: the server's `poker.lua` runs every lobby (at most `LOBBIES_MAX`), each with up to nine seats (the stools of the one poker table in the room; every lobby is played there). The host (who opened it; when they leave, the player with the lowest id) sets it up: a name, a password or none, a cash game or a tournament, the small blind (the big blind is twice that), the buy-in (at least 10 big blinds, at most 100,000 chips) and 0 to 8 AI players. A lobby without players closes. Everyone in a lobby gets its table after every change, with only their own cards (and at a showdown everyone's still in).

A hand: the button moves to the next seat with chips, the two after it post the blinds (with two players the button is the small blind and acts first before the flop), two cards each from a fresh deck (`cards.lua`), betting rounds before the flop, the turn and the river and after it. A raise is at least the last raise; an all-in for less doesn't let those who already acted raise again. A bet nobody called goes back. Each turn has `TURN_TIME` (20) s; then the server checks, or folds to a bet. Who lets it run out `SIT_OUT_AFTER` (2) times in a row is away until they click "I'm back": in a cash game they get no cards (and pay no blinds), in a tournament they still do and check or fold at once, so nobody waits for them. The best five of seven cards win (`poker.evaluate`: one pass over the cards, fast enough for the AI); all-ins make side pots (`poker.pots`), a tie splits a pot and the odd chips go to the first winner after the button.

Chips: a seat's buy-in is staked (`chips.stake`) and settled when the seat is left (`chips.settle` with its stack), so a server restart gives every buy-in back. Cash game: sit down or stand up any time (standing up in a hand folds it, its chips stay in the pot), buy in again when broke; the blinds stay. Tournament: everyone pays the buy-in as their stack, the host starts it (two seated or more), nobody sits down after that, the blinds double every `BLINDS_DOUBLE` (300) s; a player out of chips is out, one who leaves too (their stack stays in the prize); the last one left gets all buy-ins. The casino keeps nothing. AI players buy in with the casino's chips: what players win from them is real chips, what they win is gone (a tournament an AI wins pays nobody); in a cash game they buy in again when broke. The AI plays out `EQUITY_DEALS` random deals in its head to see how often its hand wins against the players still in, then raises with a strong hand, calls when the pot odds are right, folds otherwise, and now and then bluffs; it takes 3 to 5 s for a move, so the table doesn't rush.

The page (`poker/poker.js`) shows the list of lobbies with the form for a new one, or the table: the seats around it with yours at the bottom, the bets, the button, the board and the pot, who won, a bar under the seat whose turn it is that runs down its 20 s for everyone (also while an AI thinks), and the moves you can make (the raise with a slider, half pot and pot); before your turn you can pick Check / Fold or Call any, sent as soon as it is your turn. Under your name stands what your cards make so far, a moment after they lie (`poker.describe`: "Pair of 8s", "Full house, Kings over 2s", a flush draw); at a showdown the cards that made the winning hand shine, without kickers (`poker.madeOf`, sent as `winningCards`) and the pot's chips slide over to who won. In a tournament the bar shows the prize (buy-in times the players at its start) and how many are left. The cards fly in from the middle of the table: a new hand's one at a time from the seat after the button, the board's one after the other. The table is drawn anew with every state, so a card's animation starts as far back as the deal already is (a negative delay) and doesn't start over.

### Jukebox

```
Your career runs ─▶ convoy_jukeboxRequest ─▶ convoy_jukebox (song, how far it is, the queue) ─▶ the menu window plays it
Queue (5 chips) ─▶ convoy_jukeboxQueue {song} ─▶ server: chips spent, the song at the end of the queue, everyone gets it
▲ (5 chips) ─▶ convoy_jukeboxMoveUp {place, song} ─▶ server: the song one place up
Song over (tick) ─▶ the first of the queue, else the next of the list ─▶ convoy_jukebox to everyone
```

The same music for everyone: the server's `jukebox.lua` keeps only which song plays since when and the queue (at most 20); it sends how far the song is, so every client plays it at the same place. A song always plays to its end; with nothing queued the list plays on, and after the last song it starts again. Queuing a song or moving one of the queue up costs 5 chips (`chips.spend`: gone, no stake). The songs are the MP3 or OGG files (Vorbis or Opus) in `ui/careerConvoy/casino/jukebox/music/` (their credits: the README and the jukebox's guide); the server needs their lengths, so `python3 tools/casino/list_songs.py` writes their titles (the file name, `_` as a space) and lengths into the server's `jukeboxSongs.lua`. Run it after adding, removing or renaming a song; `tools/test.sh` checks that the list matches the files. Every song goes into the mod zip, so many songs make every player's download bigger.

BeamNG's sounds in the world only play the game's own sound banks, so the music plays in the menu window (`app.js`), also with the jukebox's page closed. The game's browser can't stream a file to an `<audio>` element (the request fails at its `local://` scheme, `OnProtocolExecution` in the log), so the song is loaded whole like any other file and decoded with Web Audio, at 44.1 kHz (at the sound card's rate a long song would take half a gigabyte; like this about 100 MB), and only the song that plays is kept. The client's `jukebox.lua` tells it the song (guihook `CareerConvoyMusic` {src, position, title}) and, a few times a second, how loud (`CareerConvoyMusicVolume` {volume, muffled}): from where you are (`casinoRoom.jukeboxHearing`, your vehicle or you on foot): in the room the same everywhere, outside through the walls only a little and muffled (a low-pass filter), quieter the farther from the box, gone after 45 m; times the player's own volume squared (`jukeboxVolume` in `state.json`, 30 % at first, the slider on the page; squared because the ear hears in ratios, so the lower half of the slider is still quiet). The box's light runs slowly through the colors (`casinoRoom.lua`, `JUKEBOX_CYCLE`).

The Bank app (`bank.lua`) shows the career's own money history (`career_modules_playerAttributes.getFinancialHistory`, read again only when the money changed), the players for "Send" and `loans.state()`.

### UI apps

The menu and the phone are AngularJS apps (`ui/modules/apps/…`). Lua pushes state via `guihooks.trigger`, and the apps call back with `bngApi.engineLua`. Two details matter in BeamNG:

- **App frames catch clicks over their whole area**, even where they look transparent. The apps therefore must never overlap. The phone's frame is only its tab, directly below the menu. A player may still move the speed limit sign over the menu: while the menu is open, the sign moves its whole frame off the screen, so it takes no clicks.
- Dialogs and the phone are attached to the page body, not to the app frame, so the frame can't clip them. Only the dialog card / the phone take clicks.
- **Old apps end themselves.** BeamNG may throw an app away without ending it (it rebuilds the UI a few times while joining a server); its scope would live on, get every guihook and keep its phone or dialog on the page body. So every app checks on each guihook (`onHook`) and every second that it is still on the page, and otherwise ends itself.
- **A dialog only once.** If the menu is on the page more than once (e.g. twice in a player's layout), each copy gets the dialog. The copy that shows it last announces it (window event `careerConvoyDialogShown`); the others close the same kind of dialog without sending a button to Lua.
- **The phone's look** comes from the top of its `app.css`: tokens (CSS variables) for colors and shadows (`--convoy-phone-white`, `--convoy-phone-shadow`, …), text sizes (`--convoy-phone-fs-xs` … `-xxl`), corners, spaces (`--convoy-phone-space-1` … `-4`: 4, 6, 8, 12 px), icon sizes (`--convoy-phone-icon-s/m/l`) and the phone's size and place (`--convoy-phone-width`, `-height`, `-right`, `-bottom`; `app.js` scales it down in a small window, `--convoy-phone-scale`). Only the job type cards keep their livery colors with them. Then the building blocks: `.convoy-phone-card`, `.convoy-phone-item`, `.convoy-phone-pill`, `.convoy-phone-btn` with its variants, `.convoy-phone-row`, `.convoy-phone-list` (a `<ul role="list">`), `.convoy-phone-section-title` (an `<h2>`), `.convoy-phone-switch` and `.convoy-phone-switch-button`, `.convoy-phone-ellipsis` (text cut off with "…"), `.convoy-phone-locked` (something you can't use yet: dim, not see-through), `.convoy-phone-empty`, `.convoy-phone-spinner`, and the directives `<convoy-phone-icon>`, `<convoy-phone-symbol>` (an icon or a letter, by a name from Lua), `<convoy-phone-segment-select>` and `convoy-phone-hold` (a button you hold, also with Enter / Space). BeamNG orange marks the main action and what is chosen; green, amber, red and blue are for states (good / money, warning, danger, XP). A new screen is built from these instead of its own colors and sizes. Jobs, Tow, Straps, Fuel and Bank need the server: the phone shows "Loading…" until their first data has come and one "No connection" screen without the server (`appStatus` in `app.js`), so an app's screen never has to handle that itself. Rows of choices are radio groups: only the chosen button is reached with Tab, the arrow keys pick the one before or after. The Settings app shows `SETTINGS_SECTIONS` in `app.js`: a section per topic, a row per setting, kept in localStorage. A new setting is one entry there (its id, name, kind, key and options); a new kind of picker is one more block in `apps/settings.html`. A setting Lua keeps names its Lua function (`lua`) instead of a key, and its value comes with the phone's state: the switch "Show at start" is `welcome.lua`'s `welcomeHidden` in `state.json`, the same as "Don't show again" in the welcome dialog. Each player picks a wallpaper (a file in `ui/careerConvoy/wallpapers/`, listed in `WALLPAPERS`), an icon theme (`ICON_THEMES`, styled as `.convoy-phone-app-icon-<theme>`; the color an app registers with is used only by the "Colors" theme) and when and in which unit the speed limit sign shows. The Apps app lets each player remove apps from the home screen and install them again (`phone.lua` `uiInstall`, kept in `state.json` as `removedApps`; the other apps move up); an app can react with `onRemove` (Jobs: every job type off duty).
- **Time changes wait their turn.** The server takes one time change per second and player and drops the rest. So `environment.lua` sends the menu's time clicks at least 1.3 s apart; a click in between waits (a newer one of the same kind replaces it), and quick +1 h clicks add up.
- **State only while someone looks.** `menu.lua` builds and sends `CareerConvoyState` only while the menu is expanded, the phone is out or the Fuel app is open (the fuel prices only for the Fuel app). The windows report this with `careerConvoy_menu.uiVisible(view, on)` on every change and every 2 s; a view counts as visible for 5 s after its last report, so a lost report fixes itself. A view that appears gets the state at once. The prices at the pumps and on the signs don't depend on it (`fuel.lua` sets them itself).

### Icons

Every icon of the UI apps is in **one file**, `client/ui/careerConvoy/icons.svg`: a `<symbol id="convoy-icon-<name>">` per icon, in a 24×24 box, drawn in `currentColor` (so it takes the color of the text around it). Both apps load it into their page (`ng-include` at the top of their `app.html`; each brings its own copy, so either works alone).

- **Use one:** on the phone `<convoy-phone-icon name="car"></convoy-phone-icon>`, by a name from Lua `<convoy-phone-icon name="{{ j.icon }}"></convoy-phone-icon>` (directive `convoyPhoneIcon` in the phone's `app.js`); in the menu `<svg><use href="#convoy-icon-car"/></svg>`. The size comes from the CSS of the place it is in (on the phone `--convoy-phone-icon-l` by default, `.convoy-phone-icon`).
- **Icon or text:** for a name from Lua the phone uses `<convoy-phone-symbol name="{{ app.icon }}"></convoy-phone-symbol>` (directive `convoyPhoneSymbol`): the icon if `icons.svg` has one of that name, else the name as text, so an app that registered a letter (`icon = "T"`) shows the letter. Whether an icon exists is looked up once per name.
- **Add one:** a new `<symbol>` in `icons.svg`, in its group. Never draw an icon inline in `app.html`.
- **One style:** things (apps, vehicles, places) are solid shapes; details inside them (windows, a check mark) are drawn in a dark see-through color on top (`rgba(0,0,0,0.3)` to `0.45`), so they work in every icon theme. Controls (arrows, chevrons, plus, tools) are lines. Lines come in three widths only: `2` (normal), `2.4` (bold: arrows, chevrons, plus, a crane's arm) and `1.2` (thin detail, e.g. the rim of a wheel).
- **App colors** (only the "Colors" icon theme uses them; a new app takes one no other app has):

  | App | Color |
  |---|---|
  | Jobs | `#2d6fd8` |
  | Tow | `#e8730c` |
  | Straps | `#c9971c` |
  | Fuel | `#2a9d55` |
  | Apps | `#1597a8` |
  | Settings | `#6e7581` |

The icons in `docs/icons/` are only for the README and docs on GitHub.

### Regenerating the garage zones

The mod ships a modified copy of a West Coast USA level file (`career_garage/garage_interactions/items.level.json`, only the 4 computer zones and their icons). If BeamNG changes that file in an update, regenerate it: put the new original into `tools/zones/garage_interactions.original.json`, then run `python3 tools/zones/make_garage_zones.py` and `tools/package.sh`.

### Building signs

`buildingSigns.lua` hangs signs on buildings when the map is ready: the casino sign on West Coast USA. Each sign only knows the building's door and the rough direction out of it (`SIGNS`); rays find the flat facade, and the sign hangs flat on it, centered over the door, `LIFT` m above the ground. The model, its picture and its materials come from `python3 tools/signs/make_casino_sign.py` (needs Pillow). Their file names carry a hash of the content, so a changed sign never meets an old copy in a player's game cache, and `casino_sign.json` names the current model; a new sign gets its own script there and an entry in `SIGNS`. A poster on a billboard needs no search: `python3 tools/signs/make_casino_billboard.py` builds the casino's posters (an arrow to the way in and "CASINO") already turned and sized for the two faces of the billboard south of the casino (taken from the map's `billboards.dae`), and the entry places the model `at` the billboard's own place, 3 cm in front of the ads. The arrows blink: the posters show them dark, and a second model, only the glowing arrows, lies on them (`casino_billboard_arrows.json` says `blink`); `signLights.lua` shows and hides it in turns while you are near. The scripts share writing the files with a hash in their names (`game_models.new_files`). `signLights.lua` draws lights on the signs with debugDrawer while you are near: running and blinking marquee bulbs around the edge. Where they go comes from the layout in `casino_sign.json` (the bulbs, in m on the sign's front), written by the same script, so the lights sit exactly on the printed bulbs.

### Casino room

`casinoRoom.lua` places a room inside the casino building on West Coast USA when the map is ready (`MIDDLE`, turned by `FACING`, the direction the building's front faces: the room lies across the building behind its entrance, its front wall towards the street) and then has the game build its static collision again (`be:reloadStaticCollision`), because objects placed after loading have none. On foot in the career and without a job, a column of light stands in front of the door (`jobs.drawDropOff`); stand in it for `WAIT` s and you are teleported in (`spawn.safeTeleport`). A ring on the floor at the door inside takes you back out. A pin (the same as the license office's) marks the entrance on the big map and the minimap (a point of interest with only a `bigmapMarker`, no marker on the ground; `util.refreshPois()` makes the game ask for it again). Lights (PointLight) exist only while you are inside. The model, its pictures and its materials come from `python3 tools/casino/make_casino_room.py` (needs Pillow): the shell (floor, walls, ceiling) there, everything inside it (the door, the tables, the slot machines, the cashier, lamps and decor) from `tools/casino/casino_interior.py`. The inside is split in two models: the room with its door collides as it looks (`Visible Mesh`); the furniture (`furniture` in `casino_room.json`) collides only with its collision mesh (`Collision Mesh`, node `Colmesh-1`): plain blocks with straight sides for the tables, the slot machines and the cashier, because a rounded edge that sticks out catches players on foot. Stools and decor have none. The inside uses one picture, an atlas of plain colors and drawn pictures (felts, cards, signs, paintings, the wood grain of the tables' edges), with three materials: furniture, metal and glow. Like the signs, the file names carry a hash of the content. `casino_room.json` names the current model and holds the layout the Lua reads: the room's size, the exit ring, where you arrive, where the jukebox's music and its light come from and where the lights shine from (one in each lamp, with its radius and brightness; the exit sign's and the slot machines' screens' with their own color), in m in the room. The parts both generators share (shapes, pictures, the atlas, the Collada file, a material) are in `tools/game_models.py`.

## Known limitations

- The game interfaces the mod hooks into (`career_career`, `core_vehicles`, BeamMP's `MPVehicleGE`, …) come from BeamNG 0.39/0.40. If BeamNG changes them, the mod needs an update. Errors show up in `beamng.log` under `careerConvoy.*`.
- BeamMP itself only syncs parts that break off, so how a crashed car is bent can look different on each PC. Per-part paint, races and drag strips are not part of Career-Convoy.
- Coupling sync (`couplings.lua`) uses BeamMP's own coupling and leaves couplings that involve one of your own vehicles to your physics.
- Missions run per player. Others don't see your mission props and cones.
- Money lives in the local save. Someone who edits their save can cheat. The server only checks transfers and loans.

## Project status

At its core, Career-Convoy brings the **normal BeamNG career** to multiplayer: everything the career can do should work stably on a server. On top of that come extras for playing together (see [Features](../README.md#features)), each of which the server can switch off.

Tested with BeamNG.drive 0.40.5, BeamMP 4.23.1 and BeamMP-Server 3.9.3 (Linux).

**Stability goals**

- Every game function the mod touches is checked on start. If one is missing after a BeamNG update, the log names it and the rest keeps running.
- Clean re-join after a lost connection.
- <img src="icons/status-done.svg" width="16" height="16" alt="tested"> Save safety: one profile per account, the same account never twice at once.
