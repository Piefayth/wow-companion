"""The game's combat log file, read on the PC: each creature's health and the spells it
casts, for the agents (and the compendium to come). Addons cannot read the combat log on
Forever (docs/research/data-harvest/fields.md); the file is written while the player has
it on: Harvest's "Write the combat log" (Options > AddOns > Harvest) turns it on at
every login, as /combatlog does.

    python -I tools/combatlog.py creature <id|name>   one creature: health, kills, spells
    python -I tools/combatlog.py status               the files, what is read, what is kept

Nothing runs it on a clock: each command first reads what the game wrote since the last
read, from a byte offset per file, whole lines only.

Files: %WoW%\\_forever_\\Logs\\WoWCombatLog*.txt. The game holds the file it writes open, and
that file is never touched. A file the game no longer has open, every line of it read, is
deleted (opened without sharing, so a file the game holds cannot be; that the game holds
the file it writes is retail's behaviour, unverified on Forever): what it said is kept here,
per creature, and its raw lines nowhere. A player who wants the files kept copies them away
first; nothing else trims them.

Kept: %LOCALAPPDATA%\\wow-companion\\combatlog\\read.json, the offsets beside the results:
  files      per file: its offset, layout version, whether it is advanced, and the units
             met in it not yet dead
  creatures  per creature ID: its name, kills seen, health, and per spell: begun casts
             (SPELL_CAST_START), casts (SPELL_CAST_SUCCESS), auras it applied
             (SPELL_AURA_APPLIED), each with the creature as source

Health, two ways:
- Advanced (Options > Network > Advanced Combat Logging; the file's first line says
  ADVANCED_LOG_ENABLED,1): every damage, heal and cast line carries a block about one
  unit (its GUID, current and max health, ...); a creature's max health is read there,
  once per unit met: exact, the server's value.
- Every log: per kill seen from its first change of health, the damage it took (each
  hit's amount less its overkill) less the healing it got (each heal less its
  overhealing). Only when the first change of health logged at the unit is damage: a
  heal first means it was hurt before. Not exact: the file holds only what happened near
  the player, so damage dealt out of range is missed (low), and a creature hurt before the
  log reached it, or one that reset to full without a heal line, is not told apart (low,
  or high). The spread over kills shows it; the advanced figure, where there is one, is
  the one to quote.

The layout: the file's COMBAT_LOG_VERSION line names it, and LAYOUTS holds the versions
known (retail's documented 20 to 22). A file with another version is read no further
than that line, and `status` says so. Not yet checked against a real Forever file:
none existed when this was written (2026-12-02).
"""
import csv
import ctypes
import json
import os
import statistics
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402

STORE = os.path.join(game.HOME, "combatlog")
STATE = os.path.join(STORE, "read.json")

# per COMBAT_LOG_VERSION: the advanced block's length, and in a damage and a heal suffix
# the places of the amount and of its overkill or overhealing
RETAIL = {"block": 17, "damage": (0, 2), "heal": (0, 2)}
LAYOUTS = {20: RETAIL, 21: RETAIL, 22: RETAIL}

# fields before the suffix (or the advanced block), past the 8 base fields
DAMAGE = {"SWING_DAMAGE": 0, "RANGE_DAMAGE": 3, "SPELL_DAMAGE": 3, "SPELL_PERIODIC_DAMAGE": 3,
          "DAMAGE_SPLIT": 3, "DAMAGE_SHIELD": 3, "ENVIRONMENTAL_DAMAGE": 1}
HEAL = {"SPELL_HEAL": 3, "SPELL_PERIODIC_HEAL": 3}
# a creature's spells: the event's column in a spell's counts
SPELLS = {"SPELL_CAST_START": 0, "SPELL_CAST_SUCCESS": 1, "SPELL_AURA_APPLIED": 2}
EVENTS = set(DAMAGE) | set(HEAL) | set(SPELLS) | {"UNIT_DIED", "SPELL_INSTAKILL"}


def creature_id(guid):
    """A creature's or vehicle's ID from its GUID, else None."""
    parts = guid.split("-")
    if len(parts) == 7 and parts[0] in ("Creature", "Vehicle") and parts[5].isdigit():
        return parts[5]
    return None


def number(text):
    return int(float(text))


