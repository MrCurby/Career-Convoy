# Server setup

For people who run a BeamMP server. Players install nothing: BeamMP sends them the mod when they join.

- [Requirements](#requirements)
- [Install with server.sh (recommended)](#install-with-serversh-recommended)
- [server.sh reference](#serversh-reference)
- [What an update does](#what-an-update-does)
- [Manual installation and updates](#manual-installation-and-updates)
- [Rolling back](#rolling-back)
- [Save games](#save-games)
- [Switching from Mileage](#switching-from-mileage)

## Requirements

- A **BeamMP server** (tested with BeamMP-Server 3.9.3 on Linux)
- Players on **BeamNG.drive 0.39 or newer** (tested with 0.40.5) and BeamMP (tested with 4.23.1)
- **West Coast USA** is best: the bigger garage-computer zones are made for it. Other maps work, with a smaller boost.
- For `server.sh`: `tmux`, `unzip` and `curl` (`sudo apt install tmux unzip curl`)

In `ServerConfig.toml`:

```toml
MaxCars = 100                              # traffic counts as cars of the player who spawned it
Map = "/levels/west_coast_usa/info.json"
```

`MaxCars` is per player, and all their traffic counts, the hidden reserve too. Career-Convoy keeps each player's traffic 10 below it, so there's room for their own cars. If your traffic doesn't fit, everyone gets less, and `Server.log` says how high `MaxCars` should be (`car limit: ...`).

## Install with server.sh (recommended)

`server.sh` is one script that starts, stops and updates your server. It runs the server in a `tmux` session named after the folder, so several servers don't get in each other's way.

Run this in your BeamMP server folder (the one with `BeamMP-Server` and `ServerConfig.toml`):

```bash
curl -fsSL -o server.sh https://raw.githubusercontent.com/MrCurby/Career-Convoy/main/tools/server.sh && chmod +x server.sh
```

```bash
echo 'REPO="MrCurby/Career-Convoy"' > server.conf
```

```bash
./server.sh update
```

`update` grabs the newest release, installs it and starts the server. The console should say:

```
[Career-Convoy] Version <version> loaded. Console: convoy help
```

On first start the mod creates its settings in `Resources/Server/CareerConvoy/config/config.json`.

> **Already running the server in your own screen or tmux session?** Stop it there once (Ctrl+C) and start it with `./server.sh start`. From then on the script handles it.
>
> Use tmux, not screen: BeamMP 3.9 ignores console input in a detached screen session.

## server.sh reference

| Command | What it does |
|---|---|
| `./server.sh start` | Start the server in the background, and say if there's a newer version |
| `./server.sh stop` | Stop it cleanly (killed if still running after 20 s) |
| `./server.sh restart` | Stop and start, with the same update hint |
| `./server.sh status` | Running or not, and which Career-Convoy version |
| `./server.sh console` | Live server console. Leave with **Ctrl+B, then D**. **Ctrl+C stops the server.** |
| `./server.sh logs [n]` | Last *n* lines of `Server.log` (default 100) |
| `./server.sh follow` | Follow `Server.log` live (Ctrl+C only stops following) |
| `./server.sh cmd "convoy time"` | Send one console command and show the answer |
| `./server.sh check` | Installed version and newest release |
| `./server.sh update` | Install the newest release, if it's not installed yet |
| `./server.sh update --force` | Same, even if it is |
| `./server.sh update file.zip` | Install a zip from the server folder |

**`server.conf`** sits next to `server.sh`:

```bash
REPO="MrCurby/Career-Convoy"   # where releases come from
GITHUB_TOKEN=""               # only needed for a private repository (token with read access)
BACKUPS_KEEP=5                # update backups to keep; 0 = keep all
CHECK_ON_START=1              # start/restart say when an update is out; 0 = off
```

On `start` and `restart` the script checks for a newer release and, if there is one, prints a line like `Update available: 0.17.0 (installed 0.16.2) – ./server.sh update`. It never installs anything by itself. No `REPO` or no answer from GitHub within a few seconds? It just starts.

Without a `REPO`, `update` installs the newest `CareerConvoy-*.zip` in the server folder, e.g. one you uploaded with `scp`.

## What an update does

`./server.sh update` goes step by step and stops at the first error, so nothing is half-installed:

1. Checks the newest release against the installed one. Same version? "Already up to date", done.
2. Downloads the zip and checks it.
3. Stops the server.
4. Backs up the mod **and your settings** to `careerconvoy-backup-<date>.tgz`.
5. Unpacks the release. Mod code and client mod are replaced, **your settings never**. `server.sh` is only replaced by a newer one, so going back to an older release keeps the newer script.
6. Cleans up old zips (keeps 3) and old backups (keeps `BACKUPS_KEEP`, 5 by default).
7. Starts the server and shows the Career-Convoy startup lines.

After an update:

- **Players** get the new client mod from BeamMP on their next join. Someone with an old cached version sees a dialog to restart BeamNG and reconnect.
- **Settings** in `config/config.json` stay. Values you never touched move to the new default, values you changed stay. The console lists what changed.
- **Everything players own stays:** save mapping (`profiles.json`), unpaid jobs (`payouts.json`, paid on next join), unfinished transfers (`transfers.json`), job levels (`progress.json`), licenses (`licenses.json`), unfinished purchases (`purchases.json`), loans (`loans.json`) and casino chips (`chips.json`), all in `config/`. Garage spaces live in each player's career save, like money and cars. Chips in a blackjack round that a restart cut off go back to the player.
- A **broken `config.json`** (a typo, say) is kept as `config.json.broken` instead of being overwritten.

## Manual installation and updates

A release is the file `CareerConvoy-<version>.zip` from the [releases page](https://github.com/MrCurby/Career-Convoy/releases). Inside:

```
server.sh                                   server control script
Resources/Client/CareerConvoy.zip           client mod (BeamMP sends it to the players)
Resources/Server/CareerConvoy/main.lua      server plugin
Resources/Server/CareerConvoy/lua/          its modules
README.md
```

Unpack the release zip in your server folder. Don't put it into `Resources/Client` as it is.

Your settings (`Resources/Server/CareerConvoy/config/`) aren't in the zip, so unpacking over an old install is always safe.

1. Upload the zip from your PC:
   ```bash
   scp CareerConvoy-<version>.zip <user>@<server>:<server-folder>/
   ```
2. Stop the server.
3. Optional, back up the current version and settings:
   ```bash
   cd <server-folder> && tar czf careerconvoy-backup-$(date +%F-%H%M).tgz Resources/Server/CareerConvoy Resources/Client/CareerConvoy.zip
   ```
4. Unpack:
   ```bash
   cd <server-folder> && unzip -o CareerConvoy-<version>.zip
   ```
5. Start the server and look for `[Career-Convoy] Version <version> loaded`. If the client mod changed, BeamMP also prints `File 'Resources/Client/CareerConvoy.zip' has been modified, rehashing`.

## Rolling back

Stop the server, then install the older release:

```bash
./server.sh update CareerConvoy-<old-version>.zip
```

or restore a backup from an update:

```bash
tar xzf careerconvoy-backup-<date>.tgz
```

Start the server. Players get the matching client mod on their next join.

## Save games

Every player has their **own career saves on their own PC** and chooses one on join (`client.chooseSave`, on by default). Each player also has a default save, named after their username on the server:

- **With a BeamMP account:** remembered on first join (`config/profiles.json`). Renaming the account keeps the save.
- **As a guest:** tied to the guest name. Guests see a notice when they join.
- **The same account twice at once** is refused, so two games never write into one save.
- `client.saveSuffix` is added to the name of the default save, e.g. `_myserver` for a separate one per server. Other saves don't get it.

What the server keeps (job levels, licenses, loans, chips, open payments) belongs to **one save of one player**: `<username>:<time the save was created>`. Renaming a save changes nothing. Data from before players could choose moves to the default save the next time it starts; back up `config/` before you update if you may want to go back.

Saves are in the player's BeamNG user folder under `settings/cloud/saves/<save>`.

## Switching from Mileage

Career-Convoy and Mileage must **never run on the same server at once**.

1. Check whether Mileage used a save suffix:
   ```bash
   grep -i save <server-folder>/Resources/Server/Mileage/config/config.json
   ```
2. Stop the server and **move** Mileage away (don't delete it, so you can go back):
   ```bash
   mkdir -p <server-folder>/mileage-backup && mv <server-folder>/Resources/Server/Mileage <server-folder>/Resources/Client/Mileage.zip <server-folder>/mileage-backup/
   ```
3. Install Career-Convoy as above and start the server.
4. If Mileage used a suffix (e.g. `_wcusa`), set the same one: `convoy set client.saveSuffix _wcusa`. Otherwise leave it empty. The Mileage saves then just keep working.
5. Every player should back up their save folder before the first join (`<BeamNG user folder>/current/settings/cloud/saves/<name>`).
6. Leftover Mileage apps show up as red "Unknown app" boxes in players' UI. Career-Convoy removes them on join (`client.cleanupMileageApps`), after backing up the layout files as `.careerconvoy-backup`.
