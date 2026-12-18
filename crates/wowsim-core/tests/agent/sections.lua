WC.Export.Section("errands",function(line) line("an errand") end)
WC.Export.Context()
local db,read=WowCompanionAgentDB,WowCompanion_ExportText
local export=db.context
assert(not db.exportFailures)
assert(contains(read("character"),"class: Druid (11)") and contains(read("character"),"dual wield: no"))
assert(contains(read("skills"),"Mining (186) 42/75"))
local sections={}
for name in read("bars"):match("the sections: (.*)"):gmatch('"([^"]+)"') do
 local text=read(name)
 assert(starts(text,'== '..name..' ==\n-- read 2026-12-06 10:27:03; as it is now: WowCompanion_ExportText("'..name..'")'))
 sections[#sections+1]=text
end
assert(export:match("\n\n(== .*)"):gsub("\n+$","")==table.concat(sections,"\n\n"))
for _,line in ipairs({" 25: macro Forms -- on screen: TopBar 1 (left)"," 49: spell 5179 (spell5179) [spell] -- on screen: LeftBar 1 (L2 + left)","182: item 159 (item159)\n","-- 3 filled","26 (TopBar 2, up)"}) do
 assert(contains(read("action slots"),line),line)
end
SLOTS[26],SLOTS[25]=SLOTS[25],nil
local moved=read("action slots")
assert(contains(moved," 26: macro Forms -- on screen: TopBar 2 (up)") and not contains(moved," 25: ") and db.context==export)
CLOCK="2026-12-06 11:00:00"
assert(contains(read("bags"),'\n-- read '..CLOCK..'; as it is now: WowCompanion_ExportText("bags")\n'))
UnitLevel=nil
assert(contains(read("character"),"-- FAILED, this part is missing: "))
WC.Export.Context()
assert(db.context:match("== character ==\n%-%- read 2026%-12%-06 11:00:00; [^\n]*\nname: Tester\n%-%- FAILED, this part is missing: "))
assert(starts(db.exportFailures[1],"character: "))
function UnitLevel() return 10 end
WC.Export.Context()
assert(not db.exportFailures)
local good=db.context
BAGS[0]=nil
WC.Export.Context()
local head,rest=db.context:match("^([^\n]*)\n(.*)$")
assert(starts(head,"-- kept: the export at ") and contains(head,"found the character released (bags: the backpack reports no slots)") and rest==good)
db.context=nil
WC.Export.Context()
assert(starts(db.context,"-- WowCompanion context, ") and contains(db.context,"-- FAILED, this part is missing: the backpack reports no slots"))
