# RE4Trainer

One REFramework Lua script, `reframework/autorun/re4_trainer.lua`, for the 2023 remake of RE4 (`re4.exe`, type database
version 71). Made from RE7Trainer: the menu toolkit, aimbot math and most rules come from there.
**Nothing has been tried in the game yet** (2026-12-31). Everything below comes from the type dump and from disassembly.
Write down here what the user confirms in play, with the date.

## Commands

    python tools/re4sdk.py dump <re4.exe> build/sdk.txt       # all types, once per game update
    python tools/show.py chainsaw.HitPoint                    # print types from the dump (-s: without plain accessors)
    python tools/re4sdk.py dis|calls <re4.exe> Type::method   # disassemble, list callers
    python tests/run_tests.py --sdk build/sdk.txt --exe <re4.exe>
    python deploy.py                                          # then Reset Scripts in REFramework

## Rules

- UI and hotkeys run on the render thread. They change `cfg` or `queue()` work. Everything that calls the game runs
  from `UpdateBehavior`. The UI draws from the `view` snapshot.
- A post hook must return a value: nil makes the game see 0. State from pre to post goes in `thread.get_hook_storage()`.
- `obj:call()` and `get_field()` with a wrong name are silently nil. The `--sdk` check finds those.
- Never call a method with a `ref` parameter: it corrupts the engine. Hooking one is fine; `find_method` finds it by its types.
- Do not hook methods that share their code or were compiled into their callers. The `--exe` check finds both. Without known
  callers: `Gun.onFire`, `CsInventoryController.changeSize`, `WeaponItem.forceSetAmmoCount`, `HitPoint.dead`, `Command.isTrigger`.
- An error with "(...)" comes from the engine. Do not repeat the call.
- Anything changed in the engine is put back in `on_script_reset`.
- imgui colour slots below 33 only. Close everything through `ui.scope`.
- Lua allows 200 locals in the script. Put new things in tables, such as `crosshair` and `silent`.

## Translations

- Texts are English in the script and looked up by that English text in `re4_trainer/lang/<code>.lua`. The `ui.*` widgets do it themselves. Texts with values in them
  need `tr("Clip: %d / %d", a, b)`: translate whole sentences, never pieces joined with `..`. A plain imgui widget needs `lang.label(...)`.
- After adding or changing a text, change it in every language file. The tests list missing and outdated ones, wrong placeholders and characters without a glyph;
  `--unseen` lists translations the tests never show, so check by hand that those go through a lookup.
- Use the game's own words. They are in its `.msg` files, and differ between Simplified and Traditional (Ashley 阿什莉 / 艾殊莉, attache case 手提箱 / 公事包).
- The font in REFramework nightlies has Latin, Cyrillic, Japanese, Korean and Chinese, but not Thai or Arabic (read from the font, 2027-01-01).
- Arabic: `reframework/fonts/re4_trainer_arabic.ttf` is DejaVu Sans cut down to Latin and the Arabic presentation forms. `lang.visual` joins the letters and puts a line in
  drawing order. Keep plain text everywhere and convert only where it is drawn or measured: use `ui.text`, `ui.line`, `ui.paint` and `ui.size`, not imgui's own; a plain imgui
  widget needs `lang.label` or `lang.visual`. Convert after wrapping, never before.
- Other languages are longer than English. Labels in front of widgets are `ui.field` (the column grows), buttons `ui.button` and `ui.buttons` (they wrap to more lines), and
  `ui.fit` shrinks what is still too wide. Checked outside the game by drawing all pages with the real fonts, 780 and 600 wide (2027-01-01).
- The tester who plays in Chinese reports that everything works (2027-01-01) without updating REFramework (v1.5.9.1+474, commit ff25fe44: not an official nightly but kingboxnt's Chinese version, 3 commits on top of praydog's source of 2026-05-23), with their own change to test build 1: it
  opens the translation with `loadfile` and the path of the script instead of `require`. Ours loads all translations at the start instead, which they have not tried. Supported is still only the latest nightly.
