#!/usr/bin/env python3
"""Read WoW combat log files and find CritLine records.

The combat log is closed to addons on WoW: Forever, but the game still writes it to Logs/ when you
type /combatlog. This script reads those files.

  critline_log.py import   Find your best hits in every combat log, and write them to a small addon
                           (Critline_LogImport) that CritLine reads at your next login or /reload.
  critline_log.py live     Follow the newest combat log while you play and print each new record. It
                           also keeps Critline_LogImport up to date, so a /reload imports them.

Only your own character's hits (the character that wrote the log) and your pet's are used.
"""

import argparse
import csv
import glob
import io
import os
import re
import sys
import time

DEFAULT_CLIENT = "_forever_"
IMPORT_ADDON = "Critline_LogImport"

# where World of Warcraft is usually installed: Windows, macOS, and Wine/Lutris on Linux
WOW_CANDIDATES = [
    r"C:\Program Files (x86)\World of Warcraft",
    r"C:\Program Files\World of Warcraft",
    "/Applications/World of Warcraft",
    "~/Games/battlenet/drive_c/Program Files (x86)/World of Warcraft",
    "~/Games/battle-net/drive_c/Program Files (x86)/World of Warcraft",
    "~/.wine/drive_c/Program Files (x86)/World of Warcraft",
]


def find_wow():
    """The first World of Warcraft folder that exists, or the platform's usual one."""
    here = os.path.dirname(os.path.abspath(__file__))
    candidates = [here, os.path.dirname(here)] + [os.path.expanduser(c) for c in WOW_CANDIDATES]
    for path in candidates:
        if os.path.isdir(os.path.join(path, DEFAULT_CLIENT)):
            return path
    return os.path.expanduser(WOW_CANDIDATES[0] if sys.platform == "win32" else WOW_CANDIDATES[3])


# combat log unit flags (same as COMBATLOG_OBJECT_*)
AFFILIATION_MINE = 0x1
REACTION_FRIENDLY = 0x10
REACTION_HOSTILE = 0x40
CONTROL_PLAYER = 0x100
TYPE_PLAYER = 0x400
TYPE_OBJECT = 0x4000
TYPE_PET = 0x1000

AUTO_ATTACK_ID = 6603
ADVANCED_FIELDS = 19
NO_GUID = "0000000000000000"

DAMAGE_EVENTS = {"SWING_DAMAGE", "RANGE_DAMAGE", "SPELL_DAMAGE", "SPELL_PERIODIC_DAMAGE"}
HEAL_EVENTS = {"SPELL_HEAL", "SPELL_PERIODIC_HEAL"}


def is_guid(value):
    return value == NO_GUID or bool(re.match(r"^(Player|Creature|Pet|Vehicle|GameObject)-", value))


def to_int(value):
    try:
        return int(float(value))
    except ValueError:
        return 0


class Hit:
    __slots__ = ("time", "guid", "tree", "spell_id", "spell_name", "periodic", "amount", "crit",
                 "dest_guid", "dest_name", "dest_level", "is_pvp", "friendly", "hostile", "resisted")


