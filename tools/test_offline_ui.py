"""Comprehensive unit, math, and parity tests for the offline 1:1 WoW Lua UI renderer.

Covers:
- Feed A: CASC asset/font/atlas resolution & zero missing Companion assets
- Feed B: Topological WoW anchor solver (all 9 points, 2-point stretch, SetAllPoints,
          sibling chains, ScrollFrame offsets, nested clip rects, SetScale/GetEffectiveScale,
          OnSizeChanged cycle guard) & FreeType FontString markup/wrapping/metrics
- (Extended in Milestones 3-5 with Compositor, Hit-Testing, and Live Workbench E2E checks)
"""
from __future__ import annotations

import json
import math
import os
import sys
import threading
import time
import urllib.request

import numpy as np

_TOOLS = os.path.dirname(os.path.abspath(__file__))
if _TOOLS not in sys.path:
    sys.path.insert(0, _TOOLS)

import luagame  # noqa: E402
from ui_render.assets import get_store  # noqa: E402
from ui_render.bridge import UIBridge  # noqa: E402
from ui_render.compositor import Compositor  # noqa: E402
from ui_render.input import InputController  # noqa: E402
from ui_render.layout import audit_layout  # noqa: E402
from ui_render.text import FontEngine  # noqa: E402
import ui_workbench as wb  # noqa: E402


def near(a: float, b: float, eps: float = 0.25, label: str = "") -> None:
    assert abs(a - b) <= eps, f"{label}: got {a}, expected {b} (eps={eps})"


def test_feed_a_assets() -> None:
    store = get_store()
    audit = store.audit_companion_assets()
    assert audit["total_missing"] == 0, f"missing assets: {audit}"
    assert audit["extracted_ttf_count"] >= 4
    assert audit["font_objects_total"] >= 100
    assert audit["manifest_entries"] > 100000
    assert audit["atlas_entries"] > 15000
    # Verify real FontObject XML resolution
    gn = store.get_font_spec("GameFontNormal")
    assert "FRIZQT" in gn.font.upper()
    assert gn.height >= 11.0
    assert gn.color[0] > 0.9 and gn.color[1] > 0.7 and gn.color[2] < 0.1  # WoW gold
    gh = store.get_font_spec("GameFontHighlight")
    assert gh.color[:3] == (1.0, 1.0, 1.0)
    # Verify PlayStation Shapes gamepad glyph resolution & BLP encoding=3 decode
    cross_atlas = store.get_gamepad_atlas("PAD1", "Shapes")
    assert cross_atlas == "gamepad-ps-buttoncrox-normal"
    img, info = store.load_atlas_image(cross_atlas)
    assert img is not None and info is not None
    assert img.size[0] > 0 and img.size[1] > 0


def test_anchor_nine_points_and_stretch() -> None:
    lua = luagame.ui()
    bridge = UIBridge(lua, screen_w=1000, screen_h=800, ui_scale=1.0)

    # Parent container centered on UIParent: (200..800, 150..650) -> 600x500
    lua.execute(r"""
        box = CreateFrame("Frame", "TestBox", UIParent)
        box:SetSize(600, 500)
        box:SetPoint("CENTER", UIParent, "CENTER", 0, 0)

        -- Test all 9 anchor points on 40x20 children
        pts = { "TOPLEFT", "TOP", "TOPRIGHT", "LEFT", "CENTER", "RIGHT", "BOTTOMLEFT", "BOTTOM", "BOTTOMRIGHT" }
        kids = {}
        for _, pt in ipairs(pts) do
            local k = CreateFrame("Frame", nil, box)
            k:SetSize(40, 20)
            k:SetPoint(pt, box, pt, 0, 0)
            kids[pt] = k
        end

        -- 2-point stretch (TOPLEFT + BOTTOMRIGHT with insets)
        stretch = CreateFrame("Frame", nil, box)
        stretch:SetPoint("TOPLEFT", box, "TOPLEFT", 12, -18)
        stretch:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -16, 22)

        -- Horizontal-only 2-point stretch (LEFT + RIGHT) + explicit height
        hbar = CreateFrame("Frame", nil, box)
        hbar:SetHeight(30)
        hbar:SetPoint("LEFT", box, "LEFT", 10, 0)
        hbar:SetPoint("RIGHT", box, "RIGHT", -20, 0)

        -- SetAllPoints
        fill = CreateFrame("Frame", nil, stretch)
        fill:SetAllPoints(stretch)

        -- Sibling chain: sib2 right of sib1 by 15px
        sib1 = CreateFrame("Frame", nil, box)
        sib1:SetSize(80, 40)
        sib1:SetPoint("TOPLEFT", box, "TOPLEFT", 10, -10)
        sib2 = CreateFrame("Frame", nil, box)
        sib2:SetSize(60, 40)
        sib2:SetPoint("TOPLEFT", sib1, "TOPRIGHT", 15, 0)
    """)
    g = lua.globals()
    l, b, w, h = g.box.GetRect(g.box)
    near(l, 200, label="box.left")
    near(b, 150, label="box.bottom")
    near(w, 600, label="box.w")
    near(h, 500, label="box.h")

    expected = {
        "TOPLEFT": (200, 630),
        "TOP": (480, 630),
        "TOPRIGHT": (760, 630),
        "LEFT": (200, 390),
        "CENTER": (480, 390),
        "RIGHT": (760, 390),
        "BOTTOMLEFT": (200, 150),
        "BOTTOM": (480, 150),
        "BOTTOMRIGHT": (760, 150),
    }
    for pt, (el, eb) in expected.items():
        k = g.kids[pt]
        kl, kb, kw, kh = k.GetRect(k)
        near(kl, el, label=f"{pt}.left")
        near(kb, eb, label=f"{pt}.bottom")
        near(kw, 40, label=f"{pt}.w")
        near(kh, 20, label=f"{pt}.h")

    sl, sb, sw, sh = g.stretch.GetRect(g.stretch)
    near(sl, 212, label="stretch.left")
    near(sb, 172, label="stretch.bottom")
    near(sw, 572, label="stretch.w")
    near(sh, 460, label="stretch.h")

    hl, hb, hw, hh = g.hbar.GetRect(g.hbar)
    near(hl, 210, label="hbar.left")
    near(hw, 570, label="hbar.w")
    near(hh, 30, label="hbar.h")

    fl, fb, fw, fh = g.fill.GetRect(g.fill)
    near(fl, sl, label="fill.left")
    near(fb, sb, label="fill.bottom")
    near(fw, sw, label="fill.w")
    near(fh, sh, label="fill.h")

    s2l, s2b, s2w, s2h = g.sib2.GetRect(g.sib2)
    near(s2l, 200 + 10 + 80 + 15, label="sib2.left")
    near(s2b, 650 - 10 - 40, label="sib2.bottom")
    bridge.ensure_layout()
    assert bridge.solved  # sanity


