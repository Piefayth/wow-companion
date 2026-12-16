"""Exercise native widget semantics and the production workbench over stdio."""

from __future__ import annotations

import json
import os
import sys
import threading
import traceback
import urllib.request

import numpy as np

_TOOLS = os.path.dirname(os.path.abspath(__file__))
if _TOOLS not in sys.path:
    sys.path.insert(0, _TOOLS)

from functools import cache
from wowsim.native import Session
from wowsim.pack_assets import AssetStore
import ui_workbench as wb  # noqa: E402


def near(a: float, b: float, eps: float = 0.25, label: str = "") -> None:
    assert abs(a - b) <= eps, f"{label}: got {a}, expected {b} (eps={eps})"


def test_feed_a_assets() -> None:
    store = AssetStore()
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


@cache
def renderer():
    return Session()


def canvas(w, h, **display):
    sim = renderer()
    sim.call("display", width=w, height=h, **display)
    sim.script("""
        for _,frame in ipairs({UIParent:GetChildren()}) do frame:Hide() end
        for _,region in ipairs({UIParent:GetRegions()}) do region:Hide() end
        bg=UIParent:CreateTexture(nil,"BACKGROUND")
        bg:SetColorTexture(0,0,0,1)
        bg:SetAllPoints()
    """)
    return sim


