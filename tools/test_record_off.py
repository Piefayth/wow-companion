"""With Harvest's Record off, play is still tallied and the Compendium folds nothing new
(python -I tools/guard.py tools/test_record_off.py; needs `pip install lupa`).

Harvest tells every record it makes to its subscribers, each marked whether the journal holds it
(Journal.lua's H.On: fn(rec, written)). Loot's tallies (the Haul, its tooltips) count every one, Record
on or off; the Compendium (Harvest_Checklist) folds only written ones, so what it holds live is what
its read of the journal holds next session. d8a1b087 told only written records, which stopped Loot's
tallies with Record off; here both, through the real files.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402
import compendium
from wowsim import compendium as tc  # noqa: E402

ROOT = os.path.join(HERE, "..")

LOOT = r"""
local fns = {}
Harvest = { On = function(a, b) fns[#fns + 1] = b or a end, Model = { KEEP = 600 } }
WC = { Saved = function() end, LootData = { Changed = function() end } }
WowCompanionLootDB = {}
time = os.time
C_QuestLog = { GetNumQuestLogEntries = function() return 0 end }
C_Item = { GetItemInfo = function() end, GetItemInfoInstant = function() end }
Enum = { ItemClass = { Questitem = 12 } }
function HAND(rec, written) for _, fn in ipairs(fns) do fn(rec, written) end end
"""


def epoch():
    lua = tc.collector()
    lua.execute("""
        local H = Harvest
        local live = {}
        H.On("off", function(r, written)
            if not written then live[r.kind] = true end
            if r.kind=="kill" then live.kills=(live.kills or 0)+1 end
        end)
        HarvestDB.on = false
        H.Switched()
        local function plate(n)
            local token = "nameplate"..n
            UNITS[token] = { guid="Creature-0-1-1-1-123-"..n, controlled=false, dead=false }
            FIRE("NAME_PLATE_UNIT_ADDED", token)
        end
        plate(1)
        FIRE("NAME_PLATE_UNIT_REMOVED", "nameplate1")
        UNITS.nameplate1 = nil
        plate(2)
        UNITS.target = UNITS.nameplate2
        FIRE("PLAYER_TARGET_CHANGED")
        UNITS.npc = { guid="Creature-0-1-1-1-42-3", controlled=false }
        FIRE("MERCHANT_SHOW")
        local dead = "Creature-0-1-1-1-500-4"
        FIRE("PARTY_KILL", "Player-1", dead)
        assert(not live.kill)
        UNITS.target = { guid=dead, dead=true, controlled=false }
        FIRE("PARTY_KILL", "Player-1", dead)
        UNITS.target = UNITS.nameplate2
        local ep, sess, resetFired = H.Epoch(), H.Session(), 0
        H.Hook("reset", "test_record_off", function() resetFired = resetFired + 1 end)
        H.Count("offonly")
        assert(live.life and live.kill and live.unit and live.vendor and HarvestDB.live.k == 0)
        PX = .6
        HarvestDB.on = true
        H.Switched()
        assert(H.Epoch() == ep + 1 and H.Session() ~= sess and resetFired == 1)
        FIRE("PLAYER_TARGET_CHANGED")
        FIRE("MERCHANT_UPDATE")
        UNITS.target = { guid=dead, dead=true, controlled=false }
        Enum.LootSlotType = { Item=1, None=0 }
        function GetNumLootItems() return 1 end
        function IsFishingLoot() return false end
        function GetLootSlotType() return 1 end
        function GetLootSlotLink() return "item:101" end
        function GetLootSlotInfo() return nil,nil,1 end
        function GetLootSourceInfo() return dead,1 end
        C_Item = { GetItemInfoInstant = function() return 101 end }
        FIRE("LOOT_READY")
        FIRE("LOOT_CLOSED")
        FIRE("PLAYER_LOGOUT")
        assert(live.kills == 1)
    """)
    chunk = lua.globals().HarvestDB.chunks[2]
    assert "offonly" not in chunk and "Creature-0-1-1-1-123-1" not in chunk
    recs = compendium.records([chunk])
    life, = [r for r in recs if r["kind"] == "life"]
    assert life["guid"].endswith("-2") and life["life"] == 1
    units = [r for r in recs if r["kind"] == "unit"]
    assert [(u["via"], u["life"]) for u in units] == [("plate", 1), ("target", 1)]
    assert recs.index(life) < recs.index(units[0]) and units[0]["behind"] is False
    assert [r["x"] for r in recs if r["kind"] == "vendor"] == [600]
    assert not any(r.get("k") is not None or r["kind"] == "kill" for r in recs)
    assert any(r["kind"] == "loot" and r["id"] == 500 for r in recs)


def main():
    epoch()
    fails = []
    # Loot: a kill made with Record off is tallied
    lua = luagame.runtime()
    lua.execute(LOOT)
    lua.eval("function(text) return assert(loadstring(text, '@Loot.lua'))() end")(
        open(os.path.join(ROOT, "addon", "WowCompanion_Loot", "Loot.lua"), encoding="utf-8").read())
    lua.execute("""HAND({ kind = "session", time = 100, character = "c1" }, false)
        HAND({ kind = "kill", k = 1, npc = 3100, group = 0, map = 7, x = 500, y = 500 }, false)""")
    kills = lua.eval("WowCompanionLootDB.mobs and WowCompanionLootDB.mobs[3100] and WowCompanionLootDB.mobs[3100].k or 0")
    if kills != 1:
        fails.append(f"with Record off, Loot tallied {kills} kills of the creature killed, not 1")
    # the Compendium: records made with Record off fold nothing; the same written fold
    g = tc.fold_world([], [])
    before = g.loadstring("return CANON({ HarvestChecklist.Facts(), HarvestChecklist.Whole(7), BOOK })")()
    recs = [dict(tc.TRUSTED, time=5000, schema=tc.SCHEMA, character="c1", instance="none"),
            {"kind": "at", "map": 7, "x": 500.0, "y": 500.0},
            dict(tc.CALM, kind="unit", via="target", npc=3100, level=12, near=3, map=7, x=500.0, y=500.0),
            {"kind": "kill", "k": 1, "npc": 3100, "group": 0, "map": 7, "x": 500.0, "y": 500.0}]
    for i, rec in enumerate(recs):
        g.NOW = 5000 + i
        g.LIVE(tc.to_lua(luagame_of(g), rec), False)
    g.NOW = 5010
    g.RUN()
    after = g.loadstring("return CANON({ HarvestChecklist.Facts(), HarvestChecklist.Whole(7), BOOK })")()
    if after != before:
        fails.append("with Record off, the Compendium folded records no journal holds")
    for i, rec in enumerate(recs):
        g.NOW = 5000 + i
        g.LIVE(tc.to_lua(luagame_of(g), rec), True)
    g.NOW = 5010
    g.RUN()
    written = g.loadstring("return CANON({ HarvestChecklist.Facts(), HarvestChecklist.Whole(7), BOOK })")()
    if written == before:
        fails.append("the same records written folded nothing either (the check above proves nothing)")
    for f in fails:
        print("FAIL", f)
    print("record off: Loot tallies, the Compendium folds only what is written: " + ("ok" if not fails else f"{len(fails)} problems"))
    return 1 if fails else 0


def luagame_of(g):
    return g._LUA


if __name__ == "__main__":
    sys.exit(main())