def test_scale_scroll_clip_and_size_cycle_guard() -> None:
    lua = luagame.ui()
    bridge = UIBridge(lua, screen_w=1200, screen_h=800, ui_scale=1.0)

    lua.execute(r"""
        outer = CreateFrame("Frame", nil, UIParent)
        outer:SetSize(400, 300)
        outer:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 100, -100)
        outer:SetClipsChildren(true)

        sf = CreateFrame("ScrollFrame", nil, outer)
        sf:SetPoint("TOPLEFT", outer, "TOPLEFT", 10, -20)
        sf:SetPoint("BOTTOMRIGHT", outer, "BOTTOMRIGHT", -10, 20)

        child = CreateFrame("Frame", nil, sf)
        child:SetSize(380, 900)
        sf:SetScrollChild(child)

        row = CreateFrame("Frame", nil, child)
        row:SetSize(360, 30)
        row:SetPoint("TOPLEFT", child, "TOPLEFT", 10, -50)

        -- Scale propagation
        scaledParent = CreateFrame("Frame", nil, UIParent)
        scaledParent:SetScale(0.5)
        scaledParent:SetSize(200, 100)
        scaledParent:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 0, 0)
        scaledChild = CreateFrame("Frame", nil, scaledParent)
        scaledChild:SetScale(0.5)
        scaledChild:SetSize(100, 50)
        scaledChild:SetPoint("BOTTOMLEFT", scaledParent, "BOTTOMLEFT", 0, 0)

        -- OnSizeChanged cycle guard: handler mutates width every time it fires
        sizeFires = 0
        osc = CreateFrame("Frame", nil, UIParent)
        osc:SetSize(100, 50)
        osc:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
        osc:SetScript("OnSizeChanged", function(self, w, h)
            sizeFires = sizeFires + 1
            self:SetWidth(w + 1)
        end)
    """)
    g = lua.globals()
    # Initial scroll = 0: sf top = 700 - 20 = 680; row top = 680 - 50 = 630
    bridge.ensure_layout()
    near(g.row.GetTop(g.row), 630.0, label="row.top scroll=0")
    near(g.sf.GetVerticalScrollRange(g.sf), 900.0 - 260.0, label="sf.range")
    # Cycle guard MUST cap OnSizeChanged calls (<= 4 per solve pass)
    assert 1 <= g.sizeFires <= 4, f"expected bounded sizeFires (1..4) on first solve, got {g.sizeFires}"

    # Scroll down by 120px -> child moves UP by +120px in WoW coords
    g.sf.SetVerticalScroll(g.sf, 120)
    near(g.row.GetTop(g.row), 750.0, label="row.top scroll=120")

    # Clip rect of row must be intersected to sf's rect (110, 420, 490, 680)
    bridge.ensure_layout()
    row_id = int(g.MADEAT(g.row))
    r_solved = bridge.solved[row_id]
    assert r_solved.clip_rect is not None
    near(r_solved.clip_rect[0], 110.0, label="clip.left")
    near(r_solved.clip_rect[1], 420.0, label="clip.bottom")
    near(r_solved.clip_rect[2], 490.0, label="clip.right")
    near(r_solved.clip_rect[3], 680.0, label="clip.top")

    # Effective scale = 0.5 * 0.5 = 0.25
    near(g.scaledChild.GetEffectiveScale(g.scaledChild), 0.25, eps=1e-4, label="effScale")
    assert g.sizeFires <= 8, f"expected bounded sizeFires across two solves, got {g.sizeFires}"


def test_freetype_markup_and_wrapping() -> None:
    lua = luagame.ui()
    UIBridge(lua, screen_w=1000, screen_h=800)
    fe = FontEngine()

    # Verify WoW inline markup parsing
    runs = fe.parse_markup(
        "|cffffd100Gold|r |cnGREEN_FONT_COLOR:Green|r |Hitem:8170|h[Rugged Leather]|h "
        "|TInterface\\MoneyFrame\\UI-GoldIcon:14:14:2:0|t |A:common-icon-checkmark:16:16|a ||pipe",
        font_height=14.0,
    )
    kinds = [r.kind for r in runs]
    assert "text" in kinds and "texture" in kinds and "atlas" in kinds
    plain = "".join(r.text for r in runs if r.kind == "text")
    assert "Gold" in plain and "Green" in plain and "[Rugged Leather]" in plain and "|pipe" in plain
    assert "|c" not in plain and "|H" not in plain and "|r" not in plain
    link_runs = [r for r in runs if r.link == "item:8170"]
    assert len(link_runs) == 1 and link_runs[0].text == "[Rugged Leather]"

    # Verify proportional FreeType measurement inside Lua FontString
    lua.execute(r"""
        p = CreateFrame("Frame", nil, UIParent)
        p:SetSize(400, 300)
        p:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 20, -20)

        fs = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        fs:SetPoint("TOPLEFT", p, "TOPLEFT", 0, 0)

        fs:SetText("iiiiii")
        wNarrow = fs:GetUnboundedStringWidth()
        fs:SetText("WWWWWW")
        wWide = fs:GetUnboundedStringWidth()

        -- Color codes must NOT add width
        fs:SetText("|cffffd100Hello|r")
        wColor = fs:GetUnboundedStringWidth()
        fs:SetText("Hello")
        wPlain = fs:GetUnboundedStringWidth()

        -- Inline coin texture adds exact width + xoff
        fs:SetText("5|TInterface\\MoneyFrame\\UI-GoldIcon:14:14:2:0|t")
        wCoin = fs:GetUnboundedStringWidth()
        fs:SetText("5")
        wDigit = fs:GetUnboundedStringWidth()

        -- Word wrapping & max lines
        wrapFs = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        wrapFs:SetWidth(120)
        wrapFs:SetWordWrap(true)
        wrapFs:SetText("The quick brown fox jumps over the lazy dog in Orgrimmar Valley of Strength")
        hFull = wrapFs:GetStringHeight()
        nFull = wrapFs:GetNumLines()
        wrapFs:SetMaxLines(2)
        hCap = wrapFs:GetStringHeight()
        nCap = wrapFs:GetNumLines()

        -- Custom CreateFont object
        custom = CreateFont("TestCustomBigFont")
        custom:CopyFontObject("GameFontNormal")
        custom:SetFont("Fonts\\FRIZQT__.TTF", 22, "OUTLINE")
        bigFs = p:CreateFontString(nil, "OVERLAY")
        bigFs:SetFontObject(custom)
        bigFs:SetText("Hello")
        wBig = bigFs:GetUnboundedStringWidth()
    """)
    g = lua.globals()
    assert g.wNarrow < g.wWide * 0.5, f"FreeType proportional check failed: {g.wNarrow} vs {g.wWide}"
    near(g.wColor, g.wPlain, eps=0.05, label="color escape zero width")
    near(g.wCoin - g.wDigit, 16.0, eps=0.5, label="inline coin width + xoff")
    assert g.nFull >= 3, f"expected >= 3 wrapped lines, got {g.nFull}"
    assert g.nCap == 2, f"expected 2 capped lines, got {g.nCap}"
    assert g.hCap < g.hFull
    assert g.wBig > g.wPlain * 1.4, f"custom 22px font should be wider than 12px: {g.wBig} vs {g.wPlain}"


def test_layout_sanity_auditor() -> None:
    lua = luagame.ui()
    bridge = UIBridge(lua, screen_w=800, screen_h=600)
    lua.execute(r"""
        panel = CreateFrame("Frame", nil, UIParent)
        panel:SetSize(300, 200)
        panel:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 50, -50)

        a = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        a:SetPoint("TOPLEFT", panel, "TOPLEFT", 10, -10)
        a:SetText("Row One Label")

        b = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        b:SetPoint("TOPLEFT", panel, "TOPLEFT", 10, -34)
        b:SetText("Row Two Label")
    """)
    res_clean = bridge.audit()
    assert res_clean["overlap_count"] == 0, f"expected 0 overlaps, got {res_clean}"
    assert res_clean["overflow_count"] == 0, f"expected 0 overflows, got {res_clean}"

    # Move b right on top of a -> auditor MUST catch the overlap
    lua.execute('b:ClearAllPoints() b:SetPoint("TOPLEFT", panel, "TOPLEFT", 15, -12)')
    res_bad = bridge.audit()
    assert res_bad["overlap_count"] == 1, f"expected 1 overlap, got {res_bad}"