class Parser:
    """Turns combat log lines into Hit objects for your character and your pet."""

    def __init__(self):
        self.levels = {}  # NPC GUID -> level, from the advanced log fields
        self.pets = {}  # pet GUID -> owner GUID
        self.me_guid = self.me_name = None  # the character that wrote the log

    def parse_line(self, line):
        stamp, sep, rest = line.rstrip("\r\n").partition("  ")
        if not sep:
            return None
        try:
            fields = next(csv.reader(io.StringIO(rest)))
        except (csv.Error, StopIteration):
            return None
        event = fields[0]
        if event == "SPELL_SUMMON" and len(fields) > 5:
            # a pet you summoned (guardians and totems are not pets, see below)
            if to_int_hex(fields[3]) & AFFILIATION_MINE:
                self.pets.setdefault(fields[5], fields[1])
            return None
        if event not in DAMAGE_EVENTS and event not in HEAL_EVENTS and event != "SWING_DAMAGE_LANDED":
            return None
        if len(fields) < 12:
            return None

        source_guid, source_flags = fields[1], to_int_hex(fields[3])
        dest_guid, dest_name, dest_flags = fields[5], fields[6], to_int_hex(fields[7])

        i = 9 if event.startswith("SWING") else 12
        # advanced logging: infoGUID, ownerGUID and 17 more fields, the last one the unit's level
        if i + 1 < len(fields) and is_guid(fields[i]) and is_guid(fields[i + 1]):
            info_guid, owner_guid = fields[i], fields[i + 1]
            level = to_int(fields[i + ADVANCED_FIELDS - 1])
            if info_guid.startswith("Creature-") or info_guid.startswith("Vehicle-"):
                self.levels[info_guid] = level
            if owner_guid != NO_GUID and info_guid == source_guid and owner_guid != source_guid:
                self.pets.setdefault(source_guid, owner_guid)
            i += ADVANCED_FIELDS
        if event == "SWING_DAMAGE_LANDED" or i >= len(fields):
            return None

        # whose hit is it? yours (or your trap) goes in dmg/heal, your pet's in pet
        mine = source_flags & AFFILIATION_MINE
        if mine and source_flags & TYPE_PLAYER and not self.me_guid:
            self.me_guid, self.me_name = source_guid, fields[2]
        if mine and source_flags & (TYPE_PLAYER | TYPE_OBJECT):
            tree, owner = None, source_guid if source_flags & TYPE_PLAYER else (self.me_guid or source_guid)
        elif mine and source_flags & TYPE_PET:
            tree, owner = "pet", self.pets.get(source_guid) or self.me_guid
            if event in HEAL_EVENTS:
                return None
        else:
            return None

        hit = Hit()
        hit.time = stamp
        hit.dest_guid, hit.dest_name = dest_guid, dest_name
        hit.is_pvp = bool(dest_flags & CONTROL_PLAYER)
        hit.friendly = bool(dest_flags & REACTION_FRIENDLY)
        hit.hostile = bool(dest_flags & REACTION_HOSTILE)
        hit.periodic = 2 if "_PERIODIC_" in event else 1
        if event.startswith("SWING"):
            hit.spell_id, hit.spell_name = AUTO_ATTACK_ID, "Auto Attack"
        else:
            hit.spell_id, hit.spell_name = to_int(fields[9]), fields[10]
        suffix = fields[i:]
        hit.amount = to_int(suffix[0])
        if event in HEAL_EVENTS:
            # amount (with overhealing), baseAmount, overhealing, absorbed, critical
            hit.tree = "heal"
            hit.crit = len(suffix) > 4 and suffix[4] == "1"
            hit.resisted = 0
        else:
            # amount, baseAmount, overkill, school, resisted, blocked, absorbed, critical, glancing, crushing
            hit.tree = tree or "dmg"
            hit.crit = len(suffix) > 7 and suffix[7] == "1"
            hit.resisted = to_int(suffix[4]) if len(suffix) > 4 and suffix[4] != "nil" else 0
        if tree == "pet":
            hit.tree = "pet"
        hit.guid = owner
        if not hit.guid or hit.amount <= 0:
            return None
        hit.dest_level = 0
        return hit

    def level_of(self, guid):
        return self.levels.get(guid, 0)


def to_int_hex(value):
    try:
        return int(value, 16)
    except ValueError:
        return 0


# what CritLine itself skips (see Critline:COMBAT_LOG_EVENT_UNFILTERED)
def keep(hit):
    if hit.tree != "heal" and hit.friendly:
        return False
    if hit.tree == "heal" and hit.hostile:
        return False
    return True


def record_key(hit):
    return (hit.guid, hit.tree, hit.spell_id, hit.periodic, hit.crit)


# ---------------------------------------------------------------------------------------------------
# import
# ---------------------------------------------------------------------------------------------------

