"""Shared Forever item census and availability queries. CLI: tools/items.py.

    import itemdb
    itemdb.get(i)        its Item (below), None when nothing names it
    itemdb.state(i)      live, refused, silent, shipped-unasked or unknown
    itemdb.name(i)       its name, None when none is known
    itemdb.named(text)   the IDs named exactly that, any case
    itemdb.resolve(text) an ID's digits, else named(), else the first 10 whose name holds it
    itemdb.every()       {id: Item}
    itemdb.source()      what the census was made from: the client's version, the cache's build and
                        time (or why it was not read), when the probe finished
    itemdb.effects()     [(item id or None, ItemEffect row)]: what using or reading an item casts
    itemdb.item_effects(i)  structured Equip/Use/Proc/Learn effects for item i
    itemdb.item_set(set_id) set name, member item IDs, and set bonus thresholds/spells
    itemdb.stats(i)      resolved base armor, stats, resistances, weapon damage/speed, set, effects
                        and source provenance/limits from ItemSparse + client CASC tables
    itemdb.compare(worn_ids, proposed_ids)
                        aggregate stat/armor/resistance/set comparison and deltas for 1+ items

Three sources, best last:
  shipped   the client's ItemSparse and Item tables (tools/gamedata.py), plus local CASC DB2 stat,
            armor, damage and set tables (RandPropPoints, ArmorLocation, ItemArmor*, ItemDamage*,
            ItemSet, ItemSetSpell) when the installed client's storage is present
  cache     the game's own record of what the server sent (gamedata.hotfixes: DBCache.bin, as of
            the game's last write of it): a row served there is the server's and stands over the
            shipped one, read by the table's layout; it also holds rows the client never shipped
            (Bracers of the Eclipse, Twig of the World Tree: hotfix items) and the rows the
            server refused
  probe     the ItemProbe module (player/modules/ItemProbe.lua): asked the server for every item ID
            the client has; saved in the Agent's save at a reload; its answer is the item's quality
States: live (the server served its data), refused (asked; the server would not), silent (asked;
no answer), shipped-unasked (only in the client's files), unknown (nowhere). Live proves a definition, not an obtainable item; a refused item can still be one other players hold (a quest's, hidden from
the character that asked), so a name is a name whatever the state.

An Item's fields are None when no source says them (never 0 for unknown): name, quality, level
(item level), required_level, inventory (InventoryType), sell and buy (copper), stack, bonding,
skill and skill_rank (the profession it needs), cls and sub (ClassID, SubclassID), icon (its
IconFileDataID), why (where its state came from), name_from ("server": the cache's row, "client": the
shipped table, None: no name), plus extended gear fields: delay (ItemDelay ms), dmg_variance,
dmg_type, item_set, container_slots, allowable_class, min_faction, min_reputation, start_quest,
lock_id, max_count, limit_category, description, stat_allocs, sockets, flags.

The whole census is kept in %LOCALAPPDATA%\\wow-companion\\items\\<build>.pickle and made again when
the build, the client's DBCache.bin, CASC build info or the probe's save changes.
"""
import bisect
import collections
import glob
import hashlib
import json
import math
from functools import lru_cache
import os
import pickle
import re
import struct
import sys
import time
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gamedata  # noqa: E402
import game  # noqa: E402

ITEMSPARSE, ITEM = 0x919BE54E, 0x50238EC2  # the tables' DB2 hashes, as DBCache.bin names them
ITEMSET_HASH, ITEMSETSPELL_HASH = 0x8E741A98, 0x8645BB79
SPARSE_COLS = (("name", "Display_lang"), ("quality", "OverallQualityID"), ("level", "ItemLevel"),
               ("required_level", "RequiredLevel"), ("inventory", "InventoryType"), ("sell", "SellPrice"),
               ("buy", "BuyPrice"), ("stack", "Stackable"), ("bonding", "Bonding"), ("skill", "RequiredSkill"),
               ("skill_rank", "RequiredSkillRank"))
SPARSE_EXTRA_COLS = (
    ("delay", "ItemDelay"), ("dmg_variance", "DmgVariance"), ("dmg_type", "DamageType"),
    ("item_set", "ItemSet"), ("container_slots", "ContainerSlots"), ("allowable_class", "AllowableClass"),
    ("min_faction", "MinFactionID"), ("min_reputation", "MinReputation"), ("start_quest", "StartQuestID"),
    ("lock_id", "LockID"), ("max_count", "MaxCount"), ("limit_category", "LimitCategory"),
    ("description", "Description_lang"),
)
SPARSE_FLOAT_COLS = {"DmgVariance"}
SPARSE_STR_COLS = {"Display_lang", "Description_lang"}
SPARSE_ARRAY_COLS = (
    tuple("StatModifier_bonusStat_%d" % k for k in range(10))
    + tuple("StatPercentEditor_%d" % k for k in range(10))
    + tuple("StatPercentageOfSocket_%d" % k for k in range(10))
    + tuple("SocketType_%d" % k for k in range(3))
    + tuple("Flags_%d" % k for k in range(5))
)
ITEM_COLS = (("cls", "ClassID"), ("sub", "SubclassID"), ("icon", "IconFileDataID"))
_EXTRA_FIELDS = tuple(f for f, _ in SPARSE_EXTRA_COLS) + ("stat_allocs", "sockets", "flags")
Item = collections.namedtuple(
    "Item",
    ("id", "state") + tuple(f for f, _ in SPARSE_COLS + ITEM_COLS) + ("why", "name_from") + _EXTRA_FIELDS,
    defaults=(None,) * (1 + len(_EXTRA_FIELDS)),
)
SCHEMA = 3  # the kept census's shape; a change to it or to how it is made goes up by one

# Local client CASC DB2 files (FileDataID, expected WDC5 table_hash)
_CASC_TABLES = {
    "ArmorLocation": (1284818, 0xB1911544),
    "ItemArmorQuality": (1283021, 0xB94A5807),
    "ItemArmorTotal": (1283022, 0x029D50FE),
    "ItemArmorShield": (1277741, 0xFFBB8DC2),
    "ItemDamageOneHand": (1277743, 0xE0A6BB08),
    "ItemDamageOneHandCaster": (1277739, 0xF2972767),
    "ItemDamageTwoHand": (1277738, 0xD8C5FD43),
    "ItemDamageTwoHandCaster": (1277742, 0x80A1A0FA),
    "ItemDamageRanged": (6156256, 0x30E32F7A),
    "ItemDamageWand": (6156258, 0xC2C866AF),
    "ItemDamageThrown": (6156257, 0x72FD7ADB),
    "RandPropPoints": (1310245, 0x5D8CEFA6),
    "ItemSet": (1343609, ITEMSET_HASH),
    "ItemSetSpell": (1314689, ITEMSETSPELL_HASH),
}

