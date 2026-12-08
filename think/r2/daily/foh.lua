local out = {}
for id = 96910, 96922 do
  local q = Polestar and Polestar.Codex and Polestar.Codex.Quest and Polestar.Codex.Quest(id)
  local name = q and (q.name or q.title) or (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)) or "?"
  local pre = q and (q.pre or q.preAny) and table.concat(q.pre or q.preAny, ",") or ""
  local lvl = q and (q.minLevel or q.reqLevel or q.level) or ""
  out[#out+1] = id.." "..tostring(name).." done="..tostring(C_QuestLog.IsQuestFlaggedCompleted(id)).." log="..tostring(C_QuestLog.GetLogIndexForQuestID(id)).." pre="..pre.." lvl="..tostring(lvl)
end
out[#out+1] = "daily "..tostring(C_DateAndTime.GetSecondsUntilDailyReset and C_DateAndTime.GetSecondsUntilDailyReset())
local ok, list = pcall(function() return WC.Errands.List() end)
if ok and type(list)=="table" then for _, e in ipairs(list) do out[#out+1] = "E "..tostring(e.id).." "..tostring(e.text).." "..tostring(e.plan) end end
WowCompanion_Strip.Send(table.concat(out, "\n"))
