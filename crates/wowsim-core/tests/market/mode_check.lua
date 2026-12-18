local function targeting()
 for k,v in pairs({SoftTargetFriend=0,SoftTargetFriendArc=2,SoftTargetFriendRange=45,SoftTargetEnemy=1,SoftTargetEnemyArc=1,SoftTargetInteractArc=1}) do
  want(k,tonumber(get(k)),v)
 end
end
fire("PLAYER_LOGIN")
targeting()
HarvestDB.mode=true
Harvest.ModeApply()
assert(tonumber(get("nameplateMaxDistance"))==60 and tonumber(get("nameplateShowOffscreen"))==1)
targeting()
HarvestDB.mode=false
Harvest.ModeApply()
assert(tonumber(get("nameplateShowOffscreen"))==0)
targeting()
HarvestDB.mode=true
Harvest.ModeApply()
fire("PLAYER_LOGOUT")
assert(tonumber(get("nameplateShowOffscreen"))==0)
targeting()
