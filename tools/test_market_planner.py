"""Profession inventory, dependencies, and all-or-nothing replacement."""
from pathlib import Path
from types import SimpleNamespace
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).parent))
import luagame
import plan


def main():
    data = SimpleNamespace(recipes={"1": {"learn": 1, "yellow": 2, "grey": 4, "name": "Hide",
                                          "reagents": {"10": 6, "11": 2}}}, name=str)
    book = plan.Book.__new__(plan.Book)
    book.scan = {"house": "Horde"}
    book.rows = {"10": [(1, 1), (100, 5)]}
    st = dict(have={}, held={}, alts={}, bank={}, mail={}, known={"1"}, gold=11, favor=0, skill=1,
              vendor={"10": [dict(price=10, stack=5, stock=5, npc="3", favor=0)]})
    final = dict(kind="craft", spell="1", makes="12", have=1)
    steps = plan.acquire({"10": 6, "11": 2}, st, book)
    assert steps[-1] == dict(kind="missing", item="11", n=2)
    assert sum(s.get("cost", 0) for s in steps) == 11
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "plan.lua"
        path.write_text("original")

        def export(rows):
            plan.write_errands(path, rows, data, "P", None, "165", st)

        for bad in (steps + [final], steps[:-1] + [final], [final] + steps):
            try:
                export(bad)
            except ValueError:
                assert path.read_text() == "original"
            else:
                raise AssertionError("accepted an unsourced craft")
        st["bank"]["11"] = st["held"]["11"] = 2
        complete = plan.acquire({"10": 6, "11": 2}, st, book) + [final]
        assert plan.step_needs(complete, data, st) == {1: [], 2: [1], 3: [2], 4: [], 5: [3, 4]}
        export(complete)
        lua = luagame.runtime()
        lua.execute("""
          WC={Errands={}}
          local E=WC.Errands
          WowCompanion_Strip={Send=function() end}
          function E.Plan() return {{id=99}} end
          function E.Add(e)
            assert(not e.press)
            if e.step==fail then return nil, "rejected" end
            if e.step==1 then assert(e.done.bought.house=="Horde") end
            if e.step==5 then assert(e.needs[1]==103 and e.needs[2]==104) end
            list[100+e.step]=e
            return 100+e.step
          end
          function E.Remove(id) list[id]=nil end
          function E.Route() routed=true end
          list={[99]=true}
          fail=4
        """)
        lua.execute(path.read_text())
        lua.execute("assert(list[99] and not list[101] and not list[103] and not routed) fail=nil")
        lua.execute(path.read_text())
        lua.execute("assert(not list[99] and list[105] and routed)")
    print("planner inventory, missing and forward sources, exact dependencies and add rollback passed")


if __name__ == "__main__":
    main()
