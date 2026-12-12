"""Build the Compendium's optional spell addons.

    python -I tools/guard.py tools/spells_pack.py build-shipped --out addon/Compendium_Spells
    python -I tools/guard.py tools/spells_pack.py build-local --combatlog <read.json> --out <outside-checkout>

Catalog membership starts with SpellName.ID and a nonblank Name_lang. Exclusions are the
client's explicit author labels: Spell.NameSubtext_lang equal to QASpell or TEST, and
SpellName.Name_lang carrying (DNT), (PH), (TEST), their bracketed forms, [DOES NOT WORK], the standalone
labels DEBUG/UNUSED/NYI/DND, or an initial Deprecated/QA/QAEnchant/QADebug/QATest token.
No ID ranges, fuzzy name matching, tooltip requirements, or player observations. Hidden
spellbook entries can be real monster, talent or item spells. SPELL is the base DB2 kind.
SpellMisc uses the default DifficultyID=0 for school and Attributes_0 bit 5 (Passive,
0x20). SpellCooldowns uses the longer default own/shared recovery, excluding the GCD.
AURA means an Apply Aura effect (SpellEffect.Effect=6), a nonzero EffectAura, or explicit
stack/proc settings in SpellAuraOptions, at any difficulty. Merely having an options row
would mark Attack (6603) as an aura: even it has the default proc chance with no proc.

Talents are keyed by source table and ID. Each link holds one spell, its rank (when
explicit), tree and known class. Legacy tree IDs belong to TalentTab, trait trees to
TraitTree. SkillLineXTraitTree identifies a trait tree's class through its skill line.
Only individual IDs with a unique class or skill line get a singular convenience field.
"""
import argparse
from collections import defaultdict
from datetime import datetime, timezone
from hashlib import sha256
import json
from pathlib import Path
import re
import sys
from tempfile import TemporaryDirectory

sys.path.insert(0, str(Path(__file__).resolve().parent))
import game
import combatlog

SPELL, AURA, TALENT, PROFESSION, ITEM, CLASS = (1, 2, 4, 8, 16, 32)
PER_FILE = 2048  # rows per compilation unit; the Lua 5.1 test measures constants and CPU per file
AUTHOR_LABEL = re.compile(r"\[(?:DNT\s*|PH|TEST|DOES NOT WORK)\]|\(\s*(?:DNT|PH|TEST)\s*\)"
                          r"|\b(?:DEBUG|UNUSED|NYI|DND)\b"
                          r"|^Deprecated\b|^QA(?:Enchant|Debug|Test)?\b", re.I)


def class_fields(mask):
    if not mask:
        return {}
    fields = {"classMask": mask}
    if mask.bit_count() == 1:
        fields["classId"] = mask.bit_length()
    return fields