def lua_string(value):
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def log_files(logs_dir):
    return sorted(glob.glob(os.path.join(glob.escape(logs_dir), "WoWCombatLog*.txt")), key=os.path.getmtime)


class Collector:
    """The best hit per character, tree, spell, periodic, crit and target name (the target may be filtered in game)."""

    def __init__(self):
        self.best = {}

    def add(self, hit, parser):
        key = record_key(hit) + (hit.dest_name,)
        prev = self.best.get(key)
        if prev and hit.amount <= prev.amount:
            return False
        hit.dest_level = parser.level_of(hit.dest_guid)
        self.best[key] = hit
        return True

    def read_lines(self, lines, parser, on_hit=None):
        for line in lines:
            hit = parser.parse_line(line)
            if hit and keep(hit):
                self.add(hit, parser)
                if on_hit:
                    on_hit(hit, parser)

    def read_file(self, path):
        parser = Parser()
        with open(path, encoding="utf-8", errors="replace") as f:
            self.read_lines(f, parser)
        return parser

    def players(self):
        players = {}
        for hit in self.best.values():
            players.setdefault(hit.guid, []).append(hit)
        return players

    def write(self, wow, client):
        """Writes the Critline_LogImport addon; returns its folder."""
        stamp = time.strftime("%Y%m%d-%H%M%S")
        out = [f"-- generated by tools/critline_log.py on {time.strftime('%Y-%m-%d %H:%M:%S')}; do not edit",
               "CritlineLogImport = {", f'\tid = "{stamp}",', "\tplayers = {"]
        for guid, hits in sorted(self.players().items()):
            out.append(f"\t\t[{lua_string(guid)}] = {{")
            hits.sort(key=lambda h: (h.tree, h.spell_name, h.periodic, h.crit, -h.amount))
            for h in hits:
                out.append("\t\t\t{%s, %d, %s, %d, %d, %s, %s, %d, %s, %d}," % (
                    lua_string(h.tree), h.spell_id, lua_string(h.spell_name), h.periodic, h.amount,
                    "true" if h.crit else "false", lua_string(h.dest_name), h.dest_level,
                    "true" if h.is_pvp else "false", h.resisted))
            out.append("\t\t},")
        out += ["\t},", "}", ""]

        addon_dir = os.path.join(wow, client, "Interface", "AddOns", IMPORT_ADDON)
        os.makedirs(addon_dir, exist_ok=True)
        toc = os.path.join(addon_dir, IMPORT_ADDON + ".toc")
        if not os.path.exists(toc):
            write_atomic(toc, "\n".join([
                "## Interface: 11509, 16001, 120105",
                "## Title: CritLine Log Import",
                "## Notes: Records found in your combat logs by tools/critline_log.py. CritLine reads them at login.",
                "## Author: The_Yonaz",
                "",
                "Data.lua",
                "",
            ]))
        write_atomic(os.path.join(addon_dir, "Data.lua"), "\n".join(out))
        return addon_dir


def cmd_import(args):
    logs_dir = os.path.join(args.wow, args.client, "Logs")
    files = log_files(logs_dir)
    if not files:
        sys.exit(f"No combat logs in {logs_dir}. Type /combatlog in the game to start one.")
    collector = Collector()
    for path in files:
        collector.read_file(path)
        print(f"Read {os.path.basename(path)}")
    addon_dir = collector.write(args.wow, args.client)
    for guid, hits in sorted(collector.players().items()):
        print(f"{guid}: {len(hits)} entries")
    print(f"Wrote {addon_dir}. /reload in the game (or log in) to import them into CritLine.")
    print("The first time, restart the game instead: it only finds new addon folders at startup.")


def write_atomic(path, text):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    os.replace(tmp, path)


# ---------------------------------------------------------------------------------------------------
# live
# ---------------------------------------------------------------------------------------------------

