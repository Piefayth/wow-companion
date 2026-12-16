"""Read creature health, creature spells and successful player casts for the agent
and the Compendium. Addons cannot read the combat log on
Forever (player/research/data-harvest/fields.md); the file is written while the player has
it on: Harvest's "Write the combat log" (Options > AddOns > Harvest) turns it on at
every login, as /combatlog does.

    python -I tools/guard.py tools/combatlog.py creature <id|name>   one creature: health, kills, spells
    python -I tools/guard.py tools/combatlog.py status               the files, what is read, what is kept
    python -I tools/guard.py tools/combatlog.py read                 only the reading, silent unless it fails

Only `read` folds new whole lines into the index. The watcher (src/combatlog.rs)
runs it every 5 minutes while the game runs and once after it closes. Queries
read the last complete snapshot, even when the logs are unavailable.

Files: %WoW%\\_forever_\\Logs\\WoWCombatLog*.txt, only read, never changed or deleted: they
are the player's. The index keeps totals and digests of consumed prefixes, never raw lines.

Kept: %LOCALAPPDATA%\\wow-companion\\combatlog\\read.json, the offsets beside the results:
  block      the block size its digests were made with (BLOCK)
  files      per file: its offset, the digest of what is before it and the chain's link at
             its last whole block (BLOCK), its first line's hash, layout version, whether it
             is advanced, and the units met in it not yet dead
  playerCasts  last UTC day of a successful player cast per spell in Forever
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
none existed when this was written (2026-12-02). Tested by tools/test_combatlog.py.
"""
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
from functools import cache
import csv
from hashlib import sha256
import json
import os
import re
import statistics
import sys
from tempfile import NamedTemporaryFile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402

STATE = os.path.join(game.HOME, "combatlog", "read.json")

# per COMBAT_LOG_VERSION: the advanced block's length, and in a damage and a heal suffix
# the places of the amount and of its overkill or overhealing
RETAIL = {"block": 17, "damage": (0, 2), "heal": (0, 2)}
LAYOUTS = {20: RETAIL, 21: RETAIL, 22: RETAIL}
# Blizzard COMBAT_LOG_VERSION header fields for WoW Forever (version 22, PROJECT_ID 18).
FOREVER_COMBAT_LOG_VERSION = 22
FOREVER_PROJECT_ID = "18"
CLOCK_RE = re.compile(r"^(\d{1,2}):(\d{2}):(\d{2})(?:\.\d+)?([+-])(\d{1,2})(?::(\d{2}))?$")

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


def world_actor(fields, guid):
    """A GUID alone never proves control. Require the NPC bit and exclude ControlPlayer."""
    npc = creature_id(guid)
    if not npc:
        return None
    flags = [fields[i+2] for i in (1, 5) if fields[i] == guid and len(fields) > i+2]
    try:
        if flags and all(int(f, 16) & 0x300 == 0x200 for f in flags):
            return npc
    except ValueError:
        return None


def number(text):
    return int(float(text))


@cache
def utc_day(day, clock):
    month, date, year = map(int, day.split("/"))
    m = CLOCK_RE.match(clock)
    if not m:
        raise ValueError(f"unexpected combat log clock: {clock!r}")
    hour, minute, second = int(m.group(1)), int(m.group(2)), int(m.group(3))
    sign = 1 if m.group(4) == "+" else -1
    off_h, off_m = int(m.group(5)), int(m.group(6) or 0)
    tz = timezone(timedelta(hours=sign * off_h, minutes=sign * off_m))
    return datetime(year, month, date, hour, minute, second, tzinfo=tz).astimezone(timezone.utc).date().isoformat()


class Reader:
    """Fold a file into the private index, retaining no player identities."""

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
        stamp, sep, rest = text.partition("  ")
        if not sep:
            return True
        event = rest[:rest.find(",")]
        if event == "COMBAT_LOG_VERSION":
            head = rest.strip().split(",")
            version = int(head[1])
            if version not in LAYOUTS:
                return False
            self.file["version"] = version
            tags = dict(zip(head[2::2], head[3::2]))
            self.file["advanced"] = tags.get("ADVANCED_LOG_ENABLED") == "1"
            self.file["project"] = tags.get("PROJECT_ID")
            return True
        if event not in EVENTS:
            return True
        f = next(csv.reader([rest.rstrip("\r\n")]))
        layout = LAYOUTS.get(self.file["version"])
        if layout is None:
            return False
        source, dest = world_actor(f, f[1]), world_actor(f, f[5])
        if (event == "SPELL_CAST_SUCCESS" and f[1].startswith("Player-")
                and self.file["version"] == FOREVER_COMBAT_LOG_VERSION
                and self.file["project"] == FOREVER_PROJECT_ID):
            day, clock = stamp.split()
            at = utc_day(day, clock)
            casts = self.state["playerCasts"]
            casts[f[9]] = max(at, casts.get(f[9], ""))
        if event in SPELLS and source:
            c = self.creature(source, f[2])
            s = c["spells"].setdefault(f[9], [f[10], 0, 0, 0])
            s[1 + SPELLS[event]] += 1
        if event in DAMAGE or event in HEAL or event == "SPELL_CAST_SUCCESS":
            at = 9 + DAMAGE.get(event, 3)
            if self.file["advanced"]:
                if world_actor(f, f[at]):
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
            state = json.load(f)
            if state.get("ownership") == "npc" and state.get("block") == BLOCK and "playerCasts" in state:
                return state
    except FileNotFoundError:
        pass
    # Reindex from source lines: a cursor is useful only when the snapshot contains every fact
    # through it and uses the same digest chain.
    return {"ownership": "npc", "block": BLOCK, "files": {}, "creatures": {}, "playerCasts": {}}


