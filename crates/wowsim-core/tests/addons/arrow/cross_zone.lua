-- Graveyard in Durotar (1411), corpse in The Barrens (1413)
Player.cont, Player.north, Player.west, Player.run = 1, 1500, -4500, 8.75
PlayerMap = 1411
CorpseOnMap = { [1413] = { x = 0.4, y = 0.6 } }

Ghost = true
ARROW_FRAME:OnEvent("PLAYER_ALIVE")
assert(ARROW_FRAME:IsShown())
assert(GET_LABEL() == "Corpse (The Barrens)", "expected 'Corpse (The Barrens)', got " .. tostring(GET_LABEL()))
STEP()
local firstAim = GET_AIM()
local firstWay = firstAim.way
local plansBefore = PLAN_CALLS
assert(firstAim and firstWay and firstWay.legs[1].kind == "walk")

-- Player walks across border from Durotar into The Barrens:
-- label simplifies to "Corpse" WITHOUT discarding the active walk or replanning!
PlayerMap = 1413
ARROW_FRAME:OnEvent("ZONE_CHANGED_NEW_AREA")
assert(GET_AIM() == firstAim and GET_AIM().way == firstWay, "crossing into corpse zone reset active route")
assert(PLAN_CALLS == plansBefore, "crossing into corpse zone triggered unnecessary replan")
assert(GET_LABEL() == "Corpse", "expected label to simplify to 'Corpse', got " .. tostring(GET_LABEL()))

-- Reset and test parent-zone lookup from a micro-map (cave/submap -> parent zone)
Ghost = false
ARROW_FRAME:OnEvent("PLAYER_UNGHOST")
MapTree[9901] = { mapID = 9901, name = "Wailing Cavern", mapType = 5, parentMapID = 1413 }
Maps[9901] = { name = "Wailing Cavern", cont = 1, north0 = 300, west0 = -2200, span = 200 }
PlayerMap = 9901
CorpseOnMap = { [1413] = { x = 0.4, y = 0.6 } }
Ghost = true
ARROW_FRAME:OnEvent("PLAYER_ALIVE")
assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Corpse (The Barrens)",
    "parent-zone lookup from micro-map failed: " .. tostring(GET_LABEL()))

-- Reset and test continent-map fallback (no child zone has corpse, only continent map 1414)
Ghost = false
ARROW_FRAME:OnEvent("PLAYER_UNGHOST")
PlayerMap = 1411
CorpseOnMap = { [1414] = { x = 0.6, y = 0.4 } }
Ghost = true
ARROW_FRAME:OnEvent("PLAYER_ALIVE")
assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Corpse (Kalimdor)",
    "continent fallback failed: " .. tostring(GET_LABEL()))

-- Reset and test cross-continent lookup (player on Kalimdor, corpse in Elwynn Forest on Eastern Kingdoms)
Ghost = false
ARROW_FRAME:OnEvent("PLAYER_UNGHOST")
PlayerMap = 1411
CorpseOnMap = { [1429] = { x = 0.5, y = 0.5 } }
Ghost = true
ARROW_FRAME:OnEvent("PLAYER_ALIVE")
assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Corpse (Elwynn Forest)",
    "cross-continent lookup failed: " .. tostring(GET_LABEL()))
assert(GET_AIM().cont == 0, "expected Eastern Kingdoms continent 0")
