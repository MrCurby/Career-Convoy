# In-game guide

Everything you see and use in the game. All game texts are in English.

- [Joining](#joining)
- [The Career-Convoy menu](#the-career-convoy-menu)
- [Welcome dialog](#welcome-dialog)
- [Finding other players](#finding-other-players)
- [Shared fuel prices](#shared-fuel-prices)
- [Traffic](#traffic)
- [Everyone sees the same cars](#everyone-sees-the-same-cars)
- [Time of day](#time-of-day)
- [Garage](#garage)
- [Node grabber](#node-grabber)
- [Moving your vehicles by hand (rope and winch)](#moving-your-vehicles-by-hand-rope-and-winch)
- [Strapping a car down (straps)](#strapping-a-car-down-straps)
- [Towing jobs](#towing-jobs)
- [Taxi jobs](#taxi-jobs)
- [Cash transport jobs](#cash-transport-jobs)
- [Bus jobs](#bus-jobs)
- [Casino](#casino)
- [Speed limit sign](#speed-limit-sign)
- [Phone](#phone)
- [Bank app: money, sending money, loans](#bank-app-money-sending-money-loans)
- [Garage app: your cars, more spaces, more cars at dealers](#garage-app-your-cars-more-spaces-more-cars-at-dealers)

## Joining

Join and **choose your save**: any of your career saves on this map, or **New save** (*Open World*). The pencil renames one. The save you played last on this server is already picked. To change it later, join again. Guests always play the save of their guest name, and server owners can turn the choice off (`client.chooseSave`). Your friends' cars stay safe while it loads (without the mod, the game would delete them).

Important stuff (career loaded, start failed, wrong version, money sent to you) pops up as a message or dialog, not just in the chat. If the career isn't up after 60 seconds, the loading screen lets you go anyway and the server gets told. No getting stuck.

## The Career-Convoy menu

![Career-Convoy menu: Time, Traffic, Options and Players tabs](images/menu.png)

One window for everything you can change. **A change counts for everyone**, and everyone sees a short note on who changed what.

- It shows up by itself on your first join, on the right below the BeamMP player list.
- Open and close it with the **steering-wheel tab** at the right screen edge, or **F7**.
- Other key: *Options → Controls → BeamMP*, "Career-Convoy: show/hide menu".
- It remembers whether it was open and your last tab.
- Removed it by accident? UI app menu → *Add app* → **BeamMP** → **Career-Convoy Menu**.

### Time tab

- The time, day or night, and how long until it switches
- **−1 h / +1 h**, or jump to **Morning** (7:00), **Noon** (12:00), **Evening** (19:00) or **Night** (23:00)
- How long day and night last: − and + step through round values (1, 5, 10, 15 … 60 min, then bigger steps up to 10 h). It's sent once you stop clicking.
- **Clock**, the same for everyone:
  - **Run**: ticks at the day and night length above
  - **Pause**: stops at the current time; *Run* goes on from there
  - **Real time**: follows the real clock, summer and winter time included (time zone: `server.realtimeZone`, else the server's own). The other time buttons hide. *Run* or *Pause* carry on from the real time.

### Traffic tab

- **Driving** and **parked** cars **per player**, and the **server max** (∞ = no limit). Changes apply live.
- **AI style**: *Careful*, *Normal* or *Fast*
- Below: how many cars you get right now (the server max is shared by everyone). "rejoin for more" means you'd get more than you loaded at join.

### Options tab

- **Collision with other players' cars**, on or off. AI traffic and parked cars **always** collide.
- **Collision with players on foot**. Off by default, so nobody runs over a friend.
- **Synced traffic lights**, on or off
- **Player status on name tags**, on or off

### Players tab

See [Finding other players](#finding-other-players).

### Who may change settings

Everyone, unless the server says no: `convoy set server.allowPlayerSettings false` locks traffic and options, `convoy set server.allowPlayerTimeControl false` the time. The menu then only shows the values. To keep the server calm, fast clicks are bundled: one change every half second per player, the time once a second.

## Welcome dialog

![Welcome dialog](images/welcome.png)

A few seconds after your career loads, a card shows the main features.

- **Got it** closes it. It's back next time you join.
- **Don't show again** hides it on this PC (saved in `settings/careerConvoy/state.json` in your BeamNG user folder).
- The phone's **Settings** app has the same choice as **Show at start**.
- Click the **steering-wheel logo** in the menu to see it again.
- Server admins turn it off for everyone with `convoy set client.showWelcome false`.

Server messages (guest notice, wrong version, failed career start) use the same card.

## Finding other players

The **Players** tab lists everyone and what they're up to:

| Button | What it does |
|---|---|
| **Navigate** | A route to that player that follows them as they drive. **Stop** ends it, and so does a new route (a job, a gas station). |
| **Watch** | Your camera jumps to them. **Back to my car** brings you back. Your traffic stays around your own car. |
| **Go** | Teleports your vehicle to them. Only if the server allows it (`convoy set server.allowTeleport true`), since it skips driving and fuel. |

**Name tags** show `[Mission]`, `[On foot]` or `[Loading]`. Turn it off in the Options tab.

**Riding along** comes with BeamMP: get into a friend's car as passenger, `C` for the passenger camera.

## Shared fuel prices

A small shared economy, so fuel deliveries matter for everyone:

- **Same price for everyone at a station.** Normally each player rolls their own random price. Career-Convoy uses the map's base price.
- **Deliver gasoline or diesel to a station** (tanker delivery job) and **it gets cheaper there for everyone**: 5 % per 1,000 liters, up to 30 % (defaults).
- **The discount fades**, 1 percentage point every 5 minutes. A station only stays cheap if people keep delivering.
- The **price signs** by the road show the current price.
- Everyone gets a note like *"Ben delivered 2000 l of diesel to Apex – diesel there is now 10% cheaper"*.
- Discounts survive a server restart.
- Your insurance fuel discount still comes on top.

### Fuel app on the phone

<img src="images/phone-fuel.png" width="240" alt="Fuel app on the phone">

Phone (**F4**) → **Fuel**:

- Every station with its prices, in the map's unit (per gallon on West Coast USA, like the signs). The fuel you sort by is big (gasoline for **Nearest**), the other small (*Diesel $1.31/L*).
- **Sort** by gasoline, diesel (cheapest first, in green) or **Nearest**.
- A green *−10 %* means deliveries made it cheaper there.
- Distance, and **Go** for a route to the pumps. **Stop** ends it.
- Prices are what you pay at the pump, before your insurance discount.

## Traffic

- Traffic uses **simplified cars** (`simple_traffic`). A bit plainer, but much lighter to sync.
- **The AI drives more carefully** than in single player (police not included):
  - less *aggression* (`client.trafficAggression`): more distance, earlier braking
  - a lower *grip estimate* (`client.trafficGrip`): brakes earlier and softer at crossings and lights, slower in corners
  - a bigger *safety gap* (`client.trafficReactionGap`) and *sight range* (`client.trafficSightRange`): spots slow or standing cars earlier, handy while you maneuver a truck. It doesn't drive slower.
- The server has a **total limit** for traffic and splits it across all players. More players, no more lag.
- Other players' cars are never your traffic: your police won't chase them.
- Your traffic doesn't carry your name tag.

**Changing the amount live:** on join you load your traffic plus a small hidden **reserve** (4 cars by default). The menu shows or hides cars from that pool.

- **Less** works right away.
- **More** works right away up to what you loaded at join. Beyond that: next join ("rejoin for more").

Why? Spawning cars mid-game makes every PC build them at once, and that stutters.

## Everyone sees the same cars

In BeamMP each car belongs to one player: their PC drives it, everyone else sees a copy. Career-Convoy keeps the copies true:

- **Hidden and shown cars** (traffic swapping, cars hidden in the garage) match for everyone, so nobody hits a car only they can see.
- **Spawning:** your traffic keeps about 40 m away from other players, so it doesn't pop up on top of them or vanish next to them.
- **Trailers and dollies** stay coupled for everyone, even for late joiners.
- **Pausing:** a menu, the big map or a garage computer pauses your game. Other players' cars don't blow up anymore because of it.
- **Exploding cars** ("Instability detected", often with a bang): broken sync data that causes it is blocked. If one of your cars blows up anyway, BeamMP puts it back (in the career: in the garage), and a message names other players whose cars blew up at the same moment. The server log notes each one, to help find the cause.
- **Calmer sync:** standing parked cars send their position once a second, far-away traffic twice. Other games then let them stand instead of pushing them into place, which used to make them blow up.

## Time of day

One clock for everyone. By default a day is **50 real minutes** (6:00–20:00), a night **5 minutes** (20:00–6:00), re-synced every 30 seconds. With **Real time** on, it's the real clock (in the server's time zone). Time, weather, slow motion and traffic in the pause menu are display-only, so nobody changes the world just for themselves.

## Garage

- **Garage computers from across the room.** On West Coast USA the zone is about 14 × 12 m instead of 2 × 1.4 m right at the screen. Other maps get a smaller boost (`client.computerAccessRange`, 6 m).
- **No duplicate cars** when you change parts, tune or paint.
- Cars the career hides or shows (garage, dealer) are hidden or shown for everyone.
- Players on foot show up as a character for others.

## Node grabber

The career normally lets you grab and pull vehicles with the mouse only on foot. Here it also works from a vehicle and the free camera, e.g. to flip a car back onto its wheels or help a friend out of a ditch. The vehicle certification test still blocks it, so results stay fair.

Admins switch back with `convoy set client.allowNodeGrabber false`, right away.

**It's weak.** The game caps the grab force in the career (single player too), and no mod can change that. Good for nudging, not for throwing. For heavy stuff use the rope and winch.

## Moving your vehicles by hand (rope and winch)

A rope with a winch for vehicles that can't drive anymore: drag one out of a ditch, pull it onto a tow truck or tow it behind another car. It all runs in the **Tow** app on the phone, like a remote.

### Using the Tow app

<img src="images/phone-tow-attach.png" width="200" alt="Tow app: attach a rope"> <img src="images/phone-tow.png" width="200" alt="Tow app: remote control and winch">

1. **Attach:** phone (**F4**) → **Tow** → **Attach rope**. It goes where you look (a blue ball shows the spot), or pick one of **your vehicles** below.
2. **Place the anchor:** hold the arrows to move it, **Up** / **Down** for height, **Fine** for slow moves. The vehicle stays put, the rope just gets longer.
3. **Pull:** **Haul in** winds it up and pulls the vehicle to the anchor. **Pay out** gives slack, e.g. to lower a lifted end. **Stop** locks the length, like a tow rope.

With a rope on, it's all on one screen: the rope with its length and state up top, then **Winch** and **Anchor** with the remote. The rope sags when slack, goes orange and red under load, and marks run along it while the winch turns.

**Towing with another vehicle:** move the anchor close to any of your vehicles. A **ring** shows where it would hook on: **green** on a tow hitch, **white** elsewhere. Nearby tow hitches show as faint green rings. Tap **Hook on** (nothing hooks on by itself). Now the anchor moves with that vehicle: drive off to tow, or stand still and haul in like a tow truck. **Unhook** leaves the anchor where it is. Start gently, a hard jolt snaps the rope.

**Onto a tow truck:** hook onto the truck, haul the car up, tap **Stop**. Once the rope is 3 m or shorter, **Strap down** appears and straps the car to that truck. Afterwards the Straps app offers **Remove rope**.

The ring prefers a tow hitch, then a sturdy point. Mirrors, glass and thin panels are skipped, they'd just tear off.

**Pull strength:** 30, 60, 100 or 150 % of the vehicle's weight (60 % to start). Vehicle doesn't move? It's stuck or the parking brake is on: pick more.

**Flip upright:** only while it lies on its roof or side. Turns it onto its wheels right there, free, damage stays.

**To the road:** for a vehicle the rope can't free (wrapped around a lamp post, say). Puts it back on the last road it drove on, free, damage stays. It must stand still, and not during a police chase.

<img src="images/rope-towing.jpg" width="320" alt="A truck tows a car on the rope"> <img src="images/rope-hitch.jpg" width="320" alt="The anchor hooked onto a truck's tow hitch, the winch locked"> <img src="images/rope-winch-gauge.jpg" width="240" alt="The winch gauge above the anchor while the winch lifts a car">

### What you see

- **The rope** sags when slack and goes **yellow, orange**, then **red** near snapping. Ease off.
- **The ring above the anchor** shows how hard the winch works, up to **blinking red** at its limit: too heavy, stuck or lifting too much.
- **Marks on the rope** move as fast as it winds in. Standing still while you haul? The vehicle's stuck.

### Good to know

- It acts like a real rope: stiff, only pulls, snaps only on a hard jolt. The winch alone never breaks it.
- It comes off when the vehicle is reset or recovered, the part it's tied to tears off, or it snaps.
- Your own vehicles and your own traffic only (other players' cars run on their PCs). You can't rope the vehicle you sit in, but you can hook the anchor onto it.
- Admins can turn it off (`client.allowRopes`, together with straps), set winch speed (`client.winchSpeed`) and max strength (`client.winchStrength`). "To the road" has its own switch (`client.allowTowToRoad`).

## Strapping a car down (straps)

A car on a flatbed slides off in the first curve. The **Straps** app holds it down with ratchet straps, each from the car to the truck or trailer below, pulled tight as it goes on.

- **Strap down:** look at the car and tap. Four straps, one per corner, to the nearest sturdy point below. A corner with nothing in reach is skipped ("3 of 4 strapped").
- **Add strap:** one by hand. Look at the car (blue ball) and tap **Here**. Then move the strap's end to the truck with the same remote as the Tow anchor (the middle button puts it where you look). It stays within 3 m of the car. A ring shows where it hooks on; tap **Hook on**. **Cancel** takes it off.
- **Tighten:** pulls all straps tight, like a very weak winch. Use it when one hangs loose.
- **The list** shows each strap with a dot: green fine, yellow high, red near snapping, grey slack. Remove one, or **Remove all**.
- **Remove rope:** takes off a tow rope still on a strapped car.
- From the Tow app you can strap a hauled car right there, see [Onto a tow truck](#using-the-tow-app).

Straps are a **wide yellow band** with a **ratchet** (dark block, yellow lever) at the bottom. Like the rope, they go orange and red under load.

Good to know:

- Drive gently with a load. A strap snaps only on a hard jolt, but a crash can tear it.
- It comes off when the car or truck is reset or removed, the part it holds tears off, or it snaps.
- Your own vehicles only. Rope and straps work together, e.g. winch a car up, then strap it.
- Admins switch straps with the rope (`client.allowRopes`).

## Towing jobs

<img src="images/phone-jobs.png" width="240" alt="Jobs app: your job and the open jobs">

Cars break down by the road and need a tow to a repair shop. **One list for everyone**: first come, first served.

**License needed:** the **Towing License** ($5,000) from the **License Office** (marker on the map). Without it the jobs are grey, and **Route** at the top takes you to the office. The **Taxi License** ($5,000) is for [taxi jobs](#taxi-jobs), the **Cash Transport License** ($20,000) for [cash transport](#cash-transport-jobs), the **Bus License** ($10,000) for [bus jobs](#bus-jobs).

1. **Find a job:** phone (**F4**) → **Jobs** → **Towing** (**‹ Jobs** leads back). Each job shows the vehicle (car, SUV, pickup, van, bus or truck), what's broken, how far to drive there, the shop, the tow length, your pay and the XP. Sorted by level, see [Levels](#levels).
2. **Take it:** a route leads you there, a marker floats over the car up close. Others now see it as taken.
3. **Pick it up:** the car stands by the road with hazards on, in neutral with the parking brake on. What's wrong:
   - **Engine failure** or a **crash** (from level 3, sometimes on its roof; **Flip upright** helps): won't start, resetting doesn't help.
   - **Broken clutch or gearbox:** engine runs, car won't drive.
   - **Broken radiator:** leaks and steams, you see it from afar.
   - **Oil leak:** still drives, but not for long.
   - Also broken windshield or taillights, sometimes a flat tire.

   Release the brake and roll it, or tow it as it is: flatbed, trailer or rope (more strength if it won't follow). Close by, the route switches to the shop.
4. **Deliver it:** a glowing ring marks the drop-off. Leave the car in it for 3 seconds, nobody inside. You get paid and the car's gone. Crash or disconnect right then? The pay comes on your next join.

- **Pay:** $150 plus $120 per km, 25 % more with a flat tire, more for harder jobs and your level. The server can change it (`client.jobPay`).
- **Damage:** new damage on the way costs up to half the pay. Dragging it on the rope is allowed, but usually costs more than loading it.
- **On the phone:** the Jobs app shows your steps (*Pick up → Tow → Paid*), the distance and **Route**. Tow and Straps show it in a strip at the top.
- **Give up** (tap, then **Sure?** within 3 seconds) removes the car and frees the job. Leaving the server or 30 minutes without finishing frees it too.
- New jobs keep coming: 3 for beginners and 3 at each player's highest level. Only on normal roads, never right next to a player.

### Levels

Every job gives **XP**, and enough XP gets you the next **level** (up to 10). Each kind of job has its own level. A ring above the jobs fills up toward the next one.

- **Harder jobs** unlock at certain levels. Yours are on top; locked ones are at the bottom, one row per level (*Level 6 · 1 job*), tap to peek.

  | From level | Jobs |
  |---|---|
  | 1 | cars only, short tows, rarely a flat tire |
  | 3 | sometimes a pickup or van, longer tows, more flat tires, sometimes a crash (30 % more pay) |
  | 5 | often heavy vehicles, long tows, often a crash (70 % more pay) |
  | 8 | mostly heavy vehicles, the longest tows, often a flat tire, mostly bad crashes (120 % more pay) |

- **More pay:** +5 % per level above 1. Everyone sees their own pay.
- **XP:** harder jobs give more (40, 70, 110, 160). Damage costs XP like it costs pay. Jobs two or more kinds below your best give half, so easy ones are left for beginners.
- The game's own career XP grows too (BeamXP and the Commercial branch).
- Your level is kept by the server, per server and per save. A new save starts at level 1; the server owner can reset it (`convoy levels reset <name>`).

## Taxi jobs

People wait by the road for a ride to a place (garage, dealer, gas station) or, mostly, a street: *Near Belasco Auto*, *Street in town*, *Country road*. Most rides start or end in town. **One list for everyone**, like towing.

**License needed:** the **Taxi License** ($5,000) from the **License Office**.

1. **Find a ride:** phone (**F4**) → **Jobs** → **Taxi**. Each ride shows where to, how many people (*3 people*), how far to them, the ride length, your pay and the XP.
2. **Pick them up:** drive to the figures with the yellow marker, in any vehicle with a seat for each. Stop next to them for 2 seconds and they hop in the back (front seat only when the back is full). That's your taxi now. Not enough seats, no ride. (Old or modded vehicles without passenger seats carry them unseen.)
3. **Drive them:** a glowing ring marks the drop-off. Stop in it for 2 seconds, sitting in your taxi. You get paid, with *Smooth ride bonus* and the tip (*+$12*), or *Rough ride* if it cost pay and got no tip.

- **Pay:** $60 plus $80 per km, more for longer rides and your level. Groups pay 15 % more per extra passenger (5 people: 60 % more). The server can change it (`client.jobPay`). Less than a tow of the same length, but quicker, and smooth rides get tips.
- **Drive smoothly:** every jolt (hard braking, crash, hard landing) costs 5 %. They tell you in a speech bubble (*Ouch!*).
- **Mind the speed limit:** over 10 % too fast for 2 seconds and they complain (*Slow down!*), still free. Still too fast 5 seconds later costs 5 % (*Too fast! Less pay!*), then again every 10 seconds. The [speed limit sign](#speed-limit-sign) helps. Roads without a limit don't count.
- New damage costs too, a reset (**R**) half the pay. All in all, never more than half.
- **Stars:** 1 to 5. Jolts, speeding and damage cost stars. The Jobs app shows your stars and current pay (full pay struck through once it drops).
- **Tip:** 15 % for 5 stars, 5 % for 4. Below that, nothing.
- **VIPs** pay 50 % more and tip more (25 % / 10 %), but jolts and speeding cost double.
- **On duty:** switch it on in the taxi page and rides call you: the nearest one within 2 km that fits your seats (vehicles without countable seats: one person only). The phone pops up with who and where (*3 people to Belasco Auto*), **Accept** or **Decline**, ringing for 15 seconds. Only while you sit in your own vehicle, have the license and no job. After a skipped call the next waits 45 seconds (that ride won't call again), after a ride 20 seconds, and two missed calls in a row put you off duty. Every join starts off duty.
- Get out and the route leads back to your taxi. Taxi gone? The passenger waits at the pickup again.
- Giving up, the 30 minutes and new jobs work like towing.
- **Levels:** same rules as [towing](#levels), but only +3 % pay per level:

  | From level | Rides |
  |---|---|
  | 1 | short rides (about 0.6–2 km), sometimes two people |
  | 3 | longer rides, sometimes a VIP (15 % more pay), up to 3 people |
  | 5 | long rides, often a VIP (30 % more pay), up to 5 people |
  | 8 | the longest rides, every second one a VIP (50 % more pay), groups more often |

  Even at the top, most rides are for one or two.

## Cash transport jobs

Pick up cash at several stops (casino, jewelry store, gas stations, dealers) and bring it to the **vault**. Robbers might try to grab it. **One list for everyone.** West Coast USA only (the only map with a vault).

**License needed:** the **Cash Transport License** ($20,000) from the **License Office**.

1. **Find a run:** phone (**F4**) → **Jobs** → **Cash transport**. Each run shows its stops, pay and XP. **The vehicle you sit in when you take it is your van** (on foot: the next one of yours you get into). Keep it, don't store it.
2. **Load the cash:** the route leads stop by stop; a green marker and a ring show the spot. Park within 25 m, walk into the ring and press **F** (changeable under Options → Controls → BeamMP). Drag every bundle into the bag ($1,000 each, $20,000 per stop). **Later** closes the bag, what's in stays in.
3. **To the vault:** park, walk into the ring, press **F**, drag your bags in, one per stop.

- **Robbers:** with $40,000 or more on board, one or two SUVs may chase you (at most twice a run). Stand still for 10 seconds with one next to you (5 m) and they grab $10,000 from your last bag, again every 10 seconds. Keep moving! They give up when you're 300 m away for 20 seconds, or at the vault. Take it all and the run fails.
- **Pay:** by the run's level. Robbed cash costs 10 % of it, at most $5,000. Lose **all** of it: no pay and $5,000 off your account. Van gone with cash on board: that cash is lost and the run ends. Before the first bundle it's just given up, free. The message sums it up, e.g. *Job done: +$1,200 · Robbed*.
- **XP:** about 100 per run, less for robbed cash, none if all of it's gone.
- **Levels:** three of its own:

  | Level | From | Runs | Pay |
  |---|---|---|---|
  | 1 | 0 XP | 2–3 stops | $1,500–2,000 |
  | 2 | 1,000 XP | 3–4 stops | $2,000–3,000 |
  | 3 | 5,000 XP | 4–6 stops | $3,000–5,000 |

- Giving up, the 30 minutes and new jobs work like towing.

## Bus jobs

Drive the bus lines of the map from the first stop to the last. Every line can be driven at any time, but only by **one player at once**. On maps with bus lines: West Coast USA (six lines), East Coast USA, Italy, Jungle Rock Island and Utah.

**License needed:** the **Bus License** ($10,000) from the **License Office**.

1. **Pick a line:** phone (**F4**) → **Jobs** → **Bus** → **Line map**, or **Lines** while you sit in a bus. The map from above shows every line in its color, grey if it needs a higher level or someone drives it. The other drivers' buses move along on it. Click a line, on the map or in the list, for its stops with the timetable, length, pay and XP; **Other direction** turns it around. Drag the map, zoom with the mouse wheel. **Start line** makes it yours. No license yet? **Get license** sets the route to the License Office. From here on the [bus bar](#bus-bar) tells you what to do; you don't need the phone.
2. **Get your bus:** a loaner waits at the line's start; the route leads there. No car around? **Go to bus** in the bus bar (or on your job in the phone) takes you there on foot for a few dollars (free under 300 m). Your car stays where it is. Sitting in a bus of your own when you pick the line? Then you drive that one.
3. **Drive from stop to stop:** people wait at the next stop. Pull up along the blue line at the curb, up to its end (the bus bar says how far), and open the doors (key **O**). People get off at the rear door, then those who wait walk to the front door and get on. With the doors closed they stand still. Now and then someone needs a low step: **Kneel** (key **G**) lowers the bus. Raise it again before you go on. Those on board sit in the bus, for every player to see. They say so in a speech bubble when you drive badly, and so do those who wait when you're late. Once everyone is through, close the doors and go on to the next stop.
4. **Last stop:** everyone gets off and you get paid. The bus bar shows your pay, stars, stops and bonus.
5. **Drive back** in the bus bar starts the other direction of the line at once, with the same bus. **Finish** lets you out and the loaner goes; after a minute that happens by itself.

### Bus bar

The bar at the bottom leads you from picking a line until you're paid, also while you walk, and shows whenever you sit in a bus: your line, what to do now, how far it is, the stops and the people on board. *On time* comes with the time you have left for the next stop. What to press next is orange or pulses. Its buttons in the bus:

- **Doors** opens and closes the doors (like key **O**).
- **Kneel** lowers the bus (like key **G**). The bus needs air to come up again, and braking a lot uses it up. *Low air!*: keep the engine on, it fills the tank and the bus comes up.
- **Lines** opens the line map, no phone needed.

It's its own UI app (*Career-Convoy Bus Bar*), added once. Move or remove it in the UI editor; removed, it stays gone.

Good to know:

- **Pay:** $100 plus $80 per km plus $40 per stop, and +5 % per level. On West Coast USA about $580 (line 5) to $1,080 (line 1).
- **Seats:** up to 12 people sit in the loaner; the others on board are only counted. In a bus of your own they take the seats with a *Seat Occupant* (vehicle configuration).
- **Missed stops** cost their share of the pay. Drive past one and the route goes on to the next. The last stop is a must.
- **Drive gently:** hard landings, speeding, damage and a reset (**R**) cost pay and stars like on a [taxi ride](#taxi-jobs), at most half. Hard braking is free, and so is everything while the bus is empty.
- **Timetable:** it runs from leaving the first stop; the bus bar and the Jobs app show the time you have left. A little late is still on time: 30 seconds on the easiest lines (from level 1), 25 from level 3, 20 from level 5 and 15 from level 8.
- **Perfect stop:** stop like a real bus driver: parallel to the curb, 10 to 60 cm away from it, the nose at the end of the blue line (within 1 m), so the front door is where people wait. The line turns green and the bus bar says *Perfect spot*; then open the doors. People get on without it too, it just isn't perfect.
- **Bonus:** 5 % for 5 stars, 2.5 % for 4, up to 10 % for stops on time, up to 5 % for perfect stops, and 5 % with your own bus.
- **Levels:** same rules as [towing](#levels). The longer the line, the higher the level. West Coast USA:

  | From level | Lines |
  |---|---|
  | 1 | 5 and 6 |
  | 3 | 3 |
  | 5 | 4 |
  | 8 | 1 and 2 |

- Giving up works like towing. You have 60 minutes. Bus gone? The line is over.
- The loaner counts as one of your vehicles on the server.

## Casino

A casino on **West Coast USA** to play with friends: cards, roulette, slots and a jukebox.

**Getting in:** on foot, walk into the **column of light** at the casino's door and stand there a moment. The **Casino** pin on the big map, the sign with running lights and the billboard with blinking arrows show the way. The **ring** by the door inside takes you out again. Not while you have a job.

**Chips:** stand on the rug in front of the **cashier** to buy chips or cash them in. A chip costs $5. Chips stay yours until you cash them in, also after you leave. The server keeps them, so they're per server. You can't give chips to others.

**Games:** stand by a stool and the game opens.

- **Blackjack:** you alone against the dealer. Blackjack pays 3:2. Double, split, insurance and surrender as usual.
- **Roulette:** one table for everyone, 0 to 36. The first bet starts 20 seconds for everyone to bet, then the wheel spins.
- **Poker:** Texas Hold'em with friends and AI players, up to 9 at a table. Open a table (public or with a password, cash game or tournament, buy-in, blinds, how many AI) or join one. The casino keeps nothing; what you win from the AI is real.
- **Slots:** three reels, bets from 1 to 100 chips.
- **Jukebox:** the same music for everyone, quieter the farther you are. Add a song for 5 chips, or move one up.

Good to know:

- Each game shows a short guide the first time; **?** opens it again. The speaker button sets the sound for all games: loud, quiet or off. **✕** gets you up.
- While a game is open you can't walk or drive.
- At most 100,000 chips per round (blackjack, roulette) or buy-in (poker).
- The server restarts mid-round? Your bet comes back.

## Speed limit sign

A road sign at the bottom right shows the road's speed limit: round with a red ring in km/h, a US *SPEED LIMIT* sign in mph. The unit follows the game (metric or imperial), or what you pick in the phone's **Settings** (**Unit**: BeamNG, km/h or mph). It pulses red when you're over 10 % too fast, where taxi passengers start to complain.

- **Off** by default. Turn it on in **Settings**: **Taxi rides** or **Always**.
- Shows only while you drive on a road with a limit.
- Hides while the Career-Convoy menu is open.
- It's its own UI app (*Career-Convoy Speed Limit*), added once. Move or remove it in the UI editor; removed, it stays gone.

## Phone

<img src="images/phone.png" width="240" alt="The Career-Convoy phone">

**F4**, or the phone tab at the right screen edge (below the menu tab). It shows the server time, how many players are on and whether you're connected, plus how long until night (or day) with a bar.

Open a game menu (pause, map, garage …) and the phone goes away; there **F4** only puts it away.

Apps:

- **Jobs:** [towing](#towing-jobs), [taxi](#taxi-jobs), [cash transport](#cash-transport-jobs) and [bus](#bus-jobs).
- **Tow:** [rope and winch](#moving-your-vehicles-by-hand-rope-and-winch) as a remote.
- **Straps:** [strap a car down](#strapping-a-car-down-straps).
- **Fuel:** [gas prices](#fuel-app-on-the-phone).
- **Bank:** your money, sending money, loans, see [Bank app](#bank-app-money-sending-money-loans).
- **Garage:** your cars, call, store or repair them, more spaces and licenses, see [Garage app](#garage-app-your-cars-more-spaces-more-cars-at-dealers).
- **Apps:** remove apps you don't use, or put them back. Removing Jobs puts you off duty.
- **Settings:** wallpaper, icon look (BeamNG orange, colorful, dark or glass), the [speed limit sign](#speed-limit-sign) and its unit, and the [welcome dialog](#welcome-dialog).

<img src="images/phone-settings.png" width="240" alt="Settings app: wallpaper and app icons">

- The bar at the bottom goes home, or puts the phone away.
- Opening the phone folds up the menu, and the other way round.
- Other key: *Options → Controls → BeamMP*, "Career-Convoy: phone".
- Admins turn it off with `convoy set client.phone false`.

## Bank app: money, sending money, loans

The **Bank** app shows your money and what it went on, by day: jobs, payments, fuel, repairs, cars, loans. It's the career's own history from your save, so older stuff shows too.

### Sending money

Tap **Send**, pick a player, type the amount (or tap +$100, +$1,000, +$10,000) and **Send**. Or in the chat:

```
/pay <name> <amount>
```

Part of the name is enough, spaces are fine. Their phone rings for 30 seconds: *Accept* takes it, *Decline* or no answer cancels. You both need to be on the server, phone on, no game menu open. Not enough money? It doesn't ring.

After *Accept* the money moves from your save to theirs. Someone drops right then? Nothing gets lost: it goes through or comes back once that player is back. Limits: `server.paymentMax`, `server.paymentCooldownSeconds`.

### Loans

Tap **Loan**, pick an amount and how many hours to pay it back (5, 10 or 20), then **Take loan**. The money's there at once.

- **Amounts:** $5,000, $10,000, $25,000, $50,000. Start with $5,000; paying one back unlocks the next. One loan at a time.
- **Cost:** 15 % on top (`server.loanFeePercent`). Borrow $10,000, pay back $11,500.
- **Rates:** one per hour you play on the server, offline time doesn't count. It's always taken, even below $0. The app shows what's left and when the next rate is due.
- **Pay off** the rest at once, if you have it.
- Admins can stop new loans with `convoy set server.loans false`; running loans still get paid back.

More chat commands: `/players` (who's here, who's loading) and `/convoyhelp` or `/help`.

## Garage app: your cars, more spaces, more cars at dealers

Two tabs: **Cars** (tap one for Find, Call, Store, Repair) and **Shop** (spaces and licenses).

- **Garage spaces:** how many cars you may own, how many you have, how many are free and how many you bought (*20 + 5 bought*). The career has room for 20; the bar goes amber when full. *Bought spaces not active.* means the game isn't counting your bought ones right now (your save still has them). Dealers count all your spaces; the garage computer's list still says 20.
- **More spaces:** 5 at a time, as often as you like. The first 5 cost $10,000, each next 5 cost $10,000 more, up to $50,000, then $50,000 each (server owners can change that). Saved in your career like money and cars, paid exactly once. In single player you're back to 20 (your cars stay).
- **Dealer License** ($25,000): every dealer and private seller offers **five times the cars**. Buy it here or at the **License Office**. The server keeps it, paid exactly once. The extra cars trickle in over the next minutes, like the game's own market does.
- **Import License** ($75,000, needs the Dealer License): adds the **Import Dealer** to the market, with vehicles no dealer on the map has: **taxis**, **buses** (city and school buses; buses from mods too), **rollback tow trucks**, **work vehicles** (armored cash truck, box trucks, a work van) and **cars and trucks from Europe and Japan**. Bought from afar, delivered to your garage, $2,500 import fee each. Buy it here or at the License Office.
- **Your cars:** the one you drive first, then the nearest, with a photo (or an icon). Each says where it is: *You drive it*, *Parked* with distance, *On its way* after buying, *At the shop*, or *Stored*. *Needs repair* marks damage, *Loaned* a borrowed car. **Find** sets a route to a parked car.
- **Call** brings a parked or stored car to you: $100 plus $3 per km (server owners can change both; stored cars come from the garage nearest to you), 30 seconds plus 10 per km, at most 3 minutes. The button shows the price. A ring fills while it's on its way, then it waits by the road near you with a route to it. You pay when it arrives; **Cancel** is free. One at a time. Not while it needs repair, during a police chase, mission or test drive, or when you already have as many cars out as the server allows. On a job you can call one until it really begins (the passengers are in, you reached the broken-down car, the first cash is loaded, you sit in the bus). Damage stays.
- **Store** sends a parked car back to the garage, free, damage and all. Not the car you drive or a loaned one, and not during a police chase, mission, test drive or job.
- **Repair** sends a damaged parked or stored car to the shop, same choices and prices as the garage computer: **Insurance** (the deductible, in your policy's repair time or right away for more; counts as a claim) or **Private** (the damage plus $50 for 10 minutes, $150 for 5, $350 for 2, $500 at once). Then it waits in the garage. Not the car you drive (get out first) or a loaned one, and not during a police chase, mission, test drive or job.