def test_hittest_occlusion_clip_scroll_hover() -> None:
    """Layer 1 proof: reverse draw-order occlusion, clip-rect exclusion, EnableMouse(false) pass-through,
    HitRectInsets, scroll-adjusted rects, paired OnEnter/OnLeave & GetMouseFoci."""
    lua = luagame.ui()
    bridge = UIBridge(lua, screen_w=800, screen_h=600)

    class _MiniSession:
        def __init__(self, lua_rt, ui_bridge):
            self.lua = lua_rt
            self.bridge = ui_bridge
            self.screen_w = 800
            self.screen_h = 600
            self.mode = "mouse"

        def tick(self, dt=1.0 / 60.0, steps=1):
            self.bridge.ensure_layout()

        def window_frame(self):
            return None

    lua.execute(r"""
        _UI_CURSOR_X, _UI_CURSOR_Y, _UI_MOUSE_FOCI = 0, 0, {}
        _UI_SHIFT, _UI_CTRL, _UI_ALT, _UI_MOUSE = false, false, false, true
        LUA_ERRORS = {}
        function geterrorhandler() return function(e) LUA_ERRORS[#LUA_ERRORS + 1] = tostring(e) end end
        GamepadMode = { FrameControlsManager = { GetFocusedFrame = function() return nil end } }
        LOG = {}

        -- 1. Strata/Level occlusion + EnableMouse(false) pass-through at screen (150, 150) => WoW (150, 450)
        lowBtn = CreateFrame("Button", "LowBtn", UIParent)
        lowBtn:SetSize(100, 100)
        lowBtn:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 100, -100)
        lowBtn:SetFrameStrata("MEDIUM")
        lowBtn:SetFrameLevel(5)
        lowBtn:EnableMouse(true)
        lowBtn:SetScript("OnEnter", function() LOG[#LOG + 1] = "enter:low" end)
        lowBtn:SetScript("OnLeave", function() LOG[#LOG + 1] = "leave:low" end)
        lowBtn:SetScript("OnClick", function() LOG[#LOG + 1] = "click:low" end)

        highBtn = CreateFrame("Button", "HighBtn", UIParent)
        highBtn:SetSize(60, 60)
        highBtn:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 120, -120)
        highBtn:SetFrameStrata("DIALOG")
        highBtn:SetFrameLevel(1)
        highBtn:EnableMouse(true)
        highBtn:SetScript("OnEnter", function() LOG[#LOG + 1] = "enter:high" end)
        highBtn:SetScript("OnLeave", function() LOG[#LOG + 1] = "leave:high" end)
        highBtn:SetScript("OnClick", function() LOG[#LOG + 1] = "click:high" end)

        -- Mouse-disabled overlay on TOOLTIP strata must pass clicks through to highBtn/lowBtn
        ghost = CreateFrame("Frame", "GhostOverlay", UIParent)
        ghost:SetSize(200, 200)
        ghost:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 80, -80)
        ghost:SetFrameStrata("TOOLTIP")
        ghost:EnableMouse(false)

        -- 2. HitRectInsets test: button at x=300..400, y_top=100..200 with 20px inset on all sides => active 320..380
        insetBtn = CreateFrame("Button", "InsetBtn", UIParent)
        insetBtn:SetSize(100, 100)
        insetBtn:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 300, -100)
        insetBtn:EnableMouse(true)
        insetBtn:SetHitRectInsets(20, 20, 20, 20)
        insetBtn:SetScript("OnClick", function() LOG[#LOG + 1] = "click:inset" end)

        -- 3. ScrollFrame clip exclusion & scroll-adjusted hit rect
        sf = CreateFrame("ScrollFrame", "HitScroll", UIParent)
        sf:SetSize(150, 100)
        sf:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 500, -100)
        sc = CreateFrame("Frame", nil, sf)
        sc:SetSize(150, 400)
        sf:SetScrollChild(sc)
        scRow = CreateFrame("Button", "ScrollRow", sc)
        scRow:SetSize(140, 30)
        scRow:SetPoint("TOPLEFT", sc, "TOPLEFT", 5, -130) -- initially below viewport (y=230..260 vs sf y=100..200)
        scRow:EnableMouse(true)
        scRow:SetScript("OnClick", function() LOG[#LOG + 1] = "click:scRow" end)
    """)

    inp = InputController(_MiniSession(lua, bridge))
    g = lua.globals()

    # Click inside HighBtn (150, 150) -> HighBtn occludes LowBtn, GhostOverlay passes through
    inp.click(150, 150)
    log = [g.LOG[i] for i in range(1, len(g.LOG) + 1)]
    assert "enter:high" in log and "click:high" in log and "click:low" not in log, f"occlusion failed: {log}"

    # Move onto LowBtn outside HighBtn (110, 110) -> paired OnLeave(high) + OnEnter(low)
    inp.click(110, 110)
    log = [g.LOG[i] for i in range(1, len(g.LOG) + 1)]
    assert "leave:high" in log and "enter:low" in log and "click:low" in log, f"paired hover failed: {log}"

    # HitRectInsets: (305, 105) is inside frame but outside inset -> miss; (350, 150) -> hit!
    assert inp.hit_test(305, 105) is None, "HitRectInsets edge should NOT hit"
    inp.click(350, 150)
    log = [g.LOG[i] for i in range(1, len(g.LOG) + 1)]
    assert "click:inset" in log, f"HitRectInsets interior failed: {log}"

    # ScrollFrame clip: scRow is at screen y=230..260 (outside sf y=100..200) -> MUST NOT hit!
    assert inp.hit_test(550, 240) is None, "Clipped ScrollFrame child outside viewport should NOT hit"
    # Scroll down 100px -> scRow shifts up to screen y=130..160 (inside sf y=100..200) -> MUST hit!
    g.sf.SetVerticalScroll(g.sf, 100)
    inp.click(550, 145)
    log = [g.LOG[i] for i in range(1, len(g.LOG) + 1)]
    assert "click:scRow" in log, f"Scrolled-into-view row failed to hit: {log}"


def test_compositor_strata_alpha_add_texcoord_clip() -> None:
    """Layer 1 proof: strata/level/layer ordering, alpha inheritance & SetIgnoreParentAlpha,
    ADD blend, SetTexCoord flip + rotation, and nested SetClipsChildren clipping."""
    lua = luagame.ui()
    bridge = UIBridge(lua, screen_w=240, screen_h=160)
    comp = Compositor(bridge)

    lua.execute(r"""
        -- 1. Strata/level ordering at (20, 20): red on MEDIUM lvl 1, blue on DIALOG lvl 1 -> blue wins
        fLow = CreateFrame("Frame", nil, UIParent)
        fLow:SetSize(40, 40)
        fLow:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 10, -10)
        fLow:SetFrameStrata("MEDIUM")
        tLow = fLow:CreateTexture(nil, "OVERLAY")
        tLow:SetAllPoints(fLow)
        tLow:SetColorTexture(1, 0, 0, 1)

        fHigh = CreateFrame("Frame", nil, UIParent)
        fHigh:SetSize(20, 20)
        fHigh:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 20, -20)
        fHigh:SetFrameStrata("DIALOG")
        tHigh = fHigh:CreateTexture(nil, "BACKGROUND")
        tHigh:SetAllPoints(fHigh)
        tHigh:SetColorTexture(0, 0, 1, 1)

        -- 2. Alpha inheritance + SetIgnoreParentAlpha at x=70..130, y=10..50
        pAlpha = CreateFrame("Frame", nil, UIParent)
        pAlpha:SetSize(60, 40)
        pAlpha:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 70, -10)
        pAlpha:SetAlpha(0.5)
        cNorm = CreateFrame("Frame", nil, pAlpha)
        cNorm:SetSize(25, 40)
        cNorm:SetPoint("TOPLEFT", pAlpha, "TOPLEFT", 0, 0)
        tNorm = cNorm:CreateTexture(nil, "ARTWORK")
        tNorm:SetAllPoints(cNorm)
        tNorm:SetColorTexture(1, 1, 1, 1) -- inherits 0.5 -> gray ~128 on black bg

        cIgn = CreateFrame("Frame", nil, pAlpha)
        cIgn:SetSize(25, 40)
        cIgn:SetPoint("TOPRIGHT", pAlpha, "TOPRIGHT", 0, 0)
        cIgn:SetIgnoreParentAlpha(true)
        tIgn = cIgn:CreateTexture(nil, "ARTWORK")
        tIgn:SetAllPoints(cIgn)
        tIgn:SetColorTexture(1, 1, 1, 1) -- ignores parent alpha -> bright 255

        -- 3. ADD blend at x=150..190, y=10..50: (0.4, 0, 0) + ADD (0.4, 0.5, 0) => (~204, ~128, 0)
        fAdd = CreateFrame("Frame", nil, UIParent)
        fAdd:SetSize(40, 40)
        fAdd:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 150, -10)
        tBase = fAdd:CreateTexture(nil, "BACKGROUND")
        tBase:SetAllPoints(fAdd)
        tBase:SetColorTexture(0.4, 0.0, 0.0, 1.0)
        tPlus = fAdd:CreateTexture(nil, "OVERLAY")
        tPlus:SetAllPoints(fAdd)
        tPlus:SetColorTexture(0.4, 0.5, 0.0, 1.0)
        tPlus:SetBlendMode("ADD")

        -- 4. Nested SetClipsChildren at x=10..50, y=80..120 (child spills to x=90 -> clipped!)
        fClip = CreateFrame("Frame", nil, UIParent)
        fClip:SetSize(40, 40)
        fClip:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 10, -80)
        fClip:SetClipsChildren(true)
        fSpill = CreateFrame("Frame", nil, fClip)
        fSpill:SetSize(80, 40)
        fSpill:SetPoint("TOPLEFT", fClip, "TOPLEFT", 0, 0)
        tSpill = fSpill:CreateTexture(nil, "ARTWORK")
        tSpill:SetAllPoints(fSpill)
        tSpill:SetColorTexture(0, 1, 0, 1)

        -- 5. SetTexCoord flip + SetRotation on a real WoW TGA texture (must render cleanly with non-zero pixels)
        fRot = CreateFrame("Frame", nil, UIParent)
        fRot:SetSize(40, 40)
        fRot:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 120, -80)
        tRot = fRot:CreateTexture(nil, "ARTWORK")
        tRot:SetAllPoints(fRot)
        tRot:SetTexture("Interface\\AddOns\\WowCompanion\\Art\\Slate-6")
        tRot:SetTexCoord(1, 0, 0, 1)
        tRot:SetRotation(math.pi / 2)
    """)

    img = comp.render(background=(0, 0, 0, 255))
    px = img.load()

    # Strata check
    assert px[15, 15][:3] == (255, 0, 0), f"expected red outside fHigh, got {px[15, 15]}"
    assert px[25, 25][:3] == (0, 0, 255), f"expected blue on DIALOG strata, got {px[25, 25]}"

    # Alpha inheritance vs SetIgnoreParentAlpha
    assert 118 <= px[80, 25][0] <= 138, f"expected ~128 inherited 0.5 alpha, got {px[80, 25]}"
    assert px[120, 25][:3] == (255, 255, 255), f"expected 255 with SetIgnoreParentAlpha, got {px[120, 25]}"

    # ADD blend
    r_add, g_add, b_add = px[170, 25][:3]
    assert 195 <= r_add <= 212 and 120 <= g_add <= 136 and b_add == 0, f"ADD blend mismatch: {px[170, 25]}"

    # Clipping check: inside (30, 100) is green, outside (70, 100) is black!
    assert px[30, 100][:3] == (0, 255, 0), f"expected green inside clip, got {px[30, 100]}"
    assert px[70, 100][:3] == (0, 0, 0), f"expected black outside clip, got {px[70, 100]}"

    # Rotated/flipped texture region is non-blank
    rot_crop = np.asarray(img.crop((120, 80, 160, 120)))
    assert rot_crop[..., :3].max() > 0, "rotated/flipped texture rendered blank"


