WC.Saved("WowCompanion_Travel", "WowCompanionGroundDB")
local first = WowCompanionGroundDB
if type(first) == "table" then first[0] = "ok" end
WC.Saved("WowCompanion_Travel", "WowCompanionGroundDB")
return type(first), WowCompanionGroundDB == first, type(first) == "table" and first[0] or nil, WC.Kept("Engine").saved["WowCompanion_Travel"] == nil
