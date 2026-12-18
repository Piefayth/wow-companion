WC.WindowKeys.MountLegend(CHAT)
local function tick()
    assert(not WC.Kept("Background").repeatInput)
    WC.Kept("Window/Keys").legendTimer:fire()
end
tick()
assert(BOUND.PAD3=="WCWinSquare" and BOUND.PAD4=="WCWinTriangle" and BOUND.PAD1=="WCWinCross" and not BOUND.PADLSTICK)
assert(PROMPTS[1][1]=="PAD3" and PROMPTS[1][2]=="Hold to cancel" and PROMPTS[1][3] and PROMPTS[2][2]=="More")
local function square(down)
    for _, click in ipairs(WCWinSquare.hooks.OnClick) do click(WCWinSquare, "LeftButton", down) end
end
square(true)
assert(not CANCELLED and WC.HOLD==0.8 and RING==WC.HOLD)
CLOCK=CLOCK+WC.HOLD-.01
square(false)
assert(not CANCELLED and not RING,"short press cancelled")
local function charged()
    square(true)
    assert(RING==WC.HOLD)
    CLOCK=CLOCK+WC.HOLD+.01
    tick()
    assert(not CANCELLED and PROMPTS[1][2]==WC.Style.RELEASE)
end
charged()
SLOT="two"; square(false); SLOT="one"
assert(not CANCELLED,"retargeted to another conversation")
charged()
local queue=WC.Jobs.Model().jobs
queue[3].state="running"; square(false)
assert(not CANCELLED,"queued press survived pickup")
charged()
queue[3].state="answered"; square(false)
assert(not CANCELLED,"cancel fell through to the previous job")
queue[3].state="running"
charged()
FOCUS=false; square(false); FOCUS=true
assert(not CANCELLED,"cancel after focus loss")
local menu=true
WC.ConvMenu.Open=function() return menu end
WC.ConvMenu.Close=function() menu=false end
square(true)
assert(not menu and not RING)
CLOCK=CLOCK+1
square(false)
assert(not CANCELLED,"closing the menu armed Cancel")
FIGHT=true
tick()
charged()
square(false)
assert(CANCELLED==3 and not RING)
FIGHT=false
CANCELLED=nil
square(false)
assert(not CANCELLED,"an extra release cancelled twice")
MOUSE=true; WC.Send("INPUT_MODE"); assert(not next(BOUND) and #PROMPTS==0 and not WC.Kept("Window/Keys").legendTimer)
