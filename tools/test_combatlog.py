"""combatlog.py on made-up lines in retail's documented layout (version 22), plain and
advanced:
    python -I tools/guard.py tools/test_combatlog.py"""
import io
import os
import sys
import tempfile
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import combatlog  # noqa: E402
from make_profession_spells import player_casts

TS = "12/2/2026 20:31:03.123-5  "
ME = ["Player-1-0A1B2C3D", "Me-Realm", "0x511", "0x0"]
OTHER = ["Player-1-0A1B2C3E", "Someone-Realm", "0x548", "0x0"]
NOBODY = ["0000000000000000", "nil", "0x80000000", "0x80000000"]
HEADER = TS + "COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,0,BUILD_VERSION,11.2.0,PROJECT_ID,1\n"
ADVANCED = HEADER.replace("ADVANCED_LOG_ENABLED,0", "ADVANCED_LOG_ENABLED,1")


def mob(npc, spawn, name="Kobold Vermin"):
    return [f"Creature-0-4372-0-17-{npc}-{spawn:010X}", name, "0xa48", "0x0"]


def text(fields):
    return TS + ",".join(f'"{f}"' if "," in f or " " in f else f for f in fields) + "\n"


def block(unit, cur, most):
    return [unit[0], "0000000000000000", str(cur), str(most), "0", "0", "0", "0", "1", "0", "0", "0",
            "-8829.37", "621.26", "84", "3.8930", "10"]


def hit(src, dst, amount, overkill=-1, adv=None, swing=False):
    prefix = [] if swing else ["1464", "Arcane Shot", "0x40"]
    event = "SWING_DAMAGE" if swing else "SPELL_DAMAGE"
    suffix = [str(amount), str(amount), str(overkill), "1", "0", "0", "0", "nil", "nil", "nil", "ST"]
    return text([event] + src + dst + prefix + (adv or []) + suffix)


def heal(src, dst, amount, over=0, adv=None):
    return text(["SPELL_HEAL"] + src + dst + ["2061", "Flash Heal", "0x2"] + (adv or [])
                + [str(amount), str(amount), str(over), "0", "nil"])


def died(dst):
    return text(["UNIT_DIED"] + NOBODY + dst + ["0", "0"])


def spell(event, src, dst, sid, name, adv=None):
    extra = ["DEBUFF"] if event == "SPELL_AURA_APPLIED" else []
    return text([event] + src + dst + [sid, name, "0x1"] + (adv or []) + extra)


def run(lines, header=HEADER):
    state = {"files": {"f": {"offset": 0, "version": None, "advanced": False, "units": {}}}, "creatures": {}}
    r = combatlog.Reader(state, "f")
    for line in [header] + lines:
        assert r.line(line), line
    assert state["files"]["f"]["advanced"] == (header == ADVANCED)
    run.units = state["files"]["f"]["units"]
    return state["creatures"]


