![VISE Street Scene](images/screenshot.png)

Free-roam street races for GTA VI, as a script for [VISE](https://github.com/letilav0/VISE).

Honk at a driver next to you and race them, follow a tip to a street race that's about to start somewhere in the city, call racers to you, or drop by a car meet and race one of the parked cars. Win to build your street rep, put money on races, and at the top a boss racer comes looking for you. Rivals follow the same route as you, and the races come with rubber banding, a starting line-up, and a chance the cops show up.

This is an unofficial fan mod for offline single player. It isn't affiliated with Rockstar Games, Take-Two, or the VISE project.

## Support the Development

Enjoying VISE Street Scene? Consider supporting development!

[![Support me on Ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/nullpointerit)

# VISE Street Scene

## Quick start

1. Install [VISE](https://github.com/letilav0/VISE/releases) 0.5.2 or newer.
2. Copy `street_scene.luau`, `street_scene_settings.luau` and the `street_race` folder into VISE's `scripts` folder, next to the game.
3. Start the game and get in a car.

VISE loads scripts on its own, and picks up changes while the game is running.

### Controls

| What | How |
|---|---|
| Challenge the car next to you | Hold the horn for 1 second |
| Cancel a race | Hold the horn again |
| Route to a race spot | Press the prompt that comes up with the race spot pop-up |
| Call for a race | Phone: Street Scene app, then Call for a Race |
| Race a car at a car meet | Stop next to a parked car in your own car, then press the prompt |
| Start a called race | Hold the horn once the racers are behind you |
| Settings, rep | Phone: Street Scene app |

## Races

### Honk races

Pull up next to a car with a driver and hold the horn. Not everyone wants to race: the chance is higher if their car is the same class as yours. A driver who says no won't be asked again.

- **With a waypoint set**, the race goes to your waypoint.
- **With no waypoint**, you choose who picks the finish:
  - **They pick:** the rival picks a finish on a road about 1 to 1.6 km away by road.
  - **I pick on the map:** open the map and set a waypoint. Close it without one and the race is off.

### Race spots

Every few minutes a chime and a pop-up say a street race is starting nearby, and a checkered flag marks the spot on your map. Press the prompt that comes up with it to get a route there (your own waypoint stays as it is). The route stays on until you get there. Race spots come more often at night (21:00 to 06:00).

Drive there and you'll find 1 to 3 rivals waiting. Pull up next to them and accept: the rival picks the finish line.

### Calling a race

Stop somewhere, open the **Street Scene** app on your phone and pick **Call for a Race**. 1 to 3 racers pull up right behind you with their engines running. Hold the horn to start, then choose the finish the same way as a honk race.

### During a race

- **Start:** the screen goes dark while everyone is moved to the line, side by side and facing the route, and traffic around the start is cleared. You're asked for a bet, then a 3-2-1 countdown.
- **The route:** at GO the route to the finish turns yellow, like a mission's.
- **Rivals:** they follow the same route and show on the map as red cars (the boss as a gold one). Rubber banding keeps the race close: a rival far ahead eases off, and one far behind pushes.
- **Finishing:** the panel on the left shows your position, distance and time. Finish first to win. You lose if every rival finishes before you, you get out of your car, it's wrecked, or you die.
- **Cops:** there's a chance the cops notice the race and you get a wanted level, which goes up to 2 stars if the race keeps going.
- **Afterwards:** the route is cleared, and the rivals drive off like normal traffic. The same goes for a race you skip or turn down: its cars drive off.

There are no street races during story missions.

## Car meets

Every now and then your phone pings about a car meet, and a purple meet icon shows where it is on the map. Meets are rare, about one every half hour or so.

Drive there, stop next to one of the parked cars in your own car and press the prompt to race it: it picks a finish, and the race works like any other, rep and bets included.

## Street rep

Winning earns rep, and losing costs a little. Your tier goes from Nobody to Known, Respected and Feared, and each tier brings quicker rivals and drivers who turn you down more often unless your car is in their class. At Feared, every few wins a boss racer waits at the next race spot: one fast supercar that never eases off, worth a lot of rep.

Your rep is kept in your story saves: each save has the rep you had when you made it.

## Bets

At the start line you're asked for a bet: no bet, or an amount your wallet can cover. Everyone puts it in and the winner takes it all, so you win your bet once for every rival you beat, or lose it. Boss races are double. A race you cancel costs nothing.

## Settings

Open the **Street Scene** app on your phone. The settings page is drawn in the look of the game's Settings screen; changes apply straight away and are saved.

| Setting | Options |
|---|---|
| Race Spots | Off, Rare, Normal, Often |
| Rivals (race spots and called races) | 1, Up to 2, Up to 3 |
| Drivers Accept | Rarely, Sometimes, Often, Always |
| Cops | Off, Low, Normal, High |
| Rubber Banding | On, Off |
| Sounds | Off, Quiet, Normal, Loud, Max |

## Requirements

- GTA VI 1.0.2.1, offline single player.
- VISE 0.5.2 or newer. Tested with 0.5.2, running through VODKA. On 0.5.0 it still works, with plain coloured dots on the map instead of the icons.

## Known limits

- **Empty cars:** race-spot and called rivals have no one in the driver's seat. A driver can be made, but won't sit in the car, so the car's autopilot drives it on its own.
- **Stock paint:** rival cars come in the game's own colours. Scripts can't repaint cars yet.
- **The map:** the settings can't open the map for you. When you pick the finish yourself, open it on your own.
- **The black screen:** parts of the HUD, like the minimap, can show over it.
- **Meet people just stand:** the game ignores idle animations (smoking, phone, leaning) on people a script makes, so they stand around in groups.
- **Lost rivals:** rivals are driven by the game's autopilot, so they're not perfect racers. A rival that takes a wrong turn or gets stuck is put back on track automatically, away from you when it can be.

## Files

| File | What it is |
|---|---|
| `street_scene.luau` | The mod |
| `street_scene_settings.luau` | The phone app and settings page (optional: without it, the defaults are used) |
| `street_race/icon.png` | The phone app's icon |
| `street_race/flag.png`, `rival.png`, `boss.png`, `meet.png` | The map icons for race spots, rivals, the boss and car meets |
| `street_race/sounds/` | The countdown, race spot and win / lose sounds |

## Licence

MIT. See `LICENSE`.

## Credits

- [VISE](https://github.com/letilav0/VISE) by letilav0 (MIT): the script loader, the Luau API, the UI kit and the game UI helpers this mod is built on.
- The list of race cars comes from VISE's built-in trainer (`vise-menu`).
- The sounds and map icons were made for this mod.
- The car meet locations come from [GTABase's interactive GTA 6 map](https://www.gtabase.com/gta-6/map/).