- Confirmed in play by the user (2027-01-01): the languages look right in the menu, with no boxes or missing characters. They cannot read them, so the wording is unchecked:
  no speaker has reviewed any translation. The sorted item categories are confirmed in English (2027-01-01, after a full
  restart of the game; the user still saw the old order around a Reset Scripts, cause not known).
- Call `require` only while the script starts, never from a callback: REFramework before its fix of 2026-10-10 (#1863) finds files in `autorun` only then. Setting
  `package.path` does not help, as REFramework's own `require` (`FS.cpp`) resets it before every call. So all translations are loaded at the start; the tests imitate the old rule.
- A new language: a file, an entry in `lang.LIST` and its `via.Language` number in `lang.OF_GAME`, and its code in `tests/run_tests.py`.
- The user saw the menu in Chinese in the game (2027-01-01), and does not read Chinese, so the wording is unchecked. They did not say whether it followed the game's
  language (`GUISystem.get_MessageLanguage`) or was picked under Status, nor whether item and enemy names changed: those stay unconfirmed.

## How the game works

- Game code is `chainsaw.*`, with `share.*` below it. Offsets in the dump start at the class's own fields. In a disassembly,
  add 0x50 for behaviors, 0x10 for plain objects. Arguments there: rcx context, rdx this, then the parameters.
- Characters: `CharacterManager` has contexts for the player, the partner and all enemies. A context gives the `HitPoint`, position,
  and two game objects: the head (logic) and the body (what stands in the world). `setTransform(vec3, Quaternion)` is what the game's warps end in.
  Contexts can exist without a body.
- Damage: `HitManager.updateDamage` stops at `HitController.get_Invincible`, then `calcInfo` fills `DamageInfo.Damage`, `checkKill` decides
  about death from it, and `HitPoint.addDamage` takes it. So hits are changed after `calcInfo`. Fire and the like only use `addDamage`.
- Enemies that bleed but do not die: `HitPoint.addDamage` leaves 1 health while `NoDeath` is set, and resets to full with `Immortal`. Enemies get `NoDeath` from
  `CharacterBodyUpdater.requestNoDeath` in some animations (grabs, doors, jumps, terrain and role actions) until `cancelNoDeath`. Read in the code on 2027-01-01 after
  the user saw it with the aimbot; not measured in the game. One-hit kills do not get past it either.
  Ganados that are to get a parasite (`parasiteState` 1, Wait) have `NoDeath` all their life, and the deadly hit brings the parasite out (`parasiteDamageCheck`). 1.1.1 skipped ordinary enemies with `NoDeath`, so the
  aimbot ignored those for good (user, 2027-01-01; measured: 648 health, `NoDeath`, `parasiteState` 1, attacking). So `silent.can_hurt` skips for `NoDeath` only at 1 health, and never in that state. Confirmed by the user on 2027-01-01: the aimbot takes them again.
  Ordinary enemies with `Immortal` are skipped; Regenerador and Iron Maiden for neither.
  `HitPoint.Invincible` (`requestInvinsible`: grabs, ladders, elevators) makes `updateDamage` drop the hit, `NoDamage` makes `addDamage` do nothing: skipped for every kind.
  With only `NoDeath` checked, the user still saw the aimbot on one that took 13 shots (2027-01-01). Measured after that on a Chainsaw Ganado:
  663 damage, then 16 bullets with 0 for 1.7 s, then 663 again, and none of the four flags set.
- Fake deaths: a Ganado that is to get up again gets full health from the deadly hit (`Ch1c0HeadUpdaterCommon.executeRevival`), and while `CurrentRevivalState` is 2 (`RevivalFakeDead`),
  `onHitDamageCheck` sets the damage of every hit to 0, after `calcInfo`. Measured on 2027-01-01: 513 health, hit for 567, then 1080 of 1080 through four more hits, then normal again; no flag
  of `HitPoint` set and `MotionDamageRate` 1. The state itself was not recorded then.
  Recorded later that day, 10 shots at Ganados with aimbot and triggerbot: 6 did damage; 2 would have killed but set off the fake death (680 on 540 health, which stayed 540; `CurrentRevivalState` 0 before, 3 later), which cannot
  be known beforehand, and in the 3 s after the first of them no shot was fired; 1 hit the weapon the Ganado held (`wp5801`); 1 went into scenery 2.4 m in front of it. `silent.unhurt` goes by it. With parasites A and B, `Invincible` is set instead (`parasiteCheck`).
- All enemy classes were searched for this on 2027-01-01 (writes of 0 to `DamageInfo.Damage`, of full health to `HitPoint`, of its flags). Read in the code, not seen in play. Skipped by `silent.unhurt`:
  Mendez before his fight (`Ch1b5z1`, always 0), Krauser leaving, mutated Krauser in two actions; by `silent.spared`, for every kind: `EnemySpawnParam.isConditionEnableNoDamageCtrlFlag` (story).
  Left out: Armadura posing as a suit (`RoleMode`, 0 damage in some cases; its parasite also comes at low health, with health set to 1), Regenerador (`FakeDead`, `Transforming` refills health; never skipped), and
  0 by what was hit or used: iron parts (Ganado, Garrador), Verdugo, El Gigante, `Ch4d7z0`. The Chainsaw Ganado (`Ch1d1z1`) has no such code of its own, so its 0 comes from `onCalculateDamage`.
- Damage by animation: `EnemyBodyHitDriver.onCalculateDamage` multiplies by `EnemyBodyUpdater.MotionDamageRate`, which animations (`EnemyDamageRateTrack`) set every frame with `setRate`,
  0 for no damage, and which is reset to 1 in between. So `silent.no_damage` goes by what `setRate` set in the last 0.15 s. Not confirmed yet that this was the 0 measured.
- Blocking and dodging ("Auto block" and "Auto dodge": "tested and working", user, 2027-01-02, without naming attacks; the rest is read from the code): while an attack is near, `PlayerHeadActionSign.onHitActionSign(ActionSignHitInfo)` runs every frame. After its checks
  (angle, state) it goes by `ButtonType` to `ParryInfo` (0, knife) or `AvoidInfo` (1, evade) with `addTarget`, which sets `RequestEnable`. A press is `requestReserveParry/Avoid` (refuses without a knife, in some
  actions, and for `IgnoreParryTimer` after a press); `updateParryRequest/AvoidRequest` turns it into `Accepting` for `_ParryAcceptTime`. An `addTarget` with `ActTiming` while accepting sets `RequestAction`, the parry or dodge.
  `JustTiming` (perfect) is kept from attacks seen before the press. So "Auto block" and "Auto dodge" press at `ActTiming` and give the same attack to `addTarget` again. When `ActTiming` starts for dodges was not measured.
- Ammo: `WeaponItem.get_IsBulletFull` is the game's flag for unlimited ammo. `CsInventory.reload` has a `noCost` parameter,
  and so has `enableReloadItem`, which is asked first and otherwise wants ammo in the case.
- Ammo counter: `RemainingBulletSlotGui.setAmmoColorPanel(cur, max, infiniteAll, infiniteAmmo, id)` and, in the quick slots, `AmmoGui.draw` pick the play state; `infiniteAmmo`
  puts INFINITE_ before it, for the reserve only. Read from the code (2027-01-01), not yet seen in play.
- `generateItem` makes guns with the rounds you pass, and 0 is empty: the merchant passes the clip size, bonus weapons get `setAmmoCount(get_CurrentAmmoMax())`.
- Guns added come loaded: confirmed in play (2027-01-01).
- Rocket launcher, single use (confirmed in play, 2027-01-01): added empty, with "Reloading is free" Leon reloads it, and after that discards it. `PlayerEquipment.useWeapon` removes
  category 9 when it has no rounds left, except the infinite one. The user does not want an option for it, as the game has an infinite one.
- Body armor is item 124001600, type Unique (14). `ItemType` 8 (Durability) is never returned. `UniqueInventory.addItem` does nothing when one is there already.
- Items: weapons go through `CsInventory.use(EquipType, ...)`, which calls `Item.setItemCount` (thrown) or `setDurability` (knives) and then reads
  the value again to see if the item is gone. Healing is `use(InventorySlotType, ...)`. Crafting takes materials with `reduce(Guid, int)`, which selling uses
  too, so it is only skipped inside `craft`. Armor: `UniqueInventory.useDurability`.
- Case items: `getItems`, `getItemList`, `getItem` and `getEquipWeaponItem` all give copies (`Item.getCopy`) that die soon after. Changing one does nothing, and using one
  a few frames later raises "caught (...) exception" (seen in play, 2027-01-01). The real items are in `CsInventory._InventoryItems`; see `stored` in the script.
- Adding items: `ChainsawGuiUtil.generateItem(id, count, -1, -1, 0, false)`, as `ShootingGallery2Controller.addItem`, then `addAppropriateInventory`, which picks the
  case, treasures, keys or unique items. `ItemIDDefine.getItemType` gives the kind. Items without a name are unused.
  Tokens are key items and keychains (`isCharm`) unique items there; the menu lists them apart. Both stack.
- Case size: `changeSize(size, true)` only grows. With false it also shrinks, and then `onChangedInventorySize` removes what does not fit. XXL is the largest.
- Spread: `BulletShell.updateMove` asks `WeaponCustomManager.getRandomRadius_Normal/_Fit` and uses the bullet's own value when that gives 0 or less. The radius
  is random x (normal + (fit - normal) x focus / 100). The other getters there (critical rate, penetration) work the same.
- Focus: `Gun._CurrentReticleFitPoint`, 0 to 100, and `_IsReticleFitting`. Raised by holding still, lowered by moving and firing. Copied to a bullet in
  `BulletShellGenerator.requestFire` and `getGenerateInfo`. The crosshair has its own copy: `ReticleGuiBehavior.CurrConcentrateRatio`.
  `Gun.updateReticleFitPoin` works it out every frame. Measured in the game with the Handcannon on 2027-01-01: 0 to 100 in 1 second of aiming. Setting 100 after that method
  gives 100 from the first frame, and the crosshair opens closed.
- Shotguns: `ShotgunShellGeneratorUserData._AroundShellSetting` has the number of pellets and their angles, shared by all guns of a kind.
- Recoil: `PlayerEquipment.execFire` calls `PlayerCameraController.requestRecoil` (turns the view) and `CameraShakeController.request` (shakes it). Events and bosses use
  the second too, so it is only skipped inside `execFire`. Without a value from the getters it takes one from a catalog, so changing those does not help.
- Sway while aiming has three sources. Measured in the game on 2027-01-01 with the Handcannon, over several seconds:
  the view turns 1.1 degrees by `PlayerCameraController.updateHandShake`; the body moves 5 cm, and the camera 3 cm with it, by an additive clip `cha0_wp4000H_0163_hold_breath_loop_add`
  in layer 5 of the body (blend rate 0: both under 0.01 cm). At 0, `get_HighestWeightMotionNode` gives nil, so a muted layer is known by its motion id and bank. `PlayerBehaviorTreeAction_MFSM_HoldShake` and `_ScopeDangerHoldShake` blend another layer by `getHandShakeRate`; that
  was never called with the Handcannon or the Killer7, so that hook is untested. With "No sway" on, the Killer7 went from 7.3 to 0.01 cm (head) and 1.0 to 0 degrees.
- Rate of fire: after a shot, the next waits until the animation is at a base frame x `get_RapidSpeed`. So lower is faster, and below 1 counts as 1. The option speeds
  up the animation layer instead, as the game does for `get_PumpActionRapidSpeed`. The layer number is `arg.get_HandleID`.
- Upgrades: levels are in `WeaponItem.get_CustomLevelInWeapon` (three lists), the highest from `WeaponCustomManager.getMaxCustomLevel`. The merchant gives a list of
  `CustomApplyInfo`s to `CsInventory.custom`, which does all the rest; `CsInventoryController.customize` is the same. Exclusive ones go in a
  call of their own, followed by `setLimitBreakCustomPattern` (how it was paid for; 1 is money), as at the merchant.
  `sdk.create_instance` gives nil for that list (seen in play, 2027-01-01), so `upgrades.new_list` lets the shop make one from its `CustomParamHolder` and overwrites the
  entries. `holder:getParams` gives copies, and `generateCustomApplyInfos` gives nothing when one entry is invalid, so those are removed first. That version did nothing in play on
  2026-12-31. Run in the game through `tools/ingame.py` on 2027-01-01 with the SG-09 R:
  one level up and down, all to the highest, and back to stock all gave the right levels; so did filling and adding to the clip. Not yet seen by the user, nor saved and loaded.
- Results: `GameStatsManager.createCampaignClearStatsCurrent` makes the record at the end of the game. Rank 6 is S+. The time is in microseconds. Challenges about the clear
  time get theirs separately.
- Challenges: `GameRecordManager.unlockRecord` ignores those of the other campaign and gives Steam achievements. `GameRecordDataList` also has entries that are no challenges
  (0, 67, 93, 104-110; 200 and from 250 for Separate Ways), for which `ignoreRecordID` / `ignoreRecordIDCp1011` is true. Unlocking those showed 9 blank challenges and gave 80 CP
  (user, 2027-01-01). `GameRecordData.setUnlock(false)` takes one back.
- Shots: the gun's `ShellGenerator` gets position and rotation in `requestGenerate`, for bullets followed by `requestFire`; both pass them by address. Silent aim gives a
  changed copy. Turning it twice does no harm. `silent.turn` finds out by itself whether shots fly along Z or against it.
- Camera: `PlayerCameraController` has `_Yaw` and `_Pitch` in radians. Yaw is atan2(x, z) of the view and up is positive, worked out from `applyYawPitch`.
  If the aimbot turns the wrong way, look here first.
- Speed of a character (freezing enemies, move speed): `CharacterBodyUpdater.update` ends with writing `CharacterManager.TimeScale` (-1, or slower in a hit stop) to the time scale
  of the body, every frame. So ours is set after it; set anywhere else, it is gone before it counts. In the game on 2027-01-01, frozen enemies kept their position and animation
  frame for seconds, and the player's body kept 1.5 (the speed itself was not measured).
- Triggerbot: `PlayerHeadUpdater.updateCommand` collects the input each frame. `Command.setValue` after it counts as pressed. A gun fires only with both `Shot` and `Combat` pressed
  (each alone does nothing, tried in the game 2027-01-01); `Hold` aims. With both it fired at an enemy by itself, once only after 2 seconds on a visible enemy: not explained.
- Rays: filters are static fields of `CollisionUtil.Filter`. `EffectCheckShell` stops at the world, `DamageCheckOtherThanPlayer` meets hit areas.
- Crosshair: `setTypePanelState` picks a type by the kind of weapon (`CurrTargetWeaponID`), `setTypePanelStatePattern` a variant (`getReticleGuiType` % 100), only when the
  weapon changes. `ColorPanel` is around all types. `PlayerBaseContext.get_IsReticleDisp` tells whether the game shows one.
- Enemy names: from what the ch1_#### classes do. Not compared with the game. Kinds 80000 to 81108 are animals and left out.
- Traps in the ESP: `GmLegHoldTrap.get_Routine` is 0 when armed, 3 once closed, 4 when hidden (then it is not drawn either); read in the game 2027-01-01 on 12 traps.
  Armed ones that share a spot under the ground are spares for enemies (`requestOpenByEm`), and left out. Two
  `GmSensorBomb` were loaded but not drawn, so those and `GmLaserTurret` are from the code only.
- Medallions in the ESP: `GmBlueCoin`, `get_Routine` 0 while it hangs and 1 once shot (read in the game 2027-01-01, one shot and four not).
  It hangs 0.6 m under the position of the object; the collider of `_BreakObj` is the medallion itself, and gone once shot.
- Hanging treasure in the ESP: `GmShootObj`. Birdcages of the treasure map expansion are `GmShootObj4DLC` (mesh `sm84_900`, named 鳥かご), which a search for `GmShootObj` finds too.
  `get_Routine` 0 while whole (read in the game 2027-01-02, two cages, one of them the user was looking at); 1 Break, 2 Broken, 3 Hide are from the enum. The collider of `_BreakObj` is the cage, 0.5 m under the object.
  The `DropItem` in it is not drawn until then. What else is a plain `GmShootObj` was not seen in the game, so the label does not say birdcage. Confirmed in play by the user (2027-01-02): works well.
- Item descriptions: `getItemCaptionMsgId`. Those of keychains only refer to an effect, for 7 of 32 the wrong one, so the trainer asks `StatusEffectManager.getItemEffects` and uses
  the text named after the number. Effect 100700 (bolts, by `getCraftBonusUpValue`) has no text of its own. Read in the game 2027-01-01. Recipes for mixed herbs have none.
- Typewriter anywhere: `ArmouryFlowController.open` with an `OpenParam`, as between chapters. It waits while the game is paused. On closing, `AttacheCaseSetupController` leaves the
  camera to the typewriter for `OpenType` 4, and without one stays in phase 13 with the game looking frozen; with 0 it gives it back itself. Never call `ArmouryFlowController.close`.
  In the game on 2027-01-01 the user went through save, storage and case screens and closed it, and the camera came back (through the dev pipe, not yet the button). Where such a save loads is not known.
- The game can skip cutscenes itself, so there is no option for it.
- Left out: opening the merchant (`InGameShopFlowController.open`) anywhere (thought to need a real merchant, not tried); Separate Ways has nothing of its own.

Before 1.0.0 (2027-01-01) the user said "everything looks good". That came after trying the ESP with medallions; it does not name the other options, so those without a date here
stay unconfirmed.

## Releasing

Nexus page: https://www.nexusmods.com/residentevil42023/mods/8770 (game id 5195). Its ids are in `release.yml`. The workflows are those of RE7Trainer. The Nexus step needs the
`NEXUS_API_KEY` repo secret, and a tag push skips the upload when Nexus already shows that version. 1.0.0 was uploaded by hand.

1. If the trainer was developed on a newer REFramework than the minimum in `README.md` and `nexus_description.bbcode`, raise it there (both name it; the version is in `re2_framework_log.txt`).
2. Put the version and date in `CHANGELOG.md` (`## X.Y.Z — YYYY-MM-DD`, newest first). Keep `nexus_description.bbcode` in step with the README.
3. Run the tests with `--sdk` and `--exe`; GitHub can only run the mock ones.
4. Commit, then push a tag named exactly the version: this publishes on GitHub and Nexus. Only when the user asks for a release.

## Testing in the running game

`tools/ingame.py` runs Lua inside the game through `tools/re4_dev.lua` and prints the result; the trainer's locals can be used by name. Setup: `python tools/ingame.py install`, then
the user resets the scripts once. Use it before asking the user to try something. It acts on their real game: read first, undo what a test changes, and do not save. `remove` takes it out again.
`debug.sethook` can collect functions that `re4_dev.roots` does not reach. Nothing runs while the game is paused.
It is not in the release zip (that holds only `reframework/`).
