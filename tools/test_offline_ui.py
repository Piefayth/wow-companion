"""Comprehensive unit, math, and parity tests for the offline 1:1 WoW Lua UI renderer.

Covers:
- Feed A: CASC asset/font/atlas resolution & zero missing Companion assets
- Feed B: Topological WoW anchor solver (all 9 points, 2-point stretch, SetAllPoints,
          sibling chains, ScrollFrame offsets, nested clip rects, SetScale/GetEffectiveScale,
          OnSizeChanged cycle guard) & FreeType FontString markup/wrapping/metrics
- (Extended in Milestones 3-5 with Compositor, Hit-Testing, and Live Workbench E2E checks)
"""
from __future__ import annotations

import os
import sys

_TOOLS = os.path.dirname(os.path.abspath(__file__))
if _TOOLS not in sys.path:
    sys.path.insert(0, _TOOLS)

import luagame  # noqa: E402
from ui_render.assets import get_store  # noqa: E402
from ui_render.bridge import UIBridge  # noqa: E402
from ui_render.layout import audit_layout  # noqa: E402
from ui_render.text import FontEngine  # noqa: E402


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


def main() -> int:
    tests = [
        test_feed_a_assets,
        test_anchor_nine_points_and_stretch,
        test_scale_scroll_clip_and_size_cycle_guard,
        test_freetype_markup_and_wrapping,
        test_layout_sanity_auditor,
    ]
    for fn in tests:
        fn()
        print(f"PASS: {fn.__name__}")
    print(f"All {len(tests)} offline UI tests passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