# Enum.BonusStatIndex -> (WoW global stat token, readable label)
BONUS_STAT_META = {
    0: ("ITEM_MOD_MANA_SHORT", "Mana"),
    1: ("ITEM_MOD_HEALTH_SHORT", "Health"),
    3: ("ITEM_MOD_AGILITY_SHORT", "Agility"),
    4: ("ITEM_MOD_STRENGTH_SHORT", "Strength"),
    5: ("ITEM_MOD_INTELLECT_SHORT", "Intellect"),
    6: ("ITEM_MOD_SPIRIT_SHORT", "Spirit"),
    7: ("ITEM_MOD_STAMINA_SHORT", "Stamina"),
    12: ("ITEM_MOD_DEFENSE_SKILL_RATING_SHORT", "Defense"),
    13: ("ITEM_MOD_DODGE_RATING_SHORT", "Dodge"),
    14: ("ITEM_MOD_PARRY_RATING_SHORT", "Parry"),
    15: ("ITEM_MOD_BLOCK_RATING_SHORT", "Block"),
    16: ("ITEM_MOD_HIT_MELEE_RATING_SHORT", "Melee Hit"),
    17: ("ITEM_MOD_HIT_RANGED_RATING_SHORT", "Ranged Hit"),
    18: ("ITEM_MOD_HIT_SPELL_RATING_SHORT", "Spell Hit"),
    19: ("ITEM_MOD_CRIT_MELEE_RATING_SHORT", "Melee Crit"),
    20: ("ITEM_MOD_CRIT_RANGED_RATING_SHORT", "Ranged Crit"),
    21: ("ITEM_MOD_CRIT_SPELL_RATING_SHORT", "Spell Crit"),
    31: ("ITEM_MOD_HIT_RATING_SHORT", "Hit"),
    32: ("ITEM_MOD_CRIT_RATING_SHORT", "Crit"),
    35: ("ITEM_MOD_RESILIENCE_RATING_SHORT", "Resilience"),
    36: ("ITEM_MOD_HASTE_RATING_SHORT", "Haste"),
    37: ("ITEM_MOD_EXPERTISE_RATING_SHORT", "Expertise"),
    38: ("ITEM_MOD_ATTACK_POWER_SHORT", "Attack Power"),
    39: ("ITEM_MOD_RANGED_ATTACK_POWER_SHORT", "Ranged Attack Power"),
    40: ("ITEM_MOD_VERSATILITY", "Versatility"),
    41: ("ITEM_MOD_SPELL_HEALING_DONE_SHORT", "Healing Power"),
    42: ("ITEM_MOD_SPELL_DAMAGE_DONE_SHORT", "Spell Damage"),
    43: ("ITEM_MOD_MANA_REGENERATION_SHORT", "Mana per 5 sec"),
    44: ("ITEM_MOD_ARMOR_PENETRATION_RATING_SHORT", "Armor Penetration"),
    45: ("ITEM_MOD_SPELL_POWER_SHORT", "Spell Power"),
    46: ("ITEM_MOD_HEALTH_REGEN_SHORT", "Health per 5 sec"),
    47: ("ITEM_MOD_SPELL_PENETRATION_SHORT", "Spell Penetration"),
    48: ("ITEM_MOD_BLOCK_VALUE_SHORT", "Block Value"),
    49: ("ITEM_MOD_MASTERY_RATING_SHORT", "Mastery"),
    50: ("ITEM_MOD_EXTRA_ARMOR_SHORT", "Bonus Armor"),
    51: ("RESISTANCE2_NAME", "Fire Resistance"),
    52: ("RESISTANCE4_NAME", "Frost Resistance"),
    53: ("RESISTANCE1_NAME", "Holy Resistance"),
    54: ("RESISTANCE5_NAME", "Shadow Resistance"),
    55: ("RESISTANCE3_NAME", "Nature Resistance"),
    56: ("RESISTANCE6_NAME", "Arcane Resistance"),
    83: ("ITEM_MOD_PHYSICAL_DAMAGE_DONE_SHORT", "Physical Damage"),
    84: ("ITEM_MOD_HOLY_DAMAGE_DONE_SHORT", "Holy Damage"),
    85: ("ITEM_MOD_FIRE_DAMAGE_DONE_SHORT", "Fire Damage"),
    86: ("ITEM_MOD_NATURE_DAMAGE_DONE_SHORT", "Nature Damage"),
    87: ("ITEM_MOD_FROST_DAMAGE_DONE_SHORT", "Frost Damage"),
    88: ("ITEM_MOD_SHADOW_DAMAGE_DONE_SHORT", "Shadow Damage"),
    89: ("ITEM_MOD_ARCANE_DAMAGE_DONE_SHORT", "Arcane Damage"),
    90: ("ITEM_MOD_TWOHANDED_AXES_SKILL_SHORT", "Two-Handed Axes Skill"),
    91: ("ITEM_MOD_TWOHANDED_MACES_SKILL_SHORT", "Two-Handed Maces Skill"),
    92: ("ITEM_MOD_TWOHANDED_SWORDS_SKILL_SHORT", "Two-Handed Swords Skill"),
    93: ("ITEM_MOD_AXES_SKILL_SHORT", "Axes Skill"),
    94: ("ITEM_MOD_BOWS_SKILL_SHORT", "Bows Skill"),
    95: ("ITEM_MOD_CROSSBOWS_SKILL_SHORT", "Crossbows Skill"),
    96: ("ITEM_MOD_DAGGERS_SKILL_SHORT", "Daggers Skill"),
    97: ("ITEM_MOD_DUAL_WIELD_SKILL_SHORT", "Dual Wield Skill"),
    98: ("ITEM_MOD_FIST_WEAPONS_SKILL_SHORT", "Fist Weapons Skill"),
    99: ("ITEM_MOD_GUNS_SKILL_SHORT", "Guns Skill"),
    100: ("ITEM_MOD_MACES_SKILL_SHORT", "Maces Skill"),
    101: ("ITEM_MOD_POLEARMS_SKILL_SHORT", "Polearms Skill"),
    102: ("ITEM_MOD_STAVES_SKILL_SHORT", "Staves Skill"),
    103: ("ITEM_MOD_SWORDS_SKILL_SHORT", "Swords Skill"),
    104: ("ITEM_MOD_THROWN_SKILL_SHORT", "Thrown Skill"),
    105: ("ITEM_MOD_WANDS_SKILL_SHORT", "Wands Skill"),
    124: ("ITEM_MOD_SPELL_RESISTANCE_ALL_SCHOOLS_SHORT", "All Resistances"),
}
RESISTANCE_STAT_IDS = {51, 52, 53, 54, 55, 56, 124}
_RPP_SLOT_INDEX = {
    1: 0, 5: 0, 7: 0, 17: 0, 20: 0,
    3: 1, 6: 1, 8: 1, 10: 1, 12: 1,
    2: 2, 9: 2, 11: 2, 14: 2, 16: 2, 23: 2,
    13: 3, 21: 3, 22: 3,
    15: 4, 25: 4, 26: 4, 28: 4,
}
_TRIGGER_NAMES = {0: "Use", 1: "Equip", 2: "Chance on hit", 4: "Soulstone", 5: "No delay", 6: "Learn"}
_CASTER_WEAPON_FLAG4 = 0x100


