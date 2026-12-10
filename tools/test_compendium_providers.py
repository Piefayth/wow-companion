"""Exercise the agent capabilities against the shipped records and a simulated character."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from harness_compendium import setup


def main():
    lua, _ = setup(17, plant=True, packs=True)
    lua.execute("""
        local sources = PROVIDED.itemSource.sources(11816)
        for _, r in ipairs(sources or {}) do
            if r.npc == 9033 and r.group and r.source.name == "Efficient Games" then
                assert(r.drops == 2 and r.of == 4 and r.denominator == "windows" and r.source.build)
                return
            end
        end
        error("Missing General Angerforge's grouped Hand of Justice windows")
    """)
    lua.execute("""
        local q = PROVIDED.compendium.thing("quest", 4941)
        assert(q.prev[1] == 4903 and q.next == 4974 and q.source.build)
        local a = PROVIDED.compendium.thing("quest", 376).alsoDone
        assert(a.members >= 2 and a.characters >= a.members and a.before[1] == 363)
    """)
    lua.execute("""
        local c = HarvestChecklist
        local function npc(id)
            c.Book.Claim(c.BookFacts(), "npc", id, c.Claims.Npc(id))
            return PROVIDED.compendium.thing("npc", id)
        end
        local pix = npc(227853)
        assert(#pix.wares == 25)
        for _, w in ipairs(pix.wares) do assert(w.key and w.costs[1].currency == 3469 and w.source.build) end
        local sellers = c.Claims.Item(252850).vendors
        assert(#sellers == 2)
        for _, id in ipairs(sellers) do
            local found
            for _, w in ipairs(npc(id).wares) do
                if w.item == 252850 then found = w.costs[1].currency == 3402 and w.costs[1].n == 60 end
            end
            assert(found)
        end
        assert(#npc(11098).lessons > 0)
    """)
    import recipes
    assert len(list(recipes.seller_terms(252850))) == 2
    print("Compendium provider evidence passed")


if __name__ == "__main__":
    main()