def test_compositor_shadow_bg_layer_vertexcolor_mask_and_lines() -> None:
    """Regression proofs for the whole class of compositing/drawLayer bugs:
    - Foreground text alpha-composites over drop shadow (never overwrites shadow alpha)
    - ButtonFrameTemplate f.Bg sits on BACKGROUND (-6) below BORDER overlays
    - SetColorTexture + SetVertexColor multiplies cleanly without squaring
    - MaskTexture masks sibling Texture alpha
    - 3-arg SetStartPoint(pt, ox, oy) / SetEndPoint(pt, ox, oy) draws diagonal lines
    - Button GetHighlightTexture / GetPushedTexture / GetDisabledTexture honor button state
    """
    from PIL import Image

    # 1. Text shadow alpha compositing: foreground anti-aliased edges must NOT punch holes in shadow alpha
    fe = FontEngine()
    friz = r"Fonts\FRIZQT__.TTF"
    lay = fe.layout_text("Home", friz, 20.0, default_color=(0.96, 0.92, 0.82, 1.0))
    sh_only = fe.render_layout_rgba(
        lay, (10, 10, 120, 30), (140, 50), friz, 20.0,
        alpha=1.0, shadow_offset=(1.0, -1.0), shadow_color=(0.0, 0.0, 0.0, 0.9),
    )
    assert sh_only is not None
    ov_arr = np.asarray(sh_only[0])
    # Measure pure shadow alone at same offset to verify combined alpha >= shadow alpha everywhere
    sh_ref = fe.render_layout_rgba(
        lay, (11, 11, 121, 31), (140, 50), friz, 20.0,
        alpha=0.9, shadow_offset=(0.0, 0.0), shadow_color=(0.0, 0.0, 0.0, 0.0),
    )
    assert sh_ref is not None
    # Align by screen coords and check combined alpha never dips below shadow alpha
    sh_a = np.zeros((50, 140), dtype=np.int32)
    comb_a = np.zeros((50, 140), dtype=np.int32)
    s_img, sx0, sy0 = sh_ref
    c_img, cx0, cy0 = sh_only
    s_arr = np.asarray(s_img)[..., 3]
    c_arr = np.asarray(c_img)[..., 3]
    sh_a[sy0:sy0 + s_arr.shape[0], sx0:sx0 + s_arr.shape[1]] = s_arr
    comb_a[cy0:cy0 + c_arr.shape[0], cx0:cx0 + c_arr.shape[1]] = c_arr
    # Allow <= 2 LSB for BOX rounding, never a large hole (previously dipped by > 150!)
    assert int((sh_a - comb_a).max()) <= 3, f"foreground punched hole in shadow alpha: max dip={int((sh_a - comb_a).max())}"

    # 2-6. ButtonFrameTemplate Bg layer, ColorTexture+VertexColor, MaskTexture, 3-arg CreateLine, Button states
    lua = luagame.ui()
    bridge = UIBridge(lua, screen_w=240, screen_h=160)
    comp = Compositor(bridge)
    lua.execute(r"""
        -- 2. ButtonFrameTemplate: BORDER texture must draw ON TOP of f.Bg (BACKGROUND -6)
        bf = CreateFrame("Frame", nil, UIParent, "ButtonFrameTemplate")
        bf:SetSize(40, 40)
        bf:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 10, -10)
        bf.Bg:SetColorTexture(1, 0, 0, 1)
        bf.Bg:SetAllPoints(bf)
        bdr = bf:CreateTexture(nil, "BORDER")
        bdr:SetColorTexture(0, 0, 1, 1)
        bdr:SetAllPoints(bf)

        -- 3. SetColorTexture(0.5, 0.5, 0.5, 1) + SetVertexColor(1, 0.5, 0.5, 1) => (0.5, 0.25, 0.25), NOT squared
        vcF = CreateFrame("Frame", nil, UIParent)
        vcF:SetSize(30, 30)
        vcF:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 60, -10)
        vcT = vcF:CreateTexture(nil, "ARTWORK")
        vcT:SetAllPoints(vcF)
        vcT:SetColorTexture(0.5, 0.5, 0.5, 1)
        vcT:SetVertexColor(1.0, 0.5, 0.5, 1)

        -- 4. MaskTexture: circular mask hides square corners of solid green texture
        mF = CreateFrame("Frame", nil, UIParent)
        mF:SetSize(40, 40)
        mF:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 100, -10)
        mT = mF:CreateTexture(nil, "ARTWORK")
        mT:SetAllPoints(mF)
        mT:SetColorTexture(0, 1, 0, 1)
        mask = mF:CreateMaskTexture()
        mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask")
        mask:SetAllPoints(mF)
        mT:AddMaskTexture(mask)

        -- 5. 3-arg SetStartPoint / SetEndPoint draws a diagonal line (y varies!)
        lF = CreateFrame("Frame", nil, UIParent)
        lF:SetSize(30, 30)
        lF:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 150, -10)
        ln = lF:CreateLine(nil, "OVERLAY")
        ln:SetThickness(2)
        ln:SetColorTexture(1, 1, 0, 1)
        ln:SetStartPoint("BOTTOMLEFT", 2, 2)
        ln:SetEndPoint("TOPRIGHT", -2, -2)

        -- 6. Button state textures: unhovered highlight & unpushed pushed texture must NOT render
        btn = CreateFrame("Button", nil, UIParent)
        btn:SetSize(30, 30)
        btn:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 10, -70)
        btn:GetHighlightTexture():SetColorTexture(1, 0, 0, 1)
        btn:GetHighlightTexture():SetAllPoints(btn)
        btn:GetPushedTexture():SetColorTexture(0, 1, 0, 1)
        btn:GetPushedTexture():SetAllPoints(btn)
    """)
    img = comp.render(background=(0, 0, 0, 255))
    px = img.load()

    # BORDER blue wins over ButtonFrameTemplate Bg red
    assert px[25, 25][:3] == (0, 0, 255), f"BORDER should draw over Bg, got {px[25, 25]}"
    # ColorTexture * VertexColor = (128, 64, 64)
    r, g, b = px[75, 25][:3]
    assert 122 <= r <= 134 and 58 <= g <= 70 and 58 <= b <= 70, f"ColorTexture*VertexColor mismatch: {(r, g, b)}"
    # Circular MaskTexture: center (120, 30) is bright green, corner (101, 11) is masked black!
    assert px[120, 30][1] > 200 and px[101, 11][1] < 20, f"MaskTexture failed: center={px[120, 30]}, corner={px[101, 11]}"
    # Diagonal line spans multiple Y rows (near top-right (175, 15) and bottom-left (155, 35))
    line_crop = np.asarray(img.crop((150, 10, 180, 40)))
    lit_ys = np.where(line_crop[..., 0].max(axis=1) > 150)[0]
    assert len(lit_ys) >= 15, f"3-arg CreateLine did not draw diagonally: lit_ys={lit_ys}"
    # Unhovered/unpushed button shows neither red highlight nor green pushed
    assert px[25, 85][:3] == (0, 0, 0), f"unhovered/unpushed button leaked state texture: {px[25, 85]}"