def check():
    state = {"files": {"f": {"units": {}}}, "creatures": {}, "playerCasts": {}}
    reader = combatlog.Reader(state, "f")
    for header, sid in ((HEADER, "10"), (HEADER.replace("PROJECT_ID,1", "PROJECT_ID,18"), "11")):
        assert reader.line(header)
        assert reader.line(spell("SPELL_CAST_SUCCESS", OTHER, NOBODY, sid, "Craft"))
        assert reader.line(spell("SPELL_CAST_START", ME, NOBODY, "12", "Craft"))
        assert reader.line(spell("SPELL_CAST_SUCCESS", mob(100, 1), ME, "13", "Craft"))
    assert state["playerCasts"] == {"11": "2026-12-03"}
    assert combatlog.utc_day("1/1/2026", "00", "+2") == "2025-12-31"

    # plain: damage less overkill, less healing; others' damage counts the same
    a = mob(100, 1, "Kobold, the Vermin")
    c = run([
        spell("SPELL_AURA_APPLIED", ME, a, "1130", "Hunter's Mark"),  # no change of health
        hit(ME, a, 300), hit(OTHER, a, 300, swing=True),
        heal(mob(101, 9), a, 250, over=50),
        hit(ME, a, 500, overkill=100), died(a),
    ])["100"]
    assert c["name"] == "Kobold, the Vermin" and c["kills"] == 1, c
    assert c["sums"] == [800], c  # 300 + 300 + 400 taken, 200 healed
    assert run.units == {}, "a dead unit is forgotten"

    # healed before any damage: it was hurt before; the kill counts, its sum does not
    b = mob(100, 2)
    c = run([heal(mob(101, 9), b, 100), hit(ME, b, 900, overkill=0), died(b)])["100"]
    assert c["kills"] == 1 and c["sums"] == [], c
    # a heal that changed nothing (all overhealing) leaves it followed from full
    c = run([heal(mob(101, 9), b, 100, over=100), hit(ME, b, 900, overkill=50), died(b)])["100"]
    assert c["sums"] == [850], c

    # killed outright: no sum
    c = run([hit(ME, b, 100), text(["SPELL_INSTAKILL"] + ME + b + ["5", "Death Touch", "0x1"]), died(b)])["100"]
    assert c["kills"] == 1 and c["sums"] == [], c

    # advanced: max health read once per unit, even hurt when first met; the suffix past it;
    # a block about a player, or about no unit (all zeros), adds nothing
    one, two = mob(200, 1, "Defias Thug"), mob(200, 2, "Defias Thug")
    c = run([
        hit(ME, one, 300, adv=block(one, 400, 1000)),  # already hurt: 600 gone before the log
        hit(ME, one, 500, overkill=100, adv=block(one, 0, 1000)), died(one),
        hit(two, ME, 50, adv=block(two, 1000, 1000), swing=True),  # a swing's block: the attacker
        hit(ME, two, 700, adv=block(two, 300, 1000)),
        heal(two, two, 200, adv=block(NOBODY, 0, 0)),
        hit(ME, two, 600, overkill=100, adv=block(ME, 5000, 5000)), died(two),
    ], ADVANCED)["200"]
    assert c["health"] == {"1000": 2}, c
    assert c["kills"] == 2 and c["sums"] == [700, 1000], c  # the first was hurt before: low

    for flags in ("0x1101", "0x300", "0", "nil"):
        controlled = mob(301, 1)
        controlled[2] = flags
        assert not run([spell("SPELL_CAST_SUCCESS", controlled, ME, "9672", "Frostbolt", block(controlled, 1, 1)),
                        died(controlled)], ADVANCED)
    # a creature's spells, as source only
    t = mob(300, 1, "Murloc Tidehunter")
    c = run([
        spell("SPELL_CAST_START", t, NOBODY, "9672", "Frostbolt"),
        spell("SPELL_CAST_SUCCESS", t, ME, "9672", "Frostbolt", adv=block(t, 500, 500)),
        spell("SPELL_CAST_START", t, NOBODY, "9672", "Frostbolt"),
        spell("SPELL_AURA_APPLIED", t, t, "6268", "Rushing Charge"),
        spell("SPELL_AURA_APPLIED", ME, t, "1130", "Hunter's Mark"),
    ], ADVANCED)["300"]
    assert c["spells"] == {"9672": ["Frostbolt", 2, 1, 0], "6268": ["Rushing Charge", 0, 0, 1]}, c
    assert c["health"] == {"500": 1}, c

    # an unknown layout: read no further
    state = {"files": {"f": {"offset": 0, "version": None, "advanced": False, "units": {}}}, "creatures": {}}
    r = combatlog.Reader(state, "f")
    assert not r.line(TS + "COMBAT_LOG_VERSION,9,ADVANCED_LOG_ENABLED,0,BUILD_VERSION,1.15.0,PROJECT_ID,2\n")
    assert not r.line(hit(ME, a, 1))  # no version read yet