class Reader:
    """Lines in, creatures out: `state` is read.json's content, `name` the file's."""

    def __init__(self, state, name):
        self.state = state
        self.file = state["files"][name]
        self.units = self.file["units"]

    def creature(self, npc, name):
        c = self.state["creatures"].setdefault(npc, {"name": name, "kills": 0, "health": {}, "sums": [], "spells": {}})
        if name and name != "nil":
            c["name"] = name
        return c

    def line(self, text):
        """One line of the file. False when its layout is unknown: read no further."""
        _, sep, rest = text.partition("  ")
        if not sep:
            return True
        event = rest[:rest.find(",")]
        if event == "COMBAT_LOG_VERSION":
            head = rest.strip().split(",")
            version = int(head[1])
            if version not in LAYOUTS:
                return False
            self.file["version"] = version
            self.file["advanced"] = dict(zip(head[2::2], head[3::2])).get("ADVANCED_LOG_ENABLED") == "1"
            return True
        if event not in EVENTS:
            return True
        f = next(csv.reader([rest.rstrip("\r\n")]))
        layout = LAYOUTS.get(self.file["version"])
        if layout is None:
            return False
        source, dest = creature_id(f[1]), creature_id(f[5])
        if event in SPELLS and source:
            c = self.creature(source, f[2])
            s = c["spells"].setdefault(f[9], [f[10], 0, 0, 0])
            s[1 + SPELLS[event]] += 1
        if event in DAMAGE or event in HEAL or event == "SPELL_CAST_SUCCESS":
            at = 9 + DAMAGE.get(event, 3)
            if self.file["advanced"]:
                self.health(f[at], f[at + 3])
                at += layout["block"]
            if event in DAMAGE and dest:
                amount, over = layout["damage"]
                self.change(f[5], number(f[at + amount]) - max(number(f[at + over]), 0), 0)
            elif event in HEAL and dest:
                amount, over = layout["heal"]
                self.change(f[5], 0, number(f[at + amount]) - number(f[at + over]))
        elif event == "SPELL_INSTAKILL" and dest:
            self.units[f[5]] = [0, 0, False, self.unit(f[5])[3]]
        elif event == "UNIT_DIED" and dest:
            c = self.creature(dest, f[6])
            c["kills"] += 1
            u = self.units.get(f[5])
            if u and u[2] and u[0] - u[1] > 0:
                c["sums"].append(u[0] - u[1])
            self.units.pop(f[5], None)
        return True

    def unit(self, guid):
        # [damage, healing, followed from full health, max health counted]
        return self.units.setdefault(guid, [0, 0, None, False])

    def change(self, guid, damage, healing):
        u = self.unit(guid)
        if u[2] is None:
            if healing > 0:
                u[2] = False
            elif damage > 0:
                u[2] = True
        u[0] += damage
        u[1] += healing

    def health(self, guid, most):
        npc = creature_id(guid)
        if not npc:
            return
        most = number(most)
        u = self.unit(guid)
        if most > 0 and not u[3]:
            u[3] = True
            h = self.creature(npc, None)["health"]
            h[str(most)] = h.get(str(most), 0) + 1


def load():
    try:
        with open(STATE, encoding="utf-8") as f:
            return json.load(f)
    except FileNotFoundError:
        return {"files": {}, "creatures": {}}


def save(state):
    os.makedirs(STORE, exist_ok=True)
    with open(STATE + ".new", "w", encoding="utf-8") as f:
        json.dump(state, f, separators=(",", ":"))
    os.replace(STATE + ".new", STATE)


def delete_if_closed(path, size):
    """Deletes the file when no one else has it open and it is still `size` bytes."""
    if os.name != "nt":
        return False
    k32 = ctypes.WinDLL("kernel32", use_last_error=True)
    k32.CreateFileW.restype = ctypes.c_void_p
    # GENERIC_READ | DELETE, no sharing: refused while the game holds it
    h = k32.CreateFileW(path, 0x80000000 | 0x00010000, 0, None, 3, 0, None)
    if h in (None, ctypes.c_void_p(-1).value):
        return False
    try:
        now = ctypes.c_longlong()
        if not k32.GetFileSizeEx(ctypes.c_void_p(h), ctypes.byref(now)) or now.value != size:
            return False
        flag = ctypes.c_ubyte(1)  # FILE_DISPOSITION_INFO.DeleteFile
        return bool(k32.SetFileInformationByHandle(ctypes.c_void_p(h), 4, ctypes.byref(flag), 1))
    finally:
        k32.CloseHandle(ctypes.c_void_p(h))


