# Critline

## Unreleased

- WoW: Forever: crits of a spell are now recognised when a melee swing in the same fight did not crit (or the other way round), which skipped most rogue and warrior hits before ("can't tell if it was a crit"). An instant spell hits right when it is cast, while swings keep their own rhythm, so Critline now reads the crit from the hit that landed at the moment of the cast. If a swing lands at that same moment and only one of them crit, the hit is still skipped.
- Fixed: on WoW: Forever an opener (Ambush, Cheap Shot, Charge) often hits before the game says combat has started, and Critline missed that hit. A crit opener could be recorded as a normal hit, and Auto Attack could be recorded with the wrong amount.
- Spells that only deal damage over time (Rupture, Garrote, Rend, Corruption, Shadow Word: Pain and others) are no longer recorded on WoW: Forever, where their total over all ticks was stored as one hit.

## v4.8.0 (unofficial port for Classic Era, WoW: Forever and Midnight)

- WoW: Forever 1.60.1 hides all combat values from addons in combat, not only in boss encounters, so Critline could no longer see your hits there. Critline now reads the game's damage meter after each fight instead. When a spell was cast only once in the fight, its damage is that one hit, and it is recorded. Auto Attack is recorded when it swung once. Hits from spells cast several times, channelled spells, DoTs and procs can't be told apart and are skipped, so records build up more slowly than before. Whether the hit was a crit is read from the hit itself, which the game still shows: the hit is stored as a crit or a normal hit, or skipped if Critline can't tell which hit was which (for example a spell and a melee swing of the same school, one crit and one not). Misses, dodges and parries no longer stop Auto Attack from being recorded. Only damage is recorded this way, not healing. Critline explains this in chat the first time it happens each session.
- New: records from the combat log file. The game still writes your combat log to the Logs folder when you type /combatlog, even where addons can't read it. The new script critline_log.py ([download and setup](https://github.com/TheJonaz/CritLine/blob/master/tools/README.md), needs Python 3) reads those files. `critline_log.py live` shows each new record within a few seconds while you play and keeps the import up to date, so a /reload brings the records into CritLine. `critline_log.py import` does the import alone: it writes your best hits to a small addon, Critline_LogImport, which CritLine merges into your records at your next login or /reload. This also works in groups and dungeons, and it knows the exact spell, amount and crit of every hit. CritLine turns the combat log file on when you log in (option "Turn on the combat log file", on by default).
- Fixed: a Lua error from LibDualSpec at login on WoW: Forever, which has no dual spec API. Spec profiles are not offered there.
- Fixed: Critline_AuraMonitor could error on WoW: Forever when names or GUIDs of other units were hidden from addons outside combat.
- Known issue: an area spell cast once (Arcane Explosion, Cleave) records its total over all the mobs it hit.

## v4.7.2 (unofficial port for Classic Era, WoW: Forever and Midnight)

- One download for all supported clients: Classic Era, WoW: Forever and Midnight. Each client loads its own TOC file. The separate CritLine Midnight package is no longer needed.
- New, optional **per-spell records** for WoW: Forever and Midnight (Options → Critline → Per-spell records, off by default). The combat log is closed there, so Critline guesses which spell hit: a hit is matched to the spell you cast just before it, by school and by the spell's usual time from cast to hit. Physical swings while auto attack is on, with no matching spell, are recorded as Auto Attack. A spell only gets its own records after a few casts, once most of its casts were followed by a hit, so spells that deal no damage don't take over your swings. Unmatched hits are still recorded per school.
- Options: **Keep school records too** (on by default) and **Match window** (0.5 to 5 seconds, 2.5 by default).
- Hover over the display to see your spells sorted by highest hit (new default for "Sort tooltips by"). Right-click the display to share your top 5 records in Say, Party, Raid, Guild or a Whisper (your target is suggested).
- New look for the options pages, matching Best Value: a header with logo, title and subtitle, gold section headings, and a short description under every checkbox.
- New `/cl spells` lists what has been learned about each spell; `/cl forgetspells` clears it. `/cl status` and `/cl debug` show the per-spell guess.
- Fixed: in Classic Era, spells were recorded as their school (Frostbolt as "Frost", Heroic Strike as "Physical"). Classic Era has the same secret value API as WoW: Forever, so Critline thought the combat log was closed. It now reads the combat log in Classic Era and records each spell by name.
- Fixed: the minimap button could sit away from the minimap. It is now placed again after login and whenever the minimap changes size.
- Fixed: right-clicking the minimap button (or typing /cl) gave "Interface action failed because of an AddOn" in Classic Era. Critline renamed its options categories, which tainted the game's settings panel.