@contextmanager
def writer(lock):
    """One writer for a complete publication. The OS releases it on exit."""
    if os.name == "nt":
        with os.fdopen(os.open(lock, os.O_CREAT | os.O_EXCL | os.O_TEMPORARY | os.O_WRONLY), "wb"):
            yield
    else:
        import fcntl
        with open(lock, "ab") as handle:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
            yield


def save(state):
    tmp = NamedTemporaryFile(dir=os.path.dirname(STATE), mode="w", encoding="utf-8", delete=False)
    try:
        with tmp:
            json.dump(state, tmp, separators=(",", ":"))
            tmp.flush()
            os.fsync(tmp.fileno())
        os.replace(tmp.name, STATE)
    finally:
        if os.path.exists(tmp.name):
            os.unlink(tmp.name)


def folder():
    return os.path.join(game.need(), "Logs")


# A prefix's digest is a chain: each whole block of BLOCK bytes hashed with the link before it,
# then the bytes past the last whole block hashed with the last link. It is a function of the
# bytes alone, so places_pack checks a prefix in one pass (prefix_hash), and a read resumes from
# the stored link, reading again only the part of the last block before its offset. BLOCK sets
# that most read again, per file per read; any size is exact, and another rebuilds the index (load).
BLOCK = 1 << 20


class Chain:
    def __init__(self, link=b""):
        self.link = link
        self.tail = bytearray()

    def update(self, data):
        self.tail += data
        whole = len(self.tail) - len(self.tail) % BLOCK
        if whole:
            with memoryview(self.tail) as view:
                for at in range(0, whole, BLOCK):
                    self.link = sha256(self.link + view[at:at + BLOCK]).digest()
            del self.tail[:whole]

    def hexdigest(self):
        return sha256(self.link + self.tail).hexdigest()


def prefix_hash(src, size, chain=None):
    """The digest of src's next `size` bytes, continuing `chain` when given."""
    if not isinstance(size, int) or size < 0:
        raise ValueError(f"{src.name}: invalid cursor")
    chain = chain or Chain()
    while size:
        data = src.read(min(size, BLOCK))
        if not data:
            raise ValueError(f"{src.name} is shorter than its indexed prefix")
        chain.update(data)
        size -= len(data)
    return chain


def read_file(state, path):
    """Resume the exact prefix. A different timestamped header starts another generation. Under one
    header the game only appends, so what was folded stays as it was read: only the part of its last
    block before the offset is read again, to resume the digest, and it must still match."""
    name = os.path.basename(path)
    with open(path, "rb") as src:
        first = src.readline()
        if not first.endswith(b"\n"):
            return "no complete header"
        header = sha256(first).hexdigest()
        entry = state["files"].get(name)
        if entry and entry["header"] != header:
            history = state.setdefault("history", {}).setdefault(name, {})
            history[entry["header"]] = entry
            entry = history.pop(header, None)
        if entry is None:
            entry = {"offset": 0, "link": "", "version": None, "advanced": False, "units": {}}
        start = entry["offset"] - entry["offset"] % BLOCK
        src.seek(start)
        digest = prefix_hash(src, entry["offset"] - start, Chain(bytes.fromhex(entry["link"])))
        if "header" in entry and entry["digest"] != digest.hexdigest():
            raise ValueError(f"{name}: indexed prefix changed under the same header")
        entry.update(header=header, stopped=None)
        state["files"][name] = entry
        reader = Reader(state, name)
        for raw in src:
            if not raw.endswith(b"\n"):
                break
            text = raw.decode("utf-8", errors="replace")
            if not reader.line(text):
                entry["stopped"] = text.split("  ", 1)[-1].strip()[:80]
                break
            digest.update(raw)
            entry["offset"] += len(raw)
        entry.update(link=digest.link.hex(), digest=digest.hexdigest())
    if entry["stopped"]:
        return f"stopped at a layout not known here: {entry['stopped']} (LAYOUTS in tools/combatlog.py)"
    return "read"


def read():
    """Keep absent files' cursors. A failed listing or fold publishes nothing."""
    os.makedirs(os.path.dirname(STATE), exist_ok=True)
    with writer(STATE + ".lock"):
        state = load()
        logs = folder()
        try:
            names = os.listdir(logs)
        except FileNotFoundError:
            return state, {}
        done = {n: read_file(state, os.path.join(logs, n)) for n in sorted(names)
                if n.startswith("WoWCombatLog") and n.endswith(".txt")}
        if done:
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
    if not args or args[0] not in ("creature", "status", "read") or (args[0] == "creature" and len(args) < 2):
        sys.exit(__doc__)
    if args[0] == "read":
        _, done = read()
        for name, what in done.items():
            if what != "read":
                sys.exit(f"{name}: {what}")
        return
    state = load()
    if args[0] == "status":
        print(f"{len(state['files'])} indexed combat log files")
        for name, e in sorted(state["files"].items()):
            print(f"  {name}: {e['offset']:,} bytes read, layout {e['version']}{' advanced' if e['advanced'] else ''},"
                  f" {len(e['units'])} units alive, {e['stopped'] or 'read'}")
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