def folder():
    return os.path.join(game.need(), "Logs")


def read_file(state, path):
    """Reads what is new in one file; returns what became of it."""
    name = os.path.basename(path)
    st = os.stat(path)
    entry = state["files"].get(name)
    if entry is None or entry["born"] != st.st_ctime or st.st_size < entry["offset"]:
        entry = state["files"][name] = {"born": st.st_ctime, "offset": 0, "version": None, "advanced": False, "units": {}, "stopped": None}
    entry["stopped"] = None
    reader = Reader(state, name)
    with open(path, "rb") as f:
        f.seek(entry["offset"])
        for raw in f:
            if not raw.endswith(b"\n"):
                break
            text = raw.decode("utf-8", "replace")
            if not reader.line(text):
                entry["stopped"] = text.split("  ", 1)[-1].strip()[:80]
                break
            entry["offset"] += len(raw)
    if entry["stopped"] is None and entry["offset"] == st.st_size and delete_if_closed(path, st.st_size):
        del state["files"][name]
        return "read, and deleted: the game no longer had it open"
    if entry["stopped"]:
        return f"stopped at a layout not known here: {entry['stopped']} (LAYOUTS in tools/combatlog.py)"
    return "read"


def read():
    """Reads every log file's new lines; returns (state, what became of each file)."""
    state = load()
    logs = folder()
    names = sorted(n for n in os.listdir(logs) if n.startswith("WoWCombatLog") and n.endswith(".txt")) if os.path.isdir(logs) else []
    done = {n: read_file(state, os.path.join(logs, n)) for n in names}
    for gone in set(state["files"]) - set(names):
        del state["files"][gone]
    save(state)
    return state, done


def describe(npc, c):
    out = [f"{c['name'] or '?'} ({npc}): {c['kills']} kills seen"]
    if c["health"]:
        seen = ", ".join(f"{int(v):,} ({n} units)" for v, n in sorted(c["health"].items(), key=lambda kv: -kv[1]))
        out.append(f"  health, read in the advanced log: {seen}")
    if c["sums"]:
        s = c["sums"]
        out.append(f"  health, summed over {len(s)} kills followed from full: median {int(statistics.median(s)):,},"
                   f" from {min(s):,} to {max(s):,} (not exact: see the docstring)")
    if not c["health"] and not c["sums"]:
        out.append("  health: not known (no advanced line, no kill followed from full health)")
    if c["spells"]:
        out.append("  spells (begun casts / casts / auras applied):")
        for sid, (name, begun, cast, aura) in sorted(c["spells"].items(), key=lambda kv: -sum(kv[1][1:])):
            out.append(f"    {name} ({sid}): {begun} / {cast} / {aura}")
    return "\n".join(out)


def main(args):
    if not args or args[0] not in ("creature", "status") or (args[0] == "creature" and len(args) < 2):
        sys.exit(__doc__)
    state, done = read()
    if args[0] == "status":
        print(f"{folder()}: {len(done)} combat log files")
        for name, what in done.items():
            e = state["files"].get(name)
            at = (f", {e['offset']:,} bytes read, layout {e['version']}{' advanced' if e['advanced'] else ''},"
                  f" {len(e['units'])} units alive") if e else ""
            print(f"  {name}: {what}{at}")
        cs = state["creatures"]
        print(f"kept: {len(cs)} creatures, {sum(c['kills'] for c in cs.values())} kills,"
              f" {sum(1 for c in cs.values() if c['health'] or c['sums'])} with health ({STATE})")
    else:
        want = " ".join(args[1:]).lower()
        found = [(npc, c) for npc, c in state["creatures"].items()
                 if npc == want or (c["name"] or "").lower() == want]
        if not found:
            sys.exit(f"no creature {want!r} in the combat logs read")
        print("\n".join(describe(npc, c) for npc, c in found))


if __name__ == "__main__":
    main(sys.argv[1:])
