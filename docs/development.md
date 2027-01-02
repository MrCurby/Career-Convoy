# Development

- [Repository layout](#repository-layout)
- [Building and testing](#building-and-testing)
- [Releasing a new version](#releasing-a-new-version) (step by step: [Making a release](releasing.md))
- [How it works](#how-it-works)
- [Known limitations](#known-limitations)
- [Project status](#project-status)

**English only.** Everything in the repository is English: comments, strings, logs, UI texts, tests, tool output, docs. `tests/language_check.py` (part of `tools/test.sh`) fails on German text, and then no release gets built.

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
  ui/modules/apps/                 the four UI apps: CareerConvoy-Menu (the menu with the steering
                                   wheel), CareerConvoy-Phone (phone with the Jobs, Tow, Straps,
                                   Fuel, Bank, Garage and Settings apps), CareerConvoy-SpeedLimit
                                   (the speed limit sign) and CareerConvoy-BusBar (the bar that
                                   leads bus drivers)
  ui/careerConvoy/icons.svg        every icon of the UI apps, in one file (see "Icons" below)
  ui/careerConvoy/wallpapers/      the phone's wallpapers (Settings app), one SVG each
  ui/careerConvoy/page.js, .css    what every page over the screen shares (see "Pages over the
                                   screen" below)
  ui/careerConvoy/lineMap/         the map of the bus lines, a page
  ui/careerConvoy/casino/          the casino games, a page each (blackjack/, slots/, roulette/,
                                   poker/, jukebox/ with its music files in jukebox/music/);
                                   casino.js and casino.css: what every casino page shares
  levels/west_coast_usa/…          enlarged garage-computer zones (generated, see tools/zones) and
                                   the models of the signs, the billboard posters and the casino room
                                   (art/shapes/careerConvoy/, generated, see tools/signs and
                                   tools/casino)
  art/shapes/careerConvoy/people/  the models of the people by the road (generated, see
                                   tools/figures)
Resources/Server/CareerConvoy/   server plugin: main.lua wires up the modules in lua/careerConvoy/
tests/                           tests for money, saved data and server settings, the language check
tools/                           build, test, package, release and server scripts; what generates
                                 the models (signs/, casino/, figures/) and the zones (zones/)
docs/                            documentation
.github/workflows/release.yml    releases: the "Run workflow" button, and the Discord post
.github/workflows/dev-build.yml  dev builds of every branch but main (pre-releases "build-<branch>")
.github/workflows/tests.yml      checks of a pull request into main (tests, version)
stylua.toml                      Lua formatting (StyLua)
.vscode/                         VS Code: StyLua formats Lua on save; recommended extensions
```

## Building and testing

You need `luajit`, `lua5.3`, `python3` and `zip` (Fedora: `sudo dnf install luajit lua5.3 python3 zip`, Debian/Ubuntu: `sudo apt install luajit lua5.3 python3 zip`).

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

The tests mock the BeamNG and BeamMP APIs. `tests/client_test.lua` covers the career start (choosing the save, its ID) and money from `/pay` and loans. `tests/server_test.lua` covers payments, loans, settings from console and menu, saves per account, fuel prices, licenses, jobs, job levels and the server's files. `tests/config_update_test.lua` checks that server settings survive an update.

### What gets tests

Mocks only check our own idea of the game, so features get checked **in the game**. Tests only
guard what breaks silently: money, saved data, server settings and their migration, and messages
the server must check. No tests for UI, texts, drawing or features still being tried out. A test
that fails after an intended change gets changed or deleted.

### Lua formatting

All Lua is formatted with [StyLua](https://github.com/JohnnyMorganz/StyLua) per `stylua.toml` (tabs, 120 characters, double quotes). In VS Code, install the recommended "StyLua" extension and it formats on save (`.vscode/settings.json`). Otherwise: `stylua .`.

Neither `tools/test.sh` nor the pull request check looks at formatting.

StyLua puts one space before an end-of-line comment, so comments don't line up in columns. To keep a hand-made layout (a grid-like table, say), wrap it in `-- stylua: ignore start` and `-- stylua: ignore end`.

## Branches: a branch per change, then main

- **Every change gets its own branch** from `main`, named `<type>/<topic>`: `feat/`, `fix/`, `refactor/`, `docs/`, `ci/` or `chore/`, e.g. `fix/rope-after-reset` (see `CLAUDE.md`). Each push runs `.github/workflows/dev-build.yml`: all tests, then `tools/package.sh --dev`, which stamps `<last release>-dev.<commit>` into the package (the code always says `"dev"`). The zip replaces the branch's pre-release `build-<branch>`. See [Test server](#test-server-dev-builds).
- **`main`** collects changes for the next release. Once a change works in the game, open a pull request into `main`. `.github/workflows/tests.yml` checks it: all tests, plus `tools/version_check.sh` (the version in the code stays `"dev"`).
- Deleting a branch (after its pull request is merged) removes its dev build. Turn on "Automatically delete head branches" in the repository settings so this happens by itself.
- Nothing goes to `main` directly: a ruleset (pull request and checks "tests" and "version" required, no force pushes) makes sure of it.

### Test server (dev builds)

Every push to a branch other than `main` builds a **dev build**: the same package with a version like `0.34.0-dev.ab12cd3` (last release, then the commit). Each branch has its own pre-release `build-<branch>`, replaced on every push and removed with the branch. Normal servers never get it: `./server.sh update` only installs real releases.

On a test server, the newest dev build (of whichever branch was pushed last):

```bash
./server.sh update --dev
```

Or the newest of one branch:

```bash
./server.sh update --dev=my-branch
```

To always get dev builds on that server, add this to its `server.conf` (`BRANCH` is optional and sticks to one branch):

```bash
CHANNEL="dev"
BRANCH=""
```

`./server.sh update --release` goes back to the newest release, also with `CHANNEL="dev"`. `./server.sh check` shows the newest dev build too, and with `CHANNEL="dev"` the update hint after `start` names it. The game and `./server.sh status` show the dev version, so you always know which build runs. Setting up the server itself: [Server setup](server-setup.md).

## Releasing a new version

Step by step: **[Making a release](releasing.md)**. In short: GitHub → **Actions → Release → Run workflow**, pick patch, minor or major, run. Inside:

- **Version:** the code says `VERSION = "dev"` (client `util.lua`, server `main.lua`); releases are the tags `v<x.y.z>`. `tools/version.sh` gives the next version after the last tag (or checks an exact one), and `tools/package.sh <version>` stamps it into the package only. Client and server in a package always match; players with a mismatching cached mod see a dialog.
- **The run** (`.github/workflows/release.yml`): stops with a note if `client/`, `Resources/` and `tools/server.sh` haven't changed since the last tag. Otherwise it runs all tests, builds `CareerConvoy-<version>.zip` and creates release `v<version>` on `main`. A failed test means no release.
- **Notes:** title and text of every pull request merged into `main` since the last release (`tools/release_notes.sh`). So write pull request texts for players and server owners: `.github/pull_request_template.md` has the sections (short bullet points); its hints (HTML comments) are left out.
- **Discord:** the same notes go to the releases channel (`tools/discord_release.sh`) through the webhook in the repository secret `DISCORD_RELEASE_WEBHOOK` (Settings → Secrets and variables → Actions; the webhook comes from Edit Channel → Integrations → Webhooks). No secret, no post.
- **Review first:** the release is a draft and isn't posted. Publishing it by hand fires `release: published`, and the workflow's `discord` job posts its text. A release the workflow publishes itself fires no event (the workflow's own token starts no workflows), so nothing is posted twice.
- `tests/config_update_test.lua` compares with the last release tag (`v*`); the dev builds' `build-*` tags don't count.

**Changing a default:** just change it in `DEFAULTS` in the server's `config.lua`. Servers pick up the new default by themselves, unless someone changed that value (see [How settings survive updates](configuration.md#how-settings-survive-updates)).

**Renaming or removing a setting:** add it to `RENAMED` (new name → old name) or `REMOVED` in the server's `config.lua`. Servers keep the old value under `_retired` either way, and a rename picks it up from there. `tests/config_update_test.lua` compares `DEFAULTS` with the last release tag and fails if a setting vanished without an entry or changed its type, so this can't be forgotten.

## How it works

### Features: one name on client and server

The mod is split into features. A feature that needs the server has a file of **the same name** on
both sides: `client/lua/ge/extensions/careerConvoy/<name>.lua` and
`Resources/Server/CareerConvoy/lua/careerConvoy/<name>.lua`. Its messages are described in one
place: the header of the server file (`MESSAGES`, with `in` from a client and `out` to a client);
the client file points there.

| Feature | Client | Server | UI | Messages |
|---|---|---|---|---|
| Joining, career start | `join.lua` | `join.lua` | – | `convoy_hello`, `convoy_config`, `convoy_careerResult`, `convoy_saveSwitched` |
| Choosing the save | `saveChoice.lua`, `saves.lua` | `profiles.lua` | Menu: dialog | `convoy_careerResult` |
| Settings | `menu.lua` | `settings.lua` (`config.lua`) | Menu: Traffic, Options | `convoy_configUpdate`, `convoy_setSetting` |
| Players | `players.lua` | `players.lua` | Menu: Players | `convoy_status`, `convoy_players` |
| Traffic, traffic lights | `traffic.lua` | `traffic.lua` | Menu: Traffic | `convoy_traffic`, `convoy_signals` |
| Visible and hidden cars | `vehicles.lua` | `vehicles.lua` | – | `convoy_vehicleReport`, `convoy_vehicleStatesRequest`, `convoy_vehicleStates` |
| Couplings | `couplings.lua` | `couplings.lua` | – | `convoy_couplings` |
| People on the seats (taxi, bus) | `seats.lua` | `seats.lua` | – | `convoy_seats` |
| Glitches in the log | `instability.lua` | `instability.lua` | – | `convoy_glitch` |
| Time of day | `environment.lua` | `environment.lua` | Menu: Time | `convoy_time`, `convoy_timeControl` |
| Fuel prices | `fuel.lua` | `fuel.lua` | Phone: Fuel | `convoy_fuelDelivered`, `convoy_fuelPrices` |
| Money transfers | `money.lua` | `money.lua` | Phone: Bank, call | `convoy_paySend`, `convoy_payFunds`, `convoy_payFundsResult`, `convoy_payOffer`, `convoy_payAnswer`, `convoy_payOfferEnd`, `convoy_payDebit`, `convoy_payDebitResult`, `convoy_payCredit`, `convoy_payCreditAck` |
| Loans | `loans.lua` | `loans.lua` | Phone: Bank | `convoy_loanRequest`, `convoy_loanTake`, `convoy_loanPayOff`, `convoy_loan`, `convoy_loanBook`, `convoy_loanBooked` |
| Jobs | `jobs.lua`, `towJobs.lua`, `taxiJobs.lua`, `cashJobs.lua`, `rideRating.lua`, `figures.lua`, `figurePoses.lua`, `speechBubbles.lua`, `busJobs.lua`, `buses.lua`, `busBar.lua`, `busLines.lua`, `lineMap.lua` | `jobs.lua`, `levels.lua`, `payouts.lua` | Phone: Jobs | `convoy_jobsRequest`, `convoy_jobs`, `convoy_jobGenerate`, `convoy_jobOffer`, `convoy_jobPick`, `convoy_jobTake`, `convoy_jobGiveUp`, `convoy_jobDone`, `convoy_jobPaid`, `convoy_jobPaidAck` |
| Purchases (licenses, garage spaces) | `money.lua` | `purchases.lua` | – | `convoy_purchaseCharge`, `convoy_purchaseChargeResult` |
| Licenses | `licenses.lua`, `garage.lua` (Dealer and Import License) | `licenses.lua` | Menu: license shop, Phone: Garage | `convoy_licensesRequest`, `convoy_licenses`, `convoy_licenseBuy` |
| Garage spaces | `garage.lua` | `garage.lua` | Phone: Garage | `convoy_garageRequest`, `convoy_garageSpacesBuy`, `convoy_garage` |
| Casino chips | `chips.lua`, `casinoRoom.lua` | `chips.lua` | Menu: cashier | `convoy_chipsRequest`, `convoy_chipsBuy`, `convoy_chipsCashOut`, `convoy_chips`, `convoy_chipBook`, `convoy_chipBooked` |
| Blackjack | `blackjack.lua`, `casinoGames.lua`, `casinoRoom.lua` | `blackjack.lua`, `cards.lua`, `chips.lua` | Page: casino | `convoy_blackjackOpen`, `convoy_blackjackBet`, `convoy_blackjackAction`, `convoy_blackjackClose`, `convoy_blackjack` |
| Slots | `slots.lua`, `casinoGames.lua`, `casinoRoom.lua` | `slots.lua`, `chips.lua` | Page: casino | `convoy_slotsOpen`, `convoy_slotsSpin`, `convoy_slots` |
| Roulette | `roulette.lua`, `casinoGames.lua`, `casinoRoom.lua` | `roulette.lua`, `chips.lua` | Page: casino | `convoy_rouletteOpen`, `convoy_rouletteBet`, `convoy_rouletteAction`, `convoy_rouletteClose`, `convoy_roulette` |
| Poker | `poker.lua`, `casinoGames.lua`, `casinoRoom.lua` | `poker.lua`, `cards.lua`, `chips.lua` | Page: casino | `convoy_pokerOpen`, `convoy_pokerCreate`, `convoy_pokerJoin`, `convoy_pokerSit`, `convoy_pokerStandUp`, `convoy_pokerStart`, `convoy_pokerAction`, `convoy_pokerBack`, `convoy_pokerLeave`, `convoy_pokerClose`, `convoy_poker` |
| Jukebox | `jukebox.lua`, `casinoGames.lua`, `casinoRoom.lua` | `jukebox.lua`, `jukeboxSongs.lua`, `chips.lua` | Page: casino, music | `convoy_jukeboxRequest`, `convoy_jukeboxQueue`, `convoy_jukeboxMoveUp`, `convoy_jukebox` |
| Dialogs | `welcome.lua` | `util.lua` (`util.dialog`) | Menu: dialog | `convoy_dialog` |

Only on the client: `protect`, `garageComputers`, `sendRate`, `nodeGrabber`, `rope`, `ropeRemote`, `tow`,
`straps`, `phone`, `pages`, `bank`, `speedLimit`, `buildingSigns`, `signLights`, `casinoRoom`, `cleanup` (see `modScript.lua`).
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

One line per problem. The details are in the comment at the top of each file.

| Problem with the career in multiplayer | Solution | File |
|---|---|---|
| Starting the career **deletes all other players' cars** | `activateCareer`, `removeAll` and the "safe list" skip remote cars | `protect.lua` |
| One broken career module (e.g. insurance) blocks all others | Each `onCareerActive` handler runs in `xpcall` during the start | `protect.lua` |
| The career should start on join | The server sends settings, the player chooses a save, the client starts it (a new one in *Open World*) | `join.lua`, `saveChoice.lua` |
| The dialog for the save must show before the career runs | BeamMP's own layout has no Career-Convoy menu, so the career layout is switched on early | `saveChoice.lua` |
| A renamed save must keep its chips, levels and loans | The game renames the folder, so the server knows a save by its creation time (`creationDate` in `info.json`) | `saves.lua`, `profiles.lua` |
| Joining hangs in a loading screen | Released after 60 s, result reported to the server | `join.lua` |
| BeamNG 0.40 sometimes lands in the main menu after joining | Switches back to the driving screen once | `welcome.lua` |
| Cars the career hides or shows (garage, dealer, traffic reserve) look different for others | Each client reports its cars' visibility every second, the server passes changes on | `vehicles.lua` |
| Your name tag above all your traffic | Traffic is marked and its name tags hidden | `vehicles.lua` |
| Your police or traffic "takes over" other players | Remote cars get `ignoreTraffic` | `vehicles.lua` |
| Traffic spawns on top of other players or vanishes next to them | Other players' own cars get `trafficClearRadius` (40 m) | `vehicles.lua` |
| Other players' cars blow up when someone pauses | On a pause BeamMP sets game speed to 0 and `positionVE` divides by it: the guard keeps the last real speed and skips it | `careerConvoySyncGuard.lua` |
| BeamMP's sync pushes NaN or infinite values into cars, they blow up | Calls with non-finite values, or for an already broken car, are dropped | `careerConvoySyncGuard.lua`, `instability.lua` |
| Parked cars and traffic blow up on other PCs | BeamMP holds copies in place with forces up to 50 times a second. Standing parked cars send once a second, far traffic twice, hidden cars never (like Mileage's send rate) | `sendRate.lua`, `vehicles.lua` |
| Nobody sees which cars blew up, and whose | One toast per glitch naming the other players hit at the same moment; the log lists what happened just before; own glitches and resets go to the server log (`convoy_glitch`) | `instability.lua`, server |
| A trailer hangs uncoupled on other PCs | Each client reports its couplings, the others retry missing ones until they hold | `couplings.lua`, server |
| **Duplicate cars** when tuning, changing parts or painting | `getPlayerVehicle(0)` points at the right car for BeamMP's rebuild | `garageComputers.lua` |
| Players on foot are invisible | A visible BeamMP unicycle variant | `garageComputers.lua` |
| You have to stand right at a garage computer | Bigger zones on West Coast USA (generated), a range boost on other maps | `levels/…`, `tools/zones/`, `garageComputers.lua` |
| Traffic costs a lot of performance | Simplified traffic cars, for everyone | `join.lua`, `traffic.lua` |
| A mission respawns all traffic, and BeamMP builds new cars late, so others crash into missing traffic | On a server traffic is hidden for the mission instead (`freezeState` / `unfreezeState` without despawn) | `traffic.lua`, `vehicles.lua` |
| Mod cars in traffic are missing for players without the mod | The server turns them off (`trafficAllowMods`) | `join.lua`, server |
| Too many parked cars after the career start | `onParkingVehiclesActivated` sets the amount again | `traffic.lua` |
| Too much traffic with many players | One total limit, split across players | `traffic.lua`, server |
| BeamMP deletes cars over `MaxCars` (traffic and reserve count) | The server fits every share 10 below it and logs what would fit; refused cars are logged and the player told | server, `traffic.lua` |
| Traffic AI drives too close and rams players | Lower aggression and grip estimate, bigger gap and sight range, set in `ai.lua` through upvalues. Not for police | `traffic.lua`, `careerConvoyVehicle.lua` |
| Everyone has a different time | The server runs the clock, pause-menu controls are locked | `environment.lua`, server |
| Different traffic light cycles | The server syncs the signal timer | `traffic.lua`, server |
| Finding friends | Players tab: navigate, watch, teleport, name tag status | `players.lua` |
| Different fuel prices, deliveries change nothing | Shared base prices, deliveries make fuel cheaper for all | `fuel.lua`, server |
| Settings only in the console | The menu syncs every change to everyone | `ui/…/CareerConvoy-Menu`, `menu.lua`, `environment.lua` |
| New players don't know the features | Welcome dialog | `welcome.lua` |
| Old SharedCareer key bindings: "Couldn't find action sharedCareerMenu" | Renamed once per PC in `settings/inputmaps/*.diff` | `cleanup.lua` |
| Leaving a server: about 30 error lines from extensions reloading | `extensions.disableSerialization` keeps them out of the reload | `modScript.lua` |
| "Dealership has no doors" in the log, again with every job | The mod finds a facility's door itself | `util.lua` (`facilityDoor`) |
| Red "Unknown app" boxes after Mileage | Its apps are removed, after a backup | `cleanup.lua` |
| No node grabber in a vehicle or free camera | Only the career's `careerNodeGrabberActions` block is lifted (`onActionFilterUpdated`) | `nodeGrabber.lua` |
| Grabbing from inside a vehicle: "Fatal Lua Error" (`getPlayerVehicleID`) | `resetCamera` gets player 0 when none is given | `nodeGrabber.lua` |
| The node grabber is too weak for heavy cars | Own ropes with physics: the vehicle Lua pulls at the physics rate (`onPhysicsStep`), stiff, pull-only, with a winch that stalls at its limit. `rope.lua` keeps and draws them, `ropeRemote.lua` moves a loose end | `rope.lua`, `ropeRemote.lua`, `tow.lua`, `careerConvoyRope.lua` |
| Towing: the anchor on another vehicle | Nearby vehicles name a hitch or sturdy point (`anchorNear`), the app offers "Hook on"; the anchor then moves with that vehicle | `rope.lua`, `tow.lua`, `careerConvoyRope.lua` |
| Both vehicles shook once a rope to another vehicle was taut (e.g. a car winched onto a ramp) | Only the roped vehicle computes the rope; its pull reaches the anchor vehicle a few frames late and rocked both up. The anchor's speed and the pull passed on are smoothed, for tow ropes as for straps | `rope.lua` |
| A car on a trailer slides off | Straps: soft ropes from the car to the vehicle below, "Tighten" works like a weak winch, the trailer pull is smoothed so it doesn't rock (see the row on shaking above) | `straps.lua`, `rope.lua`, `careerConvoyRope.lua` |
| "Attach rope" said "Not on players on foot" while the blue ball showed a car (e.g. standing on a trailer) | Attaching took the vehicle closest to the aim line, you on foot included; preview, attaching and the Straps app now aim the same way (`rope.aimedVehicle`) | `rope.lua`, `tow.lua`, `straps.lua` |
| A rope must never yank a reset car back or drag a torn-off part | The rope drops on a reset, a jump or a torn-off tie node (`onRopeLost`) | `careerConvoyRope.lua`, `rope.lua` |
| The rope end stuttered (grip reported 10 times a second) | It's drawn from the tie node every frame | `rope.lua` |
| A car around a lamp post can't be pulled free; the career's tow costs $75 | "To the road" uses `spawn.teleportToLastRoad`, free | `tow.lua` |
| One place for Career-Convoy apps | The phone with an app registry (`phone.registerApp`) | `phone.lua`, `ui/…/CareerConvoy-Phone` |
| Sending money | Accepted on the phone, then a two-step transfer booked exactly once, also after a crash or restart (`config/transfers.json`), see [Money transfer](#money-transfer) | `money.lua`, server |
| Jobs for everyone | One job list on the server, a client makes up each job; shared parts and a payout booked once (`config/payouts.json`) in `jobs.lua`, see [Job types](#job-types) | `jobs.lua`, server, `ui/…/CareerConvoy-Phone` |
| Licenses a client can't fake | The server keeps them (`config/licenses.json`); a license can need another first (`requires`); jobs need theirs | `licenses.lua`, server |
| Buying from the server must cost exactly once | Open purchases in `config/purchases.json`, resent every 10 s until the client books it once (`money.book`); garage spaces are saved in the same booking (`money.sells`) | `purchases.lua`, `money.lua` |
| The career allows only 20 cars (a local the sandbox can't change) | The save keeps the bought spaces; `getNumberOfFreeSlots` and `hasFreeSlot` are replaced to add them. The garage screen still shows 20 | `garage.lua`, server |
| Calling a car to you | Price and wait by distance, then `spawn.safeTeleport` to a free roadside spot, damage kept; a stored car is spawned like Retrieve does it. Paid on arrival, once (`money.book`) | `garage.lua`, `jobs.lua` |
| "Store" without losing damage | Damage is read into the save first, then the car is put away like the career does | `garage.lua` |
| Repair from the phone at garage prices | The repair screen's choices rebuilt (`getRepairData`), the game repairs (`insurance.startRepair`). Not the car you drive (doesn't come back in BeamNG.drive 0.40) | `garage.lua` |
| Taxis, rollbacks, the cash truck and imports can't be bought | The Import License adds a `remotePurchaseOnly` dealer with a $2,500 fee to the map's facilities; it leaves without the license or off a server | `garage.lua` |
| Few cars at the dealers (one a minute, kept 10 minutes) | The Dealer License multiplies `vehicleGenerationMultiplier` | `garage.lua` |
| Job levels per player, one shared list | The server keeps XP per job type (`config/progress.json`) and decides tiers, pay and XP, see [Job levels](#job-levels) | server, `jobs.lua` |
| Towing jobs | A clear roadside spot, an old car, a shop; crashes fall from the air so the physics wrecks them; faults use the game's own damage (engine, gearbox, clutch, leaks, glass, lights) | `towJobs.lua`, `careerConvoyTowJobs.lua` |
| The road's speed limit | `speedLimit.limitAt(pos)` from `map.findClosestRoad`; shown as a sign in km/h or mph, used by taxi jobs | `speedLimit.lua`, `ui/…/CareerConvoy-SpeedLimit` |
| Calls on the phone | `phone.ring(def)` for 15 s with Accept / Decline; taxi rides call while on duty | `phone.lua`, `taxiJobs.lua`, `ui/…/CareerConvoy-Phone` |
| Taxi jobs | 1–5 passengers, mostly to a street, often in town; figures only on your PC, people on the seats (`seats.lua`); jolts, speeding, damage and resets cost pay and stars, 4–5 stars earn a tip | `taxiJobs.lua`, `rideRating.lua`, `figures.lua`, `seats.lua` |
| How smooth a ride with passengers is | `rideRating.begin` / `watch` / `penalty` / `starsFor`, for every job type that carries people; what it costs one of them says in a speech bubble (`seats.complain`) | `rideRating.lua`, `speedLimit.lua`, `seats.lua`, `speechBubbles.lua` |
| People by the road | `figures.pick` / `place` / `walk` / `remove`: our own low poly people, a static mesh for every part of the body, only on your PC; or the game's figure (`client.customFigures`). See [People by the road](#people-by-the-road) | `figures.lua`, `figurePoses.lua` |
| People on the seats | The game's seat occupants (`setDummyOccupant`) show and hide a figure on a seat made for one, only on the own PC; so each client reports who sits in its vehicles when it changed, and the others seat the same people. Our own people are put over the game's figure, which keeps the weight but is hidden. With `client.customFigures` off it stays visible and wears muted colors (`CLOTHES_COLORS`), picked on each PC | `seats.lua`, `figures.lua`, server |
| A bus's doors | State from `core_vehicleBridge` (`dooropen`, `kneel`), buttons through the game's own `bus` controller; where the doors are comes from the bus's size | `buses.lua` |
| Cash transport jobs | 2–6 stops, then the vault (West Coast USA); drag bundles into the bag (a menu dialog, key F); robbers chase with the game's AI and take $10,000 while you stand still; fines for robbed cash | `cashJobs.lua`, `welcome.lua`, `ui/…/CareerConvoy-Menu` |
| Bus jobs | The lines the game's maps bring along (`buslines/*.buslines.json`), their stops from `core_busRouteManager`, the ways between them from the road map (one a frame); a loaner bus with places for 12 people (`buses.loanerOptions`: the game's setup plus the part `occupant_generic` on those seats; a bus of your own: the seats it has); people get off and on only while the doors are open; a timetable from the lengths of the ways (30 km/h and 20 s a stop); **Go to bus** is the career's own quick travel (`career_modules_quickTravel`) to a place beside the bus | `busLines.lua`, `busJobs.lua`, `buses.lua`, `rideRating.lua`, `figures.lua`, `seats.lua` |
| The bus bar | Shown in any bus and, wherever you are, from picking a line until its result; `busBar.lua` looks every 0.25 s and sends the state only when it changed; `busJobs.forBar` says what it shows about the line, `busJobs.barAction` is its buttons | `busBar.lua`, `buses.lua`, `ui/…/CareerConvoy-BusBar` |
| The line map | A [page over the screen](#pages-over-the-screen): the map's own minimap pictures (`core_levels`, `minimap` in its `info.json`; else the terrain's) and the lines as an SVG in meters on the map; the other drivers' buses are found by their owner's name in BeamMP's vehicle list; its data is sent again every second while it is open | `lineMap.lua`, `ui/careerConvoy/lineMap/` |

### Job types

The Jobs app knows nothing about towing or taxis: `jobs.lua` is the core, and each kind of job is a job type in a file of its own. `taxiJobs.lua` is the short example to follow, `towJobs.lua` the big one. A new job type is:

1. **A file** `client/lua/ge/extensions/careerConvoy/<name>Jobs.lua`, loaded in `modScript.lua` after `jobs`. In `onExtensionLoaded` it calls `jobs.registerType(<name>Jobs)`.
2. **What it brings** (the list is at the top of `jobs.lua`): `id`, `name` (its section in the Jobs app, and "<name> job" in the money history), `icon`, `steps`, optionally `branch` (the career branch whose XP it also gives), `deduction` and `bonus` (the one short hint in the pay's toast, which shows the total: `bonus` with the tip's amount when there is one, default "Tip"; else `deduction` when pay was held back, default "Damage"), and the functions `generate(tier)`, `tags`, `start`, `step`, `status`, `stop`, optionally `iconOf`, `draw`, `vehicleReset`, `isOnTheWay` (until the job really begins you can call a car), `shortcut` / `takeShortcut` (a button on your job that saves you a way; bus: to your bus), `paid` (the pay arrived), `page` (a page of its own; `showsJobs`: the app doesn't list its jobs again) and `isOnDuty` / `setOnDuty` (an "On duty" switch on its page; taxi: calls). Don't use the game's hook names (`onUpdate`, `onVehicleResetted`, …) for them: the game calls those on every extension.
3. **Making one up:** `jobs.lua` has the helpers both job types use: `randomRoadside()` (a place beside a normal road, never inside a tunnel wall), `farFromVehicles(pos, m)`, `facilityPlaces(kinds)` (the map's garages, gas stations, …), `pickDestination(places, from, minimum, maximum)`, `roadLength(from, to)` and `roadPointsBetween(from, minimum, maximum)` (points on normal roads at that distance), `roadsideNear(from, minimum, maximum, isFree)` (the nearest roadside place that is free); for the markers in `draw`: `drawMarker(pos, color)` and `drawDropOff(pos, radius, name, waitLeft, title)`.
4. **Its own fields** go into `job.data` (at most 2 KB as JSON). The server checks only what every job has (`type`, `title`, `position`, `destination`, `length`, `pay`) and passes `data` on.
5. **When the job is done**, `step` calls `jobs.handOver(activeJob, share, tip, fine, xpShare)` (or `jobs.giveUp(activeJob, message)` when the job can't go on: no pay, open again for everyone): how much of the pay was earned (0..1, less after damage, for example), optionally a tip on top (a share of the pay, at most 25 %; taxi: by the passenger's stars), a fine ($ the job costs on top, at most the job type's `fineMax` on the server, 0 unless its rules set one; cash transport: cash lost to robbers) and the share of the XP (default: the share). The server turns it into the player's pay and XP (from the XP share, not the tip) and pays it once; with a fine the pay can be below 0, and the client then debits it. While the job runs, `status` may give `share` (the pay as it is now) and `stars` (a rating, 1..5): the Jobs app shows them live.
6. **Tiers:** `generate(tier)` makes a job of tier 1 (easy) to 4 (hard). A harder tier should be harder to do and pay more (`pay` is the pay at level 1). Levels, unlocking, the level bonus and the XP come from the core and the server. Every job type levels on its own, by the same rules unless it needs others (see [Job levels](#job-levels)).
7. **An icon** in the Jobs app: `icon` names an icon of `icons.svg` (see [Icons](#icons)); a new one goes there. A name that isn't there is shown as text. Optionally `iconOf(job)` gives a job an icon of its own (towing jobs: the kind of vehicle – `car`, `suv`, `pickup`, `van`, `bus`, `truck`, kept in `job.data.kind`); `nil` falls back to `icon`.
8. **Its card** on the Jobs app's start page comes by itself as soon as Lua sends the job type. Its look (the livery colors and band) is `.convoy-phone-jobtype-<id>` in the phone's `app.css`; without one it is blue.
9. **A license** (optional): an entry with its `jobType` in `FOR_SALE` in the server's `licenses.lua`; the server then refuses its jobs to players without it.

**Picked jobs:** most jobs are made up by a client and wait in the list. A job type can bring `choices()` instead of `generate` (bus lines): what can be picked at any time. The Jobs app lists the choices like open jobs, with the pay, XP and level worked out from `levelsFor` (`payFactor`, `tiers`); taking one sends `convoy_jobPick`, and only then the server makes the job, after the same checks as for any other (license, level, one job at a time), with nobody else on the same pick. Given up, out of time or left: the job is gone. Such a type is listed in `PICKED` in the server's `jobs.lua`, with the least time it gets.

**A page of its own:** with `page = {label, icon, open()}` a job type gets a button at the top of its page in the Jobs app that opens one of the [pages over the screen](#pages-over-the-screen) (bus: the line map). `jobs.jobsOf(<id>)` gives it every job of the type as the player sees it, `jobs.uiPick(<id>, pick)` starts one.

Otherwise the server needs no change for a new job type: each client tells it its job types (`convoy_jobsRequest {types}`), the server asks only those clients for jobs of a type, and keeps levels per job type from then on. A client that doesn't know a job's type (an older mod version) lists it but doesn't start it. `server.jobsOpen` counts per job type.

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
  player chooses a save (saveChoice.lua)
  start career (protected)
  a new save is saved once, so it has its ID
  ── convoy_careerResult {ok, saveId} ─────────▶ data of username + save ID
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

Every casino game is a [page over the screen](#pages-over-the-screen), `ui/careerConvoy/casino/<game>/index.html`. The client's `casinoGames.lua` opens it and keeps the last state the server sent for each game (`casinoGames.receive`, called by the game's own module on its server message); the page gets {state, guideSeen, volume}. The page's calls `bet` and `action` go on to the game's module (`uiBet(chips, spot)`: roulette's bet names its spot; `uiAction(action, value, text)`: value a number (the jukebox's volume, poker's raise), text a short text (poker's lobby settings and password)), closing the page to its `uiClose`, if it has one; `guideSeen` and `volume` stay in `casinoGames.lua`. The game's module (`blackjack.lua`, `slots.lua`, `roulette.lua`, `poker.lua`, `jukebox.lua`) only sends the moves to the server.

`casino/casino.js` and `casino/casino.css` hold what every casino page shares on top of `page.js` and `page.css`: your chips in the bar, the speaker and the ? button, the chips to bet with (`casino.CHIP_VALUES`, `chipElement`, `chipsOf`), playing cards (`casino.cardElement`, `setCardFace`), the banner (also for a note from the server, `state.message`; with the page closed the note is a toast instead), the guide, which opens by itself until the player closed it once (`casinoGuidesSeen.<game>` in `state.json`), and the sounds: made in the page with Web Audio (`casino.play(name)`: chips, cards, reels, wins; no sound files), loud, quiet or off with the speaker button, one choice for all games (`casinoVolume` in `state.json`). A new game is a new folder there with its own client and server module.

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

- **App frames catch clicks over their whole area**, even where they look transparent. The apps therefore must never overlap. The phone's frame is only its tab, directly below the menu. A player may still move the speed limit sign over the menu: while the menu is open, the sign moves its whole frame off the screen, so it takes no clicks. An app with `"interactive": "no"` in its `app.json` (the bus bar) has a frame that lets clicks through; only the parts with `pointer-events: auto` take them.
- Dialogs and the phone are attached to the page body, not to the app frame, so the frame can't clip them. Only the dialog card / the phone take clicks.
- **Old apps end themselves.** BeamNG may throw an app away without ending it (it rebuilds the UI a few times while joining a server); its scope would live on, get every guihook and keep its phone or dialog on the page body. So every app checks on each guihook (`onHook`) and every second that it is still on the page, and otherwise ends itself.
- **A dialog only once.** If the menu is on the page more than once (e.g. twice in a player's layout), each copy gets the dialog. The copy that shows it last announces it (window event `careerConvoyDialogShown`); the others close the same kind of dialog without sending a button to Lua.
- **The phone's look** comes from the top of its `app.css`: tokens (CSS variables) for colors and shadows (`--convoy-phone-white`, `--convoy-phone-shadow`, …), text sizes (`--convoy-phone-fs-xs` … `-xxl`), corners, spaces (`--convoy-phone-space-1` … `-4`: 4, 6, 8, 12 px), icon sizes (`--convoy-phone-icon-s/m/l`) and the phone's size and place (`--convoy-phone-width`, `-height`, `-right`, `-bottom`; `app.js` scales it down in a small window, `--convoy-phone-scale`). Only the job type cards keep their livery colors with them. Then the building blocks: `.convoy-phone-card`, `.convoy-phone-item`, `.convoy-phone-pill`, `.convoy-phone-btn` with its variants, `.convoy-phone-row`, `.convoy-phone-list` (a `<ul role="list">`), `.convoy-phone-section-title` (an `<h2>`), `.convoy-phone-switch` and `.convoy-phone-switch-button`, `.convoy-phone-ellipsis` (text cut off with "…"), `.convoy-phone-locked` (something you can't use yet: dim, not see-through), `.convoy-phone-empty`, `.convoy-phone-spinner`, and the directives `<convoy-phone-icon>`, `<convoy-phone-symbol>` (an icon or a letter, by a name from Lua), `<convoy-phone-segment-select>` and `convoy-phone-hold` (a button you hold, also with Enter / Space). BeamNG orange marks the main action and what is chosen; green, amber, red and blue are for states (good / money, warning, danger, XP). A new screen is built from these instead of its own colors and sizes. Jobs, Tow, Straps, Fuel and Bank need the server: the phone shows "Loading…" until their first data has come and one "No connection" screen without the server (`appStatus` in `app.js`), so an app's screen never has to handle that itself. Rows of choices are radio groups: only the chosen button is reached with Tab, the arrow keys pick the one before or after. The Settings app shows `SETTINGS_SECTIONS` in `app.js`: a section per topic, a row per setting, kept in localStorage. A new setting is one entry there (its id, name, kind, key and options); a new kind of picker is one more block in `apps/settings.html`. A setting Lua keeps names its Lua function (`lua`) instead of a key, and its value comes with the phone's state: the switch "Show at start" is `welcome.lua`'s `welcomeHidden` in `state.json`, the same as "Don't show again" in the welcome dialog. Each player picks a wallpaper (a file in `ui/careerConvoy/wallpapers/`, listed in `WALLPAPERS`), an icon theme (`ICON_THEMES`, styled as `.convoy-phone-app-icon-<theme>`; the color an app registers with is used only by the "Colors" theme) and when and in which unit the speed limit sign shows. The Apps app lets each player remove apps from the home screen and install them again (`phone.lua` `uiInstall`, kept in `state.json` as `removedApps`; the other apps move up); an app can react with `onRemove` (Jobs: every job type off duty).
- **Time changes wait their turn.** The server takes one time change per second and player and drops the rest. So `environment.lua` sends the menu's time clicks at least 1.3 s apart; a click in between waits (a newer one of the same kind replaces it), and quick +1 h clicks add up.
- **State only while someone looks.** `menu.lua` builds and sends `CareerConvoyState` only while the menu is expanded, the phone is out or the Fuel app is open (the fuel prices only for the Fuel app). The windows report this with `careerConvoy_menu.uiVisible(view, on)` on every change and every 2 s; a view counts as visible for 5 s after its last report, so a lost report fixes itself. A view that appears gets the state at once. The prices at the pumps and on the signs don't depend on it (`fuel.lua` sets them itself).

### Pages over the screen

A feature that needs a big window opens a page: an HTML page in a folder of its own, `ui/careerConvoy/<path>/index.html`. `pages.lua` keeps which one is open (one at a time); the menu window shows it in a frame over the screen (guihook `CareerConvoyPage` {path, message, large}, nothing: closed). A new page is:

1. **The folder** with its `index.html`, which loads `page.css` and `page.js` first. `page.css` has the look every page shares: the bar on top (`.bar`, `.title`, `.round-button`) and the buttons (`.button`, `.button.main`). The bar needs the ✕, `#closeButton`.
2. **In its script** `page.start(onMessage)`: `onMessage` gets the page's data, now and whenever it changes. `page.call(name, …)` asks the Lua side for something, with up to three numbers, switches or texts (sent percent-encoded so nothing in a text can break the Lua call). `page.list` is for lists from Lua (an empty one arrives as `{}`).
3. **In the feature's Lua** `pages.open(path, {message, onCall, onClose, keepControls, large})`: `message()` returns the page's data, `onCall(name, …)` gets the page's calls, `onClose()` is told when the player closes the page (or another one opens). `pages.refresh(path)` sends the data again, `pages.close(path)` closes it.

While a page is open the player can't walk, jump or drive (the game's `core_input_actionFilter`, as its own menus do), unless it says `keepControls`; `large` lets it take nearly the whole screen. The minimap is hidden meanwhile, as the game draws it over the UI. A text field that gets the keyboard makes the menu window call the game's `setCEFTyping(true)` (false when it loses it or the page closes), as the game's own text fields do; otherwise the keys go to the game, not the field.

### Icons

Every icon of the UI apps is in **one file**, `client/ui/careerConvoy/icons.svg`: a `<symbol id="convoy-icon-<name>">` per icon, in a 24×24 box, drawn in `currentColor` (so it takes the color of the text around it). The menu, the phone and the bus bar load it into their page (`ng-include` at the top of their HTML; each brings its own copy, so each works alone).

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
  | Bank | `#7a4fd0` |
  | Garage | `#b23a48` |
  | Apps | `#1597a8` |
  | Settings | `#6e7581` |

The icons in `docs/icons/` are only for the README and docs on GitHub.

### Regenerating the garage zones

The mod ships a modified copy of a West Coast USA level file (`career_garage/garage_interactions/items.level.json`, only the 4 computer zones and their icons). If BeamNG changes that file in an update, regenerate it: put the new original into `tools/zones/garage_interactions.original.json`, then run `python3 tools/zones/make_garage_zones.py` and `tools/package.sh`.

### Building signs

`buildingSigns.lua` hangs signs on buildings when the map is ready: the casino sign on West Coast USA. Each sign only knows the building's door and the rough direction out of it (`SIGNS`); rays find the flat facade, and the sign hangs flat on it, centered over the door, `LIFT` m above the ground. The model, its picture and its materials come from `python3 tools/signs/make_casino_sign.py` (needs Pillow). Their file names carry a hash of the content, so a changed sign never meets an old copy in a player's game cache, and `casino_sign.json` names the current model; a new sign gets its own script there and an entry in `SIGNS`. A poster on a billboard needs no search: `python3 tools/signs/make_casino_billboard.py` builds the casino's posters (an arrow to the way in and "CASINO") already turned and sized for the two faces of the billboard south of the casino (taken from the map's `billboards.dae`), and the entry places the model `at` the billboard's own place, 3 cm in front of the ads. The arrows blink: the posters show them dark, and a second model, only the glowing arrows, lies on them (`casino_billboard_arrows.json` says `blink`); `signLights.lua` shows and hides it in turns while you are near. The scripts share writing the files with a hash in their names (`game_models.new_files`). `signLights.lua` draws lights on the signs with debugDrawer while you are near: running and blinking marquee bulbs around the edge. Where they go comes from the layout in `casino_sign.json` (the bulbs, in m on the sign's front), written by the same script, so the lights sit exactly on the printed bulbs.

### Casino room

`casinoRoom.lua` places a room inside the casino building on West Coast USA when the map is ready (`MIDDLE`, turned by `FACING`, the direction the building's front faces: the room lies across the building behind its entrance, its front wall towards the street) and then has the game build its static collision again (`be:reloadStaticCollision`), because objects placed after loading have none. On foot in the career and without a job, a column of light stands in front of the door (`jobs.drawDropOff`); stand in it for `WAIT` s and you are teleported in (`spawn.safeTeleport`). A ring on the floor at the door inside takes you back out. A pin (the same as the license office's) marks the entrance on the big map and the minimap (a point of interest with only a `bigmapMarker`, no marker on the ground; `util.refreshPois()` makes the game ask for it again). Lights (PointLight) exist only while you are inside. The model, its pictures and its materials come from `python3 tools/casino/make_casino_room.py` (needs Pillow): the shell (floor, walls, ceiling) there, everything inside it (the door, the tables, the slot machines, the cashier, lamps and decor) from `tools/casino/casino_interior.py`. The inside is split in two models: the room with its door collides as it looks (`Visible Mesh`); the furniture (`furniture` in `casino_room.json`) collides only with its collision mesh (`Collision Mesh`, node `Colmesh-1`): plain blocks with straight sides for the tables, the slot machines and the cashier, because a rounded edge that sticks out catches players on foot. Stools and decor have none. The inside uses one picture, an atlas of plain colors and drawn pictures (felts, cards, signs, paintings, the wood grain of the tables' edges), with three materials: furniture, metal and glow. Like the signs, the file names carry a hash of the content. `casino_room.json` names the current model and holds the layout the Lua reads: the room's size, the exit ring, where you arrive, where the jukebox's music and its light come from and where the lights shine from (one in each lamp, with its radius and brightness; the exit sign's and the slot machines' screens' with their own color), in m in the room. The parts both generators share (shapes, pictures, the atlas, the Collada file, a material) are in `tools/game_models.py`.

### People by the road

`figures.lua` places the people who wait at the bus stops and for a taxi, and those on the seats (for `seats.lua`). They are low poly models in `client/art/shapes/careerConvoy/people/`, in parts that turn in the joints: trunk, head, arms, thighs, shins, feet, and a face for each mood. `people.json` there names the models and has everyone's measures; who is `slow` (the grandparents) needs the bus lowered. The game doesn't load materials from there by itself, so `figures.lua` does.

- **Moving:** `figurePoses.lua` works out every part anew for each frame: a foot on the ground stays where it is, and the hips and knees follow from the feet. Every change runs through a spring, so nothing jumps.
- **In `onPreRender`, not `onUpdate`:** that is after the physics and right before the picture is drawn. People on the seats would lag behind the vehicle otherwise.
- **On a seat:** everything but the head is one model per kind of seat (`sit_bus`, `sit_car`). Its place comes from the seat's own points, the nodes `ocp<seat>…` of the game's part `occupant_generic`.
- **Where they stand:** `figures.place` feels with rays for benches, poles and shelters and leaves those places out; `figures.walk` goes around them.
- **Speech bubbles:** `speechBubbles.say` draws above a head. Can't you see it (the driver's seat), the bubble is in front of you.

The models come from `tools/figures/`: `figure_cast.py` says who they are and what they wear, `figure_builder.py` how a body, a head and clothes are made, `make_figures.py` writes the files. Like the signs, the file names carry a hash of the content. It needs Blender 5 (Fedora: `sudo dnf install blender`):

```bash
blender --factory-startup --python tools/figures/make_figures.py                  # look at them in Blender
blender -b --factory-startup --python tools/figures/make_figures.py -- game       # write the game's files
blender -b --factory-startup --python tools/figures/make_figures.py -- pictures   # tools/figures/preview_*.jpg
```

## Known limitations

- The game interfaces the mod hooks into (`career_career`, `core_vehicles`, BeamMP's `MPVehicleGE`, …) are from BeamNG 0.39/0.40. If BeamNG changes them, the mod needs an update. Errors show up in `beamng.log` under `careerConvoy.*`.
- BeamMP only syncs parts that break off, so a crashed car can look bent differently on each PC. Per-part paint, races and drag strips aren't part of Career-Convoy.
- Coupling sync (`couplings.lua`) uses BeamMP's own coupling and leaves couplings with one of your own vehicles to your physics.
- Missions run per player. Others don't see your mission props and cones.
- Money lives in the local save, so editing the save is cheating the server can't stop. It only checks transfers and loans.

## Project status

At heart, Career-Convoy brings the **normal BeamNG career** to multiplayer: everything the career can do should run stable on a server. On top come extras for playing together (see [Features](../README.md#features)), each one switchable by the server.

Tested with BeamNG.drive 0.40.5, BeamMP 4.23.1 and BeamMP-Server 3.9.3 (Linux).

**Stability goals**

- Every game function the mod touches is checked on start. One missing after a BeamNG update? The log names it, the rest keeps running.
- Clean re-join after a lost connection.
- <img src="icons/status-done.svg" width="16" height="16" alt="tested"> Save safety: one username per account, server data per save, the same account never twice at once.
