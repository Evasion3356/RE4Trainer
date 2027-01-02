# Resident Evil 4 Remake Trainer ESP and Aimbot

A trainer for Resident Evil 4 (2023), running as a [REFramework](https://github.com/praydog/REFramework) script.

**Requires the [latest nightly build of REFramework](https://github.com/praydog/REFramework-nightly/releases)**, which is not included in the download. Only the latest nightly is supported.
Minimum: **nightly 01482 (v1.5.9.1+761)**, the build this trainer was developed on. Older nightlies and the stable release (1.5.9.1) are not supported. REFramework shows its version in the title bar of its window.

## Install

1. Install the latest [nightly build of REFramework](https://github.com/praydog/REFramework-nightly/releases) for RE4 (`dinput8.dll` in the game folder, next to `re4.exe`).
2. Extract the release zip into the game folder, so the script ends up at `reframework/autorun/re4_trainer.lua`, with the folder `re4_trainer` next to it. Arabic also needs the file in `reframework/fonts`.
3. Start the game, load a save, press **Insert**. The trainer has its own window next to REFramework's.

Closed the window? Open **Script Generated UI → RE4 Trainer** in REFramework and turn on "Show the trainer window".

## Pages

- **Player**: god mode, also for your partner, ignore hits, auto block (parries with the knife), auto dodge, damage taken, heal, max health, move and game speed.
- **Combat**: ammo, unlimited items, knives and armor, recoil, no sway while aiming, spread, focused shots, reload speed, rate of fire, crosshair (type, size and color, apart from the shots), one-hit kills, damage dealt, freeze enemies.
- **Weapons**: every upgrade of every weapon you carry, also the exclusive ones, up and down. For the gun in hand: clip size, critical chance, penetration, range, pellets and their spread.
- **ESP and aimbot**: also traps, medallions and hanging treasure (birdcages) in the ESP, silent aim (shots turn to the enemy, your view does not) and a triggerbot.
- **Teleport**: save, load, undo, and bring your partner to you.
- **Items**: add items, with their descriptions when you point at them, also treasures, gold and silver tokens, keychains and case designs (also all you miss at once), craft without materials, fill stacks, attache case size.
- **World**: open the typewriter (save, load, storage) anywhere.
- **Money and shop**: pesetas, spinels, free shopping, completion points, extra content.
- **Unlocks and ranking**: S+, clear time, number of saves, challenges.
- **Mercenaries**: time, combos, Mayhem, score.
- **Hotkeys** and **Status**.

Default hotkeys (numpad): 1 god mode, 2 no reload, 3 unlimited items, 4 one-hit kills, 5 unbreakable knives and armor, 6 heal,
7 save position, 8 load position, 9 ESP, 0 aimbot, `.` triggerbot, `+` silent aim, `-` freeze enemies, `*` undo teleport, `/` bring your partner here.

Settings are saved in `reframework/data/re4_trainer.json`.

## Languages

The translations have not been checked by native speakers, so corrections are welcome. All languages of the game: English, French, Italian, German, Spanish (Spain and Latin America), Brazilian Portuguese, Polish, Russian, Arabic, Japanese, Korean, Simplified Chinese (简体中文) and Traditional Chinese (繁體中文). The menu follows the game's text language; **Status → Language** picks another.
If you chose your own font in REFramework, it must have the characters of your language. Arabic uses a font from this download.

To add or correct a translation, see `reframework/autorun/re4_trainer/lang/`.

## Good to know

- **Back up your save.** Items, money, max health, case size, upgrades, points and challenges become permanent once the game saves.
- Completing all challenges cannot be undone and gives you their Steam achievements.
- The values of the gun in hand last until you close the game or reset them. Upgrades stay.
- Not every option has been tried in play. If something doesn't work, look at the **Status** page.
- One-hit kills can get bosses stuck when they skip a phase.
- Adding key items can break the story.
- Only teleport to an area the game has loaded, or you fall through the floor. Undo teleport brings you back.
- Saving with the typewriter from anywhere: loading such a save may not put you where you made it. Keep an older save too.
- God mode does not stop scripted deaths.
- The aimbot and triggerbot work while you aim a gun, unless you change that in the menu.
- The crosshair's rave mode flashes very fast. Leave it off if you are sensitive to flashing lights.
- Silent aim and the triggerbot together fire as soon as you aim with a visible enemy in the area.

## Credits

[REFramework](https://github.com/praydog/REFramework) by praydog. The Arabic font is a part of [DejaVu Sans](https://dejavu-fonts.github.io); its license is next to it. Some ideas come from Cheat Engine scripts by makotech222 and Cissa90.

## Development

```
pip install lupa capstone numpy
python tests/run_tests.py     # tests against a mock engine
python deploy.py              # copy the script into the game folder
python make_release.py        # build RE4Trainer.zip
```

See [AGENTS.md](AGENTS.md) for how it works and how to find things in the game's code.
