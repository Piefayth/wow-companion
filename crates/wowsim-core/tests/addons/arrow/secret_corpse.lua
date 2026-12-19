local D = WC.Travel.Data
local org, tb = D.nodes[23], D.nodes[22]
WowCompanionNavKnown = { [22] = true, [23] = true }
Maps[1412] = { name = "Mulgore", cont = 1, north0 = tb.x + 500, west0 = tb.y + 500, span = 1000 }
Player.cont, Player.north, Player.west, Player.run = 1, org.x, org.y, 7
PlayerMap = 1411

-- Prior aim active
WC.Aim.Set("errands", "e-nil", { { map = 1412, x = 50, y = 50, label = "Keep Me" } })
STEP()
assert(GET_LABEL() == "Keep Me")
assert(GET_AIM().way.legs[1].kind ~= "walk", "expected living route to use jump/flight first")

-- Ghost without a corpse position preserves ownership and suspends the living cue.
CorpseOnMap = {}
Ghost = true
ARROW_FRAME:OnEvent("PLAYER_ALIVE")
assert(GET_LABEL() == "Keep Me", "nil corpse corrupted prior aim label")
assert(WC.Aim.Holds("errands", "e-nil"))
STEP()
assert(not GET_AIM().way and not WC.Arrow.At() and ARROW_FRAME.alpha==0)

-- 6b: Secret corpse return value -> no error, prior aim intact
CorpseOnMap = { [1411] = { secret = true }, [1413] = { secret = true } }
ARROW_FRAME:OnEvent("ZONE_CHANGED_NEW_AREA")
assert(GET_LABEL() == "Keep Me")

-- 6c: Throwing GetCorpseMapPosition -> caught by pcall, no error
CorpseOnMap = { [1411] = "throw" }
ARROW_FRAME:OnEvent("PLAYER_ENTERING_WORLD")
assert(GET_LABEL() == "Keep Me")

-- 6d: Valid corpse appears on CORPSE_OUT_OF_RANGE -> activates cleanly
CorpseOnMap = { [1411] = { x = 0.5, y = 0.5 } }
ARROW_FRAME:OnEvent("CORPSE_OUT_OF_RANGE")
assert(GET_LABEL() == "Corpse")

-- 6e: Secret UnitIsGhost("player") while corpse active -> does not crash or drop corpse arrow
Ghost = { secret = true }
ARROW_FRAME:OnEvent("ZONE_CHANGED_NEW_AREA")
STEP(2)
assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Corpse", "secret UnitIsGhost dropped active corpse arrow")

-- 6f: OnUpdate defensive recovery if Ghost turns false without a resurrection event
Ghost = false
STEP(2)
assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Keep Me", "OnUpdate did not restore prior aim when ghost ended")