def check_files():
    with tempfile.TemporaryDirectory() as d:
        path = os.path.join(d, "WoWCombatLog-120226_203103.txt")
        k = mob(100, 7)
        whole = HEADER + hit(ME, k, 400) + hit(ME, k, 700, overkill=100)
        with open(path, "w", encoding="utf-8", newline="") as f:
            f.write(whole + died(k)[:-12])  # the game is mid-line
        held = open(path, "rb")  # the game holds it open
        state = {"files": {}, "creatures": {}}
        assert combatlog.read_file(state, path) == "read"
        assert state["files"][os.path.basename(path)]["offset"] == len(whole.encode())
        assert state["creatures"] == {}
        with open(path, "a", encoding="utf-8", newline="") as f:
            f.write(died(k)[-12:])
        assert combatlog.read_file(state, path) == "read", "held open: kept"
        assert state["creatures"]["100"]["sums"] == [1000]
        held.close()
        # the player's file: read, never deleted, even once closed and fully read
        assert combatlog.read_file(state, path) == "read"
        assert os.path.exists(path)
        # a file stopped at an unknown layout is kept, and read again once known
        path = os.path.join(d, "WoWCombatLog-old.txt")
        with open(path, "w", encoding="utf-8", newline="") as f:
            f.write(TS + "COMBAT_LOG_VERSION,9,ADVANCED_LOG_ENABLED,0\n")
        assert combatlog.read_file(state, path).startswith("stopped")
        assert combatlog.read_file(state, path).startswith("stopped"), "unchanged and still unknown"
        assert os.path.exists(path)
        with patch.dict(combatlog.LAYOUTS, {9: combatlog.RETAIL}):
            assert combatlog.read_file(state, path) == "read"
        assert state["files"]["WoWCombatLog-old.txt"]["version"] == 9


class Counted(io.FileIO):
    """A file that counts the bytes read from disk."""
    read_bytes = 0

    def readinto(self, b):
        n = super().readinto(b)
        Counted.read_bytes += n or 0
        return n


def counted_open(path, mode="r", **kw):
    assert mode == "rb", mode
    return io.BufferedReader(Counted(path, "rb"))


def check_chain():
    """A read resumes the digest at its last whole block: after each read it is the one-pass digest
    places_pack checks, blocks ending mid-line included, and a read of a file grown by nothing reads
    again no more than its last block."""
    with tempfile.TemporaryDirectory() as d, patch.object(combatlog, "BLOCK", 64):
        path = os.path.join(d, "WoWCombatLog-chain.txt")
        state = {"files": {}, "creatures": {}}
        k = mob(100, 9)
        lines = [HEADER] + [hit(ME, k, n) for n in range(1, 400)]
        with open(path, "w", encoding="utf-8", newline="") as f:
            for n, line in enumerate(lines):
                f.write(line)
                f.flush()
                if n % 7 == 0:
                    combatlog.read_file(state, path)
                    entry = state["files"]["WoWCombatLog-chain.txt"]
                    with open(path, "rb") as src:
                        assert entry["digest"] == combatlog.prefix_hash(src, entry["offset"]).hexdigest()
        combatlog.read_file(state, path)
        # the header line, the last block, and the end found: each at most a buffer more
        most = len(HEADER) + combatlog.BLOCK + 3 * io.DEFAULT_BUFFER_SIZE
        assert os.path.getsize(path) > 2 * most
        Counted.read_bytes = 0
        with patch.object(combatlog, "open", counted_open, create=True):
            assert combatlog.read_file(state, path) == "read"
        assert Counted.read_bytes <= most, Counted.read_bytes
        # a byte changed before the last whole block: the read trusts the game's append, and the
        # one-pass check (places_pack's) refuses the prefix
        entry = state["files"]["WoWCombatLog-chain.txt"]
        raw, at = Path(path).read_bytes(), len(HEADER) + 10
        Path(path).write_bytes(raw[:at] + bytes([raw[at] ^ 1]) + raw[at + 1:])
        assert combatlog.read_file(state, path) == "read"
        with open(path, "rb") as src:
            assert entry["digest"] != combatlog.prefix_hash(src, entry["offset"]).hexdigest()
        # one changed in the part of the last block before the offset: the read refuses it
        assert entry["offset"] % combatlog.BLOCK, "the fixture ends inside a block"
        Path(path).write_bytes(raw[:entry["offset"] - 2] + b"#" + raw[entry["offset"] - 1:])
        try:
            combatlog.read_file(state, path)
        except ValueError:
            pass
        else:
            raise AssertionError("a changed block before the offset was not caught")


