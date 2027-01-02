# Settings & commands

- [Chat commands](#chat-commands-players)
- [Console commands](#console-commands-server)
- [Settings](#settings-configjson)

## Chat commands (players)

| Command | What it does |
|---|---|
| `/pay <name> <amount>` | Send money to a player (like "Send" in the Bank app). They accept on their phone. Part of the name is enough, spaces are fine. |
| `/players` | Who's on the server, who's still loading |
| `/convoyhelp` or `/help` | Short help |

## Console commands (server)

Type them into the server console, or send them with `./server.sh cmd "..."`.

| Command | What it does |
|---|---|
| `convoy help` | All commands |
| `convoy get` | All settings |
| `convoy set <setting> <value>` | Change a setting, e.g. `convoy set client.roadTraffic 4`. Saved and sent to everyone right away. |
| `convoy time` | Current time |
| `convoy time 18:30` | Set the time for everyone |
| `convoy time stop` / `convoy time start` | Pause / resume the clock |
| `convoy time real` | Follow the real clock (time zone: `server.realtimeZone`). `convoy time 18:30`, `stop` or `start` end it. |
| `convoy fuel` | Fuel discounts per station |
| `convoy fuel reset` | All stations back to normal price |
| `convoy jobs` | Jobs and who took them |
| `convoy jobs reset` | Drop all jobs (new ones follow) |
| `convoy levels` | Everyone's job levels |
| `convoy levels reset <name>` | A player's job levels back to 1 (player on the server, or a save as `convoy levels` lists it) |
| `convoy players` | Players and their career status |
| `convoy reload` | Reload `config.json` from disk |

## Settings (`config.json`)

The file is `Resources/Server/CareerConvoy/config/config.json`, created on first start. Change settings with `convoy set` while the server runs, or edit the file and run `convoy reload`.

`server.*` settings are for the server, `client.*` settings go to every player. Many can also be changed by players in the [Career-Convoy menu](features.md#the-career-convoy-menu), unless you lock it.

### Save games

| Setting | Default | Meaning |
|---|---|---|
| `client.chooseSave` | `true` | Players choose their save on join. Off: always their default save |
| `client.saveSuffix` | `""` | Added to the name of the default save, e.g. `_myserver` for a separate one per server |
| `server.kickOnFailedStart` | `false` | Kick a player whose career won't start |

### Traffic

| Setting | Default | Meaning |
|---|---|---|
| `server.roadTrafficTotal` | `20` | Driving traffic on the whole server, shared by everyone (0 = no limit) |
| `server.parkedTrafficTotal` | `24` | Parked cars on the whole server |
| `client.roadTraffic` | `6` | Driving traffic per player (max 50). With parked cars and reserve it must stay 10 below `MaxCars`, else everyone gets less |
| `client.parkedTraffic` | `8` | Parked cars per player |
| `client.trafficReserve` | `4` | Hidden extra cars per player, so the menu can raise traffic live |
| `client.trafficSimpleVehicles` | `true` | Traffic as simplified cars (`simple_traffic`) |
| `client.trafficAllowMods` | `false` | Mod cars in traffic. Off, since players without the mod would drive through them |
| `client.trafficAggression` | `0.2` | AI aggression, 0.05 (careful) to 1 (aggressive). Lower = more distance, earlier braking. 0 = game default. Not for police. |
| `client.trafficGrip` | `0.85` | How much grip the AI thinks it has (0.5–0.95, game: 0.95). Lower = earlier, softer braking at crossings and lights, slower corners. 0 = game default. Not for police. |
| `client.trafficReactionGap` | `1.0` | Gap in seconds the AI keeps to a car in its way (0.3–3, game: 0.3). Bigger = brakes earlier behind slow cars, without driving slower. 0 = game default. |
| `client.trafficSightRange` | `5` | How far ahead the AI looks: (speed in m/s + 10) × this, in m (3–8, game: 3). With 5 it sees about 190 m ahead at 100 km/h instead of 114 m. 0 = game default. |
| `server.trafficSignalSync` | `true` | Same traffic light cycle for everyone |

### Time of day

| Setting | Default | Meaning |
|---|---|---|
| `server.startHour` | `10` | Time after a server start (hour, `10.5` = 10:30) |
| `server.dayMinutes` | `50` | Real minutes from `dayStartHour` to `nightStartHour` |
| `server.nightMinutes` | `5` | Real minutes for the night. Either one 0 = time stands still. |
| `server.dayStartHour` / `server.nightStartHour` | `6` / `20` | When day and night start |
| `server.timePaused` | `false` | Clock paused. Set by Pause/Run in the menu or `convoy time stop/start`. |
| `server.realtimeSync` | `false` | Real time: the server's local time at real speed. Start time, day/night length and pause don't apply. Set by "Real time" in the menu or `convoy time real`. |
| `server.realtimeZone` | `""` | Time zone for real time, with summer/winter time: e.g. `Europe/Berlin`, `Europe/London`, `America/New_York`, `Australia/Sydney`, or `UTC+2` (no summer time). Empty = the server's own time, only right if its system has the right zone (many run on UTC). Unknown names fall back to that (see the server log). |
| `client.syncTimeOfDay` | `true` | Same time for everyone (re-synced every 30 s) |
| `client.lockEnvironment` | `true` | Time, weather, slow motion and traffic in the pause menu are display-only |

### Players, menu and permissions

| Setting | Default | Meaning |
|---|---|---|
| `server.allowPlayerSettings` | `true` | Everyone may change traffic and options in the menu, for everyone |
| `server.allowPlayerTimeControl` | `true` | Everyone may change the time and day/night length (`false` = console only) |
| `server.allowTeleport` | `false` | **Go** in the Players tab: teleport to another player |
| `client.showPlayerStatus` | `true` | Status after names: `[Mission]`, `[On foot]`, `[Loading]` |
| `client.showWelcome` | `true` | Welcome dialog on join (anyone can still pick "Don't show again") |
| `client.addApps` | `true` | Add the menu, phone tab, speed limit sign and bus bar to the career UI once, on first join |
| `client.cleanupMileageApps` | `true` | Remove leftover Mileage apps (red "Unknown app" boxes) from players' UI and bring back the BeamMP player list |

### Vehicles and collisions

| Setting | Default | Meaning |
|---|---|---|
| `client.remoteVehicleGhost` | `false` | Other players' cars without collision (AI traffic always collides) |
| `client.remoteUnicycleGhost` | `true` | Players on foot without collision |
| `client.simplifyRemoteVehicles` | `false` | Show other players' cars as simplified models (for weak PCs) |
| `client.computerAccessRange` | `6` | Use garage computers from this far, in m (max 30, 0 = right in front, like single player) |

### Fuel economy

| Setting | Default | Meaning |
|---|---|---|
| `server.fuelEconomy` | `true` | Shared fuel prices, deliveries make fuel cheaper |
| `server.fuelLitersPerStep` / `server.fuelDiscountPerStep` | `1000` / `5` | 5 % cheaper per 1,000 liters delivered |
| `server.fuelMaxDiscount` | `30` | Max discount in % |
| `server.fuelRecoveryPercent` / `server.fuelRecoveryMinutes` | `1` / `5` | Discount fades by 1 percentage point every 5 minutes |

### Jobs

| Setting | Default | Meaning |
|---|---|---|
| `server.jobs` | `true` | Towing, taxi, cash transport and bus jobs, and the Jobs app |
| `server.jobsOpen` | `3` | Open jobs per kind and level group: for beginners and for each player's highest level. New ones come as needed |
| `server.jobTimeoutMinutes` | `30` | A taken job opens up again after this many minutes (bus lines: at least 60) |
| `server.jobPayMax` | `5000` | Max pay for one job, in $ |
| `client.jobPay` | `1` | Pay factor for all jobs (towing: $150 + $120 per km, 25 % more with a flat tire; taxi: $60 + $80 per km, 50 % more for a VIP, 15 % more per extra passenger; cash transport: $1,500–5,000 by level; bus: $100 + $80 per km + $40 per stop). `2` = double |
| `client.customFigures` | `true` | People at bus stops, for taxis and on the seats: `true` = the mod's own figures, `false` = the game's dummy |

### Garage app

| Setting | Default | Meaning |
|---|---|---|
| `server.garageSpacesPrice` | `10000` | Price of a player's first 5 extra garage spaces, in $ |
| `server.garageSpacesPriceRise` | `10000` | Each next 5 cost this much more, in $ … |
| `server.garageSpacesPriceMax` | `50000` | … up to this; every 5 after that cost the same |
| `client.carCallPrice` / `client.carCallPricePerKm` | `100` / `3` | "Call" brings a car for $100 plus $3 per km |

### Money

| Setting | Default | Meaning |
|---|---|---|
| `server.allowPayments` | `true` | Sending money: "Send" in the Bank app and `/pay` |
| `server.paymentMax` | `1000000` | Max per transfer |
| `server.paymentCooldownSeconds` | `5` | Wait between two transfers of the same player |
| `server.loans` | `true` | Loans in the Bank app ($5,000, $10,000, $25,000, $50,000; paying one back unlocks the next), paid back per hour of play. `false` = no new loans; running ones still get paid back |
| `server.loanFeePercent` | `15` | What a loan costs on top, in % |

### Game restrictions

| Setting | Default | Meaning |
|---|---|---|
| `client.allowConsole` | `false` | Allow the in-game Lua console |
| `client.allowWorldEditor` | `false` | Allow the world editor |
| `client.phone` | `true` | The phone (F4, tab at the right screen edge) and its apps |
| `client.allowRopes` | `true` | The Tow app (rope and winch) and the Straps app. Before 0.22.0: `allowGrab` |
| `client.winchSpeed` | `1` | Max winch speed in m/s (0.2–5). Before 0.22.0: `grabSpeed` |
| `client.winchStrength` | `150` | Max pull strength in the Tow app, in % of the vehicle's weight (10–150). Below 100 you can lift one end and drag it, but not lift it all. Before 0.22.0: `grabStrength` |
| `client.allowTowToRoad` | `true` | "To the road" in the Tow app: puts a stuck vehicle back on the last road it drove on, free (the career's own recovery charges $75). Damage stays. |
| `client.allowNodeGrabber` | `true` | Grab vehicles with the mouse also from a vehicle and the free camera (the career only allows it on foot). The certification test still blocks it. `false` = the career's rule. |

### How settings survive updates

New versions sometimes change a default. On start the server checks your `config.json` against the defaults of the version that wrote it:

- Still the **old default**? It moves to the **new default**.
- **Changed** by you? It stays.
- **Nothing gets lost.** Settings no longer used, or with the wrong type, move to `_retired` in `config.json`. If one was renamed or comes back, it gets its value back.
- The console lists everything that changed or was retired.
