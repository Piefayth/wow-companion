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
    print("Compendium provider evidence passed")


if __name__ == "__main__":
    main()
