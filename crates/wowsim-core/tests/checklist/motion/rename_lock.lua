assert(WC.Rename.CanRename() == true)
WC.Rename.Open("")
assert(WowCompanionRenameBox:IsShown() and WowCompanionRenameBox:HasFocus())
assert(WowCompanionRenameBox.events.PLAYER_REGEN_DISABLED)
WowCompanionRenameBox:SetText("NewName")
local runner = WC.Kept("Background").runner
local typed = WowCompanionRenameBox.hooks.OnTextChanged[1]
-- Idle typing must not wake an idle scheduler.
typed(WowCompanionRenameBox, false)
assert(not runner:IsShown())
typed(WowCompanionRenameBox, true)
assert(not runner:IsShown())
-- While background work is queued, only userInput=true yields the next turn.
debugprofilestop = function() return 0 end
local ran = 0
WC.Background(function() ran = ran + 1 return ran >= 2 end)
assert(runner:IsShown())
typed(WowCompanionRenameBox, false)
runner.scripts.OnUpdate(runner, 0.02)
assert(ran == 1)
typed(WowCompanionRenameBox, true)
runner.scripts.OnUpdate(runner, 0.02)
assert(ran == 1 and runner:IsShown())
runner.scripts.OnUpdate(runner, 0.02)
assert(ran == 2 and not runner:IsShown())
WowCompanionRenameBox.scripts.OnEvent(WowCompanionRenameBox, "PLAYER_REGEN_DISABLED")
assert(not WowCompanionRenameBox:IsShown() and not WowCompanionRenameBox:HasFocus() and RENAMED == 0)
InCombatLockdown = function() return true end
assert(WC.Rename.CanRename() == false)
WC.Rename.Open("")
assert(not WowCompanionRenameBox:IsShown())

InCombatLockdown = function() return false end
local talk
for _, r in ipairs(ROWS) do if r.label == "Talk button" then talk = r end end
talk.onClick()
assert(WCBindCapture:IsShown() and BUS.COMBAT_CHANGED and #BUS.COMBAT_CHANGED > 0)
for _, fn in ipairs(BUS.COMBAT_CHANGED) do fn(true) end
local msg=COMMANDS[#COMMANDS]
assert(not WCBindCapture:IsShown() and msg.kind=="bind" and msg.field=="talk" and msg.capture=="7.1" and msg.value=="cancel")
-- A late answer (collecting a press) arriving in combat must cancel without SetPropagateKeyboardInput
talk.onClick()
InCombatLockdown = function() return true end
for _, fn in ipairs(BUS.COMPANION_ANSWER or {}) do fn({ binding = "7.2" }) end
local msg=COMMANDS[#COMMANDS]
assert(not WCBindCapture:IsShown() and msg.kind=="bind" and msg.field=="talk" and msg.capture=="7.2" and msg.value=="cancel")