def catalog(table, item_effects):
    sub = {int(r["ID"]): r["NameSubtext_lang"].strip() for r in table("Spell")}
    spells = {}
    for row in table("SpellName"):
        sid, name = int(row["ID"]), row["Name_lang"].strip()
        tag = sub.get(sid, "")
        if not name or tag in ("QASpell", "TEST") or AUTHOR_LABEL.search(name):
            continue
        spells[sid] = {"name": name, "kinds": SPELL}
        if tag:
            spells[sid]["subtext"] = tag

    for r in table("SpellMisc"):
        s = spells.get(int(r["SpellID"]))
        if s and int(r["DifficultyID"]) == 0:
            s["school"] = int(r["SchoolMask"])
            if int(r["Attributes_0"]) & 0x20:
                s["passive"] = True
    for r in table("SpellCooldowns"):
        s = spells.get(int(r["SpellID"]))
        ms = max(int(r["RecoveryTime"]), int(r["CategoryRecoveryTime"]))
        if s and ms > 0 and int(r["DifficultyID"]) == 0:
            s["cdMs"] = ms
    aura_settings = ("CumulativeAura", "ProcCharges", "ProcTypeMask_0", "ProcTypeMask_1",
                     "ProcCategoryRecovery", "SpellProcsPerMinuteID")
    aura = {int(r["SpellID"]) for r in table("SpellAuraOptions") if any(int(r[k]) for k in aura_settings)}
    aura.update(int(r["SpellID"]) for r in table("SpellEffect") if int(r["EffectAura"]) or int(r["Effect"]) == 6)
    for sid in aura.intersection(spells):
        spells[sid]["kinds"] |= AURA

    classes = sum(1 << (int(r["ID"]) - 1) for r in table("ChrClasses"))
    class_lines = defaultdict(int)
    for r in table("SkillRaceClassInfo"):
        class_lines[int(r["SkillID"])] |= int(r["ClassMask"]) & classes
    professions = {int(r["SkillLineID"]) for r in table("Profession")}
    skills = {int(r["ID"]): r for r in table("SkillLine")}
    masks, lines = defaultdict(int), defaultdict(set)
    for r in table("SkillLineAbility"):
        sid, line = int(r["Spell"]), int(r["SkillLine"])
        if sid not in spells or line not in skills:
            continue
        root = line
        while int(skills[root]["ParentSkillLineID"]):
            root = int(skills[root]["ParentSkillLineID"])
        lines[sid].add(line)
        if root in professions:
            spells[sid]["kinds"] |= PROFESSION
        # SkillLineCategory.ID 7 = Class Skills. Apply both the line and ability's
        # restrictions. This category also contains unrestricted Mounts/Companions
        # and pet-only lines without a player class. Neither identifies a class ability.
        mask = class_lines[root] & (int(r["ClassMask"]) or classes)
        if int(skills[root]["CategoryID"]) == 7 and mask and mask != classes:
            spells[sid]["kinds"] |= CLASS
            masks[sid] |= mask
    for sid, ids in lines.items():
        if len(ids) == 1:
            spells[sid]["skillLine"] = next(iter(ids))
        else:
            spells[sid]["skillLines"] = sorted(ids)

    talents, talents_of = defaultdict(list), defaultdict(set)

    def talent(key, sid, tree, mask, rank=None):
        if sid not in spells:
            return
        link = {"spell": sid, **class_fields(mask)}
        if tree:
            link["tree"] = tree
        if rank:
            link["rank"] = rank
        talents[key].append(link)
        talents_of[sid].add(key)
        masks[sid] |= mask
        spells[sid]["kinds"] |= TALENT

    tabs = {int(r["ID"]): int(r["ClassMask"]) & classes for r in table("TalentTab")}
    for r in table("Talent"):
        tree, cls = int(r["TabID"]), int(r["ClassID"])
        mask = 1 << (cls - 1) if cls else tabs.get(tree, 0)
        key = "Talent:" + r["ID"]
        ranks = {int(k.removeprefix("SpellRank_")) + 1: int(v) for k, v in r.items() if k.startswith("SpellRank_")}
        for rank, sid in sorted(ranks.items()):
            talent(key, sid, tree, mask, rank)
        if int(r["SpellID"]) not in ranks.values():
            talent(key, int(r["SpellID"]), tree, mask)

    tree_masks = defaultdict(int)
    for r in table("SkillLineXTraitTree"):
        tree_masks[int(r["TraitTreeID"])] |= class_lines[int(r["SkillLineID"])]
    nodes = {r["ID"]: int(r["TraitTreeID"]) for r in table("TraitNode")}
    trees = defaultdict(set)
    for r in table("TraitNodeXTraitNodeEntry"):
        trees[r["TraitNodeEntryID"]].add(nodes[r["TraitNodeID"]])
    definitions = {r["ID"]: int(r["SpellID"]) for r in table("TraitDefinition")}
    used = set()
    for r in table("TraitNodeEntry"):
        definition = r["TraitDefinitionID"]
        if definition in definitions:
            used.add(definition)
            for tree in sorted(trees[r["ID"]] or {0}):
                talent("TraitNodeEntry:" + r["ID"], definitions[definition], tree, tree_masks[tree])
    for definition in definitions.keys() - used:
        talent("TraitDefinition:" + definition, definitions[definition], 0, 0)
    for sid, mask in masks.items():
        spells[sid].update(class_fields(mask))

    items, items_of = defaultdict(set), defaultdict(set)
    for item, effect in item_effects:
        sid = int(effect["SpellID"])
        if sid in spells:
            spells[sid]["kinds"] |= ITEM
            if item:
                items[item].add(sid)
                items_of[sid].add(item)
    return dict(spells=spells, items=items, itemsOf=items_of, talents=talents, talentsOf=talents_of)


def observations(state):
    by_npc, casters = {}, defaultdict(list)
    for npc_text, creature in state["creatures"].items():
        npc = int(npc_text)
        for spell, (_, start, cast, aura) in creature["spells"].items():
            sid = int(spell)
            counts = [start, cast, aura]
            if any(type(n) is not int or n < 0 for n in counts) or min(npc, sid) <= 0:
                raise ValueError("invalid creature/spell ID or event count")
            if total := sum(counts):
                by_npc.setdefault(npc, {})[sid] = counts
                casters[sid].append([npc, total])
    for rows in casters.values():
        rows.sort(key=lambda pair: (-pair[1], pair[0]))
    return dict(byNpc=by_npc, bySpell=casters)


def literal(v):
    if isinstance(v, str):
        return '"' + re.sub(r'["\\\x00-\x1f]', lambda m: "\\%03d" % ord(m[0]), v) + '"'
    if v is True:
        return "true"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, dict):
        return "{" + ",".join(f"{k if isinstance(k, str) else f'[{k}]'}={literal(x)}"
                              for k, x in sorted(v.items())) + "}"
    return "{" + ",".join(map(literal, sorted(v) if isinstance(v, set) else v)) + "}"


