LOADING["WowCompanion_Travel"] = true
WC.Saved("WowCompanion_Travel", "EarlyDB")
local early_waited = EarlyDB == nil
EarlyDB = { kept = 1 }
FIRE("ADDON_LOADED", "WowCompanion_Travel")
WC.Saved("WowCompanion_Travel", "LateDB")
WC.Saved("WowCompanion_Travel", "EarlyDB")
WC.Saved("NotYetLoaded", "WaitingDB")
return early_waited, type(LateDB), EarlyDB.kept, WaitingDB == nil, WC.Kept("Engine").saved["WowCompanion_Travel"] == nil
