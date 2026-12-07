# CritLine Forever

**Remembers your highest hits and crits, and flashes a message when you break a record. Ported to WoW: Forever.**

> **Unofficial port, published with permission.** Critline was written and is owned by **Lombra**
> ([original project](https://www.curseforge.com/wow/addons/critline) · [source](https://github.com/Lombra/Critline)).
> Critline has no open-source license, and all rights are reserved by Lombra. This port is modified and
> distributed by The_Yonaz **with Lombra's written permission**. That permission covers this port only.
> Please report problems with this version here, **not** to Lombra.

---

## How it works on WoW: Forever

> **No live record messages in combat on WoW: Forever.** Since 1.60.1 Blizzard hides all combat values from
> addons while you are in combat. CritLine can't see your hits as they happen, so the record message can't
> pop up mid-fight. Instead it shows **right after combat**, when CritLine reads the game's damage meter. With
> the combat log script below, the script shows new records live, and CritLine gets them at your next `/reload`. This is a Blizzard restriction, not a bug.
> On Classic Era the combat log is still open, and records work live as before.

WoW: Forever has the same addon restrictions as Midnight, so **addons can't read the combat log**. There are
two ways to get records:

### Exact records from the combat log file (recommended)

The game still writes your full combat log to a file. The free helper script **critline_log.py** reads it and
hands CritLine the exact spell, amount and crit of every hit, also in groups and dungeons. It needs Python 3.
**[Download and setup guide](https://github.com/TheJonaz/CritLine/blob/master/tools/README.md)**.

Run `python critline_log.py live` while you play, and type `/reload` in game to bring the new records in.
CritLine turns the combat log file on for you when you log in.

### In game, without the script

Since WoW: Forever 1.60.1 the game hides hit amounts from addons in combat. CritLine then reads the game's
damage meter after each fight. When a spell was cast only once in the fight, its damage is that one hit, and it
is recorded (Auto Attack when it swung once). Spells cast several times, channelled spells, DoTs and procs are
skipped, so records build up slowly this way. On clients where hit amounts are still shown:

- Hits are read from your **target's combat events** (and heals on yourself).
- Records are kept **per damage school**: Physical, Fire, Frost, Shadow, mixed schools such as Shadowflame,
  and so on.
- **Per-spell records (optional, off by default):** under Options → Critline → Per-spell records, Critline can
  guess which spell hit from the spell you just cast. See below.
- A hit only counts while **you** are attacking: auto attack or auto repeat is on, or you cast something in
  the last 3 seconds. The mob also has to be untagged or tagged by you.
- **Only record while solo** (on by default): in a group, your hits can't be told apart from your
  group's, so nothing is recorded.
- **Ignore reactive damage** (on by default) skips Thorns and damage shield procs.
- Values the game hides are skipped.

If Blizzard reopens the combat log to addons, you can turn per-spell records back on with `/cl combatlog`.

## Per-spell records (best guess)

Turn on **Guess per-spell records** under Options → Critline → Per-spell records.

- A hit is matched to the spell you cast just before it, if the damage school fits. Critline learns each spell's
  school and its usual time from cast to hit, so a Fireball in flight and an instant Fire Blast are told apart.
- Physical hits while auto attack is on, with no matching spell, are recorded as **Auto Attack**.
- A spell gets its own records after a few casts, once most of its casts were followed by a hit. Spells that
  deal no damage (Sunder Armor, Hunter's Mark) therefore don't take credit for your swings. Until then, and
  for every hit that can't be matched, the hit is recorded per school.
- **Keep school records too** (on by default) also records matched hits in their school.
- **Match window** sets how long after a cast a hit can still count for it (2.5 seconds by default).
- `/cl spells` shows what has been learned, `/cl forgetspells` clears it.

It is a guess: DoT ticks, procs, your pet's hits and several spells in flight at once can be credited to the
wrong spell. Your pet's records stay per school.

## Features

- **Records** for damage and healing, normal and critical, with target name and level.
- **Splash**: an on-screen message when you break a record, with optional sound, screenshot and chat output.
- **Display**: a small movable frame with your top records. Hover over it for all records.
- **Spell list**: review, filter, reset, revert and announce records.
- **Filters**: mob, level and outdoor boss filters.
- **LibDataBroker feed**: shows your records in **Titan Panel**, ChocolateBar, Bazooka and other Broker
  displays. Shift-click to post your top records in chat.
- **Minimap button**: left-click toggles the display, right-click opens the options.
- **Profiles**, shared or per character.
- **Critline: AuraMonitor** (optional, separate addon): lists auras on you, for debugging.

## Commands

| Command | What it does |
|---|---|
| `/cl` or `/critline` | Open the options |
| `/cl status` | Show whether recording is running and why the last hit was or wasn't recorded |
| `/cl debug` | Print why each hit was or wasn't recorded, and which spell it was credited to |
| `/cl spells` | List what per-spell records have learned about your spells |
| `/cl forgetspells` | Clear what per-spell records have learned (your records are kept) |
| `/cl aura` | Open the AuraMonitor (requires Critline: AuraMonitor) |
| `/cl combatlog` | Force combat log tracking (for testing, needs `/reload`) |

## Known limitations

- In game, without the combat log file script, records build up slowly: only spells that hit once in a fight
  are recorded. The script has no such limit.
- Your pet's hits go in the pet tab when your pet attacks your target and you don't. While you attack too,
  the pet's hits and DoT ticks count as your own.
- Aura filters and the split between direct hits and ticks only work with the combat log.
- **Titan Panel [CritLine Forever]** is a separate Titan Panel plugin (based on the older CritLine by Uggh), not
  part of this addon. It also uses `/critline`, so if you have both, use `/cl`.
- Records from retail or Classic don't carry over, because every game client keeps its own saved variables.

## Credits

- **Lombra**: author, copyright holder and maintainer of Critline
- **Sordit**: original creator of CritLine
- **Uggh, Feyde**: previous maintainers
- **The_Yonaz**: WoW: Forever port

Bundled libraries keep their own licenses: Ace3 (AceDB, AceLocale), CallbackHandler, LibStub,
LibSharedMedia-3.0 (LGPL v2.1), LibDualSpec-1.0 (BSD), LibDataBroker-1.1 and Libra.

*This project is not affiliated with or endorsed by Blizzard Entertainment.*