def probe_files():
    # modules save in the Agent's save since 2026-12-04 (WowCompanionModulesDB); Core's held them before
    game_dir = game.client() or ""
    return sorted(glob.glob(os.path.join(game_dir, "WTF", "Account", "*", "SavedVariables", "WowCompanion_Agent.lua"))
                  + glob.glob(os.path.join(game_dir, "WTF", "Account", "*", "SavedVariables", "WowCompanion.lua")))


def read_probe(files=None):
    """({item id: quality, -1 refused, -2 silent}, when it finished) from the ItemProbe module's
    saved table, the newest save holding one."""
    found = []
    for f in probe_files() if files is None else files:
        text = open(f, encoding="utf-8", errors="replace").read()
        if '["ItemProbe"]' in text:
            found.append((os.path.getmtime(f), text))
    if not found:
        return {}, None
    text = max(found)[1]
    i = text.find('["ItemProbe"]')
    s = re.search(r'\["s"\] = "([^"]*)"', text[i:i + 4000000])
    done = re.search(r'\["done"\] = "([^"]+)"', text[i:i + 4000000])
    pairs = re.findall(r"(\d+)=(-?\d+)", s.group(1)) if s else []
    return {int(a): int(b) for a, b in pairs}, done and done.group(1)


def served(table, name, client):
    """({id: (status, row or None)}, the cache's build, why it was not read or None) of a table's rows
    in the client's cache, each served row read by the table's layout for the client's version: a
    cache of another build (written by a client since updated) is not read, its layout unknown."""
    rows, build = gamedata.hotfixes(table)
    if build is not None and build != gamedata.version(client)[-1]:
        return {}, build, "the cache is of build %d, the client %s: not read until the game writes it again" % (build, client)
    fields = gamedata.layout(name, client) if any(s == gamedata.SERVED for s, _ in rows.values()) else None
    return {i: (s, gamedata.record(fields, data) if s == gamedata.SERVED else None) for i, (s, data) in rows.items()}, build, None


def effects():
    """[(item id, its ItemEffect row)]: every effect of using, reading or equipping an item (TriggerType:
    0 use, 6 learn...; SpellID, Charges, CoolDownMSec, CategoryCoolDownMSec, SpellCategoryID), in the
    client's ItemXItemEffect order, then the effects no item names (item None); the client's shipped
    rows, their values as the table gives them (strings)."""
    rows = {r["ID"]: r for r in gamedata.table("ItemEffect")}
    out, named = [], set()
    for r in gamedata.table("ItemXItemEffect"):
        if r["ItemEffectID"] in rows:
            out.append((int(r["ItemID"]), rows[r["ItemEffectID"]]))
            named.add(r["ItemEffectID"])
    return out + [(None, r) for i, r in rows.items() if i not in named]


def _num(val, col):
    if val is None or val == "":
        return None
    if col in SPARSE_STR_COLS or col.endswith("_lang"):
        return val
    if col in SPARSE_FLOAT_COLS:
        return float(val)
    return int(val)


def shipped(name, cols, extra=()):
    """{id: row} of a shipped table, the census's columns only, its numbers as numbers."""
    wanted = [c for _, c in cols] + list(extra)
    return {int(r["ID"]): {c: _num(r.get(c), c) for c in wanted if c in r}
            for r in gamedata.table(name)}


def fields(row, cols):
    return tuple((row.get(c) or None) if f in ("name", "description") else row.get(c) for f, c in cols) if row else (None,) * len(cols)


def _sparse_extras(row):
    if not row:
        return (None,) * (len(SPARSE_EXTRA_COLS) + 3)
    scalars = fields(row, SPARSE_EXTRA_COLS)
    has_alloc = any(("StatModifier_bonusStat_%d" % k) in row for k in range(10))
    if has_alloc:
        allocs = []
        for k in range(10):
            bt = row.get("StatModifier_bonusStat_%d" % k)
            pe = row.get("StatPercentEditor_%d" % k)
            sp = row.get("StatPercentageOfSocket_%d" % k) or 0
            if bt is not None and bt >= 0 and pe:
                allocs.append((int(bt), int(pe), float(sp)))
        stat_allocs = tuple(allocs)
    else:
        stat_allocs = None
    has_sock = any(("SocketType_%d" % k) in row for k in range(3))
    sockets = tuple(int(row["SocketType_%d" % k]) for k in range(3) if row.get("SocketType_%d" % k)) if has_sock else None
    has_flags = any(("Flags_%d" % k) in row for k in range(5))
    flags = tuple(int(row.get("Flags_%d" % k) or 0) for k in range(5)) if has_flags else None
    return scalars + (stat_allocs, sockets, flags)


