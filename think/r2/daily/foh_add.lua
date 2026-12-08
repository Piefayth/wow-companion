local out = {}
local goals = {[96912]="win 10 duels",[96913]="3 Warsong Gulch matches",[96914]="25 kills in Warsong Gulch",[96915]="3 Arathi Basin matches"}
for i, id in ipairs({96912,96913,96914,96915}) do
  local id2, why = WC.Errands.Add{ text="Accept Field of Honor: Week "..i, note=goals[id].."; take it before you queue. 300 Honor + Rank Points", place={npc=267525}, done={quest={id=id,state="accepted"}}, plan="Field of Honor", step=i }
  out[#out+1] = tostring(id2).." "..tostring(why)
end
local ok, err = pcall(WC.Errands.Route, "Field of Honor")
out[#out+1] = "route "..tostring(ok).." "..tostring(err)
local ok2, t = pcall(WC.Errands.RouteText, "Field of Honor")
out[#out+1] = tostring(t)
WowCompanion_Strip.Send(table.concat(out, "\n"))
