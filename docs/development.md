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
  ui/modules/apps/                 the three UI apps: CareerConvoy-Menu (the menu with the steering
                                   wheel), CareerConvoy-Phone (phone with the Jobs, Tow, Straps,
                                   Fuel, Bank, Garage and Settings apps) and CareerConvoy-SpeedLimit
                                   (the speed limit sign)
  ui/careerConvoy/icons.svg        every icon of the UI apps, in one file (see "Icons" below)
  ui/careerConvoy/wallpapers/      the phone's wallpapers (Settings app), one SVG each
  levels/west_coast_usa/…          enlarged garage-computer zones (generated, see tools/zones) and
                                   the models of the building signs (art/shapes/careerConvoy/,
                                   generated, see tools/signs)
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

The tests mock the BeamNG and BeamMP APIs. `tests/client_test.lua` covers the career start (save profile per account) and money from `/pay` and loans. `tests/server_test.lua` covers payments, loans, settings from console and menu, saves per account, fuel prices, licenses, jobs, job levels and the server's files. `tests/config_update_test.lua` checks that server settings survive an update.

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
| Purchases (licenses, garage spaces) | `money.lua` | `purchases.lua` | – | `convoy_purchaseCharge`, `convoy_purchaseChargeResult` |
| Licenses | `licenses.lua`, `garage.lua` (Dealer and Import License) | `licenses.lua` | Menu: license shop, Phone: Garage | `convoy_licensesRequest`, `convoy_licenses`, `convoy_licenseBuy` |
| Garage spaces | `garage.lua` | `garage.lua` | Phone: Garage | `convoy_garageRequest`, `convoy_garageSpacesBuy`, `convoy_garage` |
| Dialogs | `welcome.lua` | `util.lua` (`util.dialog`) | Menu: dialog | `convoy_dialog` |

Only on the client: `protect`, `garageComputers`, `sendRate`, `nodeGrabber`, `rope`, `ropeRemote`, `tow`,
`straps`, `phone`, `bank`, `speedLimit`, `buildingSigns`, `signLights`, `cleanup` (see `modScript.lua`).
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
| The career should start by itself on join | The server sends settings, the client starts the profile in *Open World* | `join.lua` |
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
| A car on a trailer slides off | Straps: soft ropes from the car to the vehicle below, "Tighten" works like a weak winch, the trailer pull is smoothed so it doesn't rock | `straps.lua`, `rope.lua`, `careerConvoyRope.lua` |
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
| Taxi jobs | 1–5 passengers, mostly to a street, often in town; figures only on your PC, dummies on the seats (`setDummyOccupant`); jolts, speeding, damage and resets cost pay and stars, 4–5 stars earn a tip | `taxiJobs.lua` |
| Cash transport jobs | 2–6 stops, then the vault (West Coast USA); drag bundles into the bag (a menu dialog, key F); robbers chase with the game's AI and take $10,000 while you stand still; fines for robbed cash | `cashJobs.lua`, `welcome.lua`, `ui/…/CareerConvoy-Menu` |

### Job types

The Jobs app knows nothing about towing or taxis: `jobs.lua` is the core, and each kind of job is a job type in a file of its own. `taxiJobs.lua` is the short example to follow, `towJobs.lua` the big one. A new job type is:

1. **A file** `client/lua/ge/extensions/careerConvoy/<name>Jobs.lua`, loaded in `modScript.lua` after `jobs`. In `onExtensionLoaded` it calls `jobs.registerType(<name>Jobs)`.
2. **What it brings** (the list is at the top of `jobs.lua`): `id`, `name` (its section in the Jobs app, and "<name> job" in the money history), `icon`, `steps`, optionally `branch` (the career branch whose XP it also gives), `deduction` and `bonus` (the one short hint in the pay's toast, which shows the total: `bonus` with the tip's amount when there is one, default "Tip"; else `deduction` when pay was held back, default "Damage"), and the functions `generate(tier)`, `tags`, `start`, `step`, `status`, `stop`, optionally `iconOf`, `draw`, `vehicleReset` and `isOnDuty` / `setOnDuty` (an "On duty" switch on its page; taxi: calls). Don't use the game's hook names (`onUpdate`, `onVehicleResetted`, …) for them: the game calls those on every extension.
3. **Making one up:** `jobs.lua` has the helpers both job types use: `randomRoadside()` (a place beside a normal road, never inside a tunnel wall), `farFromVehicles(pos, m)`, `facilityPlaces(kinds)` (the map's garages, gas stations, …), `pickDestination(places, from, minimum, maximum)`, `roadLength(from, to)` and `roadPointsBetween(from, minimum, maximum)` (points on normal roads at that distance), `roadsideNear(from, minimum, maximum, isFree)` (the nearest roadside place that is free); for the markers in `draw`: `drawMarker(pos, color)` and `drawDropOff(pos, radius, name, waitLeft, title)`.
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

`loans.lua` on the server keeps per profile the loan (`left`, `rate`, the seconds played since the last rate), the steps that are open and the open bookings, all in `config/loans.json`, so a change of the loan and its booking are saved in one write. A booking is sent every 10 s and at once when the player is back, until the client confirms it. The client books it with `money.book` (kind `loan`, the ids in the same `careerConvoyPayments.json` as transfers), so it is booked exactly once. While a pay-off waits for its answer, no rate is taken. Paying a loan back (by rates or at once) opens the next step.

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
  | Bank | `#7a4fd0` |
  | Garage | `#b23a48` |
  | Apps | `#1597a8` |
  | Settings | `#6e7581` |

The icons in `docs/icons/` are only for the README and docs on GitHub.

### Regenerating the garage zones

The mod ships a modified copy of a West Coast USA level file (`career_garage/garage_interactions/items.level.json`, only the 4 computer zones and their icons). If BeamNG changes that file in an update, regenerate it: put the new original into `tools/zones/garage_interactions.original.json`, then run `python3 tools/zones/make_garage_zones.py` and `tools/package.sh`.

### Building signs

`buildingSigns.lua` hangs signs on buildings when the map is ready: the casino sign on West Coast USA. Each sign only knows the building's door and the rough direction out of it (`SIGNS`); rays find the flat facade, and the sign hangs flat on it, centered over the door, `LIFT` m above the ground. The model, its picture and its materials come from `python3 tools/signs/make_casino_sign.py` (needs Pillow). Their file names carry a hash of the content, so a changed sign never meets an old copy in a player's game cache, and `casino_sign.json` names the current model; a new sign gets its own script there and an entry in `SIGNS`. `signLights.lua` draws lights on the signs with debugDrawer while you are near: running and blinking marquee bulbs around the edge. Where they go comes from the layout in `casino_sign.json` (the bulbs, in m on the sign's front), written by the same script, so the lights sit exactly on the printed bulbs.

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
- <img src="icons/status-done.svg" width="16" height="16" alt="tested"> Save safety: one profile per account, the same account never twice at once.