def parse_lua(text):
    """Reads the tables in a SavedVariables file: {name: value}."""
    tokens = re.findall(r'"(?:[^"\\]|\\.)*"|-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?|[A-Za-z_][A-Za-z0-9_]*|[{}\[\]=,]', text)
    pos = 0

    def value():
        nonlocal pos
        tok = tokens[pos]
        pos += 1
        if tok == "{":
            table, index = {}, 1
            while tokens[pos] != "}":
                if tokens[pos] == "[":
                    key = value_at(pos + 1)
                    assert tokens[pos] == "]" and tokens[pos + 1] == "="
                    pos += 2
                    table[key] = value()
                elif tokens[pos + 1] == "=" and re.match(r"[A-Za-z_]", tokens[pos]):
                    key = tokens[pos]
                    pos += 2
                    table[key] = value()
                else:
                    table[index] = value()
                    index += 1
                if tokens[pos] == ",":
                    pos += 1
            pos += 1
            return table
        if tok.startswith('"'):
            return re.sub(r"\\(.)", r"\1", tok[1:-1])
        if tok in ("true", "false"):
            return tok == "true"
        if tok == "nil":
            return None
        return float(tok) if "." in tok or "e" in tok.lower() else int(tok)

    def value_at(start):
        nonlocal pos
        pos = start
        return value()

    result = {}
    while pos < len(tokens):
        name = tokens[pos]
        pos += 2  # name and '='
        result[name] = value()
    return result


def critline_records(wow, client, log_name):
    """CritLine's saved records for the character that wrote the log: {(tree, spellID, periodic, crit): amount}."""
    records = {}
    pattern = os.path.join(glob.escape(os.path.join(wow, client, "WTF", "Account")), "*", "*", "*", "SavedVariables", "Critline.lua")
    for path in glob.glob(pattern):
        folder = os.path.basename(os.path.dirname(os.path.dirname(path)))
        if not (log_name == folder or log_name.startswith(folder + "-")):
            continue
        try:
            with open(path, encoding="utf-8", errors="replace") as f:
                db = parse_lua(f.read()).get("CritlinePerCharDB") or {}
        except (IndexError, AssertionError, ValueError):
            print(f"Could not read {path}", file=sys.stderr)
            continue
        for profile in (db.get("profiles") or {}).values():
            for tree, spells in (profile.get("spells") or {}).items():
                for spell_id, entries in spells.items():
                    for periodic, entry in (entries or {}).items():
                        for kind in ("normal", "crit"):
                            amount = isinstance(entry, dict) and (entry.get(kind) or {}).get("amount")
                            if amount:
                                key = (tree, spell_id, periodic, kind == "crit")
                                records[key] = max(records.get(key, 0), amount)
    return records


COLOR = {"crit": "\033[1;31m", "normal": "\033[1;37m", "dim": "\033[2m", "end": "\033[0m"}

# write the import file at most this often (seconds) while new hits come in
WRITE_DELAY = 5


