"""At an auctioneer the Counter tab stands in for Blizzard's window (python -I tools/guard.py tools/test_auction_house.py;
needs lupa).

addon/WowCompanion_Counter/StandIn.lua and AuctionHouse.lua on a stand-in of the game, the window and Blizzard's frame
(player/research/auction-replacement-plan-2026-12-05.md, section 7: each step as measured live):
  - the house opening, out of a fight: our panel's attributes set from their frame (on their corner,
    always fitting) and the window at least their size BEFORE it is shown; the tab's stack at its
    Counter, the Counter tab chosen, the window shown as a panel; theirs unseen and out of the cycle;
  - the house closing: the attributes and the size given back, the window closed when the house
    opened it, never when the player had it open already;
  - ours closing while it stands in: the house asked to close, once, by the game's call; never when
    the house closed first;
  - a window open already is laid again beside theirs (hidden and shown), and that hide asks nothing;
  - in a fight nothing of ours is asked (their frame is played seen); when the fight ends with the
    house still open, ours stands in;
  - each opening asks theirs out of the cycle again;
  - a bag item used at the house (their unseen Sell tab takes and locks it): unlocked by the game's
    call, Sell opened on its kind and the controller's focus given to our window, once a
    hand-over; never while ours does not stand in;
  - with no Companion window the file does nothing;
  - the mailbox (Mailbox.lua) on the same helper: at the mail interaction's show the Counter at its
    inbox stands in for MailFrame, unseen and out of the cycle; ours closing asks CloseMail once; another
    interaction's show or hide does nothing.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
COUNTER = os.path.join(ROOT, "addon", "WowCompanion_Counter")
FILES = [os.path.join(COUNTER, "StandIn.lua"), os.path.join(COUNTER, "AuctionHouse.lua")]
MAILBOX = [os.path.join(COUNTER, "StandIn.lua"), os.path.join(COUNTER, "Mailbox.lua")]

GAME = r"""
LOG = {}
local function log(s) LOG[#LOG + 1] = s end
function TAKE() local s = table.concat(LOG, " | ") LOG = {} return s end
FIGHT, OPEN, FRAMES, EVENTS, LOADS = false, nil, 0, nil, {}
-- an addon loaded: every load watch still registered hears it
function LOADED() for _, l in ipairs(LOADS) do if l.f.load then l.fn(l.f, "ADDON_LOADED") end end end
InCombatLockdown = function() return FIGHT end
TIMERS = {}
C_Timer = { After = function(_, fn) TIMERS[#TIMERS + 1] = fn end }
function FLUSH()
	while #TIMERS > 0 do
		local run = TIMERS
		TIMERS = {}
		for _, fn in ipairs(run) do fn() end
	end
end
ERRORS = {}
geterrorhandler = function() return function(e) ERRORS[#ERRORS + 1] = tostring(e) end end
C_AuctionHouse = { CloseAuctionHouse = function() log("CloseAuctionHouse") end }
C_Item = { UnlockItem = function(loc) log("unlock " .. loc.name) end, GetItemLink = function(loc) return loc.name end }
-- their Sell tab's two forms: what each holds (a location of theirs, made at each hand-over)
THEIRS_ITEM, THEIRS_COMMODITY = nil, nil
function LOC(name) return { name = name, IsValid = function() return true end } end
function SetUIPanelAttribute(f, name, value) log(("attr %s %s"):format(name, tostring(value))) end
function GetUIPanelLayoutAttribute(name) return name == "PANEl_SPACING_X" and 32 or nil end
function CreateFrame()
	FRAMES = FRAMES + 1
	local f = {}
	function f:RegisterEvent(e) self.load = e == "ADDON_LOADED" or self.load end
	function f:UnregisterEvent(e) if e == "ADDON_LOADED" then self.load = false end end
	-- the stand-in's own load watch, apart from the file's events
	function f:SetScript(_, fn) if self.load then LOADS[#LOADS + 1] = { f = self, fn = fn } else EVENTS = fn end end
	function f:CreateAnimationGroup()
		local g = {}
		function g:CreateAnimation()
			local a = {}
			function a:SetFromAlpha() end
			function a:SetToAlpha(to) g.to = to end
			function a:SetDuration() end
			function a:SetTarget(t) g.target = t end
			return a
		end
		function g:SetToFinalAlpha() end
		function g:SetLooping(l) self.looping = l end
		-- a held animation stopped: what it held given back
		function g:Stop() if self.looping and self.playing then self.playing = false log("given back " .. tostring(self.target and self.target.name)) end end
		function g:Play()
			if self.looping then
				if self.playing then return end
				self.playing = true
			end
			log((self.to == 0 and "unseen " or "seen ") .. tostring(self.target and self.target.name))
		end
		return g
	end
	return f
end
-- the controller's pointer (SmartNavigation's)
SmartNavigation = { Pointer = { name = "Pointer" } }
THEIRS = { name = "AuctionHouseFrame", shown = false }
function THEIRS:IsShown() return self.shown end
function THEIRS:GetWidth() return 800 end
function THEIRS:GetHeight() return 538 end
function THEIRS:GetScale() return 1 end
THEIRS.ItemSellFrame = { GetItem = function() return THEIRS_ITEM end }
THEIRS.CommoditiesSellFrame = { GetItem = function() return THEIRS_COMMODITY end }
WINDOW = { opening = 0, shown = false, hooks = {} }
function WINDOW:HookScript(name, fn) self.hooks[name] = fn log("hook " .. name) end
function WINDOW:Hide() if self.shown then self.shown = false log("window:Hide") self.hooks.OnHide(self) end end
function WINDOW.AtLeast(w, h) log(w and ("AtLeast %d %d"):format(w, h) or "AtLeast nil") end
local owed = {}
function FIGHT_ENDS() FIGHT = false local run = owed owed = {} for _, fn in ipairs(run) do fn() end end
function COMPANION()
	return { window = function() return WINDOW end, ShowTab = function(name) log("tab " .. name) end,
		Open = function(kind, key) log(("open %s %s"):format(kind, tostring(key))) end }
end
WC = {
	Market = { Open = function() return OPEN end },
	AuctionBuying = { Tool = function() return { Home = function() log("Home") end, list = { Reset = function() log("fresh pick") end } } end },
	ShowPanel = function(f) if not f.shown then f.opening = f.opening + 1 end f.shown = true log("ShowPanel") end,
	HidePanel = function(f) log("HidePanel") f:Hide() end,
	PanelShown = function(f) return f.shown end,
	OutOfCycle = function(f) log("OutOfCycle " .. f.name) end,
	ReturnFocus = function(f) log(f == WINDOW and "focus ours" or "focus ?") end,
	Mouse = function() return MOUSE == true end,
	AfterCombat = function(fn) if FIGHT then owed[#owed + 1] = fn else fn() end end,
	Use = function() return { kind = function(link) return "kind:" .. link end } end,
}
function LOCKED() EVENTS(nil, "ITEM_LOCK_CHANGED") FLUSH() end
function HOUSE(open, defer)
	OPEN = open and "Horde" or nil
	THEIRS.shown = open
	AuctionHouseFrame = THEIRS
	EVENTS(nil, open and "AUCTION_HOUSE_SHOW" or "AUCTION_HOUSE_CLOSED")
	if not defer then FLUSH() end
end
"""

OPENED = ("unseen Pointer | hook OnHide | attr xoffset -832 | attr width 1 | AtLeast 800 538 | Home | fresh pick | tab Counter | ShowPanel | "
          "unseen AuctionHouseFrame | OutOfCycle AuctionHouseFrame | given back Pointer")


def main():
    problems = []

    def want(name, got, expect):
        if got != expect:
            problems.append("%s:\n    got    %r\n    wanted %r" % (name, got, expect))

    codes = [open(f, encoding="utf-8").read() for f in FILES]

    def load(lua):
        for c in codes:
            lua.execute(c)

    # with no Companion window: nothing
    lua = luagame.runtime()
    lua.execute(GAME)
    load(lua)
    want("no Companion window: no frame made", lua.eval("FRAMES"), 0)

    lua = luagame.runtime()
    lua.execute(GAME)
    lua.execute("local c = COMPANION(); WC.Window = { Get = c.window }; WC.Pages = { ShowTab = c.ShowTab, Open = c.Open }; WC.Companion = c")
    load(lua)
    take = lua.eval("TAKE")

    # their load-on-demand frame loading: unseen before it is ever shown, so the first opening after a
    # reload never draws theirs (the player, 2026-12-06); asked once
    lua.execute("LOADED()")
    want("nothing to make unseen before their addon loads", take(), "")
    lua.execute("FIGHT = true AuctionHouseFrame = THEIRS LOADED() LOADED()")
    want("their addon loading in a fight: nothing unseen while theirs may have to show", take(), "")
    lua.execute("FIGHT_ENDS()")
    want("their frame unseen as the fight ends, once", take(), "unseen AuctionHouseFrame")
    # the house opens: placed and sized before it is shown, the Counter, the tab, shown, unseen, out of the cycle
    lua.execute("HOUSE(true)")
    want("the house opens", take(), OPENED)
    # the house closes (walking away): given back, and our window closed, the house not asked again
    lua.execute("HOUSE(false)")
    want("the house closes", take(), "attr xoffset nil | attr width nil | AtLeast nil | HidePanel | window:Hide | unseen AuctionHouseFrame")

    # the pointer, unseen from the opening's own event, given back as the next frame's stand-in ends (OPENED); with the mouse none
    lua.execute("MOUSE = true HOUSE(true)")
    want("with the mouse, no pointer hidden", take().startswith("unseen Pointer"), False)
    lua.execute("HOUSE(false) MOUSE = false")
    take()

    # every opening asks again (their show puts their frame back in the cycle)
    lua.execute("HOUSE(true)")
    want("the next opening", take(), OPENED.replace("hook OnHide | ", ""))
    # ours closing closes the house, once
    lua.execute("WINDOW:Hide() WINDOW.hooks.OnHide(WINDOW)")
    want("ours closing asks the house to close, once", take(), "window:Hide | CloseAuctionHouse")
    lua.execute("HOUSE(false)")
    want("the house's answer: given back, nothing closed twice", take(), "attr xoffset nil | attr width nil | AtLeast nil | HidePanel | unseen AuctionHouseFrame")

    # a bag item used at the house: their unseen Sell tab took it; unlocked, and Sell on its kind
    lua.execute("HOUSE(true)")
    take()
    lua.execute("THEIRS_COMMODITY = LOC('Dew') LOCKED()")
    want("a bag item used at the house: unlocked, Sell on it, the controller in our window", take(),
         "unlock Dew | open selling kind:Dew | focus ours")
    lua.execute("LOCKED()")
    want("another lock change (a pick-up) is no hand-over", take(), "")
    lua.execute("THEIRS_COMMODITY = nil THEIRS_ITEM = LOC('Ring') LOCKED()")
    want("the next item used", take(), "unlock Ring | open selling kind:Ring | focus ours")
    lua.execute("HOUSE(false)")
    take()
    lua.execute("THEIRS_ITEM = LOC('Late') LOCKED()")
    want("with the house closed nothing is answered", take(), "")
    lua.execute("THEIRS_ITEM = nil")

    # a window the player had open: laid again beside theirs, and left open when the house closes
    lua.execute("WINDOW.shown = true HOUSE(true)")
    want("a window open already", take(),
         "unseen Pointer | attr xoffset -832 | attr width 1 | AtLeast 800 538 | Home | fresh pick | tab Counter | window:Hide | ShowPanel | "
         "unseen AuctionHouseFrame | OutOfCycle AuctionHouseFrame | given back Pointer")
    lua.execute("HOUSE(false)")
    want("the house closing leaves a window the player opened", take(), "attr xoffset nil | attr width nil | AtLeast nil | unseen AuctionHouseFrame")
    lua.execute("WINDOW.shown = false")

    # in a fight: nothing of ours asked, theirs seen; ours stands in when it ends
    lua.execute("FIGHT = true HOUSE(true)")
    want("the house opening in a fight", take(), "seen AuctionHouseFrame | seen AuctionHouseFrame")
    lua.execute("FIGHT_ENDS()")
    want("the fight's end, the house still open (the stand-in at once, its pointer as it is)", take(),
         OPENED.replace("hook OnHide | ", "").replace("unseen Pointer | ", "").replace(" | given back Pointer", ""))
    lua.execute("HOUSE(false)")
    take()
    # ... and not when the house closed during the fight
    lua.execute("FIGHT = true HOUSE(true) HOUSE(false) FIGHT_ENDS()")
    want("the house closed during the fight: unseen again as it ends, for the next opening", take(), "seen AuctionHouseFrame | seen AuctionHouseFrame | unseen AuctionHouseFrame")

    # theirs shown with the place not open to us: ours does not stand in, and theirs is seen, never an
    # unseen window holding the place open
    lua.execute("OPEN = nil THEIRS.shown = true EVENTS(nil, 'AUCTION_HOUSE_SHOW') FLUSH()")
    want("the place not open to us: theirs seen, the pointer given back", take(), "unseen Pointer | given back Pointer | seen AuctionHouseFrame")
    lua.execute("THEIRS.shown = false EVENTS(nil, 'AUCTION_HOUSE_CLOSED') FLUSH()")
    take()

    # async C_Timer.After(0) race orderings (StandIn.lua:145-163)
    # 1. house closes BEFORE the After(0) callback runs: pointer restored, never stands in
    lua.execute("HOUSE(true, true)")
    want("deferred open before tick: pointer hidden, not stood in yet", take(), "unseen Pointer")
    lua.execute("HOUSE(false, true) FLUSH()")
    want("house closed before After(0) tick: pointer given back, no stand-in", take(), "unseen AuctionHouseFrame | given back Pointer")

    # 2. combat starts BETWEEN Opened() and After(0): theirs shown, pointer given back, stands in after combat
    lua.execute("HOUSE(true, true)")
    take()
    lua.execute("FIGHT = true FLUSH()")
    want("combat before After(0) tick: theirs seen and pointer given back", take(), "seen AuctionHouseFrame | given back Pointer")
    lua.execute("FIGHT_ENDS()")
    want("fight ends after deferred combat open: ours stands in", take(),
         OPENED.replace("hook OnHide | ", "").replace("unseen Pointer | ", "").replace(" | given back Pointer", ""))
    lua.execute("HOUSE(false)")
    take()

    # 3. close then reopen BEFORE first After(0) fires: duplicate timer callback does not double-stand-in
    lua.execute("HOUSE(true, true) HOUSE(false, true) HOUSE(true, true) FLUSH()")
    want("close-then-reopen before After(0): stands in once cleanly", take(),
         "unseen Pointer | unseen AuctionHouseFrame | " + OPENED.replace("hook OnHide | ", "").replace("unseen Pointer | ", ""))
    lua.execute("HOUSE(false)")
    take()

    # 4. error inside standIn(): Blizzard's frame restored to seen, pointer given back, error reported
    lua.execute("""
        ERRORS = {}
        local realAtLeast = WINDOW.AtLeast
        WINDOW.AtLeast = function() error("standIn boom") end
        HOUSE(true)
        WINDOW.AtLeast = realAtLeast
    """)
    want("error in standIn: pointer restored and Blizzard frame made seen", take(),
         "unseen Pointer | attr xoffset -832 | attr width 1 | given back Pointer | seen AuctionHouseFrame")
    want("error in standIn: reported to error handler",
         lua.eval("#ERRORS == 1 and ERRORS[1]:find('standIn boom', 1, true) ~= nil"), True)
    lua.execute("HOUSE(false)")
    take()

    # the mailbox on the same helper
    lua = luagame.runtime()
    lua.execute(GAME)
    lua.execute("""local c = COMPANION(); WC.Window = { Get = c.window }; WC.Pages = { ShowTab = c.ShowTab, Open = c.Open }; WC.Companion = c
MAILOPEN = false
WC.Mail = { Open = function() return MAILOPEN end }
WC.AuctionBuying.Tool = function() return { Home = function() LOG[#LOG + 1] = "Home" end } end
Enum = { PlayerInteractionType = { MailInfo = 17, Banker = 8 } }
function CloseMail() LOG[#LOG + 1] = "CloseMail" end
MailFrame = { name = "MailFrame", shown = false, IsShown = function(s) return s.shown end,
	GetWidth = function() return 384 end, GetHeight = function() return 512 end, GetScale = function() return 1 end }
function MAILBOX(open, kind, defer)
	MAILOPEN, MailFrame.shown = open, open
	EVENTS(nil, open and "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" or "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", kind or 17)
	if not defer then FLUSH() end
end""")
    for f in MAILBOX:
        lua.execute(open(f, encoding="utf-8").read())
    take = lua.eval("TAKE")
    want("MailFrame (loaded with the game) unseen at our load, before it is ever shown", take(), "unseen MailFrame")
    lua.execute("MAILBOX(true)")
    want("the mailbox opens", take(), "unseen Pointer | hook OnHide | attr xoffset -416 | attr width 1 | AtLeast 384 512 | Home | tab Counter | "
         "ShowPanel | unseen MailFrame | OutOfCycle MailFrame | given back Pointer")
    lua.execute("WINDOW:Hide()")
    want("ours closing closes the mailbox, once", take(), "window:Hide | CloseMail")
    lua.execute("MAILBOX(false)")
    want("the mailbox's answer: given back, theirs unseen for the next opening", take(), "attr xoffset nil | attr width nil | AtLeast nil | HidePanel | unseen MailFrame")
    lua.execute("MailFrame.shown = true EVENTS(nil, 'PLAYER_INTERACTION_MANAGER_FRAME_SHOW', 8) "
                "EVENTS(nil, 'PLAYER_INTERACTION_MANAGER_FRAME_HIDE', 8) MailFrame.shown = false")
    want("another interaction does nothing", take(), "")

    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print("auction house and mailbox: ours stands in at each opening, gives back at each close, closes the house once, waits out a fight")
    return 0


if __name__ == "__main__":
    sys.exit(main())
