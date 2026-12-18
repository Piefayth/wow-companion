local holds=WC.Chords.slotHolds
local function step(slot,what,name,holds)
 return {kind="bar",slot=slot,what=what,name=name,holds=holds}
end
local function answer(...)
 local before=#(WowCompanionAgentDB.runs or {})
 ANSWER({...})
 local runs=WowCompanionAgentDB.runs
 local out={}
 for i=before+1,#runs do out[#out+1]=runs[i].label..": "..runs[i].outcome end
 return out
end
local refusal="bar steps: refused, none of this answer's bar steps placed: "
local read=WowCompanion_ExportText
local lines=read("action slots")
assert(contains(lines,"\n 25: macro Forms [spell]\n") and contains(lines,"\n 49: spell 5179 (Wrath) [spell]\n"))
assert(holds(25)=="macro Forms" and holds(49)=="spell 5179")
local out=answer(step(60,"macro","Food","empty"))
assert(holds(60)=="macro Food" and #out==1 and starts(out[1],"bar 60: slot 60: macro Food, was empty"))
SLOTS[61],SLOTS[60]=SLOTS[60],nil
local n=#PROBLEMS
want("stale",answer(step(60,"spell","Healing Touch","macro Food")),{refusal.."slot 60 holds empty, not macro Food"})
assert(holds(60)=="empty" and contains(read("steps run"),"slot 60 holds empty, not macro Food") and #PROBLEMS==n+1)
FORM=true
assert(holds(49)=="spell 5179" and contains(read("action slots"),"spell 5179 (Wrath), now 99999 (Wrath (Moonkin))"))
answer(step(49,"spell","Healing Touch","spell 5179"))
assert(holds(49)=="spell 9889")
FORM=false
SLOTS[25]={"macro",3}
answer(step(25,"macro","Food","macro Forms"))
assert(holds(25)=="macro Cat")
SLOTS[25],SLOTS[49],SLOTS[50]={"macro",1},{"spell",5179},nil
local swap=step(25,"spell","Wrath","macro Forms")
want("swap",answer(swap,step(49,"macro","Forms","spell 9889")),{refusal.."slot 49 holds spell 5179 (Wrath) [spell], not spell 9889"})
assert(holds(25)=="macro Forms" and holds(49)=="spell 5179")
answer(swap,step(49,"macro","Forms","spell 5179"))
assert(holds(25)=="spell 5179" and holds(49)=="macro Forms")
answer(step(25,"empty",nil,"spell 5179"),step(25,"macro","Food","empty"))
assert(holds(25)=="macro Food")
want("missing",answer(step(49,"spell","Wrath")),{refusal.."slot 49 holds macro Forms [spell], not no holds"})
assert(holds(49)=="macro Forms")
answer(step(49,"spell","Wrath","empty"))
assert(holds(49)=="macro Forms")
answer(step(49,"empty",nil,"macro Food"))
assert(holds(49)=="macro Forms")
answer(step(49,"empty",nil,"macro Forms"))
assert(holds(49)=="empty")
out=answer(step(25,"macro","Forms","macro Food"),step(25,"empty",nil,"macro Food"))
assert(holds(25)=="macro Forms" and out[#out]=="bar 25: refused: slot 25 holds macro Forms [spell], not macro Food")
