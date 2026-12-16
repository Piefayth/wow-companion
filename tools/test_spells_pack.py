"""Offline extraction, query and Lua 5.1 compilation tests for both spell packs."""
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import game
import luagame
import work_budget
from wowsim import compendium as sim_compendium
import spells_pack as pack


def setUpModule():
    settings = patch.object(game, "addons", return_value=None)
    settings.start()
    unittest.addModuleCleanup(settings.stop)


ADDON = Path(luagame.ROOT) / "addon"
SHIPPED = ADDON / "Compendium_Spells"


def load_pack(lua, folder):
    """Execute exactly the TOC. Inspect constant count, bytecode size and deterministic init work."""
    toc, = folder.glob("*.toc")
    sources = [(name, (folder / name).read_bytes()) for name in toc.read_text().splitlines()
               if name and not name.startswith("#")]
    work_budget.install_clock(lua)
    constants, bytecodes, chunk_work = [], [], []
    for name, source in sources:
        w0 = int(lua.eval("WORK_INSTRUCTIONS()"))
        lua.execute(source, name="@" + name)
        chunk_work.append(int(lua.eval("WORK_INSTRUCTIONS()")) - w0)
    dump = lua.eval("function(source, name) return string.dump(assert(loadstring(source, name))) end")
    for name, source in sources:
        # lundump.c: header, source string, two line numbers, four function flags,
        # instruction vector, then sizek. The generated chunks have no nested functions.
        code = dump(source, "@" + name).encode("utf-8", "surrogateescape")
        assert code[:5] == b"\x1bLua\x51"
        bytecodes.append(len(code))
        endian = "little" if code[6] else "big"
        integer, size_t, instruction = code[7:10]
        def number(pos, size):
            return int.from_bytes(code[pos:pos + size], endian)
        pos = 12 + size_t + number(12, size_t) + 2 * integer + 4
        pos += integer + number(pos, integer) * instruction
        constants.append(number(pos, integer))
    return {
        "max_constants": max(constants),
        "peak_chunk_bytecode": max(bytecodes),
        "peak_chunk_work": max(chunk_work),
        "total_work": sum(chunk_work),
    }


def reader(addon_root: Path = ADDON):
    lua = luagame.runtime()
    for file in ("Sources.lua", "Spells.lua"):
        lua.execute((addon_root / "Harvest_Checklist" / file).read_bytes())
    return lua


def fixture():
    names = {1: 'Alpha [50%] "X"', 2: "alpha", 3: "ALPHA", 4: "QATest dummy",
             5: "  ", 6: "Hidden", 7: "Tagged", 8: "Unyielding", 9: "Example [DNT]",
             10: "Pet", 11: "Test of Faith", 12: "Label"}
    db = {
        "SpellName": [dict(ID=i, Name_lang=n) for i, n in names.items()],
        "Spell": [dict(ID=1, NameSubtext_lang="Rank 2", Description_lang="private sentinel tooltip"),
                  dict(ID=7, NameSubtext_lang="QASpell"), dict(ID=12, NameSubtext_lang="TEST")],
        "SpellEffect": [dict(SpellID=1, Effect=6, EffectAura=0), dict(SpellID=3, Effect=0, EffectAura=2)],
        "SpellAuraOptions": [dict(SpellID=i, CumulativeAura=n, ProcCharges=0, ProcTypeMask_0=0,
                                 ProcTypeMask_1=0, ProcCategoryRecovery=0, SpellProcsPerMinuteID=0)
                             for i, n in [(2, 2), (8, 0)]],
        "SpellMisc": [dict(SpellID=1, SchoolMask=4, DifficultyID=0, Attributes_0=32),
                      dict(SpellID=1, SchoolMask=8, DifficultyID=1, Attributes_0=0)],
        "SpellCooldowns": [dict(SpellID=1, DifficultyID=0, RecoveryTime=5, CategoryRecoveryTime=7),
                           dict(SpellID=1, DifficultyID=1, RecoveryTime=9, CategoryRecoveryTime=11)],
        "ChrClasses": [dict(ID=i) for i in (1, 2, 8)],
        "Profession": [dict(SkillLineID=30)],
        "SkillLine": [dict(ID=i, ParentSkillLineID=p, CategoryID=c)
                      for i, p, c in [(20, 0, 7), (30, 0, 11), (31, 30, 11), (40, 0, 7), (41, 0, 7)]],
        "SkillRaceClassInfo": [dict(SkillID=20, ClassMask=129), dict(SkillID=41, ClassMask=-1)],
        "SkillLineAbility": [dict(Spell=s, SkillLine=l, ClassMask=m)
                             for s, l, m in [(1, 20, 128), (2, 31, 0), (3, 20, 0), (3, 31, 0), (10, 40, 0), (11, 41, 0)]],
        "TalentTab": [dict(ID=10, ClassMask=128)],
        "Talent": [dict(ID="7", TabID=10, ClassID=0, SpellID=0, SpellRank_0=1, SpellRank_1=6)],
        "TraitDefinition": [dict(ID="20", SpellID=3), dict(ID="21", SpellID=8)],
        "TraitNodeEntry": [dict(ID="7", TraitDefinitionID="20")],
        "TraitNodeXTraitNodeEntry": [dict(TraitNodeEntryID="7", TraitNodeID="30")],
        "TraitNode": [dict(ID="30", TraitTreeID=40)],
        "SkillLineXTraitTree": [dict(TraitTreeID=40, SkillLineID=20)],
    }
    return pack.catalog(db.__getitem__, [(i, {"SpellID": s}) for i, s in
                                         [(100, 1), (100, 1), (101, 1), (100, 2), (None, 8), (102, 4)]])