def census(sparse, item, cache_sparse, cache_item, probe):
    """{id: Item} from the shipped tables, the cache's rows of each ({id: (status, row)}) and the probe."""
    out = {}
    for i in set(sparse) | set(item) | set(cache_sparse) | set(probe):
        st, why = "unknown", []
        cs, crow = cache_sparse.get(i, (None, None))
        if i in sparse:
            st = "shipped-unasked"
            why.append("shipped")
        elif i in item:
            why.append("Item row only")
        if cs is not None:
            why.append("cache " + {1: "served", 2: "removed", 3: "refused"}.get(cs, "status %d" % cs))
            st = {gamedata.SERVED: "live", gamedata.REMOVED: "refused", gamedata.REFUSED: "refused"}.get(cs, st)
        if i in probe:
            v = probe[i]
            why.append("probe " + ("q%d" % v if v >= 0 else {-1: "refused", -2: "silent"}.get(v, str(v))))
            st = "live" if v >= 0 else ("refused" if v == -1 else ("silent" if st != "live" else st))
        srow = crow or sparse.get(i)
        own = fields(srow, SPARSE_COLS)
        if own[1] is None and probe.get(i, -1) >= 0:
            own = own[:1] + (probe[i],) + own[2:]
        ci = cache_item.get(i, (None, None))[1]
        name_from = None if not own[0] else "server" if crow and crow.get("Display_lang") else "client"
        out[i] = Item(i, st, *own, *fields(ci or item.get(i), ITEM_COLS), ", ".join(why) or "nowhere", name_from,
                      *_sparse_extras(srow))
    return out


# --- local client CASC WDC5 tables (pure stdlib: armor, stats, damage, item sets) ----------------

def _blte(data):
    if data[:4] != b"BLTE":
        raise ValueError("not BLTE")
    header = struct.unpack(">I", data[4:8])[0]

    def block(chunk, size):
        mode = chunk[:1]
        if mode == b"N":
            return chunk[1:]
        if mode == b"Z":
            return zlib.decompress(chunk[1:])
        if mode == b"F":
            return _blte(chunk[1:])
        if mode == b"E":
            return bytes(size or 0)
        raise ValueError("BLTE mode %r" % mode)

    if header == 0:
        return block(data[8:], None)
    count = struct.unpack(">I", b"\0" + data[9:12])[0]
    out, at, table = [], header, 12
    for _ in range(count):
        comp, size = struct.unpack(">II", data[table:table + 8])
        table += 24
        out.append(block(data[at:at + comp], size))
        at += comp
    return b"".join(out)


def _casc_build_info():
    client = game.client()
    if not client:
        return None
    p = os.path.join(os.path.dirname(os.path.normpath(client)), ".build.info")
    return p if os.path.exists(p) else None


def _read_casc_blobs(wanted_fdids):
    """Read local CASC files by FileDataID (pure stdlib, read-only). Returns ({fdid: bytes}, version, reason)."""
    info_path = _casc_build_info()
    if not info_path:
        return {}, None, "no local client CASC storage"
    root = os.path.dirname(info_path)
    data_dir = os.path.join(root, "Data")
    dfolder = os.path.join(data_dir, "data")
    if not os.path.isdir(dfolder):
        return {}, None, "client Data/data folder missing"
    lines = open(info_path, encoding="utf-8-sig").read().splitlines()
    cols = [c.split("!")[0] for c in lines[0].split("|")]
    row = next((dict(zip(cols, l.split("|"))) for l in lines[1:]
                if dict(zip(cols, l.split("|"))).get("Product") == "wowf"), None)
    if not row:
        return {}, None, "no wowf build entry in .build.info"
    ver, bkey = row["Version"], row["Build Key"]
    cfg_path = os.path.join(data_dir, "config", bkey[:2], bkey[2:4], bkey)
    if not os.path.exists(cfg_path):
        return {}, ver, "build config missing"
    cfg = {}
    for line in open(cfg_path, encoding="utf-8"):
        if " = " in line:
            k, v = line.rstrip("\n").split(" = ", 1)
            cfg[k] = v.split(" ")
    newest = {}
    for name in os.listdir(dfolder):
        if name.endswith(".idx"):
            bkt, seq = name[:2], int(name[2:10], 16)
            if seq >= newest.get(bkt, (-1,))[0]:
                newest[bkt] = (seq, name)
    idx_map = {}
    for _, name in newest.values():
        b = open(os.path.join(dfolder, name), "rb").read()
        head = struct.unpack("<I", b[:4])[0]
        off_bits = b[15]
        mask = (1 << off_bits) - 1
        start = (8 + head + 15) // 16 * 16
        n = struct.unpack("<I", b[start:start + 4])[0] // 18
        p = start + 8
        for _ in range(n):
            key = b[p:p + 9]
            where = (b[p + 9] << 32) | int.from_bytes(b[p + 10:p + 14], "big")
            sz = int.from_bytes(b[p + 14:p + 18], "little")
            idx_map[key] = (where >> off_bits, where & mask, sz)
            p += 18
    handles = {}
    try:
        def by_ekey(ekey):
            hit = idx_map.get(ekey[:9])
            if not hit:
                return None
            arc, off, sz = hit
            fh = handles.get(arc)
            if fh is None:
                fh = handles[arc] = open(os.path.join(dfolder, "data.%03d" % arc), "rb")
            fh.seek(off + 30)
            return _blte(fh.read(sz - 30))

        enc = by_ekey(bytes.fromhex(cfg["encoding"][1]))
        if not enc or enc[:2] != b"EN":
            return {}, ver, "encoding table unreadable"
        _, ck, ek, cpage, _, cpages, _, _, espec = struct.unpack(">BBBHHIIBI", enc[2:22])
        page_hdr = 22 + espec
        page_base = page_hdr + cpages * 32
        page_sz = cpage * 1024
        first_keys = [enc[page_hdr + p * 32:page_hdr + p * 32 + ck] for p in range(cpages)]

        def by_ckey(ckey):
            p = bisect.bisect_right(first_keys, ckey) - 1
            if p < 0:
                return None
            page = enc[page_base + p * page_sz:page_base + (p + 1) * page_sz]
            i = 0
            while i + 6 + ck <= page_sz:
                cnt = page[i]
                if cnt == 0:
                    break
                if page[i + 6:i + 6 + ck] == ckey:
                    return by_ekey(page[i + 6 + ck:i + 6 + ck + ek])
                i += 6 + ck + ek * cnt
            return None

        rb = by_ckey(bytes.fromhex(cfg["root"][0]))
        if not rb or rb[:4] != b"TSFM":
            return {}, ver, "root table unreadable"
        first, second = struct.unpack("<II", rb[4:12])
        at, rver = (first, second) if first < 100 else (12, 0)
        want = set(wanted_fdids)
        found = {}
        while at < len(rb) and len(found) < len(want):
            if rver >= 2:
                n, loc, f1, f2, f3 = struct.unpack_from("<IIIIB", rb, at)
                at += 17
                content = f1 | f2 | (f3 << 17)
            else:
                n, content, loc = struct.unpack_from("<III", rb, at)
                at += 12
            d_off = at
            k_off = at + 4 * n
            at = k_off + 16 * n + (0 if content & 0x10000000 else 8 * n)
            if not (loc & 0x2):
                continue
            cur = -1
            for i, d in enumerate(struct.unpack_from("<%di" % n, rb, d_off)):
                cur += d + 1
                if cur in want and cur not in found:
                    found[cur] = rb[k_off + i * 16:k_off + i * 16 + 16]
        return {fdid: by_ckey(ckey) for fdid, ckey in found.items()}, ver, None
    finally:
        for fh in handles.values():
            fh.close()


