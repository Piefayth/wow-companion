Player.cont, Player.north, Player.west, Player.run = 1, 1500, -4500, 8.75
PlayerMap = 1411
CorpseOnMap = { [1413] = { x = 0.5, y = 0.5 } }
Ghost = true
WowCompanionAimDB.target = {
    owner = "compendium", key = "spot:1",
    points = { { map = 1454, x = 20, y = 30, label = "Saved Goal" } },
}
AIM_EVENTS.PLAYER_LOGIN()
ARROW_FRAME:OnEvent("PLAYER_ENTERING_WORLD")
assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Corpse (The Barrens)")
assert(WC.Aim.Holds("compendium", "spot:1"))
-- Resurrect after reload -> restores the saved goal from WowCompanionAimDB!
Ghost = false
ARROW_FRAME:OnEvent("PLAYER_UNGHOST")
assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Saved Goal")
