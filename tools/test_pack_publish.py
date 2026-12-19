"""Interrupt each commit step and read the resulting TOCs with Lua 5.1."""
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / "data")]
import droptables_pack as dt
import eglink_pack as eg
import luagame
from pack_publish import publish_pack


def load(lua, out):
    toc, = out.glob("*.toc")
    for line in toc.read_text(encoding="utf-8").splitlines():
        if line.endswith(".lua"):
            lua.execute((out / line).read_bytes())
        if line.startswith("## X-Data-License: "):
            assert (out / line.split(": ", 1)[1]).is_file()


class Publication(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.out = Path(temp.name) / "pack"

    def publish(self, n):
        return publish_pack(self.out, "Fixture", "Test", "Test",
                            [("Init", f"pack = {{{n}}}"), ("Index", f"pack[2] = {n}")], licence=str(n))

    def test_each_rename(self):
        old = self.publish(1)
        toc = self.out / "Fixture.toc"
        before = {p: p.read_bytes() for p in self.out.iterdir()}
        replace = Path.replace
        for fail_at in range(4):
            calls = []

            def interrupt(path, target):
                calls.append(target)
                if len(calls) == fail_at + 1:
                    raise OSError("interrupted")
                return replace(path, target)

            with patch.object(Path, "replace", interrupt), self.assertRaisesRegex(OSError, "interrupted"):
                self.publish(fail_at + 2)
            self.assertEqual(calls[-1] == toc, fail_at == 3)
            self.assertEqual({p: p.read_bytes() for p in before}, before)
            lua = luagame.runtime()
            load(lua, self.out)
            lua.execute("assert(pack[1]==1 and pack[2]==1)")
        new = self.publish(6)
        self.assertEqual(set(self.out.glob("*.lua")), set(new))
        self.assertEqual(len(list(self.out.glob("*.txt"))), 1)
        self.assertFalse(any(p.exists() for p in old))

    def test_interrupted_cleanup_leaves_new_generation_readable(self):
        old = self.publish(1)
        unlink = Path.unlink

        def interrupt(path, **kwargs):
            if path in old:
                raise OSError("cleanup")
            return unlink(path, **kwargs)

        with patch.object(Path, "unlink", interrupt), self.assertRaisesRegex(OSError, "cleanup"):
            self.publish(2)
        lua = luagame.runtime()
        load(lua, self.out)
        lua.execute("assert(pack[1]==2 and pack[2]==2)")
        self.publish(2)
        self.assertFalse(any(p.exists() for p in old))

    def test_compile_and_collision_precede_commit(self):
        from lupa.lua51 import LuaSyntaxError
        first, second = self.publish(1)
        with self.assertRaises(LuaSyntaxError):
            publish_pack(self.out, "Fixture", "Test", "Test", [("Init", "x=1"), ("Bad", "x=")])
        self.assertEqual(set(self.out.glob("*.lua")), {first, second})
        first.write_text("tampered")
        with self.assertRaisesRegex(ValueError, "immutable chunk"):
            self.publish(1)
        self.assertEqual(first.read_text(), "tampered")

    def test_agent_evidence(self):
        # Synthetic Hand of Justice sample. The shipped Angerforge sample is the axe (11816).
        data = {
            "loot": {"sources": {
                "npc:9033": {"windows": 7, "items": {"11815": {"drops": 1, "quantity": 1}}},
                "npc:9033|group": {"windows": 4, "items": {"11815": {"drops": 2, "quantity": 2}}},
            }},
            "vendors": {"vendors": {"227853": {"entries": {"item:272437": {
                "itemId": 272437, "costItems": [{"currencyId": 3469, "amount": 125}]}}}}},
            "turn_ins": {"quests": {"8467": [{"xp": 566, "money": 0, "level": 55, "sources": 2,
                "rep": [{"factionId": 576, "change": 50, "to": -2785}]}]}},
        }
        with patch.object(eg, "OUT", self.out), patch.object(eg.game, "db2_table", return_value=[]), \
                patch.object(eg.eglink, "dataset", side_effect=lambda build, name: data.get(name)):
            pack = eg.Pack()
            pack.add("1.60.1.1")
            data = {"quests.enUS": {"quests": {q: {"rewards": {"reputation": [{"factionId": 576, "tier": 3}]}}
                                             for q in ("8467", "8468")}}}
            pack.add("1.60.1.2")
            eg.write(pack)
        lua = luagame.runtime()
        load(lua, self.out)
        for name in ("Sources", "Claims"):
            lua.execute((HERE.parent / "addon" / "Harvest_Checklist" / (name + ".lua")).read_bytes())
        lua.execute("""
            local C = HarvestChecklist.Claims
            local solo = C.Loot("npc:9033")
            local grp = C.Loot("npc:9033|group")
            assert(solo.windows == 7 and solo.items[1].item == 11815 and solo.items[1].drops == 1)
            assert(grp.windows == 4 and grp.items[1].item == 11815 and grp.items[1].drops == 2)
            local cost = C.Vendor(227853).rows[1].costs[1]
            assert(cost.currency == 3469 and cost.n == 125)
            local q = C.Quest(8467)
            local ti = C.TurnIn(8467)
            local qs = C.Source(q.build, "quests.enUS")
            local tis = C.Source(ti.build, "turn_ins")
            assert(qs.build == "1.60.1.2" and tis.build == "1.60.1.1")
            assert(q.reputation[1].tier == 3 and qs.link:match("/quests%.enUS%.json$"))
            assert(tis.link:match("/turn_ins%.json$"))
            local o = ti.obs[1]
            assert(o.level == 55 and o.xp == 566 and o.money == 0 and o.sources == 2)
            assert(o.rep[1].faction == 576 and o.rep[1].change == 50 and o.rep[1].to == -2785)
            local listed = C.Quest(8468)
            assert(C.Source(listed.build, "quests.enUS").build == "1.60.1.2" and listed.reputation[1].faction == 576)
            assert(not C.TurnIn(8468))
        """)

    def test_claims_readers(self):
        lua = luagame.runtime()
        eg_out, dt_out = self.out / "eg", self.out / "dt"
        eg_out.mkdir(parents=True)
        (eg_out / "Compendium_EGLink.toc").write_text("Data.lua\nData_npc1.lua\n")
        (eg_out / "Data_npc1.lua").write_text("old")
        (eg_out / "Data_other1.lua").write_text("unowned")
        with patch.object(eg, "OUT", eg_out), patch.object(eg.game, "db2_table", return_value=[]):
            pack = eg.Pack()
            pack.builds = ["1.2"]
            pack.npc[42] = dict(name='Mira "M"', offers={1}, takes={2}, levels={4}, react={},
                                windows={"merchant"}, pts={}, died={}, build=1)
            eg.write(pack)
        self.assertFalse((eg_out / "Data_npc1.lua").exists())
        self.assertTrue((eg_out / "Data_other1.lua").exists())
        shared = {"mobs": {"42": {"buckets": {"1": {"kills": 3, "items": {"55": {"drops": 2, "qty": 4}}}}}},
                  "imports": [{"id": "sample", "name": "Example", "license": "MIT", "notice": "credit"}]}
        with patch.object(dt, "OUT", dt_out):
            dt.write(shared, *dt.reduce(shared, {}))
        load(lua, eg_out)
        load(lua, dt_out)
        for name in ("Sources", "Claims"):
            lua.execute((HERE.parent / "addon" / "Harvest_Checklist" / (name + ".lua")).read_bytes())
        lua.execute(r"""
        local e,d = CompendiumEGLink,CompendiumDropTables
        assert(e.formatVersion==1 and d.formatVersion==1 and e.provenance~=d.provenance)
        assert(e.licence=="CC BY 4.0" and d.licence=="CC BY-SA 4.0" and d.imports[1].licence=="MIT")
        local npc=HarvestChecklist.Claims.Npc(42)
        assert(npc.name=='Mira "M"' and npc.offers[1] and npc.takes[2])
        assert(npc.drops.kills==3 and npc.drops.solo.items[1].qty==4)
        local drops = HarvestChecklist.Claims.Drops(42)
        assert(drops==npc.drops and drops.items[1].item==55 and drops.items[1].qty==4)
        assert(drops.solo.items[1].drops==2 and #drops.skins==0)
        """)


if __name__ == "__main__":
    unittest.main()
