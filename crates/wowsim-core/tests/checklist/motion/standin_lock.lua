local s = WC.StandIn({
    frame = function() return THEIRS end,
    open = function() return OPEN_PLACE end,
    close = function() CLOSED_BY_DEF = CLOSED_BY_DEF + 1 end,
    show = function() SHOWS = SHOWS + 1 end,
})
THEIRS:Show()
s.Opened()
assert(s.Standing() and THEIRS.alpha == 0 and WIN:IsShown())
-- Entering combat drops stand-in, reveals Blizzard's frame, and closing ours does not call def.close()
SET_COMBAT(true)
FIRE("PLAYER_REGEN_DISABLED")
assert(not s.Standing() and THEIRS.alpha == 1, "Blizzard frame stayed unseen in combat")
WIN:Hide()
assert(CLOSED_BY_DEF == 0, "closing Companion in combat closed Blizzard AH/Mailbox")
-- After combat ends, if place is still open, StandIn resumes cleanly
SET_COMBAT(false)
for _, fn in ipairs(AFTERQ) do fn() end
assert(s.Standing() and THEIRS.alpha == 0 and WIN:IsShown(), "StandIn did not resume after combat")
SET_COMBAT(true)
FIRE("PLAYER_REGEN_DISABLED")
OPEN_PLACE = false
s.Closed()
SET_COMBAT(false)
for _, fn in ipairs(AFTERQ) do fn() end
assert(not WIN:IsShown(), "the ended visit left its window open")
