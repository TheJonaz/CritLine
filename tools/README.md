# Exact records from the combat log file (WoW: Forever)

WoW: Forever hides hit amounts from addons, so CritLine can only record a spell in game when it hit once in a
fight. The game still writes your full combat log to a file, though, and `critline_log.py` reads that file and
hands your best hits to CritLine: the exact spell, amount and crit of every hit, also in groups and dungeons.

Only your own character's hits and your pet's are used.

## Setup (once)

1. Install **Python 3** from [python.org](https://www.python.org/downloads/). On Windows, tick
   *Add python.exe to PATH* in the installer.
2. Download [`critline_log.py`](https://raw.githubusercontent.com/TheJonaz/CritLine/master/tools/critline_log.py)
   (right-click → *Save link as*). Any folder works; your World of Warcraft folder is handy.
3. In game, CritLine turns the combat log file on when you log in (option *Turn on the combat log file*, on by
   default). You can also type `/combatlog` yourself.

## Use

Open a terminal (on Windows: *Command Prompt* or *PowerShell*) in the folder with the script.

**While you play** (recommended):

```
python critline_log.py live
```

It prints every new record a few seconds after the hit and keeps the import up to date. Type `/reload` in the
game whenever you want the records in CritLine. Ctrl+C stops it.

**After playing**:

```
python critline_log.py import
```

This reads all your combat logs once. Log in or type `/reload`, and CritLine lists the new records in chat.

The first time, restart the game instead of `/reload`: the script creates a small addon,
*CritLine Log Import*, and the game only finds new addon folders at startup.

## World of Warcraft folder

The script looks for WoW in the usual places (`C:\Program Files (x86)\World of Warcraft`,
`/Applications/World of Warcraft`, Wine/Lutris folders) and in the folder it is saved in. If your game is
somewhere else, tell it:

```
python critline_log.py --wow "D:\Games\World of Warcraft" live
```

On macOS and Linux, use `python3` instead of `python`.

## Good to know

- Combat log files grow large over time. You can delete old files in `_forever_\Logs` once they are imported.
- Records go through CritLine's usual settings: PvE/PvP, damage/healing/pet, and spell and mob filters.
- Nothing is sent anywhere: the script only reads the log files and writes `Interface\AddOns\Critline_LogImport`.
