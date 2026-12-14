"""Opt-in Python <-> Lua UI engine bridge connecting luagame_ui.lua to AssetStore, FontEngine & LayoutSolver.

When installed on a luagame.ui() runtime via UIBridge(lua, ...):
- Layout queries (GetWidth, GetHeight, GetRect, GetLeft/Right/Top/Bottom/Center, GetEffectiveScale)
  return exact topologically solved WoW coordinates and fire OnSizeChanged with a bounded cycle guard.
- FontString queries (GetUnboundedStringWidth, GetStringWidth, GetStringHeight, GetWrappedWidth,
  GetNumLines, GetFont) use real FreeType metrics on extracted WoW .ttf fonts with full WoW escape parsing.
- C_Texture.GetAtlasInfo returns real UiTextureAtlasMember metadata from CASC.
- InputIconTextureSetUtility returns real PlayStation (Shapes) / Xbox (Letters) gamepad glyph atlases.
"""
from __future__ import annotations

import json
from typing import Any, Dict, List, Optional, Tuple

from ui_render.assets import AssetStore, FontSpec, get_store
from ui_render.layout import Anchor, LayoutNode, LayoutSolver, SolvedRect, audit_layout, normalize_anchor_args
from ui_render.text import FontEngine, TextLayout

_BRIDGE_LUA = r"""
-- Opt-in UI_ENGINE method upgrades installed onto REGION_METHODS only when UIBridge attaches.
-- Uses fast pure-Lua memoized recursive WoW anchor resolution for O(depth) Lua GetRect/GetWidth/GetHeight
-- queries (microseconds, zero full-tree Python roundtrips), while UIBridge syncs full layout + clip rects
-- for rendering, hit-testing, and auditing.
do
	local m = REGION_METHODS
	UI_GEN = 1
	local function dirty()
		UI_DIRTY = true
		UI_GEN = UI_GEN + 1
	end
	local function wrapDirty(name)
		local orig = m[name]
		if not orig then return end
		m[name] = function(s, ...)
			UI_DIRTY = true
			UI_GEN = UI_GEN + 1
			return orig(s, ...)
		end
	end

	local PFRAC_X = { TOPLEFT = 0, TOP = 0.5, TOPRIGHT = 1, LEFT = 0, CENTER = 0.5, RIGHT = 1, BOTTOMLEFT = 0, BOTTOM = 0.5, BOTTOMRIGHT = 1 }
	local PFRAC_Y = { TOPLEFT = 1, TOP = 1, TOPRIGHT = 1, LEFT = 0.5, CENTER = 0.5, RIGHT = 0.5, BOTTOMLEFT = 0, BOTTOM = 0, BOTTOMRIGHT = 0 }

	local function solveAxis(lo, hi, mid, fallback, defStart)
		if lo and hi then
			if hi < lo then hi = lo end
			return lo, hi
		end
		if lo and mid then
			local half = math.max(0, mid - lo)
			return lo, lo + 2 * half
		end
		if hi and mid then
			local half = math.max(0, hi - mid)
			return hi - 2 * half, hi
		end
		local sz = math.max(0, fallback or 0)
		if lo then return lo, lo + sz end
		if hi then return hi - sz, hi end
		if mid then return mid - sz * 0.5, mid + sz * 0.5 end
		return defStart, defStart + sz
	end

	local function solveFrame(s)
		if not s then return 0, 0, 1280, 800, 1 end
		if s._gen == UI_GEN and s._rl ~= nil then
			return s._rl, s._rb, s._rr, s._rt, s._ss
		end
		if s == UIParent then
			local pr = s._pr or 1
			local w, h = s._pw or s._ew or s.w or 1280, s._ph or s._eh or s.h or 800
			local sc = (s.scale or 1) * pr
			if sc <= 1e-6 then sc = 1 end
			s._rl, s._rb, s._rr, s._rt, s._ss, s._gen = 0, 0, w, h, sc, UI_GEN
			s._sl, s._sb, s._sw, s._sh = 0, 0, w / sc, h / sc
			s.w, s.h = s._sw, s._sh
			return 0, 0, w, h, sc
		end
		if s._visiting == UI_GEN then
			return s._rl or 0, s._rb or 0, s._rr or 0, s._rt or 0, s._ss or 1
		end
		s._visiting = UI_GEN

		local p = s.parent
		local pl, pb, pr, pt, psc = solveFrame(p or UIParent)
		local sc = p and (psc * (s.scale or 1)) or (s.scale or 1)
		if sc <= 1e-6 then sc = 1 end

		-- ScrollChild special placement
		if p and p.kind == "ScrollFrame" and p.child == s then
			local sw = (s._ew and s._ew > 0) and (s._ew * sc) or (pr - pl)
			local sh = (s._eh and s._eh > 0) and (s._eh * sc) or (pt - pb)
			local l = pl - (p.hs or 0) * psc
			local t = pt + (p.vs or 0) * psc
			local r, b = l + sw, t - sh
			s._rl, s._rb, s._rr, s._rt, s._ss, s._gen = l, b, r, t, sc, UI_GEN
			s._sl, s._sb, s._sw, s._sh = l / sc, b / sc, (r - l) / sc, (t - b) / sc
			s.left, s.top, s.w, s.h = s._sl, s._sb + s._sh, s._sw, s._sh
			s._visiting = nil
			return l, b, r, t, sc
		end

		-- StatusBar intrinsic fill texture placement (spans [0, frac] along bar orientation)
		if p and p.kind == "StatusBar" and p._sbTex == s then
			local lo = tonumber(p.minVal) or 0
			local hi = p.maxVal ~= nil and tonumber(p.maxVal) or 1
			local val = tonumber(p._sbVal) or tonumber(p.value) or 0
			local frac = (hi <= lo) and 0 or math.max(0, math.min(1, (val - lo) / (hi - lo)))
			local l, b, r, t = pl, pb, pr, pt
			if tostring(p.orientation or "HORIZONTAL"):upper() == "VERTICAL" then
				t = pb + (pt - pb) * frac
			else
				r = pl + (pr - pl) * frac
			end
			s._rl, s._rb, s._rr, s._rt, s._ss, s._gen = l, b, r, t, sc, UI_GEN
			s._sl, s._sb, s._sw, s._sh = l / sc, b / sc, (r - l) / sc, (t - b) / sc
			s.left, s.top, s.w, s.h = s._sl, s._sb + s._sh, s._sw, s._sh
			s._visiting = nil
			return l, b, r, t, sc
		end

		local ap = s.allPoints
		local hl, hr, hm, vb, vt, vm
		local hasExpH, hasExpV = false, false

		if ap then
			local tgt = (ap == true) and (p or UIParent) or ap
			local tl, tb, tr, tt = solveFrame(tgt)
			hl, hr, vb, vt = tl, tr, tb, tt
			hasExpH, hasExpV = true, true
		else
			local pts = s.points
			local pn = pts and #pts or 0
			for k = 1, pn do
				local ptName = tostring(pts[k][1] or "CENTER"):upper()
				if ptName:find("LEFT") or ptName:find("RIGHT") then hasExpH = true end
				if ptName:find("TOP") or ptName:find("BOTTOM") then hasExpV = true end
			end
			for k = 1, pn do
				local a = pts[k]
				local ptName = tostring(a[1] or "CENTER"):upper()
				local a2, a3, a4, a5 = a[2], a[3], a[4], a[5]
				local rel, relPt, ox, oy = p or UIParent, ptName, 0, 0
				if type(a2) == "number" then
					ox, oy = a2, a3 or 0
				elseif type(a2) == "table" then
					rel = a2
					if type(a3) == "number" then ox, oy = a3, a4 or 0
					elseif type(a3) == "string" then relPt, ox, oy = a3:upper(), a4 or 0, a5 or 0 end
				elseif type(a2) == "string" then
					rel = _G[a2] or p or UIParent
					if type(a3) == "number" then ox, oy = a3, a4 or 0
					elseif type(a3) == "string" then relPt, ox, oy = a3:upper(), a4 or 0, a5 or 0 end
				end
				local rl, rb, rr, rt = solveFrame(rel)
				local fx, fy = PFRAC_X[relPt] or 0.5, PFRAC_Y[relPt] or 0.5
				local ax = rl + (rr - rl) * fx + (ox or 0) * sc
				local ay = rb + (rt - rb) * fy + (oy or 0) * sc
				if ptName:find("LEFT") then hl = ax
				elseif ptName:find("RIGHT") then hr = ax
				elseif not hasExpH then hm = ax end
				if ptName:find("TOP") then vt = ay
				elseif ptName:find("BOTTOM") then vb = ay
				elseif not hasExpV then vm = ay end
			end
		end

		local fw = (s._ew and s._ew > 0) and (s._ew * sc) or 0
		if fw == 0 and s.kind == "FontString" and s.text and s.text ~= "" then
			fw = UI_ENGINE.unbounded_width(s, s.text) * sc
		end
		local l, r = solveAxis(hl, hr, hm, fw, pl)
		local fh = (s._eh and s._eh > 0) and (s._eh * sc) or 0
		if fh == 0 and s.kind == "FontString" then
			s._rl, s._rr, s._sw = l, r, (r - l) / sc
			fh = UI_ENGINE.string_height(s) * sc
		end
		local b, t = solveAxis(vb, vt, vm, fh, pb)

		s._rl, s._rb, s._rr, s._rt, s._ss, s._gen = l, b, r, t, sc, UI_GEN
		s._sl, s._sb, s._sw, s._sh = l / sc, b / sc, (r - l) / sc, (t - b) / sc
		s.left, s.top, s.w, s.h = s._sl, s._sb + s._sh, s._sw, s._sh
		s._visiting = nil
		return l, b, r, t, sc
	end
	_UI_SOLVE_FRAME = solveFrame

	-- Wrap rect/geometry getters with instant O(depth) pure-Lua memoized solver!
	function m.GetRect(s)
		solveFrame(s)
		return s._sl, s._sb, s._sw, s._sh
	end
	function m.GetWidth(s)
		if s ~= UIParent and s._ew and (not s.allPoints) and #(s.points or {}) < 2 then return s._ew end
		solveFrame(s)
		return s._sw
	end
	function m.GetHeight(s)
		if s ~= UIParent and s._eh and (not s.allPoints) and #(s.points or {}) < 2 then return s._eh end
		solveFrame(s)
		return s._sh
	end
	function m.GetLeft(s) solveFrame(s) return s._sl end
	function m.GetBottom(s) solveFrame(s) return s._sb end
	function m.GetRight(s) solveFrame(s) return s._sl + s._sw end
	function m.GetTop(s) solveFrame(s) return s._sb + s._sh end
	function m.GetCenter(s) solveFrame(s) return s._sl + s._sw * 0.5, s._sb + s._sh * 0.5 end
	function m.GetEffectiveScale(s)
		solveFrame(s)
		local pr = (UIParent and UIParent._pr) or 1
		return (s._ss or 1) / pr
	end

	-- Exact WoW FrameStrata inheritance: children inherit parent's strata unless SetFrameStrata was called
	function m.SetFrameStrata(s, st) s._strata, s.strata = st, st end
	function m.GetFrameStrata(s)
		if s._strata then return s._strata end
		local p = s.parent
		while type(p) == "table" do
			if p._strata then return p._strata end
			p = p.parent
		end
		return s.strata or "MEDIUM"
	end

	-- Exact WoW FrameLevel inheritance: dynamic parent + offset (zero stale propagation!)
	function m.SetFixedFrameLevel(s, v)
		s._fixedLevel = not not v
		if s._fixedLevel then s._fixedVal = s:GetFrameLevel() end
	end
	function m.HasFixedFrameLevel(s) return s._fixedLevel == true end
	function m.GetFrameLevel(s)
		if s._fixedLevel and s._fixedVal then return s._fixedVal end
		if type(s.parent) == "table" and s.parent.GetFrameLevel then
			local pl = s.parent:GetFrameLevel()
			if s._levelOffset ~= nil then return math.max(0, pl + s._levelOffset) end
			return pl + 1
		end
		return s.level or 1
	end
	function m.SetFrameLevel(s, lvl)
		lvl = math.max(0, math.floor(tonumber(lvl) or 1))
		s.level = lvl
		if s._fixedLevel then
			s._fixedVal = lvl
		else
			local p = s:GetParent()
			if p then s._levelOffset = lvl - p:GetFrameLevel() end
		end
	end

	-- Explicit size tracking distinct from default w=400,h=300
	local origSW, origSH, origSS = m.SetWidth, m.SetHeight, m.SetSize
	function m.SetWidth(s, w) origSW(s, w) s._ew = w dirty() end
	function m.SetHeight(s, h) origSH(s, h) s._eh = h dirty() end
	function m.SetSize(s, w, h) origSS(s, w, h) s._ew, s._eh = w, h dirty() end

	-- WoW SetPoint semantics: replace any existing anchor with the same point name
	local origSP = m.SetPoint
	function m.SetPoint(s, ...)
		local a1 = ...
		s.allPoints = nil
		if s.points then
			for i = #s.points, 1, -1 do
				if s.points[i][1] == a1 then table.remove(s.points, i) end
			end
		end
		origSP(s, ...)
		dirty()
	end
	local origSAP = m.SetAllPoints
	function m.SetAllPoints(s, to)
		origSAP(s, to)
		dirty()
	end

	for _, name in ipairs({ "ClearAllPoints", "SetScale", "SetParent", "SetShown", "SetScrollChild",
		"SetVerticalScroll", "SetClipsChildren", "SetText", "SetWordWrap", "SetMaxLines", "SetTexture" }) do
		wrapDirty(name)
	end

	-- Horizontal scroll & scroll range
	function m.GetHorizontalScroll(s) return s.hs or 0 end
	function m.SetHorizontalScroll(s, v)
		if s.hs ~= v then s.hs = v dirty() TRIGGER(s, "OnHorizontalScroll", v) end
	end
	function m.GetVerticalScrollRange(s)
		if s.range ~= nil then return s.range end
		if s.child then
			local _, _, _, vh = s:GetRect()
			local _, _, _, ch = s.child:GetRect()
			return math.max(0, ch - vh)
		end
		return 0
	end
	function m.UpdateScrollChildRect() dirty() end

	-- FreeType FontString & Font metrics
	function m.GetUnboundedStringWidth(s)
		if s.kind ~= "FontString" then return 50 end
		return UI_ENGINE.unbounded_width(s, s.text)
	end
	function m.GetUnboundedStringWidthForText(s, text)
		if s.kind ~= "FontString" then return 50 end
		return UI_ENGINE.unbounded_width(s, text)
	end
	function m.GetStringWidth(s)
		if s.kind ~= "FontString" then return 50 end
		return UI_ENGINE.string_width(s)
	end
	function m.GetWrappedWidth(s)
		if s.kind ~= "FontString" then return 50 end
		return UI_ENGINE.wrapped_width(s)
	end
	function m.GetStringHeight(s)
		if s.kind ~= "FontString" then return 12 end
		return UI_ENGINE.string_height(s)
	end
	function m.GetNumLines(s)
		if s.kind ~= "FontString" then return 1 end
		return UI_ENGINE.num_lines(s)
	end
	function m.GetFont(s) return UI_ENGINE.get_font(s) end
	function m.SetFont(s, file, height, flags)
		s.fontFile, s.fontHeight, s.fontFlags = file, height, flags or ""
		dirty()
	end
	function m.SetFontObject(s, font)
		s.font = type(font) == "table" and (font.name or font) or font
		dirty()
	end
	function m.GetFontObject(s) return type(s.font) == "string" and _G[s.font] or s.font end
	function m.CopyFontObject(s, other)
		if type(other) == "string" then s.font = other
		elseif type(other) == "table" then
			s.font = other.name or other.font
			if other.fontFile then s.fontFile = other.fontFile end
			if other.fontHeight then s.fontHeight = other.fontHeight end
			if other.fontFlags then s.fontFlags = other.fontFlags end
			if other.textColor then s.textColor = { unpack(other.textColor) } end
			if other.shadowOffset then s.shadowOffset = { unpack(other.shadowOffset) } end
			if other.shadowColor then s.shadowColor = { unpack(other.shadowColor) } end
			if other.spacing then s.spacing = other.spacing end
		end
		dirty()
	end
	function m.SetJustifyH(s, j) s.justifyH = j end
	function m.SetJustifyV(s, j) s.justifyV = j end
	function m.SetSpacing(s, sp) s.spacing = sp dirty() end
	function m.SetTextScale(s, sc) s.textScale = tonumber(sc) or 1 dirty() end
	function m.GetTextScale(s) return s.textScale or 1 end
	function m.SetNonSpaceWrap(s, on) s.nonSpaceWrap = on and true or false dirty() end
	function m.SetIndentedWordWrap(s, on) s.indentedWordWrap = on and true or false dirty() end
	function m.SetShadowColor(s, r, g, b, a) s.shadowColor = { r, g, b, a or 1 } end
	function m.SetShadowOffset(s, x, y) s.shadowOffset = { x, y } end

	-- Regions, layers, textures, atlases, lines, statusbars, backdrops, tooltips, mouse/drag metadata
	function m.GetRegions(s)
		local out = {}
		for _, c in ipairs(s.children or {}) do
			if c.kind == "Texture" or c.kind == "FontString" or c.kind == "Line" then
				out[#out + 1] = c
			end
		end
		return unpack(out)
	end
	local origCT, origCF, origCL = m.CreateTexture, m.CreateFontString, m.CreateLine
	function m.CreateTexture(s, n, layer, template, subLevel)
		local t = origCT(s)
		if n then t.name = n _G[n] = t end
		t.template, t.drawLayer, t.drawSubLevel = template, layer or "ARTWORK", subLevel or 0
		dirty()
		return t
	end
	function m.CreateFontString(s, n, layer, font)
		local f = origCF(s, n, layer, font)
		f.drawLayer, f.drawSubLevel = layer or "OVERLAY", 0
		dirty()
		return f
	end
	function m.CreateLine(s, n, layer, template, subLevel)
		local l = origCL(s)
		if n then l.name = n _G[n] = l end
		l.template, l.drawLayer, l.drawSubLevel, l.thickness = template, layer or "ARTWORK", subLevel or 0, 1
		dirty()
		return l
	end
	function m.SetDrawLayer(s, layer, subLevel) s.drawLayer, s.drawSubLevel = layer, subLevel or 0 end
	function m.GetDrawLayer(s) return s.drawLayer or (s.kind == "FontString" and "OVERLAY" or "ARTWORK"), s.drawSubLevel or 0 end
	function m.SetAtlas(s, name, useAtlasSize)
		s.atlas, s.texture, s.colour = name, nil, nil
		if useAtlasSize then UI_ENGINE.apply_atlas_size(s, name) end
		dirty()
	end
	function m.SetColorTexture(s, r, g, b, a) s.atlas, s.texture, s.colour = nil, nil, { r, g, b, a or 1 } end
	function m.SetVertexColor(s, r, g, b, a)
		local color = s.vertexColor or {}
		color[1], color[2], color[3], color[4] = r, g, b, a or 1
		s.vertexColor = color
	end
	function m.SetHorizTile(s, on) s.horizTile = on and true or false end
	function m.SetVertTile(s, on) s.vertTile = on and true or false end
	function m.SetTextureSliceMargins(s, l, t, r, b) s.sliceMargins = { l or 0, t or 0, r or 0, b or 0 } end
	function m.SetDesaturation(s, v) s.desaturation = v s.desat = (v or 0) > 0 end
	function m.SetThickness(s, t) s.thickness = t end
	function m.SetStartPoint(s, pt, a, b, c)
		if type(a) == "number" then s.startPoint = { pt, nil, a, b or 0 }
		else s.startPoint = { pt, a, b or 0, c or 0 } end
	end
	function m.SetEndPoint(s, pt, a, b, c)
		if type(a) == "number" then s.endPoint = { pt, nil, a, b or 0 }
		else s.endPoint = { pt, a, b or 0, c or 0 } end
	end
	if not BackdropTemplateMixin then
		function m.SetBackdrop(s, bd) s.backdrop = bd end
		function m.SetBackdropColor(s, r, g, b, a) s.backdropColor = { r, g, b, a or 1 } end
		function m.SetBackdropBorderColor(s, r, g, b, a) s.backdropBorderColor = { r, g, b, a or 1 } end
	end
	function m.SetTextInsets(s, l, r, t, b) s.textInsets = { l or 0, r or 0, t or 0, b or 0 } end
	function m.SetMovable(s, on) s.movable = on end
	function m.SetResizable(s, on) s.resizable = on end
	function m.SetResizeBounds(s, minW, minH, maxW, maxH) s.resizeBounds = { minW, minH, maxW, maxH } end
	function m.IsMouseEnabled(s) return s.mouse == true end
	function m.EnableMouseWheel(s, on) s.mouseWheel = on end
	function m.SetMouseMotionEnabled(s, on) s.mouseMotion = on end
	function m.SetMouseClickEnabled(s, on) s.mouseClick = on end
	function m.RegisterForDrag(s, ...) s.dragButtons = { ... } end
	function m.DoesClipChildren(s) return s.clips == true end
	m.RegisterUnitEvent = m.RegisterEvent
	function m.SetFormattedText(s, fmt, ...) s:SetText(string.format(fmt, ...)) end
	function m.GetLineHeight(s) local _, h = s:GetFont() return h or 12 end
	function m.GetSize(s) return s:GetWidth(), s:GetHeight() end
	function m.GetNumChildren(s) return #(s.children or {}) end
	function m.GetTexture(s) return s.texture end
	function m.GetNumber(s) return tonumber(s.text) or 0 end
	function m.Insert(s, t) s:SetText(tostring(s.text or "") .. tostring(t or "")) end
	function m.CreateMaskTexture(s, n, layer, template, subLevel)
		local t = m.CreateTexture(s, n, layer, template, subLevel)
		t.kind = "MaskTexture"
		return t
	end
	function m.AddMaskTexture(s, mask) s.masks = s.masks or {} s.masks[#s.masks + 1] = mask end
	local origGNT, origGPT, origGHT, origGDT = m.GetNormalTexture, m.GetPushedTexture, m.GetHighlightTexture, m.GetDisabledTexture
	function m.GetNormalTexture(s)
		local p = origGNT(s)
		if not p._btnRole then p._btnRole = "normal" p.drawLayer = p.drawLayer or "ARTWORK" end
		return p
	end
	function m.GetPushedTexture(s)
		local p = origGPT(s)
		if not p._btnRole then p._btnRole = "pushed" p.drawLayer = p.drawLayer or "ARTWORK" end
		return p
	end
	function m.GetHighlightTexture(s)
		local p = origGHT(s)
		if not p._btnRole then p._btnRole = "highlight" p.drawLayer = "HIGHLIGHT" end
		return p
	end
	function m.GetDisabledTexture(s)
		local p = origGDT(s)
		if not p._btnRole then p._btnRole = "disabled" p.drawLayer = p.drawLayer or "ARTWORK" end
		return p
	end
	function m.SetNormalTexture(s, t)
		s.normal = t
		if type(t) == "string" then local p = s:GetNormalTexture() p:SetTexture(t) p:SetAllPoints(s) end
	end
	function m.SetPushedTexture(s, t)
		s.pushed = t
		if type(t) == "string" then local p = s:GetPushedTexture() p:SetTexture(t) p:SetAllPoints(s) end
	end
	function m.SetHighlightTexture(s, t, mode)
		s.highlight = t
		if type(t) == "string" then local p = s:GetHighlightTexture() p:SetTexture(t) p:SetAllPoints(s) if mode then p:SetBlendMode(mode) end end
	end
	function m.SetDisabledTexture(s, t)
		s.disabled = t
		if type(t) == "string" then local p = s:GetDisabledTexture() p:SetTexture(t) p:SetAllPoints(s) end
	end
	function m.SetNormalAtlas(s, a) s.normalAtlas = a local p = s:GetNormalTexture() p:SetAtlas(a) p:SetAllPoints(s) end
	function m.SetPushedAtlas(s, a) s.pushedAtlas = a local p = s:GetPushedTexture() p:SetAtlas(a) p:SetAllPoints(s) end
	function m.SetHighlightAtlas(s, a) s.highlightAtlas = a local p = s:GetHighlightTexture() p:SetAtlas(a) p:SetAllPoints(s) end
	function m.SetDisabledAtlas(s, a) s.disabledAtlas = a local p = s:GetDisabledTexture() p:SetAtlas(a) p:SetAllPoints(s) end
	function m.SetNormalFontObject(s, f) s.normalFont = f end
	function m.SetHighlightFontObject(s, f) s.highlightFont = f end
	function m.SetDisabledFontObject(s, f) s.disabledFont = f end
	local origRFC = m.RegisterForClicks
	function m.RegisterForClicks(s, ...)
		s._clickDown, s._clickUp = false, false
		for i = 1, select("#", ...) do
			local v = tostring(select(i, ...) or ""):lower()
			if v:find("down") then s._clickDown = true end
			if v:find("up") then s._clickUp = true end
		end
		if origRFC then return origRFC(s, ...) end
	end
	function m.SetHitRectInsets(s, l, r, t, b) s.hitInsets = { l or 0, r or 0, t or 0, b or 0 } end
	function m.GetHitRectInsets(s)
		local h = s.hitInsets
		if h then return h[1], h[2], h[3], h[4] end
		return 0, 0, 0, 0
	end
	function m.SetStatusBarTexture(s, t, layer)
		s.statusBarTexture = t
		if type(t) == "table" then
			s._sbTex = t
			if layer then t.drawLayer = layer end
		else
			local st = s:GetStatusBarTexture()
			if type(t) == "string" or type(t) == "number" then st:SetTexture(t) end
			st.drawLayer = layer or st.drawLayer or "ARTWORK"
		end
		dirty()
	end
	function m.SetStatusBarColor(s, r, g, b, a)
		if not s._sbTex then return end
		s.statusBarColor = { r or 1, g or 1, b or 1, a or 1 }
		s._sbTex:SetVertexColor(r or 1, g or 1, b or 1, a or 1)
		dirty()
	end
	function m.SetMinMaxValues(s, lo, hi) s.minVal, s.maxVal = lo, hi dirty() end
	function m.GetMinMaxValues(s) return s.minVal or 0, s.maxVal or 1 end
	function m.SetValue(s, v) s._sbVal = tonumber(v) or 0 dirty() end
	function m.GetValue(s) return s._sbVal or (type(s.value) == "number" and s.value) or 0 end
	function m.SetOrientation(s, o) s.orientation = o dirty() end
	function m.GetOrientation(s) return s.orientation or "HORIZONTAL" end
	function m.AddLine(s, t, r, g, b, wrap)
		s.lines = s.lines or {}
		s.lines[#s.lines + 1] = { left = t, lr = r, lg = g, lb = b, wrap = wrap }
		if type(t) == "string" and t ~= "" then SHOWN[#SHOWN + 1] = t end
	end
	function m.AddDoubleLine(s, l, r, lr, lg, lb, rr, rg, rb)
		s.lines = s.lines or {}
		s.lines[#s.lines + 1] = { left = l, right = r, lr = lr, lg = lg, lb = lb, rr = rr, rg = rg, rb = rb }
	end
	function m.ClearLines(s) s.lines = {} end
	function GameTooltip:SetOwner(owner, anchor, x, y)
		self.owner, self.ownerAnchor, self.ownerX, self.ownerY = owner, anchor or "ANCHOR_RIGHT", x or 0, y or 0
		self.link, self.points, self.lines = nil, {}, {}
	end

	-- Wrap CreateFrame to assign Blizzard XML template draw layers & children
	local origCFGlobal = CreateFrame
	function CreateFrame(kind, name, parent, template)
		local f = origCFGlobal(kind, name, parent, template)
		if type(template) == "string" then
			if template:find("ButtonFrameTemplate", 1, true) then
				if f.Bg then
					f.Bg.drawLayer, f.Bg.drawSubLevel = "BACKGROUND", -6
				end
				if f.NineSlice then
					for _, piece in ipairs({ "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner",
						"TopEdge", "BottomEdge", "LeftEdge", "RightEdge" }) do
						local p = f.NineSlice[piece]
						if p then p.drawLayer, p.drawSubLevel = "BORDER", 0 end
					end
				end
			end
			if template:find("GamepadBaseDialogTemplate", 1, true) then
				local fg = origCFGlobal("Frame", nil, f)
				fg:SetAllPoints(f)
				fg:SetFrameLevel(math.max(0, f:GetFrameLevel() - 1))
				fg.GlowTexture = fg:CreateTexture(nil, "BACKGROUND")
				fg:Hide()
				f.FrameGlow = fg
			elseif template:find("DropdownWithSteppers", 1, true) then
				local dec = origCFGlobal("Button", nil, f)
				dec:SetSize(24, 24)
				dec:SetPoint("LEFT", f, "LEFT", 0, 0)
				local inc = origCFGlobal("Button", nil, f)
				inc:SetSize(24, 24)
				inc:SetPoint("RIGHT", f, "RIGHT", 0, 0)
				local dd = origCFGlobal("Button", nil, f)
				dd:SetHeight(24)
				dd:SetPoint("LEFT", dec, "RIGHT", 2, 0)
				dd:SetPoint("RIGHT", inc, "LEFT", -2, 0)
				dd.SetupMenu = function(self, gen) self._menuGen = gen end
				dd.OverrideText = function(self, t) self._text = t end
				dd.GenerateMenu = function() end
				dd.SignalUpdate = function() end
				dd.RegisterCallback = function() end
				dd.SetSelectionText = function() end
				f.DecrementButton = dec
				f.IncrementButton = inc
				f.Dropdown = dd
				f.Label = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			end
		end
		return f
	end
end

-- Compact Lua-side helpers installed when UIBridge attaches to a luagame.ui() runtime.
local _SKIP_LAYOUT_KINDS = {
	Font = true, AnimationGroup = true, Animation = true, Alpha = true,
	Translation = true, Scale = true, Rotation = true, FlipBook = true, Path = true,
	LineTranslation = true, LineScale = true, TextureCoordTranslation = true, VertexColor = true,
}
local _JSON_ESC = { ['\\'] = '\\\\', ['"'] = '\\"', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }
local function _jstr(s)
	if s == nil then return "null" end
	if type(s) ~= "string" then s = tostring(s) end
	return '"' .. s:gsub('[\\"%z\1-\31]', function(c)
		return _JSON_ESC[c] or string.format("\\u%04x", string.byte(c))
	end) .. '"'
end
local function _jnum(v)
	v = tonumber(v)
	if v == nil or v ~= v or v == math.huge or v == -math.huge then return "null" end
	return tostring(v)
end
local function _jval(v)
	local t = type(v)
	if v == nil then return "null"
	elseif t == "number" then return _jnum(v)
	elseif t == "boolean" then return v and "true" or "false"
	elseif t == "string" then return _jstr(v) end
	return "null"
end

function _UI_COLLECT_NODES()
	local n = #FRAMES
	local keep = nil
	if n > 3000 then
		-- Exact transitive closure of visible nodes + their ancestors, scroll children, statusbar fills, and anchor targets.
		keep = {}
		local queue, qh, qt = {}, 1, 0
		local function mark(obj)
			if type(obj) ~= "table" then return end
			local id = MADEAT(obj)
			if not id or keep[id] or _SKIP_LAYOUT_KINDS[obj.kind] then return end
			keep[id] = true
			qt = qt + 1
			queue[qt] = obj
		end
		for i = 1, n do
			local f = FRAMES[i]
			if not _SKIP_LAYOUT_KINDS[f.kind] and f:IsVisible() then
				mark(f)
			end
		end
		while qh <= qt do
			local f = queue[qh]
			qh = qh + 1
			local fp = f.GetParent and f:GetParent() or f.parent
			if fp then mark(fp) end
			if f.child then mark(f.child) end
			if type(f.allPoints) == "table" then mark(f.allPoints) end
			if f.kind == "StatusBar" and f._sbTex then mark(f._sbTex) end
			local pts = f.points
			if pts then
				for k = 1, #pts do
					local a2 = pts[k][2]
					if type(a2) == "table" then mark(a2)
					elseif type(a2) == "string" and type(_G[a2]) == "table" then mark(_G[a2]) end
				end
			end
		end
	end
	local parts = { "[" }
	local np = 1
	local first = true
	for i = 1, n do
		local f = FRAMES[i]
		local kind = f.kind
		if not _SKIP_LAYOUT_KINDS[kind] and (not keep or keep[i]) then
			local p = f.GetParent and f:GetParent() or f.parent
			local pid = p and MADEAT(p) or 0
			local sc = f.child and MADEAT(f.child) or 0
			local ap = 0
			if f.allPoints == true then ap = -1
			elseif type(f.allPoints) == "table" then ap = MADEAT(f.allPoints) or -1 end
			local pts = f.points
			local pn = pts and #pts or 0
			local pjson = "null"
			if pn > 0 then
				local ap_parts = {}
				for k = 1, pn do
					local a = pts[k]
					local a1, a2, a3, a4, a5 = a[1], a[2], a[3], a[4], a[5]
					if type(a2) == "table" then
						ap_parts[k] = "[" .. _jstr(a1) .. "," .. (MADEAT(a2) or 0) .. "," .. _jval(a3) .. "," .. _jval(a4) .. "," .. _jval(a5) .. ",true]"
					elseif type(a2) == "string" and type(_G[a2]) == "table" then
						ap_parts[k] = "[" .. _jstr(a1) .. "," .. (MADEAT(_G[a2]) or 0) .. "," .. _jval(a3) .. "," .. _jval(a4) .. "," .. _jval(a5) .. ",true]"
					else
						ap_parts[k] = "[" .. _jstr(a1) .. "," .. _jval(a2) .. "," .. _jval(a3) .. "," .. _jval(a4) .. "," .. _jval(a5) .. ",false]"
					end
				end
				pjson = "[" .. table.concat(ap_parts, ",") .. "]"
			end
			local fontRef = f.font
			local fontName, fontObj = nil, nil
			if type(fontRef) == "string" then
				fontName = fontRef
				fontObj = _G[fontRef]
			elseif type(fontRef) == "table" then
				fontObj = fontRef
				fontName = fontRef.name
			end
			local fCopied, foFile, foH, foFl, foSp = nil, nil, nil, nil, nil
			if kind == "FontString" and type(fontObj) == "table" then
				local cf = fontObj.font
				fCopied = type(cf) == "string" and cf or (type(cf) == "table" and cf.name or nil)
				foFile = fontObj.fontFile
				foH = fontObj.fontHeight
				foFl = fontObj.fontFlags
				foSp = fontObj.spacing
			end
			local sbTex = (kind == "StatusBar" and f._sbTex) and MADEAT(f._sbTex) or 0
			local row = (first and "[" or ",[")
				.. i .. "," .. _jstr(kind) .. "," .. _jstr(f.name) .. "," .. pid .. "," .. (f.shown == true and "true" or "false") .. ","
				.. _jnum(f._ew) .. "," .. _jnum(f._eh) .. "," .. _jnum(f.scale or 1) .. "," .. _jnum(f.alpha ~= nil and f.alpha or 1) .. "," .. (f.ignoreParentAlpha == true and "true" or "false") .. ","
				.. (f.clips == true and "true" or "false") .. "," .. (kind == "ScrollFrame" and "true" or "false") .. "," .. sc .. "," .. _jnum(f.hs or 0) .. "," .. _jnum(f.vs or 0) .. ","
				.. ap .. "," .. pjson .. ","
				.. _jstr(f.text) .. "," .. _jstr(fontName) .. "," .. _jstr(f.fontFile) .. "," .. _jnum(f.fontHeight) .. "," .. _jstr(f.fontFlags) .. ","
				.. (f.wraps ~= false and "true" or "false") .. "," .. _jnum(f.maxLines or 0) .. "," .. (f.nonSpaceWrap == true and "true" or "false") .. "," .. (f.indentedWordWrap == true and "true" or "false") .. ","
				.. _jnum(f.spacing or 0) .. "," .. _jstr(f.justifyH) .. "," .. _jstr(f.justifyV) .. "," .. _jstr(f.atlas) .. "," .. _jval(f.texture) .. ","
				.. (kind == "StatusBar" and "true" or "false") .. "," .. sbTex .. "," .. _jnum(f.minVal or 0) .. "," .. _jnum(f.maxVal ~= nil and f.maxVal or 1) .. "," .. _jnum(f._sbVal or (type(f.value) == "number" and f.value) or 0) .. "," .. _jstr(f.orientation or "HORIZONTAL") .. ","
				.. _jstr(fCopied) .. "," .. _jstr(foFile) .. "," .. _jnum(foH) .. "," .. _jstr(foFl) .. "," .. _jnum(foSp) .. "," .. _jnum(f.textScale)
				.. "]"
			first = false
			np = np + 1
			parts[np] = row
		end
	end
	np = np + 1
	parts[np] = "]"
	return table.concat(parts), MADEAT(UIParent)
end

function _UI_APPLY_SOLVED(flat)
	local n = #flat
	local i = 1
	while i <= n do
		local f = FRAMES[flat[i]]
		if f then
			f._sl = flat[i + 1]
			f._sb = flat[i + 2]
			f._sw = flat[i + 3]
			f._sh = flat[i + 4]
			f._ss = flat[i + 5]
			f.left = flat[i + 1]
			f.top = flat[i + 2] + flat[i + 4]
			f.w = flat[i + 3]
			f.h = flat[i + 4]
		end
		i = i + 6
	end
end

function _UI_FIRE_SIZE(id, w, h)
	local f = FRAMES[id]
	if f then
		local ok, err = pcall(TRIGGER, f, "OnSizeChanged", w, h)
		if not ok and geterrorhandler then geterrorhandler()(err) end
	end
end
"""


