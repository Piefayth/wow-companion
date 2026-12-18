local runes,cd=1,12
C_Item={GetItemCount=function(id) return id==6948 and 1 or runes end}
C_Container={GetItemCooldown=function() return 0,cd,1 end}
GetBindLocation=function() return "Inn" end
Harvest={Height=function(done) done(18,.1) return true end}
Clock=1000
local function land(id)
    ARROW_FRAME:OnEvent("UNIT_SPELLCAST_SUCCEEDED","player","cast",id)
    ARROW_FRAME:OnEvent("LOADING_SCREEN_ENABLED")
    ARROW_FRAME:OnEvent("LOADING_SCREEN_DISABLED")
end
assert(not WC.Arrow.Jumps())
land(8690)
local j=WC.Arrow.Jumps()[1]
assert(j.ends==12 and j.ready==11 and j.z==18 and j.ze==.1)
Clock=13000
assert(WC.Arrow.Jumps()[1].ready==0)
cd={secret=true}
assert(not WC.Arrow.Jumps())
cd=0
ARROW_FRAME:OnEvent("HEARTHSTONE_BOUND")
assert(not WC.Arrow.Jumps())
IsSpellKnown=function(id) return id==3567 end
C_Spell={GetSpellCooldown=function() return {startTime=0,duration=0,isEnabled=true} end}
land(3567)
assert(WC.Arrow.Jumps()[1].name=="Teleport: Orgrimmar")
runes=0
assert(not WC.Arrow.Jumps())
