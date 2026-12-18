Player.cont, Player.north, Player.west, Player.run = 1, 1500, -4500, 7
PlayerMap = 1411
CorpseOnMap = { [1411] = { x = 0.25, y = 0.75 } }

-- Set errand aim via real WC.Aim.Set and add a Crown
WC.Aim.Set("errands", "errand-42", { { map = 1413, x = 40, y = 60, label = "Buy Copper" } })
local ways = { [1] = { w = 0.8, notched = true }, [4] = { unknown = true } }
WC.Aim.Crown("errands", "errand-42", ways, "done")
assert(WC.Aim.Holds("errands", "errand-42"))
assert(WowCompanionAimDB.target.owner == "errands" and WowCompanionAimDB.target.key == "errand-42")
assert(GET_CROWN_FRAME():IsShown() and GET_DONE_TEX():IsShown())
STEP()
assert(GET_LABEL() == "Buy Copper")

-- Die (not yet ghost): errand aim and Crown remain untouched
Dead, Ghost = true, false
ARROW_FRAME:OnEvent("PLAYER_DEAD")
assert(GET_LABEL() == "Buy Copper" and GET_CROWN_FRAME():IsShown())

-- Release spirit -> switches to same-zone corpse ("Corpse"), hides Crown, preserves WC.Aim!
Dead, Ghost = false, true
ARROW_FRAME:OnEvent("PLAYER_ALIVE")
assert(ARROW_FRAME:IsShown())
assert(GET_LABEL() == "Corpse", "same-zone corpse label should be 'Corpse', got " .. tostring(GET_LABEL()))
assert(not GET_CROWN_FRAME():IsShown(), "Crown should be hidden while pointing at corpse")
assert(WC.Aim.Holds("errands", "errand-42"), "WC.Aim.Holds broke during corpse override")
assert(WowCompanionAimDB.target.owner == "errands" and WowCompanionAimDB.target.key == "errand-42",
    "WowCompanionAimDB.target was modified during corpse override")
local cAim = GET_AIM()
assert(cAim and cAim.corpse)
assert(math.abs(cAim.north - 1250) < 1e-6 and math.abs(cAim.west - (-4250)) < 1e-6)

-- Resurrect via PLAYER_UNGHOST -> restores exact prior aim AND Crown!
Ghost = false
ARROW_FRAME:OnEvent("PLAYER_UNGHOST")
assert(ARROW_FRAME:IsShown())
assert(GET_LABEL() == "Buy Copper", "prior aim label not restored: " .. tostring(GET_LABEL()))
assert(GET_CROWN_FRAME():IsShown() and GET_DONE_TEX():IsShown(), "prior Crown not restored on resurrection")
local restored = GET_AIM()
assert(restored and not restored.corpse)
assert(math.abs(restored.north - (500 - 0.60 * 1000)) < 1e-6 and math.abs(restored.west - (-2000 - 0.40 * 1000)) < 1e-6)
assert(WC.Aim.Holds("errands", "errand-42"))

-- Second death -> test Spirit Healer rez via PLAYER_ALIVE (without PLAYER_UNGHOST),
-- AND test updating underlying aim while ghost!
Ghost = true
ARROW_FRAME:OnEvent("PLAYER_ALIVE")
assert(GET_LABEL() == "Corpse")
-- Addon sets a new aim while player is a ghost -> corpse stays active, new aim saved for rez
WC.Aim.Set("compendium", "npc:99", { { map = 1454, x = 50, y = 50, label = "Trainer" } })
assert(GET_LABEL() == "Corpse", "nav.aim while ghost clobbered corpse arrow")
assert(WC.Aim.Holds("compendium", "npc:99"))
local newWays = { [2] = { w = 0.5 } }
WC.Aim.Crown("compendium", "npc:99", newWays, nil)
assert(not GET_CROWN_FRAME():IsShown(), "nav.crown while ghost showed Crown over corpse arrow")

-- Resurrect via PLAYER_ALIVE -> switches to the updated aim ("Trainer") + its Crown
Ghost = false
ARROW_FRAME:OnEvent("PLAYER_ALIVE")
assert(GET_LABEL() == "Trainer", "updated aim not restored on PLAYER_ALIVE: " .. tostring(GET_LABEL()))
assert(GET_CROWN_FRAME():IsShown() and not GET_DONE_TEX():IsShown())

-- Third death -> test nav.release() while ghost -> corpse stays active, rez hides arrow
Ghost = true
ARROW_FRAME:OnEvent("PLAYER_ALIVE")
assert(GET_LABEL() == "Corpse")
WC.Aim.Release("compendium")
assert(ARROW_FRAME:IsShown() and GET_LABEL() == "Corpse", "nav.release while ghost hid corpse arrow")
Ghost = false
ARROW_FRAME:OnEvent("PLAYER_UNGHOST")
assert(not ARROW_FRAME:IsShown() and not GET_AIM(), "arrow did not hide on rez after release while ghost")