def _f32(u):
    return struct.unpack("<f", struct.pack("<I", u))[0]


def _read_wdc5(b, expected_hash=None):
    """Parse a fixed-record WDC5 DB2 blob into ({id: (vals, rec_off)}, {id: parent_id}, blob)."""
    if not b or b[:4] != b"WDC5":
        return {}, {}, b
    (_, fld_cnt, rec_sz, _, thash, _, _, _, _, flags, _, _, _, _, fsi_sz,
     common_sz, pallet_sz, sec_cnt) = struct.unpack_from("<9I2H7I", b, 136)
    if expected_hash is not None and thash != expected_hash:
        return {}, {}, b
    off = 204
    secs = [struct.unpack_from("<Q8I", b, off + i * 40) for i in range(sec_cnt)]
    off += sec_cnt * 40 + fld_cnt * 4
    fsi = [struct.unpack_from("<HHIIIII", b, off + i * 24) for i in range(fsi_sz // 24)]
    off += fsi_sz
    pallet = b[off:off + pallet_sz]
    off += pallet_sz
    common = b[off:off + common_sz]
    poffs, common_maps = [], []
    po = co = 0
    for _, _, add_sz, stype, _, _, _ in fsi:
        poffs.append(po)
        if stype in (3, 4):
            po += add_sz
            common_maps.append(None)
        elif stype == 2:
            d = {}
            for j in range(0, add_sz, 8):
                rid, val = struct.unpack_from("<II", common, co + j)
                d[rid] = val
            co += add_sz
            common_maps.append(d)
        else:
            common_maps.append(None)
    rows, parents = {}, {}
    for tact_key, file_off, s_recs, s_str_sz, _, s_id_sz, s_rel_sz, _, s_copy_cnt in secs:
        if tact_key != 0:
            continue
        data_off = file_off
        id_off = data_off + s_recs * rec_sz + s_str_sz
        ids = struct.unpack_from("<%dI" % s_recs, b, id_off) if (flags & 0x4) else list(range(s_recs))
        copy_off = id_off + s_id_sz
        rel_off = copy_off + s_copy_cnt * 8
        if s_rel_sz >= 12:
            r_entries = struct.unpack_from("<I", b, rel_off)[0]
            for j in range(r_entries):
                fk, ridx = struct.unpack_from("<2I", b, rel_off + 12 + j * 8)
                if ridx < s_recs:
                    parents[ids[ridx]] = fk
        for r in range(s_recs):
            ro = data_off + r * rec_sz
            rid = ids[r]
            vals = []
            for fi, (boff, bsiz, _, stype, v1, _, v3) in enumerate(fsi):
                if stype == 0:
                    vals.append(b[ro + boff // 8:ro + boff // 8 + bsiz // 8])
                elif stype in (1, 5):
                    chunk = int.from_bytes(b[ro + boff // 8:ro + (boff + bsiz + 7) // 8], "little")
                    v = (chunk >> (boff % 8)) & ((1 << bsiz) - 1)
                    if stype == 5 and v >= (1 << (bsiz - 1)):
                        v -= (1 << bsiz)
                    vals.append(v)
                elif stype == 2:
                    vals.append(common_maps[fi].get(rid, v1))
                elif stype == 3:
                    chunk = int.from_bytes(b[ro + boff // 8:ro + (boff + bsiz + 7) // 8], "little")
                    idx = (chunk >> (boff % 8)) & ((1 << bsiz) - 1)
                    vals.append(struct.unpack_from("<I", pallet, poffs[fi] + idx * 4)[0])
                elif stype == 4:
                    chunk = int.from_bytes(b[ro + boff // 8:ro + (boff + bsiz + 7) // 8], "little")
                    idx = (chunk >> (boff % 8)) & ((1 << bsiz) - 1)
                    vals.append(struct.unpack_from("<%dI" % v3, pallet, poffs[fi] + idx * v3 * 4))
            rows[rid] = (vals, ro)
        for j in range(s_copy_cnt):
            nid, oid = struct.unpack_from("<2I", b, copy_off + j * 8)
            if oid in rows:
                rows[nid] = rows[oid]
    return rows, parents, b


def _load_casc_tables():
    """Decode client CASC armor, stat budget, weapon damage and item-set DB2 tables."""
    try:
        blobs, ver, unread = _read_casc_blobs([fdid for fdid, _ in _CASC_TABLES.values()])
    except Exception as exc:
        return None, None, "CASC read failed: %s" % exc
    if unread:
        return None, ver, unread

    def parse(name):
        fdid, thash = _CASC_TABLES[name]
        return _read_wdc5(blobs.get(fdid), thash)

    tables = {}
    aloc, _, _ = parse("ArmorLocation")
    if aloc:
        tables["armor_location"] = {inv: tuple(_f32(u) for u in vals[:4]) for inv, (vals, _) in aloc.items()}
    aq, _, _ = parse("ItemArmorQuality")
    if aq:
        tables["armor_quality"] = {ilvl: tuple(_f32(u) for u in vals[0]) for ilvl, (vals, _) in aq.items()}
    at, _, _ = parse("ItemArmorTotal")
    if at:
        tables["armor_total"] = {ilvl: tuple(_f32(u) for u in vals[1:5]) for ilvl, (vals, _) in at.items()}
    ash, _, _ = parse("ItemArmorShield")
    if ash:
        tables["armor_shield"] = {ilvl: struct.unpack("<7f", vals[0]) for ilvl, (vals, _) in ash.items()}
    dmg = {}
    for key, tname in (("1h", "ItemDamageOneHand"), ("1hc", "ItemDamageOneHandCaster"),
                       ("2h", "ItemDamageTwoHand"), ("2hc", "ItemDamageTwoHandCaster"),
                       ("ranged", "ItemDamageRanged"), ("wand", "ItemDamageWand"), ("thrown", "ItemDamageThrown")):
        rows, _, _ = parse(tname)
        if rows:
            dmg[key] = {ilvl: tuple(_f32(u) for u in vals[1]) for ilvl, (vals, _) in rows.items()}
    if dmg:
        tables["damage"] = dmg
    rpp, _, _ = parse("RandPropPoints")
    if rpp:
        tables["rand_prop_points"] = {
            ilvl: (tuple(_f32(u) for u in vals[4]), tuple(_f32(u) for u in vals[5]), tuple(_f32(u) for u in vals[6]))
            for ilvl, (vals, _) in rpp.items()
        }
    iset, _, iset_b = parse("ItemSet")
    issp, issp_par, _ = parse("ItemSetSpell")
    if iset:
        by_set = collections.defaultdict(list)
        for rec_id, (vals, _) in issp.items():
            sid = issp_par.get(rec_id)
            if sid is not None:
                by_set[sid].append((vals[3] & 0xFF, vals[1]))
        sets = {}
        for sid, (vals, ro) in iset.items():
            nm_off = struct.unpack_from("<I", vals[0], 0)[0]
            end = iset_b.index(b"\0", ro + nm_off)
            nm = iset_b[ro + nm_off:end].decode("utf-8", "replace")
            members = tuple(x for x in vals[4] if x)
            bonuses = tuple(sorted(by_set.get(sid, ())))
            sets[sid] = (nm, members, bonuses)
        tables["item_sets"] = sets
    return tables or None, ver, None if tables else "no WDC5 item tables matched"


def _make(key):
    probe, done = read_probe()
    client = key[1]
    cache_sparse, build, unread = served(ITEMSPARSE, "ItemSparse", client)
    cache_item, _, _ = served(ITEM, "Item", client)
    rows = census(
        shipped("ItemSparse", SPARSE_COLS + SPARSE_EXTRA_COLS, SPARSE_ARRAY_COLS),
        shipped("Item", ITEM_COLS),
        cache_sparse, cache_item, probe,
    )
    tables, casc_ver, casc_unread = _load_casc_tables()
    set_hf, _ = gamedata.hotfixes(ITEMSET_HASH)
    setsp_hf, _ = gamedata.hotfixes(ITEMSETSPELL_HASH)
    cache_time = key[2][2] and time.strftime("%Y-%m-%d %H:%M", time.localtime(key[2][2] / 1e9))
    return {
        "rows": rows,
        "tables": tables,
        "source": {
            "client": client, "cache_build": build, "cache_time": cache_time, "cache_unread": unread,
            "probe_done": done, "casc_version": casc_ver, "casc_unread": casc_unread,
            "casc_tables": len(tables or ()),
            "item_set_hotfixes": sum(1 for s, _ in set_hf.values() if s == gamedata.SERVED),
            "item_set_spell_hotfixes": sum(1 for s, _ in setsp_hf.values() if s == gamedata.SERVED),
        },
    }


def _key():
    def stat(p):
        try:
            s = os.stat(p)
            return (p, s.st_size, s.st_mtime_ns)
        except (OSError, TypeError):
            return (p, None, None)
    layouts = hashlib.sha256("".join(gamedata.dbd(t) for t in ("ItemSparse", "Item")).encode()).hexdigest()
    return (SCHEMA, gamedata.BUILD or gamedata.game_build(), stat(gamedata.cache_path()), tuple(stat(p) for p in probe_files()),
            layouts, stat(_casc_build_info()))


_CENSUS = None
_EFFECTS_BY_ITEM = None
_SPELL_NAMES = None


def _load():
    global _CENSUS
    if _CENSUS is None:
        key = _key()
        path = os.path.join(gamedata.HOME, "items", "%s.pickle" % key[1])
        # kept as plain tuples: a class pickles by its module's name, which is __main__ when items.py runs
        try:
            with open(path, "rb") as f:
                kept = pickle.load(f)
            if kept["key"] != key:
                kept = None
        except (OSError, EOFError, pickle.UnpicklingError, KeyError, AttributeError):
            kept = None
        if kept is None:
            kept = _make(key)
            kept["key"] = key
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path + ".part", "wb") as f:
                pickle.dump(dict(kept, rows={i: tuple(it) for i, it in kept["rows"].items()}), f,
                            protocol=pickle.HIGHEST_PROTOCOL)
            os.replace(path + ".part", path)
        else:
            kept["rows"] = {i: Item._make(t) for i, t in kept["rows"].items()}
        _CENSUS = kept
    return _CENSUS


def every():
    return _load()["rows"]


def source():
    return _load()["source"]


def tables():
    return _load().get("tables")


def _spell_name(spell_id):
    global _SPELL_NAMES
    if _SPELL_NAMES is None:
        _SPELL_NAMES = gamedata.spell_names()
    return _SPELL_NAMES.get(str(spell_id))


def item_effects(i):
    """Structured Equip/Use/Proc/Learn effects for item i from ItemXItemEffect + ItemEffect + SpellName."""
    global _EFFECTS_BY_ITEM
    if _EFFECTS_BY_ITEM is None:
        by_item = collections.defaultdict(list)
        for iid, row in effects():
            if iid is not None:
                trig = int(row.get("TriggerType") or 0)
                sid = int(row.get("SpellID") or 0)
                by_item[iid].append({
                    "trigger": trig,
                    "trigger_name": _TRIGGER_NAMES.get(trig, "Trigger %d" % trig),
                    "spell_id": sid,
                    "spell_name": _spell_name(sid) or ("Spell %d" % sid),
                    "charges": int(row.get("Charges") or 0),
                    "cooldown_ms": int(row.get("CoolDownMSec") or 0),
                })
        _EFFECTS_BY_ITEM = dict(by_item)
    return list(_EFFECTS_BY_ITEM.get(int(i), ()))


def item_set(set_id, tbls=None):
    """Client ItemSet membership and ItemSetSpell bonuses for set_id, or None."""
    if not set_id:
        return None
    tbls = tables() if tbls is None else tbls
    entry = tbls and tbls.get("item_sets", {}).get(int(set_id))
    if not entry:
        return None
    sname, members, bonuses = entry
    return {
        "id": int(set_id),
        "name": sname,
        "items": list(members),
        "bonuses": [
            {"threshold": th, "spell_id": sp, "spell_name": _spell_name(sp) or ("Spell %d" % sp)}
            for th, sp in bonuses
        ],
        "source": "client CASC ItemSet/ItemSetSpell",
    }


def _stat_token_and_label(stat_id):
    meta = BONUS_STAT_META.get(stat_id)
    if meta:
        return meta
    return ("STAT_%d" % stat_id, "Stat %d" % stat_id)


def stats(i, it=None, tbls=None, src=None):
    """Resolved base gear facts for item i from ItemSparse + client CASC tables, with provenance and limits."""
    it = get(i) if it is None else it
    if not it:
        return None
    tbls = tables() if tbls is None else tbls
    src = source() if src is None else src
    limits = ["base item definition only (no enchants, gems, random suffixes or bonus-list variants)"]
    base_armor = None
    bonus_armor = 0
    resolved_stats = {}
    resistances = {}
    damage = None

    ilvl = it.level
    q = it.quality
    inv = it.inventory
    cls = it.cls
    sub = it.sub
    q_idx = min(max(q or 0, 0), 6)

    if tbls and ilvl is not None and q is not None:
        # Base armor (shields vs cloth/leather/mail/plate)
        if cls == 4:
            if sub == 6:
                sh = tbls.get("armor_shield", {}).get(ilvl)
                if sh:
                    base_armor = round(sh[q_idx])
            elif sub in (1, 2, 3, 4):
                loc = tbls.get("armor_location", {}).get(inv)
                tot = tbls.get("armor_total", {}).get(ilvl)
                qmul = tbls.get("armor_quality", {}).get(ilvl)
                if loc and tot and qmul:
                    base_armor = round(tot[sub - 1] * qmul[q_idx] * loc[sub - 1])

        # Bonus stats & resistances from RandPropPoints * StatPercentEditor / 10000
        rpp_row = tbls.get("rand_prop_points", {}).get(ilvl)
        slot_idx = _RPP_SLOT_INDEX.get(inv)
        if rpp_row and slot_idx is not None and it.stat_allocs:
            tier = 0 if q >= 4 else (1 if q == 3 else 2)
            budget = rpp_row[tier][slot_idx]
            for bt, pe, _ in it.stat_allocs:
                val = round(budget * pe / 10000.0)
                if val == 0:
                    continue
                token, label = _stat_token_and_label(bt)
                if bt == 50:
                    bonus_armor += val
                elif bt in RESISTANCE_STAT_IDS:
                    resistances[label] = resistances.get(label, 0) + val
                else:
                    resolved_stats[label] = resolved_stats.get(label, 0) + val

        # Weapon damage range & swing speed
        if cls == 2 and it.delay:
            dmg_tbls = tbls.get("damage", {})
            caster = bool(it.flags and len(it.flags) >= 5 and (it.flags[4] & _CASTER_WEAPON_FLAG4))
            if inv == 17:
                dt = dmg_tbls.get("2hc" if caster else "2h")
            elif inv in (13, 21, 22):
                dt = dmg_tbls.get("1hc" if caster else "1h")
            elif inv == 15 or (inv == 26 and sub in (2, 3, 18)):
                dt = dmg_tbls.get("ranged")
            elif inv == 26 and sub == 19:
                dt = dmg_tbls.get("wand")
            elif inv == 25:
                dt = dmg_tbls.get("thrown")
            else:
                dt = None
            row = dt and dt.get(ilvl)
            if row:
                speed = it.delay / 1000.0
                var = it.dmg_variance or 0.0
                dps_tbl = row[q_idx]
                avg = dps_tbl * speed
                lo = max(1, math.floor(avg * (1.0 - var / 2.0) + 0.5))
                hi = max(1, math.floor(avg * (1.0 + var / 2.0) + 0.5))
                damage = {
                    "min": lo, "max": hi, "speed": round(speed, 2),
                    "dps": round((lo + hi) / 2.0 / speed, 2),
                    "variance": round(var, 4), "damage_type": it.dmg_type or 0,
                    "caster_flagged": caster,
                }
                if caster:
                    limits.append("caster-flagged weapon (Flags_4 & 0x100): Forever scales live weapon DPS below the melee table; read live tooltip for exact weapon damage")
    elif not tbls:
        limits.append("local client CASC tables unavailable (%s): stat allocations remain unscaled" % (src.get("casc_unread") or "absent"))

    total_armor = (base_armor or 0) + bonus_armor if (base_armor is not None or bonus_armor) else None
    iset = item_set(it.item_set, tbls) if it.item_set else None
    if iset and (src.get("item_set_hotfixes") or src.get("item_set_spell_hotfixes")):
        limits.append("ItemSet/ItemSetSpell come from client CASC (%d/%d server hotfix rows exist in DBCache without pinned layouts; confirm live tooltip)" % (
            src.get("item_set_hotfixes", 0), src.get("item_set_spell_hotfixes", 0)))

    return {
        "item_id": it.id,
        "name": it.name,
        "source": it.name_from or "unknown",
        "tables_source": ("client CASC %s" % src["casc_version"]) if (tbls and src.get("casc_version")) else None,
        "armor": total_armor,
        "base_armor": base_armor,
        "bonus_armor": bonus_armor,
        "stats": resolved_stats,
        "resistances": resistances,
        "damage": damage,
        "delay_ms": it.delay or None,
        "set": iset,
        "effects": item_effects(it.id),
        "sockets": list(it.sockets or ()),
        "description": it.description,
        "limits": limits,
    }


def compare(current_ids, proposed_ids, tbls=None, src=None):
    """Compare one or more current items against one or more proposed items (supports single-slot or pair/set swaps)."""
    def side(ids):
        items_out = []
        armor = 0
        has_armor = False
        totals = collections.Counter()
        resists = collections.Counter()
        set_counts = collections.Counter()
        sets_seen = {}
        limits = []
        for iid in ids:
            st = stats(iid, tbls=tbls, src=src)
            if not st:
                items_out.append({"item_id": int(iid), "missing": True})
                limits.append("item %s has no local definition" % iid)
                continue
            items_out.append(st)
            if st["armor"] is not None:
                armor += st["armor"]
                has_armor = True
            for k, v in st["stats"].items():
                totals[k] += v
            for k, v in st["resistances"].items():
                resists[k] += v
            if st["set"]:
                sid = st["set"]["id"]
                set_counts[sid] += 1
                sets_seen[sid] = st["set"]
            for lim in st["limits"]:
                if lim not in limits:
                    limits.append(lim)
        active_bonuses = []
        for sid, cnt in sorted(set_counts.items()):
            sinfo = sets_seen[sid]
            for b in sinfo["bonuses"]:
                if cnt >= b["threshold"]:
                    active_bonuses.append({"set_id": sid, "set_name": sinfo["name"], **b})
        return {
            "items": items_out,
            "armor": armor if has_armor else None,
            "stats": dict(totals),
            "resistances": dict(resists),
            "set_counts": dict(set_counts),
            "sets": sets_seen,
            "active_bonuses": active_bonuses,
            "limits": limits,
        }

    cur = side(current_ids)
    prop = side(proposed_ids)
    stat_deltas = {}
    for k in sorted(set(cur["stats"]) | set(prop["stats"])):
        stat_deltas[k] = prop["stats"].get(k, 0) - cur["stats"].get(k, 0)
    resist_deltas = {}
    for k in sorted(set(cur["resistances"]) | set(prop["resistances"])):
        resist_deltas[k] = prop["resistances"].get(k, 0) - cur["resistances"].get(k, 0)
    armor_delta = None
    if cur["armor"] is not None or prop["armor"] is not None:
        armor_delta = (prop["armor"] or 0) - (cur["armor"] or 0)
    cur_b = {(b["set_id"], b["threshold"], b["spell_id"]): b for b in cur["active_bonuses"]}
    prop_b = {(b["set_id"], b["threshold"], b["spell_id"]): b for b in prop["active_bonuses"]}
    limits = list(dict.fromkeys(cur["limits"] + prop["limits"]))
    return {
        "current": cur,
        "proposed": prop,
        "deltas": {
            "armor": armor_delta,
            "stats": stat_deltas,
            "resistances": resist_deltas,
            "set_bonuses_gained": [prop_b[k] for k in sorted(set(prop_b) - set(cur_b))],
            "set_bonuses_lost": [cur_b[k] for k in sorted(set(cur_b) - set(prop_b))],
        },
        "limits": limits,
    }


def described(src=None):
    """The census's sources in words: "client 1.60.1.71309, its cache of build 71309 as of ..."."""
    src = src or source()
    if src["cache_unread"]:
        return "client %s; %s" % (src["client"], src["cache_unread"])
    if src["cache_build"] is None:
        return "client %s; no cache of the server's rows" % src["client"]
    return "client %s, its cache of the server's rows (build %d) as of %s" % (src["client"], src["cache_build"], src["cache_time"])


def get(i):
    return every().get(int(i))


def state(i):
    it = get(i)
    return it.state if it else "unknown"


def name(i):
    it = get(i)
    return it.name if it else None


_BY_NAME = None


def named(text):
    global _BY_NAME
    if _BY_NAME is None:
        _BY_NAME = {}
        for i, it in every().items():
            if it.name:
                _BY_NAME.setdefault(it.name.lower(), []).append(i)
    return sorted(_BY_NAME.get(text.strip().lower(), []), key=lambda i: (every()[i].state != "live", i))


def resolve(text):
    text = text.strip()
    if text.isdigit():
        return [int(text)]
    want = text.lower()
    return named(text) or sorted(i for i, it in every().items() if it.name and want in it.name.lower())[:10]


PACK = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "addon", "WowCompanion_Items")


def provenance(ids):
    """Where the names of ids came from, in words, for a pack's first line: the census's sources and how
    many names are the server's (the cache's rows), how many the client's tables'."""
    by = collections.Counter(get(i).name_from for i in ids if get(i))
    return "%s; %d names from the server's rows, %d from the client's tables" % (described(), by["server"], by["client"])


def pack():
    """addon/WowCompanion_Items/Data.lua written again: every item a source names, a line each in one long
    string sorted by id, "\n<id>\t<name>\t<quality>\t<required level>\t<icon ID or 0>" (a value no source says
    empty), which Items.lua's Get searches by halving."""
    c = _load()
    rows = sorted((i, it) for i, it in c["rows"].items() if it.name)
    show = lambda v: "" if v is None else str(v)  # noqa: E731
    lines = ["%d\t%s\t%s\t%s\t%d" % (i, it.name, show(it.quality), show(it.required_level), it.icon or 0) for i, it in rows]
    bad = [line for line in lines if line.count("\t") != 4 or "]==]" in line or "\n" in line or "\r" in line]
    if bad:
        sys.exit("names the pack's lines cannot hold: %r" % bad[:5])
    with open(os.path.join(PACK, "Data.lua"), "w", encoding="utf-8", newline="\n") as f:
        f.write("-- generated by tools/items.py pack, never by hand: %s\n" % provenance([i for i, _ in rows]))
        # a long string's first newline is dropped: the data begins with the one after it
        f.write("WowCompanionItems.data = [==[\n\n" + "\n".join(lines) + "\n]==]\n")
    print("%d items named: %s\n%s" % (len(rows), provenance([i for i, _ in rows]), PACK))


STATUS_PATH = os.path.join(PACK, "Availability.lua")


def _status():
    try:
        st = os.stat(STATUS_PATH)
    except FileNotFoundError:
        return {}, "not baked"
    return _read_status(STATUS_PATH, st.st_ino, st.st_mtime_ns, st.st_size)


@lru_cache(maxsize=1)
def _read_status(path, inode, mtime_ns, size):
    # The baker publishes by replacement, never by editing an open generation.
    with open(path, encoding="utf8") as f:
        return decode_status(f.read())


def decode_status(text):
    header, _, payload = text.partition('\nWowCompanionItems.evidence = [==[\n\n')
    stamp = re.fullmatch(r'WowCompanionItems\.baked = "([^"\n]+)"', header)
    if not stamp or not payload.endswith("\n]==]\n"):
        raise ValueError("Incomplete availability batch")
    rows = {}
    for line in payload[:-len("\n]==]\n")].splitlines():
        i, _, *fields = line.split("\t")
        rows[i] = dict(field.split("=", 1) for field in fields)
    return rows, stamp[1]


def availability(i):
    """Evidence by source in the latest bake. Separate from the server definition (state)."""
    rows, at = _status()
    return dict(rows.get(str(int(i)), {"unknown": "no positive evidence"})), at