def spell_rows(records, keys):
    """Many spells share every field except name. Emit their shared table once per chunk."""
    groups = defaultdict(list)
    for sid in keys:
        spell = records[sid]
        metadata = literal({k: v for k, v in spell.items() if k != "name"})
        groups[metadata].append(f"d[{sid}]={{{literal(spell['name'])},f}}\n")
    return "local f\n" + "".join(f"f={meta}\n" + "".join(rows) for meta, rows in groups.items())


def publish_pack(out, addon, title, notes, chunks, personal):
    """Compile staged Lua first. One TOC rename commits all immutable chunks."""
    from lupa import lua51
    out = Path(out).resolve()
    if not re.fullmatch(r"[A-Za-z0-9_]+", addon):
        raise ValueError("invalid addon name")
    if personal and any((p / ".git").exists() for p in (out, *out.parents)):
        raise ValueError("personal packs belong outside the checkout")
    live = game.addons()
    if live and out.is_relative_to(Path(live).resolve()):
        raise ValueError("build to an offline directory")
    out.parent.mkdir(parents=True, exist_ok=True)
    toc = out / (addon + ".toc")
    lock = out.with_name("." + out.name + ".pack-lock")
    with combatlog.writer(lock), TemporaryDirectory(dir=out.parent) as tmp:
        if any(other != toc for other in out.glob("*.toc")):
            raise ValueError("each optional addon needs its own output directory")
        previous = set(toc.read_text(encoding="utf-8").splitlines()) if toc.exists() else set()
        stage = Path(tmp)
        lua = lua51.LuaRuntime()
        files = []
        for label, body in chunks:
            if not re.fullmatch(r"\w+", label):
                raise ValueError("invalid chunk label")
            data = body.encode("utf-8")
            name = f"Data_{label}_{sha256(data).hexdigest()[:16]}.lua"
            lua.compile(data, name="@" + name)
            (stage / name).write_bytes(data)
            files.append(name)
        if not files or len(set(files)) != len(files):
            raise ValueError("empty pack or duplicate chunk")
        manifest = ["## Interface: 16001", f"## Title: Compendium: {title}", f"## Notes: {notes}",
                    "## Group: WowCompanion", "", *files, ""]
        (stage / toc.name).write_bytes("\n".join(manifest).encode())
        out.mkdir(exist_ok=True)
        for name in files:
            target = out / name
            if target.exists():
                if target.read_bytes() != (stage / name).read_bytes():
                    raise ValueError(f"immutable chunk differs: {target}")
            else:
                (stage / name).replace(target)
        (stage / toc.name).replace(toc)
        for old in out.glob("Data*.lua"):
            if old.name in files:
                continue
            if re.fullmatch(r"Data_\w+_[0-9a-f]{16}\.lua", old.name) or (
                    old.name in previous and re.fullmatch(r"Data(?:_\d+)?\.lua", old.name)):
                old.unlink()
        return [out / name for name in files]


def write_pack(out, indexes, built, build=None):
    """Publish complete immutable Lua chunks by replacing their TOC last."""
    own = build is None
    addon = "Compendium_SpellsLocal" if own else "Compendium_Spells"
    namespace = "mine" if own else "shipped"
    title = "Observed creature spells" if own else "Forever spells, auras and talents"
    fields = dict(schema=1, built=built)
    if build:
        fields["build"] = build
        flags = [r["kinds"] for r in indexes["spells"].values()]
        fields["counts"] = dict(total=len(flags), spells=sum(bool(f & SPELL) for f in flags),
                                auras=sum(bool(f & AURA) for f in flags), talents=sum(bool(f & TALENT) for f in flags))
    fields.update((name, {}) for name in indexes)
    def chunks():
        yield "Init", f"CompendiumSpells = CompendiumSpells or {{}}\nCompendiumSpells.{namespace} = {literal(fields)}\n"
        for label, records in indexes.items():
            keys = sorted(records)
            for pos in range(0, len(keys), PER_FILE):
                part = keys[pos:pos + PER_FILE]
                body = (spell_rows(records, part) if label == "spells" else
                        "".join(f"d[{literal(k)}]={literal(records[k])}\n" for k in part))
                yield label, f"local d = CompendiumSpells.{namespace}.{label}\n" + body

    return publish_pack(out, addon, title, f"{title} for the Compendium.", chunks(), own)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    subs = parser.add_subparsers(dest="command", required=True)
    shipped = subs.add_parser("build-shipped")
    local = subs.add_parser("build-local")
    for cmd in (shipped, local):
        cmd.add_argument("--out", type=Path, required=True)
    local.add_argument("--combatlog", type=Path, default=Path(combatlog.STATE))
    args = parser.parse_args()
    build = None
    if args.command == "build-shipped":
        import gamedata
        import itemdb
        gamedata.BUILD = build = gamedata.bake_build()
        indexes = catalog(gamedata.table, itemdb.effects())
    else:
        indexes = observations(json.loads(args.combatlog.read_bytes()))
    write_pack(args.out, indexes, datetime.now(timezone.utc).date().isoformat(), build)
    print(", ".join(f"{len(rows)} {key}" for key, rows in indexes.items()))


if __name__ == "__main__":
    main()