def test_anchor_nine_points_and_stretch() -> None:
    sim = canvas(1000, 800)
    sim.script(r"""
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
    assert sim.script("return {box:GetRect()}") == [200, 150, 600, 500]
    assert sim.script("return {stretch:GetRect()}") == [212, 172, 572, 460]
    assert sim.script("return {fill:GetRect()}") == [212, 172, 572, 460]
    assert sim.script("return {hbar:GetRect()}") == [210, 385, 570, 30]
    assert sim.script("return {sib2:GetRect()}") == [305, 600, 60, 40]
    for row, y in zip(("TOP", "", "BOTTOM"), (630, 390, 150)):
        for col, x in zip(("LEFT", "", "RIGHT"), (200, 480, 760)):
            point = row + col or "CENTER"
            assert sim.script(f"return {{kids.{point}:GetRect()}}") == [x, y, 40, 20], point


def test_scale_scroll_clip_and_size_cycle_guard() -> None:
    sim = canvas(1200, 800)
    sim.script(r"""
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
    sim.tick()
    assert sim.script("return row:GetTop()") == 630
    assert sim.script("return sf:GetVerticalScrollRange()") == 640
    assert 1 <= sim.script("return sizeFires") <= 4
    sim.script("sf:SetVerticalScroll(120)")
    sim.tick()
    assert sim.script("return row:GetTop()") == 750
    assert sim.call("region", name="row")["clip_rect"] == [110, 420, 490, 680]
    assert sim.script("return scaledChild:GetEffectiveScale()") == 0.25
    assert sim.script("osc:SetScript('OnSizeChanged',nil) return sizeFires") <= 8


def test_markup_and_wrapping() -> None:
    sim = canvas(1000, 800)
    sim.script(r"""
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
    sim.script("""
        assert(wNarrow < wWide * .5)
        assert(math.abs(wColor-wPlain)<.05)
        assert(math.abs(wCoin-wDigit-16)<.5, wCoin-wDigit)
        assert(nFull>=3 and nCap==2 and hCap<hFull)
        assert(wBig>wPlain*1.4)
    """)


def test_layout_sanity_auditor() -> None:
    sim = canvas(800, 600)
    sim.script(r"""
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
    res_clean = sim.audit_layout()
    assert res_clean["overlap_count"] == 0, f"expected 0 overlaps, got {res_clean}"
    assert res_clean["overflow_count"] == 0, f"expected 0 overflows, got {res_clean}"

    # Move b right on top of a -> auditor MUST catch the overlap
    sim.script('b:ClearAllPoints() b:SetPoint("TOPLEFT", panel, "TOPLEFT", 15, -12)')
    res_bad = sim.audit_layout()
    assert res_bad["overlap_count"] == 1, f"expected 1 overlap, got {res_bad}"


def test_hittest_occlusion_clip_scroll_hover() -> None:
    sim = canvas(800, 600)
    sim.script(r"""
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

    # Click inside HighBtn (150, 150) -> HighBtn occludes LowBtn, GhostOverlay passes through
    sim.call("mouse", action="click", x=150, y=150)
    log = sim.script("return LOG")
    assert "enter:high" in log and "click:high" in log and "click:low" not in log, f"occlusion failed: {log}"

    # Move onto LowBtn outside HighBtn (110, 110) -> paired OnLeave(high) + OnEnter(low)
    sim.call("mouse", action="click", x=110, y=110)
    log = sim.script("return LOG")
    assert "leave:high" in log and "enter:low" in log and "click:low" in log, f"paired hover failed: {log}"

    # HitRectInsets: (305, 105) is inside frame but outside inset -> miss; (350, 150) -> hit!
    assert sim.call("hit", x=305, y=105) is None, "HitRectInsets edge should NOT hit"
    sim.call("mouse", action="click", x=350, y=150)
    log = sim.script("return LOG")
    assert "click:inset" in log, f"HitRectInsets interior failed: {log}"

    # ScrollFrame clip: scRow is at screen y=230..260 (outside sf y=100..200) -> MUST NOT hit!
    assert sim.call("hit", x=550, y=240) is None, "Clipped ScrollFrame child outside viewport should NOT hit"
    # Scroll down 100px -> scRow shifts up to screen y=130..160 (inside sf y=100..200) -> MUST hit!
    sim.script("sf:SetVerticalScroll(100)")
    sim.call("mouse", action="click", x=550, y=145)
    log = sim.script("return LOG")
    assert "click:scRow" in log, f"Scrolled-into-view row failed to hit: {log}"


def test_compositor_strata_alpha_add_texcoord_clip() -> None:
    sim = canvas(240, 160)
    sim.script(r"""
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
    img = sim.screenshot()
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
    sim = canvas(240, 160)
    sim.script(r"""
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
    img = sim.screenshot()
    px = img.load()

    # BORDER blue wins over ButtonFrameTemplate Bg red
    assert px[25, 25][:3] == (0, 0, 255), f"BORDER should draw over Bg, got {px[25, 25]}"
    # ColorTexture * VertexColor = (128, 64, 64)
    r, g, b = px[75, 25][:3]
    assert 122 <= r <= 134 and 58 <= g <= 70 and 58 <= b <= 70, f"ColorTexture*VertexColor mismatch: {(r, g, b)}"
    # Circular MaskTexture: center (120, 30) is bright green, corner (101, 11) is masked black!
    assert px[120, 30][1] > 200 and px[101, 11][1] < 20, (
        f"MaskTexture failed: center={px[120, 30]}, corner={px[101, 11]}"
    )
    # Diagonal line spans multiple Y rows (near top-right (175, 15) and bottom-left (155, 35))
    line_crop = np.asarray(img.crop((150, 10, 180, 40)))
    lit_ys = np.where(line_crop[..., 0].max(axis=1) > 150)[0]
    assert len(lit_ys) >= 15, f"3-arg CreateLine did not draw diagonally: lit_ys={lit_ys}"
    # Unhovered/unpushed button shows neither red highlight nor green pushed
    assert px[25, 85][:3] == (0, 0, 0), f"unhovered/unpushed button leaked state texture: {px[25, 85]}"

    sim = canvas(140, 50)
    sim.script(r"""
        label=UIParent:CreateFontString()
        label:SetFont("Fonts\\FRIZQT__.TTF",20,"")
        label:SetTextColor(1,1,1)
        label:SetPoint("TOPLEFT",11,-11)
        label:SetText("Home")
        label:SetShadowColor(0,0,0,0)
        label:SetAlpha(.9)
    """)
    shadow = np.asarray(sim.screenshot())[..., 0].astype(int)
    sim.script("""
        label:SetPoint("TOPLEFT",10,-10)
        label:SetAlpha(1)
        label:SetShadowOffset(1,-1)
        label:SetShadowColor(1,1,1,.9)
    """)
    combined = np.asarray(sim.screenshot())[..., 0]
    assert shadow.max() > 150 and (shadow - combined).max() <= 3


def test_live_workbench_e2e_journeys() -> None:
    """Run each workbench journey even when another fails."""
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
    report = {}

    def current_zone():
        post("/api/mode", {"mode": "controller"})
        st = post("/api/goto", {"screen": "compendium:home"})
        png_home, _ = get("/api/frame?crop=1")
        draw_times.append(st["render_ms"])

        post("/api/pad", {"button": "DOWN", "action": "press"})
        st_zone = post("/api/pad", {"button": "CROSS", "action": "press"})
        png_zone, _ = get("/api/frame?crop=1")
        assert st_zone["live"]["comp_top"] == "list:zone:1454", f"expected list:zone:1454, got {st_zone['live']}"
        assert png_zone != png_home, "Journey 1: drill-in must change rendered pixels"

        st_back = post("/api/pad", {"button": "CIRCLE", "action": "press"})
        assert st_back["live"]["comp_top"] == "home", f"expected home on Circle back, got {st_back['live']}"

    def compendium_search():
        post("/api/mode", {"mode": "mouse"})
        post("/api/goto", {"screen": "compendium:home"})
        png_mhome, _ = get("/api/frame?crop=1")
        post("/api/mouse", {"action": "click", "x": 488, "y": 201})
        post("/api/key", {"text": "Rugged"})
        post("/api/tick", {"seconds": 0.3})
        st_typed = json.loads(get("/api/state")[0].decode("utf-8"))
        png_search, _ = get("/api/frame?crop=1")
        with open(os.path.join(proof_dir, "journey1_compendium_search.png"), "wb") as fh:
            fh.write(png_search)
        assert st_typed["live"]["editbox_text"] == "Rugged" or st_typed["live"]["comp_query"].lower() == "rugged", (
            f"Search typing failed: {st_typed['live']}"
        )
        assert png_search != png_mhome, "Journey 1: typing in Search must change pixels"
        post("/api/key", {"key": "Escape"})

    def item_hover_wheel():
        post("/api/mode", {"mode": "mouse"})
        st_item = post("/api/goto", {"screen": "compendium:item"})
        png_item_0, _ = get("/api/frame?crop=1")
        post("/api/mouse", {"action": "move", "x": 436, "y": 449})
        post("/api/mouse", {"action": "wheel", "x": 436, "y": 449, "delta": -1})
        png_item_1, _ = get("/api/frame?crop=1")
        draw_times.append(st_item["render_ms"])
        with open(os.path.join(proof_dir, "journey1_item_hover.png"), "wb") as fh:
            fh.write(png_item_1)
        assert png_item_1 != png_item_0, "Journey 1: mouse hover/wheel on item page must change pixels"

    def counter_sell_tap_vs_hold_and_buy():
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

    def counter_mail_and_auctions():
        for page, rows in (("inbox", 4), ("send", 7), ("bids", 1), ("posts", 2)):
            state = post("/api/goto", {"screen": "counter:" + page})
            live = state["live"]
            assert live["counter_id"] == ("yours" if page == "posts" else page), live
            assert live["counter_rows"] == rows, live
            assert state["missing_assets"] == 0

    def chat_settings_and_recipe():
        post("/api/goto", {"screen": "chat"})
        meters = app.sessions[0].script("""
            local f = WC.WindowStore.Built()
            local m = f.usageMeters
            return {f.modelBadge:IsVisible(), m.context, m.five, m.week}
        """)
        assert meters == [True, 79, 64, 82], meters
        for screen in ("settings", "compendium:recipe"):
            state = post("/api/goto", {"screen": screen})
            assert not state["lua_errors"], state["lua_errors"]
            assert state["missing_assets"] == 0

    def panel_focus_menu_combat_resize():
        post("/api/mode", {"mode": "controller"})
        post("/api/goto", {"screen": "panel"})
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

    def inspector_hot_reload_snapshot_compare():
        post("/api/goto", {"screen": "compendium:home"})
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
        assert rl["reloaded"] == ["addon/WowCompanion/Chart.lua"], f"unexpected reload files: {rl['reloaded']}"
        assert rl["hot_reload_instructions"] > 0, "hot-reload instruction counter did not advance"
        report["hot_reload_instructions"] = int(rl["hot_reload_instructions"])

        st_once = json.loads(get("/api/state")[0].decode("utf-8"))
        st_twice = json.loads(get("/api/state")[0].decode("utf-8"))
        assert st_once["render_calls"] <= st_once["frame_seq"], (
            f"redundant renders: {st_once['render_calls']} > frame_seq {st_once['frame_seq']}"
        )
        assert st_twice["render_calls"] == st_once["render_calls"], (
            f"cached /api/state triggered a redundant render: {st_once['render_calls']} -> {st_twice['render_calls']}"
        )

        from pathlib import Path
        import work_budget

        def _measure_reload(root: Path):
            s = Session(root / "addon")
            try:
                s.call("boot", rich=True)
                s.call("goto", screen="compendium:home")
                s.script("debug.counter()")
                b0 = int(s.script("return debug.instructions()"))
                chart = (root / "addon" / "WowCompanion" / "Chart.lua").resolve()
                s.script(chart.read_text(encoding="utf-8-sig"), name="@" + str(chart))
                s.tick(0.05, 2)
                return {"chart_reload_instructions": int(s.script("return debug.instructions()")) - b0}
            finally:
                s.close()

        work_budget.compare_to_base(
            "offline_ui_reload",
            ["addon"],
            _measure_reload,
            key_files=[Path(__file__), Path(work_budget.TOOLS) / "ui_workbench.py"],
        )

        snap = post("/api/snapshot", {"name": "e2e_verify"})
        assert os.path.isfile(snap["saved"]) and snap["saved"].lower().startswith(r"s:\wc-think\offline-ui-goal")

        diff_pct = 0.0
        if has_compare:
            png_cmp, _ = get("/api/frame?which=compare")
            png_diff, _ = get("/api/frame?which=diff")
            assert len(png_cmp) > 1000 and len(png_diff) > 1000
            st_cmp = json.loads(get("/api/state")[0].decode("utf-8"))
            diff_pct = st_cmp["diff_pct"]
        report.update(hot_reload_ms=rl["hot_reload_ms"], compare_diff_pct=diff_pct)

    try:
        html, _ = get("/")
        assert b"WoW Companion Offline UI Workbench" in html
        journeys, failures = [], []
        for journey in (
            current_zone,
            compendium_search,
            item_hover_wheel,
            counter_sell_tap_vs_hold_and_buy,
            counter_mail_and_auctions,
            chat_settings_and_recipe,
            panel_focus_menu_combat_resize,
            inspector_hot_reload_snapshot_compare,
        ):
            try:
                journey()
                journeys.append({"name": journey.__name__, "status": "pass"})
            except Exception:
                failures.append(f"{journey.__name__}\n{traceback.format_exc()}")
        if failures:
            raise AssertionError("\n".join(failures))
        st_end = json.loads(get("/api/state")[0].decode("utf-8"))
        assert st_end["lua_error_count"] == 0, f"E2E lua errors: {st_end['lua_errors']}"
        assert st_end["missing_assets"] == 0, f"E2E missing assets: {st_end['missing_assets']}"
        median_draw = round(sorted(draw_times)[len(draw_times) // 2], 1)

        report.update(
            {
                "status": "pass",
                "journeys_passed": len(journeys),
                "journeys_total": len(journeys),
                "journeys": journeys,
                "draw_ms": median_draw,
                "max_draw_ms": round(max(draw_times), 1),
                "compare_enabled": has_compare,
                "lua_errors": st_end["lua_error_count"],
                "missing_assets": st_end["missing_assets"],
            }
        )
        report_path = r"S:\wc-think\offline-ui-goal\proof\workbench_report.json"
        with open(report_path, "w", encoding="utf-8") as fh:
            json.dump(report, fh, indent=2)
    finally:
        app.stop()
        srv.shutdown()
        srv.server_close()


def test_font_parity_linebox_baseline_fallback_and_flags() -> None:
    sim = canvas(220, 60)
    sim.script(r"""
        function label(text,x,y,pt,flags)
            local fs=UIParent:CreateFontString()
            fs:SetFont("Fonts\\FRIZQT__.TTF",pt,flags or "")
            fs:SetPoint("TOPLEFT",x,-y)
            fs:SetTextColor(1,1,1)
            fs:SetShadowColor(0,0,0,0)
            fs:SetText(text)
            return fs
        end
        for _,h in ipairs({12,13,16,20,32}) do
            local fs=label("Rugged Leather",0,0,h)
            assert(fs:GetStringHeight()==h)
            fs:SetText("|TInterface\\MoneyFrame\\UI-SilverIcon:14:14:2:0|t")
            assert(math.abs(fs:GetUnboundedStringWidth()-16*h/12)<.05)
            fs:Hide()
        end
        label("HHHH",10,10,20)
        label("HHHH",110,10+7*.80,13)
        symbols=label("─ ✓ ▸",10,35,16)
    """)
    info = sim.call("region", name="symbols")
    assert len(info["faces"]) >= 2
    near(info["baseline"] / 16, 0.8, 0.01)
    ink = np.asarray(sim.screenshot())[..., 0]

    def bottom(x):
        return np.where(ink[:34, x : x + 90].max(axis=1) > 40)[0].max()

    assert abs(bottom(10) - bottom(110)) <= 1
    assert ink[35:].max() > 0
    sim = canvas(140, 50)
    sim.script("""
        fs=label("YOURS",10,10,16)
        fs:SetWidth(24)
        fs:SetWordWrap(true)
        fs:SetNonSpaceWrap(false)
        assert(fs:GetNumLines()==1)
        fs:SetNonSpaceWrap(true)
        assert(fs:GetNumLines()>=2)
        fs:Hide()
    """)

    def samples(flag):
        sim.script('if ink then ink:Hide() end ink=label("Orgrimmar",10,10,16,...)', args=flag)
        return np.asarray(sim.screenshot())[..., 0]

    assert set(np.unique(samples("MONOCHROME"))) == {0, 255}
    assert len(np.unique(samples(""))) > 4
    sim.script("bg:SetColorTexture(.5,.5,.5,1)")

    def count(flag):
        pixels = samples(flag)
        return (np.abs(pixels.astype(int) - pixels[0, 0]) > 10).sum()

    assert count("THICKOUTLINE") > count("OUTLINE") > count("")


def test_hidpi_pixel_ratio_and_hit_testing() -> None:
    pr = 2160.0 / 768.0  # 2.8125 at 4K
    ui_scale = 0.71
    eff_phys = ui_scale * pr  # 1.996875 px per logical UI unit
    sim = canvas(3840, 2160, scale=ui_scale, hidpi=True)
    sim.script(r"""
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
    near(sim.script("return UIParent:GetEffectiveScale()"), ui_scale, 1e-4)
    near(sim.script("return win:GetEffectiveScale()"), ui_scale, 1e-4)
    _, _, w, h = sim.script("return {win:GetRect()}")
    near(w, 760, 0.05)
    near(h, 520, 0.05)
    _, _, w, h = sim.call("region", name="win")["wow_rect"]
    near(w, 760 * eff_phys, 0.5)
    near(h, 520 * eff_phys, 0.5)
    near(sim.script("return wLua"), sim.call("region", name="fs")["wow_rect"][2] / eff_phys, 0.15)
    img = sim.screenshot()
    assert img.size == (3840, 2160)
    lx0, ly0, lx1, ly1 = sim.call("region", name="line")["screen_box"]
    band = np.asarray(img.crop((int(lx0) + 10, int(ly0) - 2, int(lx1) - 10, int(ly1) + 3)))
    lit_rows = int((band[..., 0].max(axis=1) > 150).sum())
    assert 1 <= lit_rows <= 2, f"expected crisp 1px hairline at 4K, got {lit_rows} lit rows"
    x, y, r, b = sim.call("region", name="btn")["screen_box"]
    sim.call("mouse", action="click", x=(x + r) / 2, y=(y + b) / 2)
    assert sim.script("return CLICKED") == 1
    cur_x, cur_y = sim.script("return {GetCursorPosition()}")
    bl, bb, bw, bh = sim.script("return {btn:GetRect()}")
    near(cur_x / ui_scale, bl + bw * 0.5, eps=0.5, label="4K GetCursorPosition/scale x")
    near(cur_y / ui_scale, bb + bh * 0.5, eps=0.5, label="4K GetCursorPosition/scale y")


def test_statusbar_intrinsic_fill_spark_and_cross_frame_draw_layers() -> None:
    sim = canvas(640, 480)
    sim.script(r"""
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
    arr = np.asarray(sim.screenshot())
    sim.script("""
        local tex=bar:GetStatusBarTexture()
        assert(tex:IsVisible() and tex:GetWidth()==100 and tex:GetHeight()==20)
        local x,y=spark:GetCenter()
        assert(x==bar:GetLeft()+100 and y==select(2,bar:GetCenter()))
        bar:SetValue(0)
        emptyFill=tex
        assert(select(2,spark:GetCenter())==y)
        tex=vbar:GetStatusBarTexture()
        assert(tex:IsVisible() and tex:GetHeight()==25 and tex:GetBottom()==vbar:GetBottom())
    """)
    assert not sim.call("region", name="emptyFill")["visible"]
    # Rendered pixels: left fill green, spark yellow at tip (x=140, y=50), right unfilled black (x=200, y=50)
    assert arr[50, 80, 1] > 180 and arr[50, 80, 0] < 80, f"expected green bar fill, got {arr[50, 80]}"
    assert arr[50, 140, 0] > 220 and arr[50, 140, 1] > 200, f"expected centered yellow spark, got {arr[50, 140]}"
    assert arr[50, 200, :3].max() == 0, f"expected unfilled bar right half to be black, got {arr[50, 200]}"

    # Cross-frame drawLayer/subLevel order at (DIALOG, 21)
    assert arr[140, 60, 0] == 255 and arr[140, 60, 2] == 0, (
        f"frameA BORDER:0 must beat frameB BACKGROUND:1, got {arr[140, 60]}"
    )
    assert arr[140, 100, 1] == 255 and arr[140, 100, 2] == 0, (
        f"frameA BACKGROUND:5 must beat frameB BACKGROUND:1, got {arr[140, 100]}"
    )
    # FontString:SetTextScale() scales measured width & height proportionally
    sim.script(r"""
        ts = UIParent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        ts:SetText("Compendium")
        wFull = ts:GetUnboundedStringWidth()
        ts:SetTextScale(0.75)
        wScaled = ts:GetUnboundedStringWidth()
    """)
    near(sim.script("return wScaled/wFull"), 0.75, eps=0.05, label="SetTextScale(0.75) width ratio")

    # GamepadBaseDialogTemplate FrameGlow sits below parent window level so idle tabs stand in front of glow
    sim.script(r"""
        dlg = CreateFrame("Frame", "TestGlowDlg", UIParent, "GamepadBaseDialogTemplate")
        dlg:SetFrameLevel(20)
        glowLvl = dlg.FrameGlow:GetFrameLevel()
    """)
    assert sim.script("return glowLvl") == 19


def main() -> int:
    tests = [
        test_feed_a_assets,
        test_anchor_nine_points_and_stretch,
        test_scale_scroll_clip_and_size_cycle_guard,
        test_markup_and_wrapping,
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