class UIBridge:
    """Attaches real FreeType text metrics, topological anchor solver, and CASC atlases to a Lua runtime."""

    def __init__(
        self,
        lua: Any,
        screen_w: float = 1280.0,
        screen_h: float = 720.0,
        ui_scale: float = 1.0,
        pixel_ratio: float = 1.0,
        assets: Optional[AssetStore] = None,
        gamepad_style: str = "Shapes",
    ):
        self.lua = lua
        self.assets = assets or get_store()
        self.fonts = FontEngine(self.assets)
        self.solver = LayoutSolver(
            screen_w=screen_w, screen_h=screen_h, ui_scale=ui_scale,
            pixel_ratio=pixel_ratio, assets=self.assets, font_engine=self.fonts,
        )
        self.gamepad_style = gamepad_style
        self.nodes: Dict[int, LayoutNode] = {}
        self.solved: Dict[int, SolvedRect] = {}
        self.root_id: int = 1
        self._prev_sizes: Dict[int, Tuple[float, float]] = {}
        self._solving: bool = False
        self._install()

    def _install(self) -> None:
        g = self.lua.globals()
        self.lua.execute(_BRIDGE_LUA, name="@ui_bridge.lua")
        self._collect_fn = g._UI_COLLECT_NODES
        self._apply_fn = g._UI_APPLY_SOLVED
        self._fire_size_fn = g._UI_FIRE_SIZE
        self._madeat = g.MADEAT

        # Install UI_ENGINE callbacks called by luagame_ui.lua
        g.UI_DIRTY = True
        g.UI_ENGINE = self.lua.table_from({
            "rect": self._lua_rect,
            "effective_scale": self._lua_effective_scale,
            "unbounded_width": self._lua_unbounded_width,
            "string_width": self._lua_string_width,
            "string_height": self._lua_string_height,
            "wrapped_width": self._lua_wrapped_width,
            "num_lines": self._lua_num_lines,
            "get_font": self._lua_get_font,
            "apply_atlas_size": self._lua_apply_atlas_size,
            "solve": self.ensure_layout,
        })

        # Set UIParent physical screen dimensions & HiDPI pixel ratio
        uip = g.UIParent
        eff = max(1e-6, self.solver.ui_scale * self.solver.pixel_ratio)
        uip._pw = self.solver.screen_w
        uip._ph = self.solver.screen_h
        uip._pr = self.solver.pixel_ratio
        uip._ew = None
        uip._eh = None
        uip.w = self.solver.screen_w / eff
        uip.h = self.solver.screen_h / eff
        uip.left = 0
        uip.top = self.solver.screen_h / eff
        uip.scale = self.solver.ui_scale

        # Install real C_Texture.GetAtlasInfo & gamepad helpers
        self.install_wow_asset_apis()

    def install_wow_asset_apis(self) -> None:
        """Wire C_Texture.GetAtlasInfo, InputIconTextureSetUtility, and C_Map art tiles to real CASC data."""
        g = self.lua.globals()

        def get_atlas_info(name):
            if not name:
                return None
            info = self.assets.get_atlas_info(str(name))
            if info is None:
                return None
            return self.lua.table_from(info.to_wow_dict())

        # Wrap Python callables in real Lua functions so `type(fn) == "function"` holds in Lua (e.g. Harvest_Checklist/Game.lua!)
        wrap_lua = self.lua.eval("function(py) return function(...) return py(...) end end")
        lua_atlas_fn = wrap_lua(get_atlas_info)

        c_tex = g.C_Texture
        if c_tex is None:
            g.C_Texture = self.lua.table_from({"GetAtlasInfo": lua_atlas_fn})
        else:
            c_tex.GetAtlasInfo = lua_atlas_fn

        def get_gamepad_icon(key):
            if not key:
                return None
            return self.assets.get_gamepad_atlas(str(key), self.gamepad_style)

        g.InputIconTextureSetUtility = self.lua.table_from({
            "GetNormalActiveInputIconButtonTexture": wrap_lua(get_gamepad_icon),
        })

        # Expose map art helper functions for scenes that want real WoW zone map tiles
        def get_map_art_id(map_id):
            if map_id is None:
                return None
            entry = self.assets.map_art.get(int(map_id))
            return entry["art_id"] if entry else None

        def get_map_art_layers(map_id):
            if map_id is None:
                return None
            entry = self.assets.map_art.get(int(map_id))
            if not entry or not entry["layers"]:
                return None
            return self.lua.table_from([self.lua.table_from(layer) for layer in entry["layers"]])

        def get_map_art_layer_textures(map_id, layer_index=1):
            if map_id is None:
                return self.lua.table_from([])
            entry = self.assets.map_art.get(int(map_id))
            if not entry:
                return self.lua.table_from([])
            tiles = entry["tiles"].get(int(layer_index or 1), [])
            return self.lua.table_from(tiles)

        self._map_art_helpers = (get_map_art_id, get_map_art_layers, get_map_art_layer_textures)

    def bind_real_map_art(self) -> None:
        """Attach real CASC UiMapArtTile getters onto C_Map as genuine Lua functions."""
        g = self.lua.globals()
        c_map = g.C_Map
        if c_map is None:
            return
        get_id, get_layers, get_textures = self._map_art_helpers
        orig_id = c_map.GetMapArtID
        orig_layers = c_map.GetMapArtLayers
        orig_tex = c_map.GetMapArtLayerTextures
        wrap_lua = self.lua.eval("function(py) return function(...) return py(...) end end")

        def _art_id(mid):
            v = get_id(mid)
            return v if v is not None else (orig_id(mid) if orig_id else None)

        def _layers(mid):
            v = get_layers(mid)
            return v if v is not None else (orig_layers(mid) if orig_layers else None)

        def _textures(mid, idx=1):
            v = get_textures(mid, idx)
            if v and len(v) > 0:
                return v
            return orig_tex(mid, idx) if orig_tex else v

        c_map.GetMapArtID = wrap_lua(_art_id)
        c_map.GetMapArtLayers = wrap_lua(_layers)
        c_map.GetMapArtLayerTextures = wrap_lua(_textures)

    def set_screen_size(
        self,
        width: float,
        height: float,
        ui_scale: Optional[float] = None,
        pixel_ratio: Optional[float] = None,
    ) -> None:
        self.solver.screen_w = float(width)
        self.solver.screen_h = float(height)
        if ui_scale is not None:
            self.solver.ui_scale = float(ui_scale)
        if pixel_ratio is not None:
            self.solver.pixel_ratio = max(1e-4, float(pixel_ratio))
        g = self.lua.globals()
        uip = g.UIParent
        eff = max(1e-6, self.solver.ui_scale * self.solver.pixel_ratio)
        uip._pw = self.solver.screen_w
        uip._ph = self.solver.screen_h
        uip._pr = self.solver.pixel_ratio
        uip._ew = None
        uip._eh = None
        uip.w = self.solver.screen_w / eff
        uip.h = self.solver.screen_h / eff
        uip.top = self.solver.screen_h / eff
        uip.scale = self.solver.ui_scale
        g.UI_GEN = int(g.UI_GEN or 1) + 1
        g.UI_DIRTY = True

    def _resolve_lua_font(self, region: Any) -> Tuple[str, float, str, float, Tuple[float, float, float, float], Tuple[float, float], Tuple[float, float, float, float]]:
        """Resolve effective (font_file, height, flags, spacing, color, shadow_offset, shadow_color) for a Lua FontString/Font."""
        g = self.lua.globals()
        # Walk FontObject chain (supports both Blizzard XML names and custom CreateFont() objects!)
        font_ref = region.font
        font_name = None
        font_obj = None
        if isinstance(font_ref, str):
            font_name = font_ref
            font_obj = g[font_ref]
        elif font_ref is not None:
            font_obj = font_ref
            font_name = getattr(font_ref, "name", None)

        # Start from Blizzard XML FontSpec if known
        base_spec: Optional[FontSpec] = None
        if font_name and font_name in self.assets.font_objects:
            base_spec = self.assets.font_objects[font_name]
        elif font_obj is not None:
            # Custom font created via CreateFont() -> CopyFontObject(...)
            copied = font_obj.font
            cname = copied if isinstance(copied, str) else (getattr(copied, "name", None) if copied is not None else None)
            if cname and cname in self.assets.font_objects:
                base_spec = self.assets.font_objects[cname]
        if base_spec is None:
            base_spec = self.assets.get_font_spec("GameFontNormal")

        fpath = base_spec.font
        fheight = base_spec.height
        fflags = base_spec.flags
        spacing = base_spec.spacing
        color = base_spec.color
        sh_off = base_spec.shadow_offset
        sh_col = base_spec.shadow_color

        # Layer custom CreateFont() overrides if present
        if font_obj is not None:
            if font_obj.fontFile:
                fpath = str(font_obj.fontFile)
            if font_obj.fontHeight:
                fheight = float(font_obj.fontHeight)
            if font_obj.fontFlags is not None:
                fflags = str(font_obj.fontFlags)
            if font_obj.spacing:
                spacing = float(font_obj.spacing)
            if font_obj.textColor:
                tc = font_obj.textColor
                color = (float(tc[1]), float(tc[2]), float(tc[3]), float(tc[4] if tc[4] is not None else 1.0))
            if font_obj.shadowOffset:
                so = font_obj.shadowOffset
                sh_off = (float(so[1]), float(so[2]))
            if font_obj.shadowColor:
                sc = font_obj.shadowColor
                sh_col = (float(sc[1]), float(sc[2]), float(sc[3]), float(sc[4] if sc[4] is not None else 1.0))

        # Layer direct FontString overrides
        if region.fontFile:
            fpath = str(region.fontFile)
        if region.fontHeight:
            fheight = float(region.fontHeight)
        if region.fontFlags is not None:
            fflags = str(region.fontFlags)
        if region.spacing:
            spacing = float(region.spacing)
        if region.textColor:
            tc = region.textColor
            color = (float(tc[1]), float(tc[2]), float(tc[3]), float(tc[4] if tc[4] is not None else 1.0))
        if region.shadowOffset:
            so = region.shadowOffset
            sh_off = (float(so[1]), float(so[2]))
        if region.shadowColor:
            sc = region.shadowColor
            sh_col = (float(sc[1]), float(sc[2]), float(sc[3]), float(sc[4] if sc[4] is not None else 1.0))

        if region.textScale:
            tscale = float(region.textScale)
            if tscale > 0:
                fheight *= tscale

        return fpath, fheight, fflags, spacing, color, sh_off, sh_col

    def _collect_nodes(self) -> Tuple[Dict[int, LayoutNode], int]:
        raw_json, root_id = self._collect_fn()
        raw_rows = json.loads(raw_json)
        font_objects = self.assets.font_objects
        default_spec = self.assets.get_font_spec("GameFontNormal")
        nodes: Dict[int, LayoutNode] = {}
        for row in raw_rows:
            nid = int(row[0])
            kind = row[1] or "Frame"
            name = row[2]
            pid = int(row[3]) if row[3] else None
            shown = bool(row[4])
            ew = float(row[5]) if row[5] is not None else None
            eh = float(row[6]) if row[6] is not None else None
            scale = float(row[7] or 1.0)
            alpha = float(row[8] if row[8] is not None else 1.0)
            ign_alpha = bool(row[9])
            clips = bool(row[10])
            is_sf = bool(row[11])
            sc_id = int(row[12]) if row[12] else None
            hs = float(row[13] or 0.0)
            vs = float(row[14] or 0.0)
            ap_raw = int(row[15] or 0)
            all_pts = None if ap_raw == 0 else ap_raw

            anchors: List[Anchor] = []
            pdata = row[16]
            if pdata:
                for entry in pdata:
                    a1, a2, a3, a4, a5, is_tbl = entry
                    pt = str(a1).upper()
                    if is_tbl:
                        rel_id = int(a2) if a2 else pid
                        if a3 is None:
                            anchors.append(Anchor(pt, rel_id, pt, 0.0, 0.0))
                        elif isinstance(a3, (int, float)):
                            anchors.append(Anchor(pt, rel_id, pt, float(a3), float(a4 or 0.0)))
                        else:
                            anchors.append(Anchor(pt, rel_id, str(a3).upper(), float(a4 or 0.0), float(a5 or 0.0)))
                    else:
                        if a2 is None:
                            anchors.append(Anchor(pt, pid, pt, 0.0, 0.0))
                        elif isinstance(a2, (int, float)):
                            anchors.append(Anchor(pt, pid, pt, float(a2), float(a3 or 0.0)))
                        else:
                            if a3 is None:
                                anchors.append(Anchor(pt, pid, pt, 0.0, 0.0))
                            elif isinstance(a3, (int, float)):
                                anchors.append(Anchor(pt, pid, pt, float(a3), float(a4 or 0.0)))
                            else:
                                anchors.append(Anchor(pt, pid, str(a3).upper(), float(a4 or 0.0), float(a5 or 0.0)))

            font_obj_name = row[18]
            font_file = row[19]
            font_height = float(row[20]) if row[20] is not None else None
            font_flags = row[21]
            spacing = float(row[26] or 0.0)
            if kind == "FontString":
                base_spec = (
                    font_objects.get(font_obj_name)
                    if font_obj_name else None
                ) or (
                    font_objects.get(row[37])
                    if row[37] else None
                ) or default_spec
                fpath = base_spec.font
                fheight = base_spec.height
                fflags = base_spec.flags
                fsp = base_spec.spacing
                if row[38]:
                    fpath = str(row[38])
                if row[39]:
                    fheight = float(row[39])
                if row[40] is not None:
                    fflags = str(row[40])
                if row[41]:
                    fsp = float(row[41])
                if font_file:
                    fpath = str(font_file)
                if font_height:
                    fheight = font_height
                if font_flags is not None:
                    fflags = str(font_flags)
                if spacing:
                    fsp = spacing
                if row[42] and float(row[42]) > 0:
                    fheight *= float(row[42])
                font_file, font_height, font_flags, spacing = fpath, fheight, fflags, fsp

            nodes[nid] = LayoutNode(
                node_id=nid,
                kind=kind,
                name=name,
                parent_id=pid,
                shown=shown,
                explicit_w=ew,
                explicit_h=eh,
                scale=scale,
                alpha=alpha,
                ignore_parent_alpha=ign_alpha,
                clips_children=clips,
                is_scroll_frame=is_sf,
                scroll_child_id=sc_id,
                scroll_h=hs,
                scroll_v=vs,
                all_points_target=all_pts,
                anchors=anchors,
                text="" if row[17] is None else str(row[17]),
                font_object=font_obj_name,
                font_file=font_file,
                font_height=font_height,
                font_flags=font_flags,
                word_wrap=bool(row[22]),
                max_lines=int(row[23] or 0),
                non_space_wrap=bool(row[24]),
                indented_word_wrap=bool(row[25]),
                line_spacing=spacing,
                justify_h=row[27],
                justify_v=row[28],
                atlas=row[29],
                texture=row[30],
                is_status_bar=bool(row[31]),
                status_bar_tex_id=int(row[32]) if row[32] else None,
                sb_min=float(row[33] or 0.0),
                sb_max=float(row[34] if row[34] is not None else 1.0),
                sb_val=float(row[35] or 0.0),
                sb_orientation=str(row[36] or "HORIZONTAL"),
            )
        return nodes, int(root_id)

    def _push_solved_to_lua(self, solved: Dict[int, SolvedRect]) -> None:
        flat: List[float] = []
        for nid, r in solved.items():
            # Convert root coords back to local scaled coords? In WoW GetRect/GetWidth/GetHeight
            # return frame-local dimensions (divided by eff_scale) while screen coordinates are unscaled
            sc = r.eff_scale if r.eff_scale > 1e-6 else 1.0
            flat.extend((nid, r.left / sc, r.bottom / sc, r.width / sc, r.height / sc, sc))
        self._apply_fn(self.lua.table_from(flat))

    def ensure_layout(self, fire_size_events: bool = True) -> Dict[int, SolvedRect]:
        g = self.lua.globals()
        if not g.UI_DIRTY and self.solved:
            return self.solved
        if self._solving:
            return self.solved
        self._solving = True
        try:
            def on_size(nid: int, w: float, h: float) -> None:
                if not fire_size_events:
                    return
                # Push latest solved rects before firing Lua OnSizeChanged so handlers read fresh GetWidth/GetHeight!
                self._push_solved_to_lua(self.solved)
                g.UI_DIRTY = False
                self._fire_size_fn(nid, w, h)
                # Re-collect nodes if handler mutated anchors/sizes
                if g.UI_DIRTY:
                    new_nodes, _ = self._collect_nodes()
                    self.nodes.clear()
                    self.nodes.update(new_nodes)

            # Bounded multi-pass loop: solve -> push -> fire OnSizeChanged -> re-solve if dirty
            size_fire_counts: Dict[int, int] = {}
            for _pass in range(6):
                self.nodes, self.root_id = self._collect_nodes()
                self.solved = self.solver._solve_once(self.nodes, self.root_id)
                self._push_solved_to_lua(self.solved)
                g.UI_DIRTY = False
                if not fire_size_events:
                    break
                changed: List[Tuple[int, float, float]] = []
                for nid, rect in self.solved.items():
                    if nid == self.root_id:
                        continue
                    nd = self.nodes.get(nid)
                    if not nd or nd.kind in ("Texture", "FontString", "Line", "AnimationGroup", "Animation"):
                        continue
                    sc = rect.eff_scale if rect.eff_scale > 1e-6 else 1.0
                    lw, lh = rect.width / sc, rect.height / sc
                    old = self._prev_sizes.get(nid)
                    if old is None or abs(old[0] - lw) > 0.05 or abs(old[1] - lh) > 0.05:
                        cnt = size_fire_counts.get(nid, 0)
                        if cnt < 4:
                            size_fire_counts[nid] = cnt + 1
                            self._prev_sizes[nid] = (lw, lh)
                            changed.append((nid, lw, lh))
                if not changed:
                    break
                for nid, lw, lh in changed:
                    self._fire_size_fn(nid, lw, lh)
                if not g.UI_DIRTY:
                    break
            return self.solved
        finally:
            self._solving = False

    def _lua_rect(self, region: Any) -> Tuple[float, float, float, float]:
        if self.lua.globals().UI_DIRTY or not self.solved:
            self.ensure_layout(fire_size_events=not self._solving)
        nid = self._madeat(region)
        r = self.solved.get(int(nid)) if nid else None
        if r is None:
            return (float(region.left or 0), float((region.top or 0) - (region.h or 0)), float(region.w or 0), float(region.h or 0))
        sc = r.eff_scale if r.eff_scale > 1e-6 else 1.0
        return (r.left / sc, r.bottom / sc, r.width / sc, r.height / sc)

    def _eff_phys_scale(self, region: Any) -> float:
        """Return effective physical pixels per logical UI unit for `region`."""
        sc = self.solver.pixel_ratio
        cur = region
        guard = 0
        while cur is not None and guard < 32:
            sc *= float(cur.scale or 1.0)
            cur = cur.parent
            guard += 1
        return max(1e-4, sc)

    def _lua_effective_scale(self, region: Any) -> float:
        if self.lua.globals().UI_DIRTY or not self.solved:
            self.ensure_layout(fire_size_events=False)
        nid = self._madeat(region)
        r = self.solved.get(int(nid)) if nid else None
        if r is not None:
            return r.eff_scale / self.solver.pixel_ratio
        # Direct ancestor product fallback
        sc = 1.0
        cur = region
        while cur is not None:
            sc *= float(cur.scale or 1.0)
            cur = cur.parent
        return sc

    def _lua_get_font(self, region: Any) -> Tuple[str, float, str]:
        fpath, fheight, fflags, _, _, _, _ = self._resolve_lua_font(region)
        return (fpath, fheight, fflags)

    def _lua_apply_atlas_size(self, region: Any, name: Any) -> None:
        if not name:
            return
        info = self.assets.get_atlas_info(str(name))
        if info:
            w = float(info.override_width or info.width)
            h = float(info.override_height or info.height)
            region.w, region._ew = w, w
            region.h, region._eh = h, h

    def _measure_fontstring(self, region: Any, override_text: Optional[str] = None, force_unbounded: bool = False) -> TextLayout:
        fpath, fheight, _, spacing, color, _, _ = self._resolve_lua_font(region)
        txt = "" if (region.text is None and override_text is None) else str(region.text if override_text is None else override_text)
        max_w = 0.0
        if not force_unbounded:
            if region._ew is not None and float(region._ew) > 0:
                max_w = float(region._ew)
            else:
                # Check if 2-point horizontal stretch constrained this FontString
                pts = region.points
                if region.allPoints or (pts is not None and len(pts) >= 2):
                    if region._sw is not None and float(region._sw) > 0:
                        max_w = float(region._sw)
                    else:
                        _, _, sw, _ = region.GetRect(region)
                        if sw > 0:
                            max_w = float(sw)
        eff_phys = self._eff_phys_scale(region)
        return self.fonts.layout_text(
            txt, fpath, fheight, default_color=color,
            max_width=max_w,
            word_wrap=(region.wraps is not False),
            max_lines=int(region.maxLines or 0),
            non_space_wrap=bool(region.nonSpaceWrap),
            indented_word_wrap=bool(region.indentedWordWrap),
            line_spacing=spacing,
            pixel_scale=eff_phys,
            markup_scale=1.0,
        )

    def _lua_unbounded_width(self, region: Any, text: Any = None) -> float:
        layout = self._measure_fontstring(region, override_text="" if text is None else str(text), force_unbounded=True)
        return layout.unbounded_width

    def _lua_string_width(self, region: Any) -> float:
        return self._measure_fontstring(region).string_width

    def _lua_wrapped_width(self, region: Any) -> float:
        return self._measure_fontstring(region).wrapped_width

    def _lua_string_height(self, region: Any) -> float:
        return self._measure_fontstring(region).string_height

    def _lua_num_lines(self, region: Any) -> int:
        return len(self._measure_fontstring(region).lines)

    def audit(self) -> Dict[str, Any]:
        self.ensure_layout()
        return audit_layout(self.nodes, self.solved, self.solver.screen_w, self.solver.screen_h)