def observed():
    return pack.observations({"playerCasts": {"19049": "2026-12-03"}, "files": {"player file name": {}}, "creatures": {
        "20": {"name": "private creature name", "spells": {"1": ["private spell name", 1, 2, 3],
              "4": ["private spell name", 2, 4, 0], "55": ["aura", 0, 0, 6], "8": ["zero", 0, 0, 0]}},
        "10": {"spells": {"1": ["name", 2, 3, 1], "55": ["aura", 0, 0, 8]}},
        "30": {"spells": {}}
    }})


class SpellPacks(unittest.TestCase):
    def test_parenthesized_author_labels(self):
        keep = ["Test of Faith", "Contest", "Light (Rank 2)", "Trial (Test of Strength)", "Alpha (Phase)"]
        tags = ["(DNT) Add Threat", "Spell Name (dnt)", "(NYI)", "Magic ( PH )", "Light (TEST)"]
        rows = [dict(ID=i, Name_lang=name) for i, name in enumerate(keep + tags)]
        data = pack.catalog(lambda table: rows if table == "SpellName" else [], [])
        self.assertEqual([s["name"] for s in data["spells"].values()], keep)

    def test_db2(self):
        data = fixture()
        s = data["spells"]
        self.assertEqual(set(s), {1, 2, 3, 6, 8, 10, 11})
        self.assertEqual(s[1], dict(name='Alpha [50%] "X"', subtext="Rank 2", school=4, cdMs=7,
                                    passive=True, skillLine=20, classId=8, classMask=128, kinds=55))
        self.assertEqual(s[2]["kinds"], pack.SPELL | pack.AURA | pack.PROFESSION | pack.ITEM)
        self.assertEqual(s[3]["skillLines"], [20, 31])
        self.assertEqual(s[3]["classMask"], 129)
        self.assertNotIn("classId", s[3])
        self.assertNotIn("skillLine", s[3])
        self.assertEqual(s[10]["kinds"], pack.SPELL)
        self.assertEqual(s[11]["kinds"], pack.SPELL)
        self.assertEqual(data["items"], {100: {1, 2}, 101: {1}})
        self.assertEqual(data["itemsOf"], {1: {100, 101}, 2: {100}})
        self.assertEqual(data["talents"]["Talent:7"][1],
                         dict(spell=6, rank=2, tree=10, classId=8, classMask=128))
        self.assertEqual(data["talents"]["TraitNodeEntry:7"], [dict(spell=3, tree=40, classMask=129)])
        self.assertEqual(data["talents"]["TraitDefinition:21"], [dict(spell=8)])

    def test_canonical_ids(self):
        for bad in ("01", "0", "-1", "+1", " 1", "１", 1, str(2**53)):
            spell = ["spell", 1, 0, 0]
            for rows in ({bad: {"spells": {}}}, {"1": {"spells": {"1": spell, bad: spell}}}):
                with self.assertRaises(ValueError):
                    pack.observations({"creatures": rows})

    def test_observations(self):
        mine = observed()
        self.assertEqual(mine["byNpc"][20], {1: [1, 2, 3], 4: [2, 4, 0], 55: [0, 0, 6]})
        self.assertEqual(mine["bySpell"], {1: [[10, 6], [20, 6]], 4: [[20, 6]], 55: [[10, 8], [20, 6]]})
        self.assertNotIn(30, mine["byNpc"])
        self.assertEqual(mine["playerCasts"], {19049: "2026-12-03"})
        with self.assertRaises(ValueError):
            pack.observations({"creatures": {"1": {"spells": {"2": ["x", "3", 0, 0]}}}})
        with self.assertRaisesRegex(ValueError, "outside the checkout"):
            pack.write_pack(ADDON / "Compendium_SpellsLocal", mine, "fixture")

    def test_optional_packs_reader_and_rebuild(self):
        with TemporaryDirectory() as tmp:
            local, shipped = Path(tmp) / "local", Path(tmp) / "shipped"
            pack.write_pack(local, observed(), "fixture")
            pack.write_pack(shipped, fixture(), "fixture", "fixture-build")
            self.assertNotIn("private", "".join(p.read_text() for p in local.iterdir()))
            for order in ((local, shipped), (shipped, local)):
                lua, _ = sim_compendium.setup(17)
                lua.execute("""
                    S = HarvestChecklist.Spells
                    assert(not S.Has(1) and not S.Get(1))
                    function search(filter, text, source)
                        local model = HarvestChecklist.BookSpellModel
                        local ent = {filter=filter, find=text, source=source}
                        for _=1,100 do
                            local result = model.list(ent)
                            if not result.waiting then return result end
                            TICK(1/60,true)
                        end
                        error("catalog never settled")
                    end
                """)
                load_pack(lua, order[0])
                self.assertTrue(lua.eval("S.Has(1)"))
                header = lua.globals().CompendiumSpells["mine" if order[0] == local else "shipped"]
                self.assertEqual(header.formatVersion, 1)
                self.assertTrue(header.provenance)
                if order[0] == local:
                    lua.execute('assert(S.Get(1).name == "Spell #1" and S.Get(1).kinds == 3 and #S.OfItem(100) == 0)')
                else:
                    lua.execute("assert(not S.Get(55) and #S.OfCreature(20) == 0)")
                load_pack(lua, order[1])
                lua.execute("""
                    local r = S.Get(1)
                    assert(r.id == 1 and r.kinds == 55 and r.seen and r.passive and #r.casters == 2)
                    assert(S.Get(4).kinds == 1 and S.Get(55).kinds == 2 and S.Get(55).seen)
                    assert(not S.Get(99999) and not S.Get(11).seen)
                    local c = S.OfCreature(20)
                    assert(#c == 3 and c[1].spell == 1 and c[2].spell == 4 and c[3].spell == 55)
                    assert(c[1].start == 1 and c[1].cast == 2 and c[1].aura == 3 and c[1].total == 6)
                    assert(c[1].isAura and not c[2].isAura and c[3].isAura)
                    assert(S.CastersOf(1)[1].npc == 10 and S.CastersOf(55)[1].total == 8)
                    assert(S.ItemsOf(1)[2] == 101 and S.OfItem(100)[2] == 2)
                    assert(S.TalentsOf(6)[1].rank == 2 and S.TalentsOf(3)[1].tree == 40)
                    local c = HarvestChecklist
                    CompendiumProfessions.Recipes[6] = {"Hidden"}
                    CompendiumProfessions.RecipeTrainers = CompendiumProfessions.RecipeTrainers or {}
                    CompendiumProfessions.RecipeTrainers[6] = {1}
                    local function expect(result,ids)
                        assert(result.count==#ids,result.count)
                        local wanted={}
                        for _,id in ipairs(ids) do wanted[id]=true end
                        for i=2,result.count+1 do
                            local id=result.items[i].spell
                            assert(wanted[id],id)
                            wanted[id]=nil
                        end
                    end
                    local results = search("client", "AlPhA")
                    assert(results.count == 3 and results.items[2].spell == 2 and results.items[3].spell == 3)
                    assert(search("all", "[50%]").count == 1 and search("all", "missing").count == 0)
                    expect(search("client"),{1,2,3,4,6,8,10,11,55})
                    expect(search("all","alpha"),{1})
                    expect(search("all"),{1,4,6,55})
                    expect(search("spell"),{1,4,6})
                    expect(search("aura"),{1,55})
                    expect(search("all",nil,"monster"),{1,4,55})
                    for key,ids in pairs({spell={1,2,3,4,6,8,10,11},aura={1,2,3,55},talent={1,3,6,8},
                                          class={1,3},profession={2,3},item={1,2,8},monster={1,4,55}}) do
                        expect(search("client",nil,key),ids)
                    end
                    c.SpellRecent.evidence[99999]={kinds=1,seen=true}
                    c.SpellRecent.revision=1
                    expect(search("all"),{1,4,6,55,99999})
                    expect(search("all",nil,"monster"),{1,4,55,99999})
                    r.items[1] = 0
                    S.Get(3).skillLines[1] = 0
                    assert(S.ItemsOf(1)[1] == 100 and S.Get(3).skillLines[1] == 20)
                """)
                lua.execute((ADDON / "Harvest_Checklist/Spells.lua").read_bytes())
                lua.execute((ADDON / "Harvest_Checklist/Sources.lua").read_bytes())
                lua.execute("assert(S == HarvestChecklist.Spells and S.Get(1).seen and S.PlayerCast(19049))")
                lua.execute("CompendiumSpells.mine = nil; local seen = 0; S.Each(function(_,_,_,obs) if obs then seen = seen + 1 end end); assert(not S.Get(4) and seen == 0)")
            pack.write_pack(local, pack.observations({"creatures": {}, "playerCasts": {}}), "new")
            self.assertEqual(len(list(local.glob("*.lua"))), 1)
            load_pack(lua, local)
            lua.execute("CompendiumSpells.shipped = nil; local total = 0; S.Each(function() total = total + 1 end); assert(total == 0)")

    def test_reader_before_sources_and_atomic_retry(self):
        lua = luagame.runtime()
        s = lua.execute((ADDON / "Harvest_Checklist/Spells.lua").read_bytes())
        self.assertFalse(s.Has(1))
        with TemporaryDirectory() as tmp:
            out = Path(tmp)
            pack.write_pack(out, fixture(), "first", "build")
            manifest, = out.glob("*.toc")
            first = manifest.read_bytes()
            replace = Path.replace
            def fail_toc(path, target):
                if target == manifest:
                    raise OSError("interrupted before publish")
                return replace(path, target)
            with patch.object(Path, "replace", fail_toc), self.assertRaises(OSError):
                pack.write_pack(out, fixture(), "second", "build")
            self.assertEqual(manifest.read_bytes(), first)
            load_pack(lua, out)
            self.assertEqual(lua.eval("CompendiumSpells.shipped.built"), "first")
            pack.write_pack(out, fixture(), "third", "build")
            self.assertEqual({p.name for p in out.glob("*.lua")},
                             {n for n in manifest.read_text().splitlines() if n.endswith(".lua")})
            with self.assertRaisesRegex(ValueError, "own output directory"):
                pack.write_pack(out, observed(), "mixed")

    def test_real_packs(self):
        lua = reader()
        shipped_metrics = load_pack(lua, SHIPPED)
        self.assertLess(shipped_metrics["max_constants"], 262143)
        work_budget.compare_to_base(
            "spells_pack_shipped",
            ["addon"],
            lambda root: load_pack(reader(root / "addon"), root / "addon" / "Compendium_Spells"),
            head=shipped_metrics,
            key_files=[Path(__file__)],
        )
        lua.execute("""
            local S = HarvestChecklist.Spells
            assert(S.Get(133).name == "Fireball" and S.Get(133).classId == 8)
            assert(S.Get(4036).skillLine == 202 and S.Get(120).cdMs == 10000)
            assert(S.TalentsOf(11083)[1].tree == 41)
            for item, spells in pairs(CompendiumSpells.shipped.items) do
                for _, id in ipairs(spells) do
                    local reverse = false
                    for _, other in ipairs(S.ItemsOf(id)) do reverse = reverse or other == item end
                    assert(reverse and S.Get(id))
                end
            end
        """)
        with TemporaryDirectory() as tmp:
            local = Path(tmp) / "Compendium_SpellsLocal"
            data = observed()
            pack.write_pack(local, data, "test")
            local_metrics = load_pack(lua, local)
            self.assertLess(local_metrics["max_constants"], 262143)
            work_budget.compare_to_base(
                "spells_pack_local",
                ["addon"],
                lambda root: load_pack(reader(root / "addon"), local),
                head=local_metrics,
                key_files=[Path(__file__)],
            )
            self.assertEqual(lua.eval("(function() local n=0 HarvestChecklist.Spells.Each(function(_,_,_,obs) if obs then n=n+1 end end) return n end)()"), len(data["bySpell"]))
            lua.execute("""
                local S = HarvestChecklist.Spells
                for npc, raw in pairs(CompendiumSpells.mine.byNpc) do
                    local previous
                    for _, row in ipairs(S.OfCreature(npc)) do
                        local counts = raw[row.spell]
                        assert(row.start == counts[1] and row.cast == counts[2] and row.aura == counts[3])
                        assert(row.total == row.start + row.cast + row.aura)
                        assert(not previous or previous.total > row.total or
                            (previous.total == row.total and previous.spell < row.spell))
                        previous = row
                        local found = false
                        local casters = S.CastersOf(row.spell)
                        for i, caster in ipairs(casters) do
                            local last = casters[i-1]
                            assert(not last or last.total > caster.total or
                                (last.total == caster.total and last.npc < caster.npc))
                            found = found or (caster.npc == npc and caster.total == row.total)
                        end
                        assert(found and S.Get(row.spell).seen)
                    end
                end
            """)


if __name__ == "__main__":
    unittest.main()
