Player.cont, Player.north, Player.west, Player.run = 1, 1500, -4500, 8.75
PlayerMap = 1411
CorpseOnMap = { [1411] = { x = 0.3, y = 0.4 } }
Ghost = true
assert(not ARROW_FRAME:IsShown())
ARROW_FRAME:OnEvent("PLAYER_ENTERING_WORLD")
assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Corpse")
STEP()
assert(GET_AIM() and GET_AIM().corpse and GET_AIM().way and GET_AIM().way.legs[1].kind == "walk")