## v4.7.1-forever10 (unofficial WoW: Forever port)

- Fixed a Lua error in combat from Critline: AuraMonitor (`GetAuraDataByIndex(): Auras cannot be accessed when secret`). Auras are hidden from addons in combat, and even asking for them errors, so AuraMonitor now waits until combat ends before it scans. Critline itself no longer scans auras when the combat log is unavailable, because aura filters need the combat log.

## v4.7.1-forever9 (unofficial WoW: Forever port)

- Fixed a Lua error on login (`Profiles.lua:12: attempt to call a nil value`). The profile controls needed the specialization API, which WoW: Forever doesn't have, so the Profiles and Spell profiles pages stayed empty. Spec profiles are now only shown when the game has specializations.

## v4.7.1-forever8 (unofficial WoW: Forever port)

- The level filter is now off by default. With the old default (1), hits on mobs more than one level below you were never recorded, which blocked almost every record while levelling. You can turn it back on under Filters.

## v4.7.1-forever7 (unofficial WoW: Forever port)

- Diagnostics: each session's startup steps, the last 60 hit events with their result, and Lua errors in hit tracking are saved per character in `CritlineDiag` (SavedVariables).

## v4.7.1-forever6 (unofficial WoW: Forever port)

- New `/cl status`: shows the tracking mode, settings that block records, and the last hit event with why it was or wasn't recorded.
- `/cl debug` now gives a reason for every skipped hit.
- A failing LibDualSpec (for example a newer copy loaded by another addon) no longer stops record tracking.

## v4.7.1-forever5 (unofficial WoW: Forever port)

- Pet records without the combat log: hits on your target while your pet attacks it and you don't are recorded in the pet tree. Previously they were dropped.

## v4.7.1-forever4 (unofficial WoW: Forever port)

- New addon icon.
- The TOC files now target WoW: Forever only (Interface 16001), and the addon is named "CritLine Forever".
- Removed the original project's CurseForge and WoWInterface IDs from the TOC; this port is published as a separate project.

## v4.7.1-forever3 (unofficial WoW: Forever port)

- Fix: right-clicking the minimap button (and `/cl`) didn't open the options. Libra no longer overrides the settings category ID on the 12.0 settings API.

## v4.7.1-forever2 (unofficial WoW: Forever port)

- Record hits again without the combat log: read `UNIT_COMBAT` on your target (and heals on yourself), and keep records per damage school (Physical, Fire, ...).
- A hit only counts while you are attacking (auto attack, auto repeat or a cast in the last 3 seconds) and the mob isn't tagged by someone else.
- New options: **Only record while solo** and **Ignore reactive damage** (both on by default).
- Mob, level and outdoor boss filters apply to these records; aura filters don't.

## v4.7.1-forever1 (unofficial WoW: Forever port)

Ported by The_Yonaz with the written permission of the copyright holder, Lombra. See [PORTING.md](PORTING.md).

- Add Interface 16001 (WoW: Forever) to both TOC files.
- Don't register the combat log where the client blocks it (Midnight/Forever addon restrictions); show a notice instead.
- Add `/cl combatlog` to force combat log registration.
- Skip secret aura data instead of erroring.
- Use `ChatFrameUtil.OpenChat`, `C_ChatInfo.SendChatMessage` and `SetResizeBounds` where available.

## [v4.7.1](https://github.com/Lombra/Critline/tree/v4.7.1) (2024-07-29)
[Full Changelog](https://github.com/Lombra/Critline/compare/v4.7.0...v4.7.1) [Previous Releases](https://github.com/Lombra/Critline/releases)

- Add GitHub funding links  
- Remove redundant pkgmeta properties  
- Remove manual change log  
- Update for game version 11.0  
    - Closes #3, #4, #5.  
