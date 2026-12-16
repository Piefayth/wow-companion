"""The export and its live reads (python -I tools/guard.py tools/test_export.py; needs lupa).

Loads the real LiveValue.lua, Chords.lua and Export.lua on a stand-in of the game (the bars, macros and bags as Lua tables) and
holds the one writer to both of its readers: every heading of the export is a section, exactly
WowCompanion_ExportText(that section) for the same state and clock; every heading says when it was
read and the live read that gives it now, so an agent on a section of the character file knows
both, and a later live read says its own time; after the bars change, the live read has the
change and the export written before does not; a section that fails says so where its data would
be, in the export (kept in exportFailures) and the live read alike; a released character keeps the
last export, marked, and the first export ever is written though released; an unknown name is told
the sections; and every WowCompanion_ExportText("name") in the agents' rules (agent/*.md) names a
section there is.
"""
import glob
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
FILE = os.path.join(ROOT, "addon", "WowCompanion_Agent", "Export.lua")
CHORDS = os.path.join(ROOT, "addon", "WowCompanion_Agent", "Chords.lua")

GAME = r"""
CLOCK = "2026-12-06 10:27:03"
date = function() return CLOCK end
WowCompanionAgentDB = {}
-- the bars: slot -> { kind, id, sub }; the frames drawing slots, by slot
SLOTS = {
	[25] = { "macro", 1, "" }, [49] = { "spell", 5179, "spell" }, [182] = { "item", 159, "" },
}
FRAMES = { [25] = { visible = true, label = "TopBar 1" }, [26] = { visible = true, label = "TopBar 2" },
	[49] = { visible = true, label = "LeftBar 1" }, [182] = { visible = false, label = "RightBar 2" } }
MACROS = { [1] = { "Forms", "#showtooltip\n/cast Bear Form" }, [2] = { "Food", "/use Bread" } }
BAGS = { [0] = { { itemID = 159, itemName = "Refreshing Spring Water", stackCount = 5, quality = 1 } } }
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 0
WC = {
	Saved = function() end,
	Kept = function() return {} end,
	Companion = { modules = function() return {} end },
	Safely = function(_, f) return f() end,
	-- Core's item names (ItemNames.lua): the game's, here every item's
	ItemName = function(id) return (C_Item.GetItemInfo(id)) end,
}
function GetProfessions() return nil, 2 end
function GetProfessionInfo(index) assert(index == 2) return "Mining", nil, 42, 75, nil, nil, 186 end
function GetBuildInfo() return "1.60.1", "99" end
function HasAction(slot) return SLOTS[slot] ~= nil end
function GetActionInfo(slot) local s = SLOTS[slot] if s then return s[1], s[2], s[3] end end
function GetActionText(slot) local s = SLOTS[slot] if s and s[1] == "macro" then return MACROS[s[2]][1] end end
function GetMacroInfo(i) local m = MACROS[i] if m then return m[1], nil, m[2] end end
function GetMacroIndexByName() return 0 end
function GetNumMacros() return 2, 0 end
function UnitName() return "Tester" end
function UnitLevel() return 10 end
function UnitClass() return "Druid", "DRUID", 11 end
function UnitRace() return "Tauren" end
function UnitFactionGroup() return "Horde" end
function UnitGUID() return "Player-1" end
function UnitXP() return 1 end
function UnitXPMax() return 2 end
function GetMoney() return 12345 end
function GetBindLocation() return "Bloodhoof" end
function GetInventoryItemLink() end
function InCombatLockdown() return false end
C_CVar = { GetCVar = function() return "0" end }
C_Container = {
	GetContainerNumSlots = function(bag) return BAGS[bag] and 16 or 0 end,
	GetContainerNumFreeSlots = function(bag) return 16 - #(BAGS[bag] or {}) end,
	GetBagName = function() return "Backpack" end,
	GetContainerItemInfo = function(bag, slot) return (BAGS[bag] or {})[slot] end,
	GetContainerItemQuestInfo = function() return {} end,
}
C_Item = { GetItemInfoInstant = function(id) return id end, GetItemInfo = function(id) return "item" .. id end }
C_Spell = { GetSpellInfo = function(id) return { name = "spell" .. id } end }
C_QuestLog = { GetNumQuestLogEntries = function() return 0 end }
C_SpellBook = { GetNumSpellBookSkillLines = function() return 0 end, IsSpellKnown = function(id) return id == 674 and false or false end }
Enum = { SpellBookSpellBank = { Player = 0 } }
"""


