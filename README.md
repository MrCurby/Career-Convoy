<div align="center">

<img src="docs/images/logo.svg" width="600" alt="Career-Convoy banner">

# Career-Convoy

**Play the BeamNG.drive career together on a BeamMP server.**

One shared world (same traffic, same time of day, same traffic lights), while every player keeps their **own save** on their own PC. Plus lots to do together: towing, taxi, cash transport and bus jobs, a phone with bank and garage, rope and winch, a casino and more.

[![Latest release](https://img.shields.io/github/v/release/MrCurby/Career-Convoy?label=release)](https://github.com/MrCurby/Career-Convoy/releases/latest)
![BeamNG.drive 0.39+](https://img.shields.io/badge/BeamNG.drive-0.39%2B-orange)
![BeamMP](https://img.shields.io/badge/BeamMP-server%20mod-blue)
[![Discord](https://img.shields.io/badge/Discord-join%20us-5865F2?logo=discord&logoColor=white)](https://discord.gg/29393BNWBt)

[Features](#features) · [Quick start](#quick-start) · [Server setup](docs/server-setup.md) · [In-game guide](docs/features.md) · [Settings & commands](docs/configuration.md) · [Report a bug](#help-and-bug-reports) · [Discord](https://discord.gg/29393BNWBt)

</div>

---

## What is Career-Convoy?

The BeamNG career is made for playing alone. On a multiplayer server lots goes wrong: loading your career deletes your friends' cars, everyone has a different time of day, your traffic carries your name tag, and so on.

**Career-Convoy fixes that.** It's a BeamMP server mod for playing the career with friends:

- Join, and your career **starts by itself**. Nothing to set up.
- Play like always: buy cars, do deliveries and missions, use your garage.
- Everyone drives in the **same world**.
- **Your progress stays yours**: money, cars and missions are saved on your own PC, like in single player.

**Made for a few friends**, not big public servers. Hang out, enjoy the career, nothing breaks.

**Fixes plus a lot to do together.** The fixes make the career work with more than one player and always run. On top come **extras for playing together**: towing, taxi, cash transport and bus jobs with their own levels, a phone with Bank and Garage apps, sending money and loans, fuel prices you can lower by making deliveries, finding your friends and a rope and winch. The server can switch most extras off.

Players **install nothing**. BeamMP downloads the mod when they join.

## Features

### Fixes: the career, working with friends

Without these the career breaks or acts weird on a server.

| | What it does | Can be turned off? |
|---|---|---|
| <img src="docs/icons/save.svg" width="20" height="20" alt=""> **Career on join, your own saves** | Choose one of your saves or start a new one. The server ties its data to your BeamMP account and the save, so renaming either keeps it. | No (core of the mod) |
| <img src="docs/icons/shield.svg" width="20" height="20" alt=""> **Safe career start** | Loading your career doesn't delete your friends' cars anymore, and the garage doesn't make duplicate cars. | No |
| <img src="docs/icons/traffic-light.svg" width="20" height="20" alt=""> **Same world for everyone** | Same time of day, same traffic lights. Cars the career or traffic hides or shows are hidden or shown for everyone, so nobody drives through a car only the other one sees. | Time and traffic lights: yes |
| <img src="docs/icons/car.svg" width="20" height="20" alt=""> **Cars look the same for everyone** | Trailers stay coupled. Your traffic doesn't spawn on top of others, and their cars don't blow up anymore when someone opens a menu. | No |
| <img src="docs/icons/car.svg" width="20" height="20" alt=""> **Traffic that doesn't overload the server** | One traffic limit, split across all players, with simple cars that are cheap to sync. Your traffic doesn't carry your name tag. | Limit and simple cars: yes |
| <img src="docs/icons/fuel.svg" width="20" height="20" alt=""> **Same fuel price for everyone** | Normally every player rolls their own price at the same station. Here everyone pays the same. | Yes (together with the fuel extra below) |

### Extras: more to do together

On by default unless noted; most can be switched off.

| | What it does | Can be turned off? |
|---|---|---|
| <img src="docs/icons/day-night.svg" width="20" height="20" alt=""> **Long days, short nights** | 50 min day, 5 min night by default. Anyone can pause the clock, jump to a time or switch on real time. | Yes, lengths are adjustable, or everyone keeps their own time |
| <img src="docs/icons/car.svg" width="20" height="20" alt=""> **More careful traffic** | The AI spots slow or standing cars earlier (like your truck while you maneuver), keeps more distance and brakes earlier at crossings and lights. Not slower, though. Police aren't affected. | Yes (back to the game's AI) |
| <img src="docs/icons/sliders.svg" width="20" height="20" alt=""> **Career-Convoy menu** | A window (key **F7**) for time, traffic, options and players. Changes count for everyone. | Changes can be limited to the server console |
| <img src="docs/icons/users.svg" width="20" height="20" alt=""> **Find your friends** | Navigate to a player or watch them, and see what they're up to on their name tags (*Mission*, *On foot*, *Loading*). Teleporting is **off** by default. | Name tag status and teleport: yes |
| <img src="docs/icons/fuel.svg" width="20" height="20" alt=""> **Cheaper fuel through deliveries** | Deliver gasoline or diesel to a station and it gets cheaper there for everyone for a while. The **Fuel** app shows the cheapest station. | Yes |
| <img src="docs/icons/monitor.svg" width="20" height="20" alt=""> **Garage computers from across the room** | No need to stand right in front of the screen. | On other maps: yes. On West Coast USA it comes from a map file in the mod, so always on |
| <img src="docs/icons/grab.svg" width="20" height="20" alt=""> **Node grabber everywhere** | Grab and pull cars with the mouse from a vehicle or the free camera too, not just on foot. Still as weak as in the career: for nudging, not throwing. | Yes (back to the career's rule) |
| <img src="docs/icons/grab.svg" width="20" height="20" alt=""> **Rope, winch and straps** | Move cars that can't drive: out of a ditch, onto a tow truck or behind another car, all in the **Tow** app. Strap them down with the **Straps** app. Stuck on a lamp post? Back on the road for free. Your own vehicles only. | Yes |
| <img src="docs/icons/phone.svg" width="20" height="20" alt=""> **Phone** | Key **F4** or the tab at the right edge. Server time, players online, and apps: **Jobs** (towing, taxi, cash transport, bus), **Tow**, **Straps**, **Fuel**, **Bank** (money, sending money, loans), **Garage** (your cars, call, store, repair, more spaces, Dealer and Import License) and **Settings** (wallpaper, icons). | Yes |
| <img src="docs/icons/car.svg" width="20" height="20" alt=""> **Towing jobs** | Broken-down cars, one list for everyone: take a job, tow the car to a shop, get paid. New damage costs pay. Your level grows and unlocks harder, better-paid jobs. | Yes |
| <img src="docs/icons/users.svg" width="20" height="20" alt=""> **Taxi jobs** | Pick up people in any car and drive them somewhere. Smooth rides pay best. Its own level, with better rides too. | Yes |
| <img src="docs/icons/money.svg" width="20" height="20" alt=""> **Cash transport jobs** | Load cash at several stops (a little drag-and-drop game) and bring it to the vault on West Coast USA. Robbers chase you: keep moving or lose cash. Three levels of its own. | Yes |
| <img src="docs/icons/bus.svg" width="20" height="20" alt=""> **Bus jobs** | Pick a bus line on a big map and drive it from stop to stop, with a loaner bus or your own. Longer lines come with your level. | Yes |
| <img src="docs/icons/money.svg" width="20" height="20" alt=""> **Casino** | On West Coast USA: walk in, buy chips and play blackjack, roulette, poker (with friends and AI) and slots. A jukebox plays the same music for everyone. | No |
| <img src="docs/icons/traffic-light.svg" width="20" height="20" alt=""> **Speed limit sign** | Shows the road's speed limit at the bottom right, in km/h or mph, and warns when you're too fast. Off by default; turn it on in the phone's Settings. | Yes |
| <img src="docs/icons/money.svg" width="20" height="20" alt=""> **Bank app** | Your money and what it went on, by day. Send money to a player (or `/pay <name> <amount>`): they accept on their phone, and it arrives exactly once. Take a $5,000 to $50,000 loan and pay it back per hour of play. | Yes (sending money and new loans each) |
| <img src="docs/icons/message.svg" width="20" height="20" alt=""> **Welcome dialog** | A quick overview when you join. Turn it off or on in the phone's Settings. | Yes |

How to switch things off: [Settings & commands](docs/configuration.md).

### Good to know: what the mod changes on your PC

The mod only runs on a Career-Convoy server (BeamMP only loads it there). While it runs:

- **Console and world editor are locked**, and time, weather and traffic in the pause menu are display-only, so the world stays the same for everyone. The server can allow both.
- **The server sets three game settings** (simple traffic cars, no mod cars in traffic, optionally simple cars for other players). Yours come back when you leave.
- **Your UI gets the menu, the phone tab, the speed limit sign and the bus bar**, once. Remove them and they stay gone.
- **Played with the Mileage mod before?** Its leftover apps show up as red "Unknown app" boxes. Career-Convoy removes them, after backing up the layout file.
- **On West Coast USA the garage computer zones are bigger** (the mod brings a changed map file), a casino sign with running lights hangs on a building, and the billboard south of it shows the way in with blinking arrows.

What stays after you leave:

- **Your saves**, normal career saves in your BeamNG user folder.
- **The Career-Convoy apps in your UI** (you can remove them). Removed Mileage boxes stay removed.
- **A small file**, `settings/careerConvoy/state.json`, for choices like "Don't show again".

Server owners: settings move to new defaults by themselves on updates, and `./server.sh update` installs the newest release. See [Server setup](docs/server-setup.md).

## Screenshots

**The Career-Convoy menu**: time, traffic, options and players. It folds into a small steering-wheel tab at the right edge.

![Career-Convoy menu with the Time, Traffic, Options and Players tabs](docs/images/menu.png)

<table>
<tr>
<td width="50%" valign="top">

**Welcome dialog** on join

![Welcome dialog](docs/images/welcome.png)

</td>
<td width="25%" valign="top">

**Tow** app: rope and winch

<img src="docs/images/phone-tow.png" alt="Tow app on the phone">

</td>
<td width="25%" valign="top">

**Fuel** app: cheapest station

<img src="docs/images/phone-fuel.png" alt="Fuel app on the phone">

</td>
</tr>
</table>

## Quick start

### For players

1. Join a server with Career-Convoy.
2. Choose a save, or start a new one, and wait for the career to load.
3. Open the menu with the **steering-wheel tab** at the right edge, or **F7**.

That's it. Your saves are in your BeamNG user folder.

### For server owners

You need a BeamMP server on Linux and BeamNG.drive 0.39 or newer. West Coast USA is the map to pick.

```bash
# 1. In your BeamMP server folder: get the control script
curl -fsSL -o server.sh https://raw.githubusercontent.com/MrCurby/Career-Convoy/main/tools/server.sh && chmod +x server.sh

# 2. Tell it where releases come from
echo 'REPO="MrCurby/Career-Convoy"' > server.conf

# 3. Install the newest release and start the server
./server.sh update
```

Then set `MaxCars = 100` in `ServerConfig.toml`, since traffic counts as the player's cars. Later updates: just `./server.sh update`.

Manual install, backups, rollback and switching from Mileage: **[docs/server-setup.md](docs/server-setup.md)**.

## Documentation

| Guide | Contents |
|---|---|
| [Server setup](docs/server-setup.md) | Install, `server.sh`, updates, rollback, saves, switching from Mileage |
| [In-game guide](docs/features.md) | Menu, welcome dialog, players, fuel, traffic, garage, rope and winch, straps, all jobs, phone, Bank and Garage app |
| [Settings & commands](docs/configuration.md) | Chat and console commands, every setting in `config.json` |

## Status and known limits

Career-Convoy is actively developed, with regular releases. Tested with **BeamNG.drive 0.40.5**, **BeamMP 4.23.1** and **BeamMP-Server 3.9.3** on Linux. Joining, career start, traffic, buying cars, shared time and garage computers were tested with real players.

Good to know:

- **West Coast USA** is the map it's made for. Others work, with smaller garage-computer zones.
- **A crashed car can look a bit different on each PC.** BeamMP only shares parts that break off.
- **Missions run per player.** Others don't see your mission props and cones.
- **Money lives in your own save.** The server only checks transfers.
- **A BeamNG or BeamMP update can break things** until Career-Convoy catches up. The log then says what's missing.

## Community

<div align="center">

Questions, ideas or looking for people to drive with? Come say hi.

<a href="https://discord.gg/29393BNWBt"><img src="https://img.shields.io/badge/Join%20our%20Discord-5865F2?style=for-the-badge&logo=discord&logoColor=white" alt="Join our Discord"></a>

New releases and sneak peeks are posted there too. Got an idea? Drop it in the suggestions channel and help shape what comes next.

</div>

## Help and bug reports

Questions and bugs are welcome on [Discord](https://discord.gg/29393BNWBt) (bugs channel) or in [GitHub issues](https://github.com/MrCurby/Career-Convoy/issues).

Bug already reported? Add to that post. One post per problem, please, with:

- Career-Convoy version (the server console shows it on start)
- Your BeamNG.drive and BeamMP versions
- Server owner or player?
- What exactly goes wrong
- Steps to make it happen again
- A workaround, if you found one
- The lines with `CareerConvoy` from your `beamng.log`. The game overwrites it on the next start, so copy it first.
- Screenshots or clips, if you can

Where to find `beamng.log`:

| System | File |
|---|---|
| Windows | `%LOCALAPPDATA%\BeamNG\BeamNG.drive\current\beamng.log` |
| Linux | `~/.local/share/BeamNG/BeamNG.drive/current/beamng.log` |

On Linux this prints the useful lines:

```bash
grep -i -E "careerConvoy|Instability|FATAL" ~/.local/share/BeamNG/BeamNG.drive/current/beamng.log | tail -50
```

Logs can contain your user name and folder paths. Check before you post.

## License

Career-Convoy is free to use on any BeamMP server, and you may change it for your own servers. Publishing a changed version needs our permission: ask on [Discord](https://discord.gg/29393BNWBt). We're happy to allow reworks and add-ons with real work in them. Details: [LICENSE](LICENSE).

## Credits

Career-Convoy is a community mod and is not affiliated with BeamNG GmbH or the BeamMP team.

The casino's jukebox plays music by Kevin MacLeod ([incompetech.com](https://incompetech.com)),
licensed under [Creative Commons: By Attribution 4.0](https://creativecommons.org/licenses/by/4.0/):
"Apero Hour", "Boogie Party", "Enter the Party", "Jazz Brunch", "Modern Jazz Samba" and
"Who Likes to Party".
