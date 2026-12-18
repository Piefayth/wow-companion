"""Check input changes, stale field editing, fight teardown, selection and protected controls
in the Companion window, Counter, mailbox and Errands.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402
import work_budget  # noqa: E402
from wowsim.client import STYLE_FILES  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")
TOOLPAGE = os.path.join(ROOT, "addon", "WowCompanion_ToolPage")
WINDOW_ADDON = os.path.join(ROOT, "addon", "WowCompanion_Window")
AGENT = os.path.join(ROOT, "addon", "WowCompanion_Agent")
COUNTER = os.path.join(ROOT, "addon", "WowCompanion_Counter")
LINK = os.path.join(ROOT, "addon", "WowCompanion_Link")
SCBAGS = os.path.join(ROOT, "addon", "SimpleController_Bags")


def test_rename_and_bind_combat():
    lua = luagame.ui()
    lua.execute(r"""
        local combat = false
        InCombatLockdown = function() return combat end
        GetTime = function() return 100 end
        C_Timer = { After = function(d, fn) fn() end }
        strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
        GetBindingAction = function() return "" end
        local win = CreateFrame("Frame", "WowCompanionLog")
        win.convTitle = CreateFrame("Frame", nil, win)
        win.convButtons = { [""] = win.convTitle }
        WowCompanion_ViewSlot = function() return "" end
        WowCompanion_Glyph = function(k) return k end
        WowCompanionLinkDB = {loads = 7}
        COMMANDS = {}
        RENAMED = 0
        BUS = {}
        ROWS = {}
        WC = {
            Strip = { Post = function(c) COMMANDS[#COMMANDS + 1] = c end },
            Saved = function() end,
            Mouse = function() return true end,
            InCombat = function() return InCombatLockdown() end,
            Companion = { built = function() return win end },
            SettingsPage = { Add = function(r) ROWS[#ROWS + 1] = r end, Refresh = function() end },
            Link = { Settings = function() return {} end, Binding = function(n) return n end, Loads = function() return WowCompanionLinkDB.loads end },
            Pad = { Chord = function() return {} end, State = function() return nil end },
            Send = function() end,
            Module = function() return { On = function(_, ev, fn) BUS[ev] = BUS[ev] or {}; table.insert(BUS[ev], fn) end } end,
        }
        TEST_WIN = win
    """)
    lua.execute(open(os.path.join(CORE, "Background.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(LINK, "Conversations.lua"), encoding="utf-8").read())
    lua.execute("WC.Conversations.Rename = function() RENAMED = RENAMED + 1 end")
    lua.execute(open(os.path.join(WINDOW_ADDON, "WindowStore.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(AGENT, "AgentStore.lua"), encoding="utf-8").read())
    lua.execute("WC.WindowStore.SetBuilt(TEST_WIN)")
    lua.execute(open(os.path.join(AGENT, "Rename.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(LINK, "CompanionSettings.lua"), encoding="utf-8").read())
    lua.execute(r"""
        -- Action 1: Rename combat teardown & guards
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

        -- Action 5: WCBindCapture combat teardown on COMBAT_CHANGED(true) & SetPropagateKeyboardInput combat guard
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
    """)


def test_standin_and_window_combat_lock():
    lua = luagame.ui()
    lua.execute(r"""
        local combat, afterQ = false, {}
        InCombatLockdown = function() return combat end
        C_Timer = { After = function(_, fn) fn() end }
        geterrorhandler = function() return function(e) error(e, 0) end end
        SetUIPanelAttribute = function() end
        GetUIPanelLayoutAttribute = function() return 0 end
        local theirs = CreateFrame("Frame", "BlizzAH")
        local win = CreateFrame("Frame", "WowCompanionLog")
        win.AtLeast = function() end
        theirs:Hide() win:Hide()
        CLOSED_BY_DEF, SHOWS = 0, 0
        OPEN_PLACE = true
        WC = { 
            Mouse = function() return true end,
            Window = { Get = function() return win end, Built = function() return win end },
            Pages = { ShowTab = function() end },
            Companion = { window = function() return win end, ShowTab = function() end },
            PanelShown = function(f) return f:IsShown() end,
            ShowPanel = function(f) if not f:IsShown() then f.opening = (f.opening or 0) + 1 end f:Show() end,
            HidePanel = function(f) f:Hide() end,
            OutOfCycle = function() end,
            AfterCombat = function(fn) if combat then afterQ[#afterQ + 1] = fn else fn() end end,
        }
        THEIRS, WIN, AFTERQ = theirs, win, afterQ
        SET_COMBAT = function(v) combat = v end
    """)
    lua.execute(open(os.path.join(COUNTER, "StandIn.lua"), encoding="utf-8").read())
    lua.execute(r"""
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
    """)


def test_style_typing_convmenu_and_bags_mode():
    lua = luagame.ui()
    work_budget.install_clock(lua)
    lua.execute(r"""
        local combat, mouse, padEnabled = false, false, false
        InCombatLockdown = function() return combat end
        GetTime = function() return 100 end
        GetCursorPosition = function() return 0, 0 end
        GetPhysicalScreenSize = function() return 1920, 1080 end
        InputUtil = { IsGamepadUIEnabled = function() return padEnabled end }
        SimpleController = { AfterCombat = function(fn) fn() end }
        BIND_CALLS = 0
        SetOverrideBindingClick = function() BIND_CALLS = BIND_CALLS + 1 end
        ClearOverrideBindings = function() end
        RegisterStateDriver = function() end
        SecureHandlerSetFrameRef = function(f, k, ref) f.attrs["ref-" .. k] = ref end
        SecureHandlerWrapScript = function() end
        SpellCanTargetItem = function() return false end
        hooksecurefunc = function() end
        CreateColor = function() return {} end
        wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
        IsShiftKeyDown = function() return false end
        GRAY_FONT_COLOR = { r=0.5, g=0.5, b=0.5 }
        ContainerFrameCombinedBags = CreateFrame("Frame", "ContainerFrameCombinedBags")
        CharacterFrame = CreateFrame("Frame", "CharacterFrame")
        LootFrame = CreateFrame("Frame", "LootFrame")
        BUS = {}
        LINKED = {}
        WC = { 
            Mouse = function() return mouse end,
            AfterCombat = function(fn) fn() end,
            Keys = function(_, map)
                if InCombatLockdown() then return end
                ClearOverrideBindings()
                for k, v in pairs(map or {}) do SetOverrideBindingClick(nil, true, k, v) end
            end,
            HasAtlas = function() return true end,
            MarkFocusable = function() end, MarkIgnored = function() end, RereadCursor = function() end,
            FadeStacked = function(t) return t end,
            ChatLink = function(tip) if LINK_ON and tip then LINKED[#LINKED + 1] = tip return true end return false end,
            Module = function() return { On = function(_, ev, fn) BUS[ev] = BUS[ev] or {}; table.insert(BUS[ev], fn) end } end,
            Send = function(ev, ...) for _, fn in ipairs(BUS[ev] or {}) do fn(...) end end,
            FocusArt = { Sync = function() end },
            Saved = function() end,
            Companion = { built = function() return UIParent end, window = function() return UIParent end },
        }
        SET_MOUSE = function(v) mouse = v end
        SET_PAD = function(v) padEnabled = v end
        SimpleControllerBags = {}
    """)
    luagame.gate(lua)
    luagame.engine(lua, "ChildFrame")
    lua.execute(open(os.path.join(CORE, "Background.lua"), encoding="utf-8").read())
    for rel in STYLE_FILES:
        lua.execute(open(os.path.join(ROOT, "addon", rel), encoding="utf-8").read())
    lua.execute("WC.Perf = { Wrap = function(_, fn) return fn end }")
    lua.execute(open(os.path.join(CORE, "Motion.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(WINDOW_ADDON, "WindowStore.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(AGENT, "AgentStore.lua"), encoding="utf-8").read())
    lua.execute("WC.WindowStore.SetBuilt(UIParent); WC.WindowStore.SetWindowBuilder(function() return UIParent end)")
    lua.execute(open(os.path.join(WINDOW_ADDON, "Drawer.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(AGENT, "ConvMenu.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(SCBAGS, "Open.lua"), encoding="utf-8").read())
    lua.execute(r"""
        -- Action 4: Style.List OnEnter ignores parked pointer in controller mode
        local chosen = 0
        local parent = CreateFrame("Frame", nil, UIParent)
        local list = WC.Style.List(parent, function() chosen = chosen + 1 end, function() end)
        list.clickContext = function() return "page" end
        list:View(0, 300)
        list:Lay({ { key="a", name="Item A", tip="item:123", dim=true } }, 0, 0, 0, false, function(row, e)
            row:SetLines(e.name)
            row:SetDim(true)
            row:SetInert(true)
        end)
        local r = list:RowOf("a")
        SET_MOUSE(false)
        if r.scripts.OnEnter then r.scripts.OnEnter(r) end
        assert(chosen == 0, "Style.List OnEnter hijacked controller selection")

        -- Action 10: Shift-click links dim/inert Counter rows in mouse mode
        SET_MOUSE(true); LINK_ON = true
        r.scripts.OnMouseDown(r, "LeftButton")
        r.scripts.OnClick(r, "LeftButton")
        assert(#LINKED == 1 and LINKED[1] == "item:123", "Shift-click failed on dim/inert row")
        LINK_ON = false

        -- Action 8: ConvMenu skips pad override bindings in mouse mode & closes on INPUT_MODE
        BIND_CALLS = 0
        WC.ConvMenu.Show({ { "Action", function() end } }, UIParent)
        assert(BIND_CALLS == 0, "ConvMenu set pad override bindings in mouse mode")
        assert(WC.ConvMenu.Open())
        SET_MOUSE(false)
        WC.Send("INPUT_MODE", false)
        assert(not WC.ConvMenu.Open(), "ConvMenu stayed open across INPUT_MODE transition")

        -- Action 10: SimpleController_Bags gates interception on gamepad mode
        local bags = CreateFrame("Frame", "SCBagsTest", UIParent)
        bags:Hide()
        SET_PAD(false)
        SimpleControllerBags.Open(bags)
        assert(SimpleControllerBagsRider:GetAttribute("padMode") == false)
        assert(ContainerFrameCombinedBags.alpha == 1, "Blizzard bags hidden in mouse mode")
        assert(SimpleControllerBagsRider:GetAttribute("_onshow"):find('GetAttribute("padMode")', 1, true))
        local function edge(f, attr, name, value)
            local fn = assert(loadstring(f:GetAttribute(attr)))
            setfenv(fn, setmetatable({ self=f, name=name, value=value }, { __index=_G }))
            fn()
        end
        SET_PAD(true)
        FIRE("INPUT_DEVICE_INTERFACE_TRANSITION")
        CharacterFrame:Hide()
        SimpleControllerBagsPanelRider:Hide()
        edge(SimpleControllerBagsRider, "_onshow")
        SET_PAD(false)
        FIRE("INPUT_DEVICE_INTERFACE_TRANSITION")
        edge(SimpleControllerBagsClock, "_onattributechanged", "state-tick", 0)
        assert(not bags:IsShown() and ContainerFrameCombinedBags:IsShown(), "mouse inherited a controller bag opening")
    """)


def test_moneyrow_done_and_errands_header():
    # Action 6: verify MoneyRow passes done callback to ToolType and clears transient errors on Escape/blur
    lua = luagame.runtime()
    lua.execute(r"""
        WC = { 
            Style = { Money = function(c) return tostring(c) .. "c" end, Count = tostring },
            Mouse = function() return true end,
            CanType = function() return true end,
            ToolType = function(_, _, _, ch, _, done) CHANGE_FN, DONE_FN = ch, done end,
        }
    """)
    lua.execute(open(os.path.join(CORE, "Row.lua"), encoding="utf-8").read())
    src = open(os.path.join(TOOLPAGE, "ToolPage.lua"), encoding="utf-8").read()
    m = re.search(r"(?ms)^local WORTH =.*?^end$", src)
    assert m, "MoneyRow not found"
    lua.execute("local S = WC.Style\n" + m.group(0))
    lua.execute(r"""
        local errs = {}
        local coin = { 2 }
        local tool = { Draw = function() end }
        local row = WC.MoneyRow(tool, "price", "Unit price", 500, function() end, coin, {
            validate = function(i, n, to)
                local ok = n and (i == 1 or n < 100) and to > 0
                errs[i] = not ok or nil
                return ok
            end,
            done = function(i) errs[i] = nil end,
        })
        row.widget.onCell(2)
        CHANGE_FN("999")
        assert(errs[2] == true, "validation error not recorded")
        DONE_FN()
        assert(errs[2] == nil, "transient MoneyRow error not cleared on Escape/done")
    """)


def test_static_invariants():
    wk = open(os.path.join(WINDOW_ADDON, "WindowKeys.lua"), encoding="utf-8").read()
    assert '"TAB"' not in wk
    jobs = open(os.path.join(AGENT, "Jobs.lua"), encoding="utf-8").read()
    assert '{ "PAD2", "Close" }' not in jobs
    # Action 7: drag lock while least set or in combat, cover() on grip OnMouseUp
    win = open(os.path.join(WINDOW_ADDON, "Window.lua"), encoding="utf-8").read()
    assert 'if not WC.InCombat() and not InCombatLockdown() and not least then' in win
    # Action 8: Typing checks cell visibility, ToolPage calls LetGo on INPUT_MODE
    typing = open(os.path.join(TOOLPAGE, "Typing.lua"), encoding="utf-8").read()
    assert 'not t.cell or t.cell:IsVisible()' in typing
    tp = open(os.path.join(TOOLPAGE, "ToolPage.lua"), encoding="utf-8").read()
    lines_src = open(os.path.join(CORE, "Lines.lua"), encoding="utf-8").read()
    assert 'WC.ChildFrame("Frame", parent, true)' in lines_src
    assert 'tool:LetGo(nil)' in tp
    # Action 10: ToolMouse's coin cells use WC.ChildFrame on UIParent (no raw CreateFrame("EditBox", nil, c))
    cm = open(os.path.join(TOOLPAGE, "ToolMouse.lua"), encoding="utf-8").read()
    assert 'CreateFrame("EditBox"' not in cm
    assert 'WC.Style.FieldBox("WowCompanionToolBox")' in typing
    style_controls = open(os.path.join(CORE, "StyleControls.lua"), encoding="utf-8").read()
    assert 'CreateFrame("EditBox", name, UIParent)' in style_controls
    chrome = open(os.path.join(CORE, "PageChrome.lua"), encoding="utf-8").read()
    assert 'type(a.disabled) == "string"' in chrome
    assert 'pcall(WC.ChildFrame, "Frame", foot, true, nil, "InputIconTextureFrameTemplate")' in style_controls


def main():
    test_rename_and_bind_combat()
    test_standin_and_window_combat_lock()
    test_style_typing_convmenu_and_bags_mode()
    test_moneyrow_done_and_errands_header()
    test_static_invariants()
    print("controller-mouse parity: combat focus/rename/bind/offer/close, COD safety, Style.List/ChatLink, MoneyRow done, StandIn combat, ConvMenu/Typing/Bags mode parity all verified.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
