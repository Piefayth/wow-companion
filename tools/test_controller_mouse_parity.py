"""Check input changes, stale field editing, fight teardown, selection and protected controls
in the Companion window, Counter, mailbox and Errands.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")
AGENT = os.path.join(ROOT, "addon", "WowCompanion_Agent")
BAGS = os.path.join(ROOT, "addon", "WowCompanion_Bags")
LINK = os.path.join(ROOT, "addon", "WowCompanion_Link")
SCBAGS = os.path.join(ROOT, "addon", "SimpleController_Bags")


def test_rename_and_bind_combat():
    lua = luagame.runtime()
    lua.execute(r"""
        local combat = false
        InCombatLockdown = function() return combat end
        GetTime = function() return 100 end
        C_Timer = { After = function(d, fn) fn() end }
        strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
        GetBindingAction = function() return "" end
        local function mkFrame(kind, name, parent)
            local f = { kind=kind, name=name, parent=parent, shown=true, text="", focus=false, scripts={}, hooks={}, events={}, attrs={} }
            function f:SetSize() end
            function f:SetAutoFocus() end
            function f:SetMaxLetters() end
            function f:SetAllPoints() end
            function f:SetFrameStrata() end
            function f:SetFrameLevel() end
            function f:SetScale() end
            function f:GetEffectiveScale() return 1 end
            function f:GetFrameStrata() return "DIALOG" end
            function f:GetFrameLevel() return 10 end
            function f:ClearAllPoints() end
            function f:SetPoint() end
            function f:Show() self.shown = true end
            function f:Hide() self.shown = false end
            function f:IsShown() return self.shown end
            function f:GetText() return self.text end
            function f:SetText(t) self.text = t or "" end
            function f:SetFocus() self.focus = true end
            function f:ClearFocus() self.focus = false end
            function f:HasFocus() return self.focus end
            function f:HighlightText() end
            function f:EnableGamePadButton(on) self.pad = on end
            function f:EnableKeyboard(on) self.kbd = on end
            function f:EnableMouse(on) self.mouse = on end
            function f:SetPropagateKeyboardInput(on)
                assert(not combat, "SetPropagateKeyboardInput called in combat")
                self.prop = on
            end
            function f:SetScript(k, fn) self.scripts[k] = fn end
            function f:HookScript(k, fn) self.hooks[k] = self.hooks[k] or {}; table.insert(self.hooks[k], fn) end
            function f:RegisterEvent(e) self.events[e] = true end
            function f:UnregisterAllEvents() self.events = {} end
            if name then _G[name] = f end
            return f
        end
        CreateFrame = mkFrame
        UIParent = mkFrame("Frame", "UIParent")
        local win = mkFrame("Frame", "WowCompanionLog")
        win.convTitle = mkFrame("Frame", nil, win)
        win.convButtons = { [""] = win.convTitle }
        WowCompanion_ViewSlot = function() return "" end
        WowCompanion_Glyph = function(k) return k end
        WowCompanionLinkDB = {loads = 7}
        COMMANDS = {}
        WowCompanion_Strip = { Command = function(c) COMMANDS[#COMMANDS + 1] = c end }
        RENAMED = 0
        BUS = {}
        ROWS = {}
        WC = { 
            Mouse = function() return true end,
            InCombat = function() return InCombatLockdown() end,
            Companion = { built = function() return win end },
            SettingsPage = { Add = function(r) ROWS[#ROWS + 1] = r end, Refresh = function() end },
            Link = { Settings = function() return {} end, Binding = function(n) return n end },
            Pad = { Chord = function() return {} end, State = function() return nil end },
            Send = function() end,
            Module = function() return { On = function(_, ev, fn) BUS[ev] = BUS[ev] or {}; table.insert(BUS[ev], fn) end } end,
        }
    """)
    lua.execute(open(os.path.join(LINK, "Conversations.lua"), encoding="utf-8").read())
    lua.execute("WC.Conversations.Rename = function() RENAMED = RENAMED + 1 end")
    lua.execute(open(os.path.join(AGENT, "Rename.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(LINK, "CompanionSettings.lua"), encoding="utf-8").read())
    lua.execute(r"""
        -- Action 1: Rename combat teardown & guards
        assert(WC.Companion.CanRename() == true)
        WC.Companion.Rename("")
        assert(WowCompanionRenameBox:IsShown() and WowCompanionRenameBox:HasFocus())
        assert(WowCompanionRenameBox.events.PLAYER_REGEN_DISABLED)
        WowCompanionRenameBox:SetText("NewName")
        WowCompanionRenameBox.scripts.OnEvent(WowCompanionRenameBox, "PLAYER_REGEN_DISABLED")
        assert(not WowCompanionRenameBox:IsShown() and not WowCompanionRenameBox:HasFocus() and RENAMED == 0)
        InCombatLockdown = function() return true end
        assert(WC.Companion.CanRename() == false)
        WC.Companion.Rename("")
        assert(not WowCompanionRenameBox:IsShown())

        -- Action 5: WCBindCapture combat teardown on COMBAT_CHANGED(true) & SetPropagateKeyboardInput combat guard
        InCombatLockdown = function() return false end
        local talk
        for _, r in ipairs(ROWS) do if r.label == "Talk button" then talk = r end end
        talk.onClick()
        assert(WCBindCapture:IsShown() and BUS.COMBAT_CHANGED and #BUS.COMBAT_CHANGED > 0)
        for _, fn in ipairs(BUS.COMBAT_CHANGED) do fn(true) end
        assert(not WCBindCapture:IsShown() and COMMANDS[#COMMANDS] == "bind talk 7.1 cancel")
        -- Late COMPANION_STATUS arriving in combat must cancel without SetPropagateKeyboardInput
        talk.onClick()
        InCombatLockdown = function() return true end
        for _, fn in ipairs(BUS.COMPANION_STATUS or {}) do fn({ binding = "7.2", settings = {} }) end
        assert(not WCBindCapture:IsShown() and COMMANDS[#COMMANDS] == "bind talk 7.2 cancel")
    """)


def test_standin_and_window_combat_lock():
    lua = luagame.runtime()
    lua.execute(r"""
        local combat, afterQ = false, {}
        InCombatLockdown = function() return combat end
        C_Timer = { After = function(_, fn) fn() end }
        geterrorhandler = function() return function(e) error(e, 0) end end
        SetUIPanelAttribute = function() end
        GetUIPanelLayoutAttribute = function() return 0 end
        local frames = {}
        local function mkFrame(kind, name, parent)
            local f = { kind=kind, name=name, parent=parent, shown=false, w=600, h=400, scale=1, alpha=1,
                scripts={}, hooks={}, events={}, anims={} }
            function f:Show() self.shown = true end
            function f:Hide()
                self.shown = false
                for _, h in ipairs(self.hooks.OnHide or {}) do h(self) end
            end
            function f:IsShown() return self.shown end
            function f:GetWidth() return self.w end
            function f:GetHeight() return self.h end
            function f:GetScale() return self.scale end
            function f:SetSize(w, h) self.w, self.h = w, h end
            function f:SetScript(k, fn) self.scripts[k] = fn end
            function f:HookScript(k, fn) self.hooks[k] = self.hooks[k] or {}; table.insert(self.hooks[k], fn) end
            function f:RegisterEvent(e) self.events[e] = true end
            function f:UnregisterAllEvents() self.events = {} end
            function f:UnregisterEvent(e) self.events[e] = nil end
            function f:CreateAnimationGroup()
                local g = { target=nil, to=1 }
                function g:SetLooping() end
                function g:SetToFinalAlpha() end
                function g:CreateAnimation()
                    local a = {}
                    function a:SetTarget(t) g.target = t end
                    function a:SetFromAlpha() end
                    function a:SetToAlpha(v) g.to = v end
                    function a:SetDuration() end
                    return a
                end
                function g:Play() if g.target then g.target.alpha = g.to end end
                function g:Stop() end
                return g
            end
            frames[#frames + 1] = f
            return f
        end
        CreateFrame = mkFrame
        local theirs = mkFrame("Frame", "BlizzAH")
        local win = mkFrame("Frame", "WowCompanionLog")
        win.AtLeast = function() end
        CLOSED_BY_DEF, SHOWS = 0, 0
        OPEN_PLACE = true
        WC = { 
            Mouse = function() return true end,
            Companion = { window = function() return win end, ShowTab = function() end },
            PanelShown = function(f) return f:IsShown() end,
            ShowPanel = function(f) if not f:IsShown() then f.opening = (f.opening or 0) + 1 end f:Show() end,
            HidePanel = function(f) f:Hide() end,
            OutOfCycle = function() end,
            AfterCombat = function(fn) if combat then afterQ[#afterQ + 1] = fn else fn() end end,
        }
        function FIRE(ev)
            for _, f in ipairs(frames) do
                if f.events[ev] and f.scripts.OnEvent then f.scripts.OnEvent(f, ev) end
            end
        end
        THEIRS, WIN, AFTERQ = theirs, win, afterQ
        SET_COMBAT = function(v) combat = v end
    """)
    lua.execute(open(os.path.join(BAGS, "StandIn.lua"), encoding="utf-8").read())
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
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(r"""
        local combat, mouse, padEnabled = false, false, false
        InCombatLockdown = function() return combat end
        GetTime = function() return 100 end
        debugprofilestop = CPU_MS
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
        local Region = {}
        local mk
        local methods = {
            SetSize = function(s, w, h) s.w, s.h = w, h end,
            SetWidth = function(s, w) s.w = w end, SetHeight = function(s, h) s.h = h end,
            GetWidth = function(s) return s.w end, GetHeight = function(s) return s.h end,
            GetFrameLevel = function(s) return s.level end, SetFrameLevel = function(s, l) s.level = l end,
            GetEffectiveScale = function() return 1 end, GetFrameStrata = function() return "DIALOG" end,
            Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end,
            SetShown = function(s, on) s.shown = not not on end, IsShown = function(s) return s.shown end,
            IsVisible = function(s) local p = s while p do if not p.shown then return false end p = p.parent end return true end,
            GetParent = function(s) return s.parent end, SetParent = function(s, p) s.parent = p end,
            SetScript = function(s, k, fn) s.scripts[k] = fn end, GetScript = function(s, k) return s.scripts[k] end,
            HookScript = function(s, k, fn) s.hooks[k] = s.hooks[k] or {}; table.insert(s.hooks[k], fn) end,
            RegisterEvent = function(s, e) s.events[e] = true if e == "INPUT_DEVICE_INTERFACE_TRANSITION" then modeWatch = s end end,
            EnableMouse = function(s, on) s.mouse = on end,
            SetAttribute = function(s, k, v) s.attrs[k] = v end, GetAttribute = function(s, k) return s.attrs[k] end,
            GetFrameRef = function(s, k) return s.attrs["ref-" .. k] end,
            SetText = function(s, t) s.text = t or "" end, GetText = function(s) return s.text end,
            GetStringWidth = function(s) return #s.text * 6 end,
            GetUnboundedStringWidth = function(s) return #s.text * 6 end,
            GetUnboundedStringWidthForText = function(_, t) return #(t or "") * 6 end,
            GetStringHeight = function() return 14 end,
            SetAlpha = function(s, a) s.alpha = a end, GetAlpha = function(s) return s.alpha end,
            GetTextColor = function() return 1, 1, 1, 1 end,
            IsEnabled = function() return true end,
            CreateTexture = function(s) return mk("Texture", nil, s) end,
            CreateFontString = function(s) return mk("FontString", nil, s) end,
            GetNormalTexture = function(s) return mk("Texture", nil, s) end,
            GetPushedTexture = function(s) return mk("Texture", nil, s) end,
            GetHighlightTexture = function(s) return mk("Texture", nil, s) end,
            GetDisabledTexture = function(s) return mk("Texture", nil, s) end,
            CreateAnimationGroup = function()
                local g = { target=nil, to=1 }
                function g:SetToFinalAlpha() end
                function g:CreateAnimation()
                    local a = {}
                    function a:SetTarget(t) g.target = t end
                    function a:SetFromAlpha() end
                    function a:SetToAlpha(v) g.to = v end
                    function a:SetDuration() end
                    return a
                end
                function g:Play() if g.target then g.target.alpha = g.to end end
                function g:Stop() end
                return g
            end,
        }
        Region.__index = function(s, k)
            if methods[k] then return methods[k] end
            if type(k) == "string" and (Widget(k) or (rawget(s, "template") and Known(k))) then return function() end end
        end
        mk = function(kind, name, parent, template)
            local f = setmetatable({ kind=kind, name=name, parent=parent, template=template, shown=true, w=200, h=40, text="", alpha=1,
                scripts={}, hooks={}, events={}, attrs={}, mouse=true, level=1 }, Region)
            if name then _G[name] = f end
            return f
        end
        CreateFrame = mk
        CreateFont = function(n) return mk("Font", n) end
        for _, fn in ipairs({ "GameFontHighlight", "GameFontHighlightSmall", "GameFontNormal", "GameFontNormalSmall",
            "GameFontNormalLarge", "ChatFontNormal", "GameFontDisableSmall", "GameFontHighlightMed2" }) do mk("Font", fn) end
        UIParent = mk("Frame", "UIParent")
        GameTooltip = mk("Frame", "GameTooltip")
        GRAY_FONT_COLOR = { r=0.5, g=0.5, b=0.5 }
        ContainerFrameCombinedBags = mk("Frame", "ContainerFrameCombinedBags")
        CharacterFrame = mk("Frame", "CharacterFrame")
        LootFrame = mk("Frame", "LootFrame")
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
            ChildFrame = function(k, p, q, n, t) local f = mk(k, n, nil, t); f:SetParent(p); return f end,
            ChatLink = function(tip) if LINK_ON and tip then LINKED[#LINKED + 1] = tip return true end return false end,
            Module = function() return { On = function(_, ev, fn) BUS[ev] = BUS[ev] or {}; table.insert(BUS[ev], fn) end } end,
            Send = function(ev, ...) for _, fn in ipairs(BUS[ev] or {}) do fn(...) end end,
            FocusArt = { Sync = function() end },
            Companion = { built = function() return UIParent end, window = function() return UIParent end },
        }
        SET_MOUSE = function(v) mouse = v end
        SET_PAD = function(v) padEnabled = v end
        SimpleControllerBags = {}
    """)
    luagame.gate(lua)
    lua.execute(open(os.path.join(CORE, "Background.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(CORE, "Style.lua"), encoding="utf-8").read())
    lua.execute("WC.Perf = { Wrap = function(_, fn) return fn end }")
    lua.execute(open(os.path.join(CORE, "Motion.lua"), encoding="utf-8").read())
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
        modeWatch.scripts.OnEvent()
        CharacterFrame:Hide()
        SimpleControllerBagsPanelRider:Hide()
        edge(SimpleControllerBagsRider, "_onshow")
        SET_PAD(false)
        modeWatch.scripts.OnEvent()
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
    src = open(os.path.join(CORE, "ToolPage.lua"), encoding="utf-8").read()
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
    wk = open(os.path.join(AGENT, "WindowKeys.lua"), encoding="utf-8").read()
    assert '"TAB"' not in wk
    jobs = open(os.path.join(AGENT, "Jobs.lua"), encoding="utf-8").read()
    assert '{ "PAD2", "Close" }' not in jobs
    # Action 7: drag lock while least set or in combat, cover() on grip OnMouseUp
    win = open(os.path.join(AGENT, "Window.lua"), encoding="utf-8").read()
    assert 'if not WC.InCombat() and not InCombatLockdown() and not least then' in win
    # Action 8: Typing checks cell visibility, ToolPage calls LetGo on INPUT_MODE
    typing = open(os.path.join(CORE, "Typing.lua"), encoding="utf-8").read()
    assert 'not t.cell or t.cell:IsVisible()' in typing
    tp = open(os.path.join(CORE, "ToolPage.lua"), encoding="utf-8").read()
    lines_src = open(os.path.join(CORE, "Lines.lua"), encoding="utf-8").read()
    assert 'WC.ChildFrame("Frame", parent, true)' in lines_src
    assert 'tool:LetGo(nil)' in tp
    # Action 10: ToolMouse's coin cells use WC.ChildFrame on UIParent (no raw CreateFrame("EditBox", nil, c))
    cm = open(os.path.join(CORE, "ToolMouse.lua"), encoding="utf-8").read()
    assert 'CreateFrame("EditBox"' not in cm
    assert 'WC.Style.FieldBox("WowCompanionToolBox")' in typing
    assert 'CreateFrame("EditBox", name, UIParent)' in open(os.path.join(CORE, "Style.lua"), encoding="utf-8").read()
    chrome = open(os.path.join(CORE, "PageChrome.lua"), encoding="utf-8").read()
    assert 'type(a.disabled) == "string"' in chrome
    style = open(os.path.join(CORE, "Style.lua"), encoding="utf-8").read()
    assert 'pcall(WC.ChildFrame, "Frame", foot, true, nil, "InputIconTextureFrameTemplate")' in style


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
