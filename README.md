# VISE Street Scene

![VISE Street Scene](images/screenshot.png)

Free-roam street races for GTA VI, as a script for [VISE](https://github.com/letilav0/VISE).

Honk at a driver next to you and race them, follow a tip to a street race that's about to start somewhere in the city, or call racers to you. Rivals follow the same GPS route as you, and the races come with rubber banding, a starting line-up, and a chance the cops show up.

This is an unofficial fan mod for offline single player. It isn't affiliated with Rockstar Games, Take-Two, or the VISE project.

## Quick start

1. Install [VISE](https://github.com/letilav0/VISE/releases) (0.4.0 or newer).
2. Copy `street_scene.luau` and `street_scene_settings.luau` into VISE's `scripts` folder, next to the game.
3. Start the game and get in a car.

VISE loads scripts on its own, and picks up changes while the game is running.

### Controls

| What | How |
|---|---|
| Challenge the car next to you | Hold the horn for 1 second |
| Cancel a race | Hold the horn again |
| Call for a race | Home (keyboard), then Call for a Race |
| Start a called race | Hold the horn once the racers are behind you |
| Settings | Home (keyboard) |

## Races

### Honk races

Pull up next to a car with a driver and hold the horn. Not everyone wants to race: the chance is higher if their car is the same class as yours. A driver who says no won't be asked again.

- **With a waypoint set**, the race goes to your waypoint.
- **With no waypoint**, you choose who picks the finish:
  - **They pick:** the rival picks a finish on a road 1 to 1.6 km away.
  - **I pick on the map:** open the map and set a waypoint. Close it without one and the race is off.

### Race spots

Every few minutes a pop-up says a street race is starting nearby, and a dot marks the spot on your map. Race spots come more often at night (21:00 to 06:00).

Drive there and you'll find 1 to 3 rivals waiting. Pull up next to them and accept: the rival picks the finish line.

### Calling a race

Stop somewhere, press **Home** and pick **Call for a Race**. 1 to 3 racers pull up right behind you with their engines running. Hold the horn to start, then choose the finish the same way as a honk race.

### During a race

- **Start:** the screen goes dark while everyone is moved to the line, side by side and facing the route, and traffic around the start is cleared. Then a 3-2-1 countdown.
- **Rivals:** they follow your GPS route and show as red dots on the minimap. Rubber banding keeps the race close: a rival far ahead eases off, and one far behind pushes.
- **Finishing:** the panel on the left shows your position, distance and time. Finish first to win. You lose if every rival finishes before you, you get out of your car, it's wrecked, or you die.
- **Cops:** there's a chance the cops notice the race and you get a wanted level, which goes up to 2 stars if the race keeps going.
- **Afterwards:** the finish waypoint is cleared, and the rivals drive off like normal traffic.

## Settings

Press **Home** to open the settings, drawn in the look of the game's Settings screen. Changes apply straight away and are saved.

| Setting | Options |
|---|---|
| Race Spots | Off, Rare, Normal, Often |
| Rivals (race spots and called races) | 1, Up to 2, Up to 3 |
| Drivers Accept | Rarely, Sometimes, Often, Always |
| Cops | Off, Low, Normal, High |
| Rubber Banding | On, Off |

## Requirements

- GTA VI 1.0.2.1, offline single player.
- VISE 0.4.0 or newer. Tested with 0.4.0, running through VODKA.

## Known limits

- **Empty cars:** race-spot and called rivals have no one in the driver's seat. Getting a driver to sit in a spawned car didn't work reliably, so the car's autopilot drives it on its own.
- **Blue spot dot:** the race-spot dot is the game's waypoint-style marker and can't be recoloured yet.
- **The map:** the settings can't open the map for you. When you pick the finish yourself, open it on your own.
- **The black screen:** parts of the HUD, like the minimap, can show over it.
- **Lost rivals:** rivals are driven by the game's autopilot, so they're not perfect racers. A rival that takes a wrong turn or gets stuck is put back on track automatically, out of your sight when it can be.
- **Keyboard only:** the settings, and calling a race, are on a keyboard key (Home). Every controller button is already taken by the game.

## Files

| File | What it is |
|---|---|
| `street_scene.luau` | The mod |
| `street_scene_settings.luau` | The settings screen (optional: without it, the defaults are used) |

## Licence

MIT. See `LICENSE`.

## Credits

- [VISE](https://github.com/letilav0/VISE) by letilav0 (MIT): the script loader, the Luau API, the UI kit and the game UI helpers this mod is built on.
- The list of race cars comes from VISE's built-in trainer (`vise-menu`).