def main():
    lua = luagame.runtime()
    lua.execute(GAME)
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion", "LiveValue.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Agent", "AgentStore.lua"), encoding="utf-8").read())
    lua.execute(open(CHORDS, encoding="utf-8").read())
    lua.execute("WC.Chords.actionFrames = function() return FRAMES end")  # the frames drawing slots
    lua.execute(open(FILE, encoding="utf-8").read())
    lua.execute('WC.Export.Section("errands", function(line) line("an errand") end)')
    fails = []

    def want(what, got, expect):
        if got != expect:
            fails.append(f"{what}:\n{got!r}\nwanted\n{expect!r}")

    lua.execute("WC.Export.Context()")
    export = lua.eval("WowCompanionAgentDB.context")
    want("the export failed nowhere", lua.eval("WowCompanionAgentDB.exportFailures"), None)
    assert "class: Druid (11)" in lua.eval('WowCompanion_ExportText("character")')
    assert "dual wield: no" in lua.eval('WowCompanion_ExportText("character")')
    assert "Mining (186) 42/75" in lua.eval('WowCompanion_ExportText("skills")')
    told = lua.eval('WowCompanion_ExportText("bars")')
    if not told.startswith('no section "bars"; the sections: '):
        fails.append(f"an unknown section is not told the sections: {told!r}")
    names = re.findall(r'"([^"]+)"', told.split(": ", 1)[1])
    blocks = re.split(r"\n\n(?=== (?:%s) ==\n)" % "|".join(map(re.escape, names)), export.rstrip("\n"))
    want("the export's sections, in order", [re.match(r"== (.+?) ==", b).group(1) for b in blocks[1:]], names)
    for name, block in zip(names, blocks[1:]):
        want(f"the export's {name} is its live read", lua.eval(f"WowCompanion_ExportText({name!r})"), block)
    for heading in re.finditer(r"^== (.+?) ==\n(.*)$", export, re.M):
        if not re.fullmatch(r'-- read 2026-12-06 10:27:03; as it is now: WowCompanion_ExportText\("[^"]+"\)', heading.group(2)):
            fails.append(f"{heading.group(1)}'s heading says no read time and live read: {heading.group(2)!r}")
    slots = lua.eval('WowCompanion_ExportText("action slots")')
    for line in (" 25: macro Forms -- on screen: TopBar 1 (left)", " 49: spell 5179 (spell5179) [spell] -- on screen: LeftBar 1 (L2 + left)",
                 "182: item 159 (item159)\n", "-- 3 filled", "26 (TopBar 2, up)"):
        if line not in slots:
            fails.append(f"the action slots lack {line!r}:\n{slots}")

    # the player moves a button after the reload: the live read has it, the export does not
    lua.execute("SLOTS[26], SLOTS[25] = SLOTS[25], nil")
    moved = lua.eval('WowCompanion_ExportText("action slots")')
    if " 26: macro Forms -- on screen: TopBar 2 (up)" not in moved or " 25: " in moved:
        fails.append(f"the live read does not show the moved button:\n{moved}")
    want("the export written before is unchanged", lua.eval("WowCompanionAgentDB.context"), export)

    lua.execute('CLOCK = "2026-12-06 11:00:00"')
    later = lua.eval('WowCompanion_ExportText("bags")').split("\n")[1]
    want("a later live read says its own time", later, '-- read 2026-12-06 11:00:00; as it is now: WowCompanion_ExportText("bags")')

    # a section that fails, in the export and the live read alike
    lua.execute('UnitLevel = nil')
    failed = lua.eval('WowCompanion_ExportText("character")')
    if "-- FAILED, this part is missing: " not in failed:
        fails.append(f"a failing section's live read does not say so:\n{failed}")
    lua.execute("WC.Export.Context()")
    if not re.search(r'== character ==\n-- read 2026-12-06 11:00:00; [^\n]*\nname: Tester\n-- FAILED, this part is missing: ',
                     lua.eval("WowCompanionAgentDB.context")):
        fails.append("a failing section is not marked in the export")
    kept = lua.eval("WowCompanionAgentDB.exportFailures")
    if not (kept and kept[1].startswith("character: ")):
        fails.append(f"a failing section is not kept in exportFailures: {kept and list(kept.values())!r}")
    lua.execute("function UnitLevel() return 10 end WC.Export.Context()")
    good = lua.eval("WowCompanionAgentDB.context")
    want("a good export clears exportFailures", lua.eval("WowCompanionAgentDB.exportFailures"), None)

    # the character released (the backpack reads no slots): the last export kept, marked
    lua.execute("BAGS[0] = nil WC.Export.Context()")
    released = lua.eval("WowCompanionAgentDB.context")
    head, rest = released.split("\n", 1)
    if not (head.startswith("-- kept: the export at ") and "found the character released (bags: the backpack reports no slots)" in head
            and rest == good):
        fails.append(f"a released character does not keep the last export, marked:\n{released[:300]}")
    lua.execute("WowCompanionAgentDB.context = nil WC.Export.Context()")
    first = lua.eval("WowCompanionAgentDB.context") or ""
    if not (first.startswith("-- WowCompanion context, ") and "-- FAILED, this part is missing: the backpack reports no slots" in first):
        fails.append(f"the first export, released, is not written with its failure:\n{first[:300]}")

    rules = "".join(open(p, encoding="utf-8").read() for p in glob.glob(os.path.join(ROOT, "agent", "*.md")))
    named = set(re.findall(r'WowCompanion_ExportText\("([^"<]+)"\)', rules))  # not "<section>"
    if not named:
        fails.append("agent/*.md never names WowCompanion_ExportText(\"<section>\"): the agents cannot learn of it")
    for name in sorted(named - set(names)):
        fails.append(f'agent/*.md names WowCompanion_ExportText("{name}"), which is no section')

    # A failed primary read falls back to C_SkillInfo. Only a complete fallback clears the warning.
    lua.execute("""
        function GetProfessionInfo() error("unavailable") end
        mining = { name = "Mining", skillLineID = 186, rank = 42, maxRank = 75 }
        C_SkillInfo = {
            GetNumSkillLines = function() return 1 end,
            GetSkillLineInfo = function() return mining end,
        }
    """)
    skills = lua.eval('WowCompanion_ExportText("skills")')
    assert "Mining (186) 42/75" in skills and "-- incomplete:" not in skills
    for field, row in (("rank", "Mining (186) nil/75"), ("maxRank", "Mining (186) 42/nil"),
                       ("skillLineID", "Mining 42/75")):
        mining = lua.globals().mining
        saved = mining[field]
        mining[field] = None
        skills = lua.eval('WowCompanion_ExportText("skills")')
        assert row in skills and "-- incomplete: some skills were not read" in skills, skills
        mining[field] = saved

    # equipped variant links (enchants/suffixes/bonus IDs) are preserved, bare links stay compact
    lua.execute(r'''
    GetInventoryItemLink = function(_, slot)
        if slot == 3 then return "|cff0070dd|Hitem:252534:0:0:0:0:0:0:0:60:0:0:0:0|h[Prowler's Leather Shoulders]|h|r" end
        if slot == 12 then return "|cff1eff00|Hitem:11973:0:0:0:0:0:-18:12345:60:0:0:0:0|h[Hematite Link of the Tiger]|h|r" end
    end
    GetInventoryItemDurability = function() return nil, nil end
    C_Item.GetItemInfo = function(link)
        if type(link) == "string" and link:find("11973", 1, true) then return "Hematite Link of the Tiger", link, 2, 43 end
        if type(link) == "string" and link:find("252534", 1, true) then return "Prowler's Leather Shoulders", link, 3, 47 end
        return "item" .. tostring(link)
    end
    C_Item.GetItemInfoInstant = function(link)
        return tonumber(tostring(link):match("item:(%d+)") or link)
    end
    ''')
    eq = lua.eval('WowCompanion_ExportText("equipped")')
    if "link item:11973:0:0:0:0:0:-18:12345:60:0:0:0:0" not in eq:
        fails.append(f"variant equipped link not preserved in equipped export:\n{eq}")
    if "252534) ilvl 47, link" in eq:
        fails.append(f"bare equipped item with no enchant/suffix should not emit redundant link:\n{eq}")

    for f in fails:
        print("FAIL", f)
    print(f"export: {len(names)} sections, {len(fails)} failed")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