def check_shape():
    """An index whose digests were made another way is rebuilt from the logs, not resumed."""
    with tempfile.TemporaryDirectory() as tmp:
        state = Path(tmp, "read.json")
        state.write_text('{"ownership": "npc", "files": {"f": {"offset": 9, "sha256": ""}}, "creatures": {"1": {}}}')
        with patch.object(combatlog, "STATE", str(state)):
            assert combatlog.load() == {"ownership": "npc", "block": combatlog.BLOCK, "files": {}, "creatures": {}, "playerCasts": {}}


def check_snapshot():
    with tempfile.TemporaryDirectory() as tmp:
        log = Path(tmp) / "log"
        head = "t  COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,0,BUILD_VERSION,1.60.1,PROJECT_ID,"
        cast = 't  SPELL_CAST_SUCCESS,Player-1,"Test",0,0,0,nil,0,0,'
        log.write_text("\n".join([cast+"1,x", head+"18", cast+"2,x", cast.replace("Player-", "Creature-")+"3,x",
                                  cast.replace("SUCCESS","FAILED")+"4,x",head+"1",cast+"5,x"])+"\n")
        assert player_casts([log]) == {2}
        state = Path(tmp, "read.json")
        logs = Path(tmp, "logs")
        logs.mkdir()
        path = logs / "WoWCombatLog-test.txt"
        raw = (HEADER + died(mob(101, 1, "Éclair"))).encode()
        path.write_bytes(raw)
        with patch.object(combatlog, "STATE", str(state)), patch.object(combatlog, "folder", return_value=str(logs)):
            original, _ = combatlog.read()
            snapshot = state.read_bytes()
            assert original["creatures"]["101"]["kills"] == 1
            with combatlog.writer(str(state) + ".lock"):
                try:
                    combatlog.read()
                except OSError:
                    pass
                else:
                    raise AssertionError("two writers acquired the index")
                with redirect_stdout(StringIO()), patch.object(combatlog, "read", side_effect=AssertionError):
                    combatlog.main(["status"])
                    combatlog.main(["creature", "101"])
            logs.rename(Path(tmp, "away"))
            assert combatlog.read()[0] == original
            with patch.object(os, "listdir", side_effect=PermissionError):
                try:
                    combatlog.read()
                except PermissionError:
                    pass
                else:
                    raise AssertionError("unreadable input was treated as empty")
            assert state.read_bytes() == snapshot
            logs.mkdir()
            assert combatlog.read()[0] == original
            path.write_bytes(raw)
            assert combatlog.read()[0] == original
            path.write_bytes(HEADER.encode())
            try:
                combatlog.read()
            except ValueError:
                pass
            else:
                raise AssertionError("a truncated prefix was counted again")
            assert state.read_bytes() == snapshot
            path.write_bytes(raw.replace(b"20:31", b"20:32"))
            assert combatlog.read()[0]["creatures"]["101"]["kills"] == 2
            path.write_bytes(raw)
            assert combatlog.read()[0]["creatures"]["101"]["kills"] == 2
            # Non-UTF-8 byte in a combat log line (e.g. legacy 0xDA) must not crash reading
            bad = logs / "WoWCombatLog-badbyte.txt"
            bad.write_bytes(HEADER.encode() + died(mob(102, 1, "X")).encode().replace(b"X", b"\xda"))
            assert combatlog.read()[0]["creatures"]["102"]["kills"] == 1


check_snapshot()
check()
check_files()
check_chain()
check_shape()
print("combatlog: ok")