def cmd_live(args):
    logs_dir = os.path.join(args.wow, args.client, "Logs")
    color = COLOR if sys.stdout.isatty() and not args.no_color else {k: "" for k in COLOR}
    print(f"Watching {logs_dir} for combat logs. Type /combatlog in the game to start logging. Ctrl+C stops.")
    if args.no_import:
        print("Not writing the import file (--no-import).")
    else:
        print(f"The import file is kept up to date, so /reload in the game imports your records.")

    collector = Collector()
    shown = {}  # record_key -> best amount, to tell which hits are new records
    baseline_loaded = set()
    dirty, last_write = False, 0.0

    def note(hit, parser, announce):
        nonlocal dirty
        if parser.me_guid and parser.me_guid not in baseline_loaded:
            # CritLine's records (as of your last /reload or logout) count as the baseline too
            baseline_loaded.add(parser.me_guid)
            saved = critline_records(args.wow, args.client, parser.me_name)
            for (tree, spell_id, periodic, crit), amount in saved.items():
                k = (parser.me_guid, tree, spell_id, periodic, crit)
                shown[k] = max(shown.get(k, 0), amount)
            print(f"{color['dim']}{parser.me_name}: {len(saved)} CritLine records loaded{color['end']}")
        if collector.add(hit, parser):
            dirty = True
        k = record_key(hit)
        prev = shown.get(k, 0)
        if hit.amount <= prev:
            return
        shown[k] = hit.amount
        if not announce:
            return
        kind = "crit" if hit.crit else "normal"
        name = hit.spell_name + (" (tick)" if hit.periodic == 2 else "")
        tree = "" if hit.tree == "dmg" else f" [{hit.tree}]"
        level = parser.level_of(hit.dest_guid)
        was = f" (was {prev})" if prev else ""
        print(f"{hit.time.split()[-1][:8]}  {color[kind]}New {'crit ' if hit.crit else ''}record{color['end']}"
              f"{tree}: {name} {color[kind]}{hit.amount}{color['end']}{was} on {hit.dest_name}"
              f"{f' ({level})' if level else ''}", flush=True)

    def write():
        nonlocal dirty, last_write
        if dirty and not args.no_import:
            collector.write(args.wow, args.client)
            print(f"{color['dim']}{time.strftime('%H:%M:%S')}  import file updated{color['end']}", flush=True)
        dirty, last_write = False, time.time()

    # older logs only add to the import file and the baseline
    files = log_files(logs_dir)
    for path in files[:-1]:
        parser = Parser()
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                hit = parser.parse_line(line)
                if hit and keep(hit):
                    note(hit, parser, False)

    path, f, parser, pending, announce = None, None, None, "", args.from_start
    try:
        while True:
            latest = (log_files(logs_dir) or [None])[-1]
            if latest and latest != path:
                if f:
                    f.close()
                    announce = True  # a new log started while watching: everything in it is new
                path, f, parser, pending = latest, open(latest, encoding="utf-8", errors="replace"), Parser(), ""
                print(f"{color['dim']}Following {os.path.basename(path)}{color['end']}")
            chunk = f.read() if f else ""
            if chunk:
                pending += chunk
                lines = pending.split("\n")
                pending = lines.pop()  # the last line may be incomplete
                for line in lines:
                    hit = parser.parse_line(line)
                    if hit and keep(hit):
                        note(hit, parser, announce)
            if f and not announce:
                # the log as it was when we started is the baseline; from here on, hits are shown
                announce = True
                dirty = True
                write()
            if dirty and time.time() - last_write >= WRITE_DELAY:
                write()
            if not chunk:
                time.sleep(args.interval)
    except KeyboardInterrupt:
        pass
    finally:
        write()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--wow", default=find_wow(), help="World of Warcraft folder (default: %(default)s)")
    ap.add_argument("--client", default=DEFAULT_CLIENT, help="game client folder (default: %(default)s)")
    sub = ap.add_subparsers(dest="command", required=True)
    sub.add_parser("import", help="write the best hits from all combat logs to the Critline_LogImport addon")
    live = sub.add_parser("live", help="follow the newest combat log, print new records and keep the import file up to date")
    live.add_argument("--interval", type=float, default=0.5, help="seconds between reads (default: %(default)s)")
    live.add_argument("--from-start", action="store_true", help="show records from the start of the current log too")
    live.add_argument("--no-import", action="store_true", help="don't keep the Critline_LogImport addon up to date")
    live.add_argument("--no-color", action="store_true")
    args = ap.parse_args()
    if not os.path.isdir(os.path.join(args.wow, args.client)):
        sys.exit(f"No {args.client} folder in {args.wow}. Give your World of Warcraft folder with --wow, for example:\n"
                 f'  python critline_log.py --wow "D:\\Games\\World of Warcraft" {args.command}')
    if sys.platform == "win32":
        os.system("")  # lets the Windows console show the colors in live mode
    {"import": cmd_import, "live": cmd_live}[args.command](args)


if __name__ == "__main__":
    main()