def test_live_workbench_e2e_journeys() -> None:
    """Layer 3 proof: All 4 scripted end-to-end user journeys against live tools/ui_workbench.py server."""
    compare_wt = r"S:\github\wow-companion"
    has_compare = os.path.isdir(os.path.join(compare_wt, "addon"))
    app = wb.WorkbenchApp(compare_worktree=compare_wt if has_compare else None, watch=False)
    srv, port = wb.start_server(app, port=0)
    th = threading.Thread(target=srv.serve_forever, daemon=True)
    th.start()
    base = f"http://127.0.0.1:{port}"

    proof_dir = r"S:\wc-think\offline-ui-goal\proof\interactive"
    os.makedirs(proof_dir, exist_ok=True)

    def get(path: str):
        with urllib.request.urlopen(base + path) as r:
            return r.read(), dict(r.headers)

    def post(path: str, body: dict):
        req = urllib.request.Request(
            base + path,
            data=json.dumps(body).encode("utf-8"),
            headers={"Content-Type": "application/json"},
        )
        with urllib.request.urlopen(req) as r:
            return json.loads(r.read().decode("utf-8"))

    draw_times = []
    journeys = []
    try:
        # HTML workbench page loads cleanly
        html, _ = get("/")
        assert b"WoW Companion Offline UI Workbench" in html

        # ── Journey 1: Compendium Search, Drill-In, Hover, Wheel & Back ──
        post("/api/mode", {"mode": "controller"})
        st = post("/api/goto", {"screen": "compendium:home"})
        png_home, _ = get("/api/frame?crop=1")
        draw_times.append(st["render_ms"])

        post("/api/pad", {"button": "DOWN", "action": "press"})
        st_near = post("/api/pad", {"button": "CROSS", "action": "press"})
        png_near, _ = get("/api/frame?crop=1")
        assert st_near["live"]["comp_top"] == "list:nearby:", f"expected list:nearby:, got {st_near['live']}"
        assert png_near != png_home, "Journey 1: drill-in must change rendered pixels"

        st_back = post("/api/pad", {"button": "CIRCLE", "action": "press"})
        assert st_back["live"]["comp_top"] == "home", f"expected home on Circle back, got {st_back['live']}"

        # Switch to Mouse mode: click Search box at (488, 201), type "Rugged", verify filter + Escape clear
        post("/api/mode", {"mode": "mouse"})
        post("/api/goto", {"screen": "compendium:home"})
        png_mhome, _ = get("/api/frame?crop=1")
        post("/api/mouse", {"action": "click", "x": 488, "y": 201})
        st_typed = post("/api/key", {"text": "Rugged"})
        post("/api/tick", {"seconds": 0.3})
        st_typed = json.loads(get("/api/state")[0].decode("utf-8"))
        png_search, _ = get("/api/frame?crop=1")
        with open(os.path.join(proof_dir, "journey1_compendium_search.png"), "wb") as fh:
            fh.write(png_search)
        assert st_typed["live"]["editbox_text"] == "Rugged" or st_typed["live"]["comp_query"].lower() == "rugged", f"Search typing failed: {st_typed['live']}"
        assert png_search != png_mhome, "Journey 1: typing in Search must change pixels"
        post("/api/key", {"key": "Escape"})

        # Open Rugged Leather item page, hover Tor'phan row at (436, 449) & wheel scroll
        st_item = post("/api/goto", {"screen": "compendium:item"})
        png_item_0, _ = get("/api/frame?crop=1")
        post("/api/mouse", {"action": "move", "x": 436, "y": 449})
        post("/api/mouse", {"action": "wheel", "x": 436, "y": 449, "delta": -1})
        png_item_1, _ = get("/api/frame?crop=1")
        draw_times.append(st_item["render_ms"])
        with open(os.path.join(proof_dir, "journey1_item_hover.png"), "wb") as fh:
            fh.write(png_item_1)
        assert png_item_1 != png_item_0, "Journey 1: mouse hover/wheel on item page must change pixels"
        journeys.append({"name": "compendium_search_drill_hover_wheel_back", "status": "pass"})

        # ── Journey 2: Counter Sell Hold-to-Post (0.3s tap vs 0.95s hold) & Buy Item ──
        post("/api/mode", {"mode": "controller"})
        post("/api/goto", {"screen": "counter:sell"})
        st_sell = post("/api/tick", {"seconds": 0.6})
        png_sell_0, _ = get("/api/frame?crop=1")
        draw_times.append(st_sell["render_ms"])

        # Short tap (0.3s < WC.HOLD 0.8s) MUST NOT post
        st_tap = post("/api/pad", {"button": "CROSS", "action": "press", "hold_s": 0.3})
        assert st_tap["live"]["posted_count"] == 0, f"0.3s tap must not post: {st_tap['live']}"

        # Mid-hold (0.45s) shows charging hold bar; completing 0.95s hold MUST post!
        post("/api/pad", {"button": "CROSS", "action": "down"})
        post("/api/tick", {"seconds": 0.45})
        png_mid_hold, _ = get("/api/frame?crop=1")
        with open(os.path.join(proof_dir, "journey2_sell_mid_hold.png"), "wb") as fh:
            fh.write(png_mid_hold)
        assert png_mid_hold != png_sell_0, "Journey 2: mid-hold 0.45s charge bar must change pixels"
        post("/api/tick", {"seconds": 0.50})
        st_post = post("/api/pad", {"button": "CROSS", "action": "up"})
        assert st_post["live"]["posted_count"] >= 1, f"0.95s hold must post: {st_post['live']}"

        # Navigate into Buy item
        st_buy = post("/api/goto", {"screen": "counter:buy_item"})
        png_buy, _ = get("/api/frame?crop=1")
        draw_times.append(st_buy["render_ms"])
        assert png_buy != png_sell_0
        journeys.append({"name": "counter_sell_tap_vs_hold_and_buy", "status": "pass"})

        # ── Journey 3: Chat + Agent Panel, L2/R2 Focus, Triangle Menu, Combat & S/M/L Resize ──
        st_p0 = post("/api/goto", {"screen": "panel"})
        png_chat_focus, _ = get("/api/frame?crop=1")
        st_r2 = post("/api/pad", {"button": "R2", "action": "press"})
        png_panel_focus, _ = get("/api/frame?crop=1")
        assert st_r2["live"]["panel_focused"] is True
        assert png_panel_focus != png_chat_focus, "Journey 3: R2 focus switch must move bronze FrameGlow"

        post("/api/pad", {"button": "TRIANGLE", "action": "press"})
        st_tri = post("/api/tick", {"seconds": 0.25})
        png_menu, _ = get("/api/frame")
        with open(os.path.join(proof_dir, "journey3_triangle_menu.png"), "wb") as fh:
            fh.write(png_menu)
        assert st_tri["live"]["menu_open"] is True
        assert png_menu != png_panel_focus, "Journey 3: Triangle ConvMenu drawer must change pixels"
        post("/api/pad", {"button": "CIRCLE", "action": "press"})
        st_l2 = post("/api/pad", {"button": "L2", "action": "press"})
        assert st_l2["live"]["panel_focused"] is False

        # Combat Lockdown ON/OFF
        post("/api/goto", {"screen": "compendium:home"})
        png_norm, _ = get("/api/frame?crop=1")
        st_c = post("/api/combat", {"combat": True})
        png_cbt, _ = get("/api/frame?crop=1")
        with open(os.path.join(proof_dir, "journey3_combat_lockdown.png"), "wb") as fh:
            fh.write(png_cbt)
        assert st_c["combat"] is True and png_cbt != png_norm, "Journey 3: Combat Lockdown must visually dim"
        post("/api/combat", {"combat": False})

        # Small / Medium / Large resize with 0 overlaps
        for sz, exp_w in (("small", 560), ("medium", 760), ("large", 980)):
            st_sz = post("/api/size", {"size": sz})
            assert st_sz["live"]["win_w"] == exp_w, f"size {sz}: got win_w={st_sz['live']['win_w']}"
            assert st_sz["overlaps"] == 0, f"size {sz}: overlaps={st_sz['overlaps']}"
            draw_times.append(st_sz["render_ms"])
        post("/api/size", {"size": "medium"})
        journeys.append({"name": "panel_focus_menu_combat_resize", "status": "pass"})

        # ── Journey 4: Frame Inspector, Hot-Reload (< 500ms), Display Switch, Snapshot & --compare Diff ──
        insp = post("/api/inspect", {"x": 640, "y": 400})
        assert insp["count"] > 0 and "strata" in insp["stack"][0] and "wow_rect" in insp["stack"][0]

        # Live HiDPI display preset switch (1080p -> 0 overlaps, then restore default 1280x800)
        st_1080 = post("/api/display", {"preset": "1080p"})
        assert st_1080["canvas_size"] == [1920, 1080] and st_1080["hidpi"] is True
        assert st_1080["overlaps"] == 0, f"1080p HiDPI overlaps: {st_1080['overlaps']}"
        st_def = post("/api/display", {"preset": "default"})
        assert st_def["canvas_size"] == [1280, 800] and st_def["hidpi"] is False

        rl = post("/api/reload", {"files": [os.path.join(app.worktree, "addon", "WowCompanion", "Chart.lua")]})
        assert not rl["errors"], f"hot-reload errors: {rl['errors']}"
        assert rl["hot_reload_ms"] < 500.0, f"hot-reload too slow: {rl['hot_reload_ms']} ms"

        snap = post("/api/snapshot", {"name": "e2e_verify"})
        assert os.path.isfile(snap["saved"]) and snap["saved"].lower().startswith(r"s:\wc-think\offline-ui-goal")

        diff_pct = 0.0
        if has_compare:
            png_cmp, _ = get("/api/frame?which=compare")
            png_diff, _ = get("/api/frame?which=diff")
            assert len(png_cmp) > 1000 and len(png_diff) > 1000
            st_cmp = json.loads(get("/api/state")[0].decode("utf-8"))
            diff_pct = st_cmp["diff_pct"]
        journeys.append({"name": "inspector_hot_reload_snapshot_compare", "status": "pass"})

        st_end = json.loads(get("/api/state")[0].decode("utf-8"))
        assert st_end["lua_error_count"] == 0, f"E2E lua errors: {st_end['lua_errors']}"
        assert st_end["missing_assets"] == 0, f"E2E missing assets: {st_end['missing_assets']}"
        median_draw = round(sorted(draw_times)[len(draw_times) // 2], 1)
        assert median_draw < 400.0, f"median draw {median_draw}ms >= 400ms"

        report = {
            "status": "pass",
            "journeys_passed": len(journeys),
            "journeys_total": len(journeys),
            "journeys": journeys,
            "draw_ms": median_draw,
            "max_draw_ms": round(max(draw_times), 1),
            "hot_reload_ms": rl["hot_reload_ms"],
            "compare_enabled": has_compare,
            "compare_diff_pct": diff_pct,
            "lua_errors": st_end["lua_error_count"],
            "missing_assets": st_end["missing_assets"],
        }
        report_path = r"S:\wc-think\offline-ui-goal\proof\workbench_report.json"
        with open(report_path, "w", encoding="utf-8") as fh:
            json.dump(report, fh, indent=2)
    finally:
        app.stop()
        srv.shutdown()
        srv.server_close()


def test_font_parity_linebox_baseline_fallback_and_flags() -> None:
    """Verify exact WoW 1.0*H line box, TrueType baseline_frac (0.80 for FRIZQT__), inline |T font scaling,
    Unicode cmap fallback, MONOCHROME, OUTLINE & non_space_wrap."""
    from PIL import Image

    fe = FontEngine()
    friz = r"Fonts\FRIZQT__.TTF"

    # 1. Exact WoW line box (1.0 * H) and TrueType baseline fraction (0.80 for FRIZQT__.TTF)
    bfrac = fe.baseline_frac(friz)
    near(bfrac, 0.80, eps=0.01, label="FRIZQT__ baseline_frac")
    for h in (13.0, 16.0, 20.0, 32.0):
        asc, desc, lh = fe.font_metrics(friz, h)
        near(lh, h, eps=1e-6, label=f"line_h({h})")
        near(asc, h * bfrac, eps=1e-6, label=f"ascent({h})")
        near(desc, h * (1.0 - bfrac), eps=1e-6, label=f"descent({h})")
        lay = fe.layout_text("Rugged Leather", friz, h)
        near(lay.string_height, h, eps=1e-6, label=f"single-line height({h})")

    # 1b. Inline |T texture scaling with font_height / 12.0 (GameFontNormal=12pt)
    runs12 = fe.parse_markup("|TInterface\\MoneyFrame\\UI-SilverIcon:14:14:2:0|t", font_height=12.0)
    runs16 = fe.parse_markup("|TInterface\\MoneyFrame\\UI-SilverIcon:14:14:2:0|t", font_height=16.0)
    runs20 = fe.parse_markup("|TInterface\\MoneyFrame\\UI-SilverIcon:14:14:2:0|t", font_height=20.0)
    near(runs12[0].width, 14.0, eps=0.05, label="inline coin 12pt")
    near(runs16[0].width, 14.0 * (16.0 / 12.0), eps=0.05, label="inline coin 16pt")
    near(runs20[0].width, 14.0 * (20.0 / 12.0), eps=0.05, label="inline coin 20pt")

    # 2. Multi-font TrueType cmap fallback: chars absent from FRIZQT__ must split to a fallback font
    primary_ttf = fe.assets.resolve_font_file(friz)
    runs = fe._split_fallback_runs("Title ─ ✓ ▸", primary_ttf)
    assert len(runs) >= 2, f"expected Unicode fallback runs, got {runs}"
    fb_ttfs = [ttf for _sub, ttf in runs if os.path.normcase(ttf) != os.path.normcase(primary_ttf)]
    assert fb_ttfs, f"expected at least one non-FRIZQT fallback font in {runs}"
    # Verify fallback characters actually rasterize non-empty ink
    c_fb = Image.new("RGBA", (120, 40), (0, 0, 0, 0))
    lay_fb = fe.layout_text("─ ✓ ▸", friz, 16.0)
    fe.render_layout(c_fb, lay_fb, (4, 8, 116, 28), friz, 16.0, justify_v="TOP")
    assert np.asarray(c_fb)[..., 3].max() > 0, "Unicode fallback characters rendered blank"

    # 3. Baseline alignment: 20pt "HHHH" at y=10 and 13pt "HHHH" shifted down by (20-13)*bfrac share the exact baseline
    c_base = Image.new("RGBA", (200, 60), (0, 0, 0, 0))
    lay20 = fe.layout_text("HHHH", friz, 20.0)
    lay13 = fe.layout_text("HHHH", friz, 13.0)
    fe.render_layout(c_base, lay20, (10, 10, 100, 30), friz, 20.0, justify_v="TOP")
    fe.render_layout(c_base, lay13, (110, 10 + (20.0 - 13.0) * bfrac, 190, 30), friz, 13.0, justify_v="TOP")
    arr = np.asarray(c_base)[..., 3]
    y_bot_20 = int(np.where(arr[:, 10:100].max(axis=1) > 40)[0].max())
    y_bot_13 = int(np.where(arr[:, 110:190].max(axis=1) > 40)[0].max())
    assert abs(y_bot_20 - y_bot_13) <= 1, f"baseline mismatch: 20pt bot={y_bot_20}, 13pt bot={y_bot_13}"

    # 4. MONOCHROME (1-bit alpha only) vs smooth anti-aliased alpha, and OUTLINE vs THICKOUTLINE ink density
    c_aa = Image.new("RGBA", (120, 40), (0, 0, 0, 0))
    c_mono = Image.new("RGBA", (120, 40), (0, 0, 0, 0))
    c_out = Image.new("RGBA", (120, 40), (0, 0, 0, 0))
    c_thick = Image.new("RGBA", (120, 40), (0, 0, 0, 0))
    lay_f = fe.layout_text("Orgrimmar", friz, 16.0)
    fe.render_layout(c_aa, lay_f, (8, 8, 112, 24), friz, 16.0, flags="")
    fe.render_layout(c_mono, lay_f, (8, 8, 112, 24), friz, 16.0, flags="MONOCHROME")
    fe.render_layout(c_out, lay_f, (8, 8, 112, 24), friz, 16.0, flags="OUTLINE")
    fe.render_layout(c_thick, lay_f, (8, 8, 112, 24), friz, 16.0, flags="THICKOUTLINE")
    aa_alphas = set(np.unique(np.asarray(c_aa)[..., 3]).tolist())
    mono_alphas = set(np.unique(np.asarray(c_mono)[..., 3]).tolist())
    assert len(aa_alphas) > 4, f"expected smooth anti-aliased alphas, got {aa_alphas}"
    assert mono_alphas.issubset({0, 255}) and 255 in mono_alphas, f"MONOCHROME must be 1-bit alpha, got {mono_alphas}"
    n_aa = int((np.asarray(c_aa)[..., 3] > 20).sum())
    n_out = int((np.asarray(c_out)[..., 3] > 20).sum())
    n_thick = int((np.asarray(c_thick)[..., 3] > 20).sum())
    assert n_thick > n_out > n_aa, f"expected THICKOUTLINE ({n_thick}) > OUTLINE ({n_out}) > plain ({n_aa})"

    # 5. non_space_wrap=False preserves a single word intact; non_space_wrap=True breaks mid-word
    lay_nowrap = fe.layout_text("YOURS", friz, 16.0, max_width=24.0, word_wrap=True, non_space_wrap=False)
    lay_break = fe.layout_text("YOURS", friz, 16.0, max_width=24.0, word_wrap=True, non_space_wrap=True)
    assert len(lay_nowrap.lines) == 1, f"non_space_wrap=False must not split single word: {lay_nowrap.lines}"
    assert len(lay_break.lines) >= 2, f"non_space_wrap=True must wrap single wide word: {lay_break.lines}"


def test_hidpi_pixel_ratio_and_hit_testing() -> None:
    """Verify WoW HiDPI pixel_ratio (phys_h/768), Style.Pixel hairline, logical/physical parity, and 4K hit-testing."""
    lua = luagame.ui()
    pr = 2160.0 / 768.0  # 2.8125 at 4K
    ui_scale = 0.71
    eff_phys = ui_scale * pr  # 1.996875 px per logical UI unit
    bridge = UIBridge(lua, screen_w=3840, screen_h=2160, ui_scale=ui_scale, pixel_ratio=pr)
    comp = Compositor(bridge)

    class _Mini4K:
        def __init__(self, lua_rt, ui_bridge):
            self.lua = lua_rt
            self.bridge = ui_bridge
            self.screen_w = 3840
            self.screen_h = 2160
            self.mode = "mouse"

        def tick(self, dt=1.0 / 60.0, steps=1):
            self.bridge.ensure_layout()

        def window_frame(self):
            return None

    lua.execute(r"""
        _UI_CURSOR_X, _UI_CURSOR_Y, _UI_MOUSE_FOCI = 0, 0, {}
        _UI_SHIFT, _UI_CTRL, _UI_ALT, _UI_MOUSE = false, false, false, true
        LUA_ERRORS = {}
        function geterrorhandler() return function(e) LUA_ERRORS[#LUA_ERRORS + 1] = tostring(e) end end
        function GetCursorPosition() return _UI_CURSOR_X, _UI_CURSOR_Y end
        function GetPhysicalScreenSize() return UIParent._pw, UIParent._ph end
        GamepadMode = { FrameControlsManager = { GetFocusedFrame = function() return nil end } }
        CLICKED = 0

        win = CreateFrame("Frame", "HiDPIWin", UIParent)
        win:SetSize(760, 520)
        win:SetPoint("CENTER", UIParent, "CENTER", 0, 0)

        -- 1-physical-pixel hairline via exact Style.Pixel() formula: 768 / phys_h / GetEffectiveScale()
        local pxUnit = 768 / select(2, GetPhysicalScreenSize()) / win:GetEffectiveScale()
        line = win:CreateTexture(nil, "OVERLAY")
        line:SetColorTexture(1, 0.85, 0.2, 1)
        line:SetHeight(pxUnit)
        line:SetPoint("TOPLEFT", win, "TOPLEFT", 10, -20)
        line:SetPoint("TOPRIGHT", win, "TOPRIGHT", -10, -20)

        fs = win:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        fs:SetPoint("TOPLEFT", win, "TOPLEFT", 16, -40)
        fs:SetText("14|TInterface\\MoneyFrame\\UI-SilverIcon:14:14:2:0|t")
        wLua = fs:GetUnboundedStringWidth()

        btn = CreateFrame("Button", "HiDPIBtn", win)
        btn:SetSize(120, 40)
        btn:SetPoint("TOPLEFT", win, "TOPLEFT", 30, -90)
        btn:EnableMouse(true)
        btn:SetScript("OnClick", function() CLICKED = CLICKED + 1 end)
    """)
    g = lua.globals()

    # Logical scale & dimensions
    near(g.UIParent.GetEffectiveScale(g.UIParent), ui_scale, eps=1e-4, label="UIParent.effScale")
    near(g.win.GetEffectiveScale(g.win), ui_scale, eps=1e-4, label="win.effScale")
    wl, wb, ww, wh = g.win.GetRect(g.win)
    near(ww, 760.0, eps=0.05, label="win.logical_w")
    near(wh, 520.0, eps=0.05, label="win.logical_h")

    # Physical solved rect matches 760 * eff_phys
    bridge.ensure_layout()
    win_r = bridge.solved[int(g.MADEAT(g.win))]
    near(win_r.width, 760.0 * eff_phys, eps=0.5, label="win.phys_w")
    near(win_r.height, 520.0 * eff_phys, eps=0.5, label="win.phys_h")

    # FontString logical width matches physical solved width / eff_phys (including scaled inline coin!)
    fs_r = bridge.solved[int(g.MADEAT(g.fs))]
    near(float(g.wLua), fs_r.width / eff_phys, eps=0.15, label="4K FontString logical vs physical width")

    # 1-physical-pixel hairline renders crisp & visible on 4K canvas
    img = comp.render(background=(0, 0, 0, 255))
    assert img.size == (3840, 2160)
    line_r = bridge.solved[int(g.MADEAT(g.line))]
    lx0, ly0, lx1, ly1 = line_r.to_screen_box(2160)
    band = np.asarray(img.crop((int(lx0) + 10, int(ly0) - 2, int(lx1) - 10, int(ly1) + 3)))
    lit_rows = int((band[..., 0].max(axis=1) > 150).sum())
    assert 1 <= lit_rows <= 2, f"expected crisp 1px hairline at 4K, got {lit_rows} lit rows"

    # 4K Hit-testing & GetCursorPosition() / GetEffectiveScale() parity
    inp = InputController(_Mini4K(lua, bridge))
    btn_r = bridge.solved[int(g.MADEAT(g.btn))]
    bx0, by0, bx1, by1 = btn_r.to_screen_box(2160)
    cx, cy = (bx0 + bx1) * 0.5, (by0 + by1) * 0.5
    inp.click(cx, cy)
    assert g.CLICKED == 1, f"4K button click failed: CLICKED={g.CLICKED}"
    cur_x, cur_y = g.GetCursorPosition()
    bl, bb, bw, bh = g.btn.GetRect(g.btn)
    near(cur_x / ui_scale, bl + bw * 0.5, eps=0.5, label="4K GetCursorPosition/scale x")
    near(cur_y / ui_scale, bb + bh * 0.5, eps=0.5, label="4K GetCursorPosition/scale y")


def test_statusbar_intrinsic_fill_spark_and_cross_frame_draw_layers() -> None:
    """Verify StatusBar intrinsic _sbTex fill + anchored spark vertical alignment, cross-frame
    (strata, frameLevel, drawLayer, drawSubLevel) draw order, and non-bleeding BILINEAR UV crops."""
    from PIL import Image
    from ui_render.compositor import _sample_tiled

    lua = luagame.ui()
    bridge = UIBridge(lua, screen_w=640, screen_h=480)
    comp = Compositor(bridge)
    lua.execute(r"""
        -- 1. Horizontal StatusBar with unanchored _sbTex + spark anchored ("CENTER", _sbTex, "RIGHT")
        bar = CreateFrame("StatusBar", "TestBar", UIParent)
        bar:SetSize(200, 20)
        bar:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 40, -40)
        bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
        bar:SetStatusBarColor(0.2, 0.8, 0.3, 1.0)
        bar:SetMinMaxValues(0, 100)
        bar:SetValue(50)

        spark = bar:CreateTexture(nil, "OVERLAY")
        spark:SetColorTexture(1.0, 0.9, 0.2, 1.0)
        spark:SetSize(8, 12)
        spark:SetPoint("CENTER", bar:GetStatusBarTexture(), "RIGHT")

        -- 2. Vertical StatusBar at 25%
        vbar = CreateFrame("StatusBar", "TestVBar", UIParent)
        vbar:SetSize(20, 100)
        vbar:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 280, -40)
        vbar:SetOrientation("VERTICAL")
        vbar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
        vbar:SetMinMaxValues(0, 100)
        vbar:SetValue(25)

        -- 3. Cross-frame drawLayer/subLevel order at identical (strata, frameLevel)
        frameA = CreateFrame("Frame", "LayerFrameA", UIParent)
        frameA:SetFrameStrata("DIALOG")
        frameA:SetFrameLevel(21)
        frameA:SetSize(80, 40)
        frameA:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 40, -120)
        texBorder = frameA:CreateTexture(nil, "BORDER", nil, 0)
        texBorder:SetColorTexture(1, 0, 0, 1)
        texBorder:SetPoint("TOPLEFT", frameA, "TOPLEFT", 0, 0)
        texBorder:SetSize(40, 40)
        texBgHi = frameA:CreateTexture(nil, "BACKGROUND", nil, 5)
        texBgHi:SetColorTexture(0, 1, 0, 1)
        texBgHi:SetPoint("TOPRIGHT", frameA, "TOPRIGHT", 0, 0)
        texBgHi:SetSize(40, 40)

        -- Created AFTER frameA at the SAME (DIALOG, 21), but lower layer BACKGROUND:1 -> must draw BEHIND both!
        frameB = CreateFrame("Frame", "LayerFrameB", UIParent)
        frameB:SetFrameStrata("DIALOG")
        frameB:SetFrameLevel(21)
        frameB:SetSize(80, 40)
        frameB:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 40, -120)
        texBgLo = frameB:CreateTexture(nil, "BACKGROUND", nil, 1)
        texBgLo:SetColorTexture(0, 0, 1, 1)
        texBgLo:SetAllPoints(frameB)
    """)
    g = lua.globals()
    img = comp.render(background=(0, 0, 0, 255))
    arr = np.asarray(img)

    # StatusBar horizontal fill & spark alignment
    bar_r = bridge.solved[int(g.MADEAT(g.bar))]
    tex_r = bridge.solved[int(g.MADEAT(g.bar._sbTex))]
    spk_r = bridge.solved[int(g.MADEAT(g.spark))]
    assert tex_r.visible, "StatusBar _sbTex must be visible when value > min"
    near(tex_r.width, 100.0, eps=0.1, label="StatusBar fill width at 50%")
    near(tex_r.height, 20.0, eps=0.1, label="StatusBar fill height")
    near(spk_r.center_x, bar_r.left + 100.0, eps=0.1, label="Spark center_x at fill tip")
    near(spk_r.center_y, bar_r.center_y, eps=0.1, label="Spark center_y vertically centered on bar")

    # Rendered pixels: left fill green, spark yellow at tip (x=140, y=50), right unfilled black (x=200, y=50)
    assert arr[50, 80, 1] > 180 and arr[50, 80, 0] < 80, f"expected green bar fill, got {arr[50, 80]}"
    assert arr[50, 140, 0] > 220 and arr[50, 140, 1] > 200, f"expected centered yellow spark, got {arr[50, 140]}"
    assert arr[50, 200, :3].max() == 0, f"expected unfilled bar right half to be black, got {arr[50, 200]}"

    # Value == 0 hides fill while keeping spark vertically centered at left edge
    lua.execute("bar:SetValue(0)")
    bridge.ensure_layout()
    tex_r0 = bridge.solved[int(g.MADEAT(g.bar._sbTex))]
    spk_r0 = bridge.solved[int(g.MADEAT(g.spark))]
    assert not tex_r0.visible, "StatusBar _sbTex must be hidden when value == min"
    near(spk_r0.center_y, bar_r.center_y, eps=0.1, label="Spark center_y stays centered at 0%")

    # Vertical StatusBar at 25%
    vbar_r = bridge.solved[int(g.MADEAT(g.vbar))]
    vtex_r = bridge.solved[int(g.MADEAT(g.vbar._sbTex))]
    assert vtex_r.visible
    near(vtex_r.height, 25.0, eps=0.1, label="Vertical StatusBar fill height at 25%")
    near(vtex_r.bottom, vbar_r.bottom, eps=0.1, label="Vertical StatusBar anchored at bottom")

    # Cross-frame drawLayer/subLevel order at (DIALOG, 21)
    assert arr[140, 60, 0] == 255 and arr[140, 60, 2] == 0, f"frameA BORDER:0 must beat frameB BACKGROUND:1, got {arr[140, 60]}"
    assert arr[140, 100, 1] == 255 and arr[140, 100, 2] == 0, f"frameA BACKGROUND:5 must beat frameB BACKGROUND:1, got {arr[140, 100]}"

    # Non-wrapping UV crop clamping + BILINEAR: two stacked 4px bands (alpha=255 and alpha=40) must not bleed or overshoot
    src = np.zeros((8, 16, 4), dtype=np.uint8)
    src[0:4, :, :] = (255, 255, 255, 255)
    src[4:8, :, :] = (255, 255, 255, 40)
    pil_src = Image.fromarray(src, "RGBA")
    band_top = _sample_tiled(pil_src, 16, 2, 0.0, 1.0, 0.0, 0.5)
    band_bot = _sample_tiled(pil_src, 16, 2, 0.0, 1.0, 0.5, 1.0)
    assert int(band_top[..., 3].min()) == 255, f"top UV band bled into bottom band: {band_top[..., 3]}"
    assert int(band_bot[..., 3].max()) == 40, f"bottom UV band bled into top band: {band_bot[..., 3]}"

    # FontString:SetTextScale() scales measured width & height proportionally
    lua.execute(r"""
        ts = UIParent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        ts:SetText("Compendium")
        wFull = ts:GetUnboundedStringWidth()
        ts:SetTextScale(0.75)
        wScaled = ts:GetUnboundedStringWidth()
    """)
    near(float(g.wScaled) / float(g.wFull), 0.75, eps=0.05, label="SetTextScale(0.75) width ratio")

    # GamepadBaseDialogTemplate FrameGlow sits below parent window level so idle tabs stand in front of glow
    lua.execute(r"""
        dlg = CreateFrame("Frame", "TestGlowDlg", UIParent, "GamepadBaseDialogTemplate")
        dlg:SetFrameLevel(20)
        glowLvl = dlg.FrameGlow:GetFrameLevel()
    """)
    assert int(g.glowLvl) == 19, f"expected FrameGlow at parent level - 1 (19), got {g.glowLvl}"


def main() -> int:
    tests = [
        test_feed_a_assets,
        test_anchor_nine_points_and_stretch,
        test_scale_scroll_clip_and_size_cycle_guard,
        test_freetype_markup_and_wrapping,
        test_font_parity_linebox_baseline_fallback_and_flags,
        test_hidpi_pixel_ratio_and_hit_testing,
        test_layout_sanity_auditor,
        test_hittest_occlusion_clip_scroll_hover,
        test_compositor_strata_alpha_add_texcoord_clip,
        test_compositor_shadow_bg_layer_vertexcolor_mask_and_lines,
        test_statusbar_intrinsic_fill_spark_and_cross_frame_draw_layers,
        test_live_workbench_e2e_journeys,
    ]
    for fn in tests:
        fn()
        print(f"PASS: {fn.__name__}")
    print(f"All {len(tests)} offline UI tests passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
