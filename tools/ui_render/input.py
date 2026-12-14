"""Interactive WoW Input Engine, Reverse-Draw-Order Hit-Testing, Motion Clock & Frame Inspector.

Faithfully reproduces WoW's input semantics on top of CompanionSession + UIBridge:
- Reverse draw-order hit-testing (strata -> frameLevel -> creationOrder) respecting EnableMouse,
  IsVisible, SetClipsChildren/ScrollFrame clip rects, and HitRectInsets.
- Paired mouse hover lifecycle (_UI_CURSOR_X/Y, _UI_MOUSE_FOCI, IsMouseOver, OnEnter/OnLeave,
  scroll-under-pointer re-hover, GameTooltip updates).
- Click / Double-click / Right-click / Drag / Resize / Scrollbar / Mouse-wheel dispatch, including
  Blizzard SecureActionButtonTemplate PreClick -> /run macrotext -> OnClick -> PostClick execution.
- Keyboard & EditBox focus / typing / Backspace / Enter / Escape / OnTextChanged.
- Controller pad buttons (WCWinCross/Back/Square/Triangle/Up/Down/Left/Right/TabPrev/TabNext),
  L2/R2 focus paging between WowCompanionLog and WowCompanionPanel, and 60 Hz live hold/motion clock.
- Frame Inspector query returning full hit stack metadata at any canvas pixel (sx, sy).
"""
from __future__ import annotations

import time
from typing import Any, Dict, List, Optional, Tuple

from ui_render.compositor import STRATA_ORDER
from ui_render.layout import SolvedRect
from ui_render.scenes import CompanionSession

PAD_BUTTON_MAP: Dict[str, str] = {
    "PAD1": "WCWinCross",
    "CROSS": "WCWinCross",
    "A": "WCWinCross",
    "PAD2": "WCWinBack",
    "CIRCLE": "WCWinBack",
    "B": "WCWinBack",
    "PAD3": "WCWinSquare",
    "SQUARE": "WCWinSquare",
    "X": "WCWinSquare",
    "PAD4": "WCWinTriangle",
    "TRIANGLE": "WCWinTriangle",
    "Y": "WCWinTriangle",
    "PADDUP": "WCWinUp",
    "UP": "WCWinUp",
    "PADDDOWN": "WCWinDown",
    "DOWN": "WCWinDown",
    "PADDLEFT": "WCWinLeft",
    "LEFT": "WCWinLeft",
    "PADDRIGHT": "WCWinRight",
    "RIGHT": "WCWinRight",
    "PADLSHOULDER": "WCWinTabPrev",
    "L1": "WCWinTabPrev",
    "LB": "WCWinTabPrev",
    "PADRSHOULDER": "WCWinTabNext",
    "R1": "WCWinTabNext",
    "RB": "WCWinTabNext",
}

_INPUT_HELPERS_LUA = r"""
-- Blizzard SecureActionButtonTemplate click runner & EditBox focus finder for offline input engine.
function _UI_RUN_MACRO(text)
	if type(text) ~= "string" or text == "" then return end
	for line in text:gmatch("[^\r\n]+") do
		local code = line:match("^%s*/run%s+(.+)$") or line:match("^%s*/script%s+(.+)$")
		if code then
			local fn, err = loadstring(code)
			if fn then
				local ok, rerr = pcall(fn)
				if not ok then geterrorhandler()(rerr) end
			elseif err then
				geterrorhandler()(err)
			end
		end
	end
end

function _UI_FIRE_BUTTON_CLICK(btn, mouseBtn, down)
	if not btn then return false end
	mouseBtn = mouseBtn or "LeftButton"
	local function callEvent(ev, ...)
		local ok, err = pcall(TRIGGER, btn, ev, ...)
		if not ok then geterrorhandler()(err) end
	end
	callEvent("PreClick", mouseBtn, down)
	-- Execute SecureActionButtonTemplate macrotext on the firing edge (useOnKeyDown=false -> down==false)
	local btype = btn.attrs and btn.attrs.type
	local useDown = btn.attrs and btn.attrs.useOnKeyDown
	local fires = (useDown == true and down == true) or (useDown ~= true and down == false)
	if btype == "macro" and fires then
		local mt = btn.attrs and btn.attrs.macrotext
		if mt and mt ~= "" then _UI_RUN_MACRO(mt) end
	elseif btype == "click" and fires then
		local target = btn.attrs and btn.attrs.clickbutton
		if target then _UI_FIRE_BUTTON_CLICK(target, mouseBtn, false) end
	end
	local wantsDown = (btn._clickDown == true)
	local wantsUp = (btn._clickUp == nil) or (btn._clickUp == true)
	if (down and wantsDown) or (not down and wantsUp) then
		callEvent("OnClick", mouseBtn, down)
	end
	callEvent("PostClick", mouseBtn, down)
	return true
end

-- Patch RegisterForClicks so we know whether a button wants AnyDown
do
	local m = REGION_METHODS
	if m and not m._uiInputPatched then
		m._uiInputPatched = true
		local origRFC = m.RegisterForClicks
		function m.RegisterForClicks(s, ...)
			s._clickDown = false
			for i = 1, select("#", ...) do
				local v = tostring(select(i, ...) or ""):lower()
				if v:find("down") then s._clickDown = true end
			end
			if origRFC then return origRFC(s, ...) end
		end
		function m.SetHitRectInsets(s, l, r, t, b)
			s.hitInsets = { l or 0, r or 0, t or 0, b or 0 }
		end
		function m.GetHitRectInsets(s)
			local h = s.hitInsets
			if h then return h[1], h[2], h[3], h[4] end
			return 0, 0, 0, 0
		end
	end
end

function _UI_FOCUSED_EDITBOX()
	for i = #FRAMES, 1, -1 do
		local f = FRAMES[i]
		if f and f.kind == "EditBox" and f.HasFocus and f:HasFocus() and f:IsVisible() then
			return f
		end
	end
	return nil
end

function _UI_SWITCH_FOCUS_L2R2(dir)
	if _UI_MOUSE then return false end
	local w = WC and WC.Companion and WC.Companion.window and WC.Companion.window()
	local p = WC and WC.Panel and WC.Panel.Frame and WC.Panel.Frame()
	if not (w and w:IsShown()) then return false end
	if not (p and p:IsShown()) then
		GamepadMode.FrameControlsManager:SetFocus(w)
		return true
	end
	local cur = GamepadMode.FrameControlsManager:GetFocusedFrame()
	local want
	if dir == "L2" then
		want = (cur == p) and w or w
	elseif dir == "R2" then
		want = (cur == w) and p or p
	else
		want = (cur == p) and w or p
	end
	if want ~= cur then
		GamepadMode.FrameControlsManager:SetFocus(want)
		if WC.Panel and WC.Panel.Draw then pcall(WC.Panel.Draw) end
		if WC.Window and WC.Window.RefreshTabs then pcall(WC.Window.RefreshTabs, w) end
	end
	return true
end
"""


def _point_in_rect(
    wx: float,
    wy: float,
    rect: SolvedRect,
    hit_insets: Optional[Tuple[float, float, float, float]] = None,
) -> bool:
    if not rect.visible or rect.eff_alpha <= 0.001:
        return False
    l, b, r, t = rect.left, rect.bottom, rect.right, rect.top
    if hit_insets is not None:
        il, ir, it, ib = hit_insets
        sc = rect.eff_scale
        l += il * sc
        r -= ir * sc
        t -= it * sc
        b += ib * sc
    if r <= l or t <= b:
        return False
    if not (l <= wx <= r and b <= wy <= t):
        return False
    if rect.clip_rect is not None:
        cl, cb, cr, ct = rect.clip_rect
        if not (cl <= wx <= cr and cb <= wy <= ct):
            return False
    return True


def _frame_accepts_mouse(f: Any) -> bool:
    kind = str(f.kind or "Frame")
    if kind in ("Texture", "FontString", "Line", "AnimationGroup", "Animation", "Font", "MaskTexture"):
        return False
    if f.mouseEnabled is not None:
        return bool(f.mouseEnabled)
    if kind in ("Button", "CheckButton", "EditBox", "Slider"):
        return True
    scripts = f.scripts
    if scripts is not None:
        for sname in ("OnClick", "OnMouseDown", "OnMouseUp", "OnEnter", "OnLeave", "OnDragStart"):
            if scripts[sname] is not None:
                return True
    return False


def _hit_insets_of(f: Any) -> Optional[Tuple[float, float, float, float]]:
    hi = f.hitInsets
    if hi is None:
        return None
    try:
        return (float(hi[1] or 0.0), float(hi[2] or 0.0), float(hi[3] or 0.0), float(hi[4] or 0.0))
    except Exception:
        return None


class InputController:
    """Live mouse, keyboard, controller pad, hold-clock & frame inspector bound to a CompanionSession."""

    def __init__(self, session: CompanionSession):
        self.session = session
        self.lua = session.lua
        self.bridge = session.bridge
        self.lua.execute(_INPUT_HELPERS_LUA, name="@input_helpers.lua")

        self.cursor_sx: float = 0.0
        self.cursor_sy: float = 0.0
        self.hovered_id: Optional[int] = None
        self.pressed_id: Optional[int] = None
        self.pressed_button: Optional[str] = None
        self.dragging_id: Optional[int] = None
        self._last_click_time: float = 0.0
        self._last_click_id: Optional[int] = None
        self._last_click_pos: Tuple[float, float] = (0.0, 0.0)
        self._held_pad: Optional[str] = None

    def _to_wow(self, sx: float, sy: float) -> Tuple[float, float]:
        return float(sx), float(self.session.screen_h) - float(sy)

    def hit_stack(self, sx: float, sy: float, include_regions: bool = False) -> List[Tuple[int, Any, SolvedRect]]:
        """Return visible frames (or frames+regions) containing screen (sx, sy) in reverse draw order (topmost first)."""
        solved = self.bridge.ensure_layout()
        wx, wy = self._to_wow(sx, sy)
        g = self.lua.globals()
        frames_tbl = g.FRAMES
        n_frames = len(frames_tbl)
        root_id = self.bridge.root_id

        candidates: List[Tuple[int, int, int, int, Any, SolvedRect]] = []
        for nid in range(1, n_frames + 1):
            if nid == root_id:
                continue
            r = solved.get(nid)
            if not r or not r.visible or r.eff_alpha <= 0.001:
                continue
            f = frames_tbl[nid]
            kind = str(f.kind or "Frame")
            if kind in ("AnimationGroup", "Animation", "Font", "MaskTexture", "GameTooltip"):
                continue
            is_region = kind in ("Texture", "FontString", "Line")
            if is_region and not include_regions:
                continue
            if not is_region and not include_regions and not _frame_accepts_mouse(f):
                continue
            insets = None if is_region else _hit_insets_of(f)
            if not _point_in_rect(wx, wy, r, insets):
                continue
            owner = f.parent if is_region and f.parent is not None else f
            strata = str(owner.GetFrameStrata(owner) or "MEDIUM").upper()
            srank = STRATA_ORDER.get(strata, 3)
            level = int(owner.GetFrameLevel(owner) or 1)
            # Regions draw after their parent frame backdrop -> rank slightly above parent frame
            reg_boost = 1 if is_region else 0
            candidates.append((srank, level, reg_boost, nid, f, r))

        candidates.sort(key=lambda t: (t[0], t[1], t[2], t[3]), reverse=True)
        return [(c[3], c[4], c[5]) for c in candidates]

    def hit_test(self, sx: float, sy: float) -> Optional[Tuple[int, Any, SolvedRect]]:
        """Return topmost mouse-enabled frame at screen (sx, sy), or None."""
        stack = self.hit_stack(sx, sy, include_regions=False)
        return stack[0] if stack else None

    def _update_lua_cursor_and_foci(self, sx: float, sy: float, stack: List[Tuple[int, Any, SolvedRect]]) -> None:
        wx, wy = self._to_wow(sx, sy)
        pr = max(1e-4, float(getattr(self.bridge.solver, "pixel_ratio", 1.0)))
        g = self.lua.globals()
        g._UI_CURSOR_X = wx / pr
        g._UI_CURSOR_Y = wy / pr
        foci = self.lua.table()
        for idx, (_nid, f, _r) in enumerate(stack, start=1):
            foci[idx] = f
        g._UI_MOUSE_FOCI = foci

    def _set_modifiers(self, shift: bool = False, ctrl: bool = False, alt: bool = False) -> None:
        g = self.lua.globals()
        g._UI_SHIFT = bool(shift)
        g._UI_CTRL = bool(ctrl)
        g._UI_ALT = bool(alt)

    def mouse_move(self, sx: float, sy: float, shift: bool = False, ctrl: bool = False, alt: bool = False) -> Optional[int]:
        """Move cursor to screen (sx, sy), firing paired OnLeave/OnEnter and updating IsMouseOver/GameTooltip."""
        self.cursor_sx, self.cursor_sy = float(sx), float(sy)
        self._set_modifiers(shift, ctrl, alt)
        stack = self.hit_stack(sx, sy, include_regions=False)
        self._update_lua_cursor_and_foci(sx, sy, stack)

        top_id = stack[0][0] if stack else None
        top_f = stack[0][1] if stack else None
        g = self.lua.globals()

        if top_id != self.hovered_id:
            if self.hovered_id is not None:
                prev_f = g.FRAMES[self.hovered_id]
                if prev_f is not None:
                    self._trigger_safe(prev_f, "OnLeave")
            self.hovered_id = top_id
            if top_f is not None:
                self._trigger_safe(top_f, "OnEnter")

        # Tick one short frame so OnUpdate hover/chart/drag listeners react
        self.session.tick(1.0 / 60.0, steps=2)
        return top_id

    def mouse_down(
        self,
        sx: float,
        sy: float,
        button: str = "LeftButton",
        shift: bool = False,
        ctrl: bool = False,
        alt: bool = False,
    ) -> Optional[int]:
        self._set_modifiers(shift, ctrl, alt)
        top_id = self.mouse_move(sx, sy, shift=shift, ctrl=ctrl, alt=alt)
        g = self.lua.globals()

        # Dismiss open MenuUtil popup if clicking outside it
        active_menu = g._UI_ACTIVE_MENU
        if active_menu is not None and active_menu.IsShown(active_menu):
            menu_id = int(g.MADEAT(active_menu) or 0)
            mr = self.bridge.solved.get(menu_id)
            wx, wy = self._to_wow(sx, sy)
            if mr is None or not _point_in_rect(wx, wy, mr):
                active_menu.Hide(active_menu)
                g._UI_ACTIVE_MENU = None

        self.pressed_id = top_id
        self.pressed_button = button
        if top_id is not None:
            f = g.FRAMES[top_id]
            if f is not None:
                if str(f.kind) == "EditBox":
                    f.SetFocus(f)
                self._trigger_safe(f, "OnMouseDown", button)
                if f.scripts is not None and f.scripts["OnDragStart"] is not None:
                    self.dragging_id = top_id
                    self._trigger_safe(f, "OnDragStart", button)
        self.session.tick(1.0 / 60.0, steps=2)
        return top_id

    def mouse_up(
        self,
        sx: float,
        sy: float,
        button: str = "LeftButton",
        shift: bool = False,
        ctrl: bool = False,
        alt: bool = False,
    ) -> Optional[int]:
        self._set_modifiers(shift, ctrl, alt)
        top_id = self.mouse_move(sx, sy, shift=shift, ctrl=ctrl, alt=alt)
        g = self.lua.globals()

        if self.dragging_id is not None:
            df = g.FRAMES[self.dragging_id]
            if df is not None:
                self._trigger_safe(df, "OnDragStop")
            self.dragging_id = None

        pid = self.pressed_id
        self.pressed_id = None
        self.pressed_button = None

        if pid is not None:
            pf = g.FRAMES[pid]
            if pf is not None:
                inside = (top_id == pid)
                self._trigger_safe(pf, "OnMouseUp", button, inside)
                if inside:
                    now = time.perf_counter()
                    dx = sx - self._last_click_pos[0]
                    dy = sy - self._last_click_pos[1]
                    is_double = (
                        button == "LeftButton"
                        and self._last_click_id == pid
                        and (now - self._last_click_time) <= 0.35
                        and (dx * dx + dy * dy) <= 25.0
                    )
                    if is_double and pf.scripts is not None and pf.scripts["OnDoubleClick"] is not None:
                        self._trigger_safe(pf, "OnDoubleClick", button)
                        self._last_click_id = None
                    else:
                        g._UI_FIRE_BUTTON_CLICK(pf, button, False)
                        self._last_click_time = now
                        self._last_click_id = pid
                        self._last_click_pos = (sx, sy)
        self.session.tick(1.0 / 60.0, steps=3)
        return top_id

    def click(
        self,
        sx: float,
        sy: float,
        button: str = "LeftButton",
        shift: bool = False,
        ctrl: bool = False,
        alt: bool = False,
    ) -> Optional[int]:
        self.mouse_down(sx, sy, button=button, shift=shift, ctrl=ctrl, alt=alt)
        return self.mouse_up(sx, sy, button=button, shift=shift, ctrl=ctrl, alt=alt)

    def double_click(self, sx: float, sy: float, button: str = "LeftButton") -> Optional[int]:
        self.click(sx, sy, button=button)
        return self.click(sx, sy, button=button)

    def mouse_wheel(self, sx: float, sy: float, delta: int) -> bool:
        """Dispatch OnMouseWheel up the parent chain from (sx, sy), then re-hover under pointer."""
        self.mouse_move(sx, sy)
        stack = self.hit_stack(sx, sy, include_regions=False)
        # Walk up parent chains of hit frames looking for an OnMouseWheel handler
        seen = set()
        g = self.lua.globals()
        handled = False
        for _nid, f, _r in stack:
            cur = f
            while cur is not None:
                cid = int(g.MADEAT(cur) or 0)
                if cid in seen:
                    break
                seen.add(cid)
                if cur.scripts is not None and cur.scripts["OnMouseWheel"] is not None:
                    self._trigger_safe(cur, "OnMouseWheel", int(delta))
                    handled = True
                    break
                cur = cur.parent
            if handled:
                break
        self.session.tick(1.0 / 60.0, steps=3)
        # Scroll-under-pointer re-hover
        self.mouse_move(sx, sy)
        return handled

    def key_down(
        self,
        key: str,
        text: str = "",
        shift: bool = False,
        ctrl: bool = False,
        alt: bool = False,
    ) -> bool:
        """Dispatch keyboard input to focused EditBox (or focused window frame)."""
        self._set_modifiers(shift, ctrl, alt)
        g = self.lua.globals()
        eb = g._UI_FOCUSED_EDITBOX()
        k = str(key or "")
        ku = k.upper()

        if eb is not None:
            if ku in ("ESCAPE", "ESC"):
                self._trigger_safe(eb, "OnEscapePressed")
            elif ku in ("ENTER", "RETURN"):
                self._trigger_safe(eb, "OnEnterPressed")
            elif ku == "TAB":
                self._trigger_safe(eb, "OnTabPressed")
            elif ku in ("BACKSPACE", "BACK"):
                cur = str(eb.GetText(eb) or "")
                eb.SetText(eb, cur[:-1])
                self._trigger_safe(eb, "OnTextChanged", True)
            elif ku in ("DELETE", "DEL"):
                eb.SetText(eb, "")
                self._trigger_safe(eb, "OnTextChanged", True)
            elif text and len(text) == 1 and ord(text) >= 32:
                cur = str(eb.GetText(eb) or "")
                eb.SetText(eb, cur + text)
                self._trigger_safe(eb, "OnChar", text)
                self._trigger_safe(eb, "OnTextChanged", True)
            elif len(k) == 1 and ord(k) >= 32 and not ctrl and not alt:
                ch = k.upper() if shift else k
                cur = str(eb.GetText(eb) or "")
                eb.SetText(eb, cur + ch)
                self._trigger_safe(eb, "OnChar", ch)
                self._trigger_safe(eb, "OnTextChanged", True)
            else:
                self._trigger_safe(eb, "OnKeyDown", ku)
            self.session.tick(1.0 / 60.0, steps=3)
            return True

        # Non-EditBox keyboard shortcuts
        if ku in ("ESCAPE", "ESC"):
            active_menu = g._UI_ACTIVE_MENU
            if active_menu is not None and active_menu.IsShown(active_menu):
                active_menu.Hide(active_menu)
                g._UI_ACTIVE_MENU = None
                self.session.tick(1.0 / 60.0, steps=2)
                return True
        focused = g.GamepadMode.FrameControlsManager.GetFocusedFrame(g.GamepadMode.FrameControlsManager)
        target = focused or self.session.window_frame()
        if target is not None and target.scripts is not None and target.scripts["OnKeyDown"] is not None:
            self._trigger_safe(target, "OnKeyDown", ku)
            self.session.tick(1.0 / 60.0, steps=2)
            return True
        return False

    def type_text(self, s: str) -> bool:
        """Type a string character-by-character into the focused EditBox."""
        ok = False
        for ch in s:
            ok = self.key_down(ch, text=ch) or ok
        return ok

    def pad_down(self, button: str) -> bool:
        """Press a controller button down (drives real WindowKeys WCWin* buttons & L2/R2 focus)."""
        key = str(button or "").upper()
        g = self.lua.globals()
        if key in ("L2", "PADLTRIGGER", "LT"):
            ok = bool(g._UI_SWITCH_FOCUS_L2R2("L2"))
            self.session.tick(1.0 / 60.0, steps=3)
            return ok
        if key in ("R2", "PADRTRIGGER", "RT"):
            ok = bool(g._UI_SWITCH_FOCUS_L2R2("R2"))
            self.session.tick(1.0 / 60.0, steps=3)
            return ok

        bname = PAD_BUTTON_MAP.get(key)
        if not bname:
            return False
        btn = g[bname]
        if btn is None:
            return False
        self._held_pad = key
        # Ensure controller mode focus is valid
        if self.session.mode == "controller":
            w = self.session.window_frame()
            fcm = g.GamepadMode.FrameControlsManager
            if w is not None and fcm.GetFocusedFrame(fcm) is None:
                fcm.SetFocus(fcm, w)
        g._UI_FIRE_BUTTON_CLICK(btn, "LeftButton", True)
        self.session.tick(1.0 / 60.0, steps=2)
        return True

    def pad_up(self, button: str) -> bool:
        """Release a controller button (completes armed holds / Cross press / D-pad hold)."""
        key = str(button or "").upper()
        if key in ("L2", "PADLTRIGGER", "LT", "R2", "PADRTRIGGER", "RT"):
            return True
        bname = PAD_BUTTON_MAP.get(key)
        if not bname:
            return False
        g = self.lua.globals()
        btn = g[bname]
        if btn is None:
            return False
        self._held_pad = None
        g._UI_FIRE_BUTTON_CLICK(btn, "LeftButton", False)
        self.session.tick(1.0 / 60.0, steps=4)
        return True

    def pad_press(self, button: str, hold_s: float = 0.0) -> bool:
        """Press, optionally hold for `hold_s` seconds on the 60 Hz clock, and release a controller button."""
        ok = self.pad_down(button)
        if not ok:
            return False
        if hold_s > 0.0:
            self.step_clock(hold_s)
        return self.pad_up(button)

    def step_clock(self, duration_s: float, hz: int = 60) -> None:
        """Advance live game & motion clock in smooth 60 Hz frames (drives holds, eases, repeats)."""
        dt = 1.0 / float(max(10, hz))
        steps = max(1, int(round(duration_s / dt)))
        g = self.lua.globals()
        for _ in range(steps):
            g.TICK(dt, True)
            self.lua.execute(f"if WC and WC.Motion and WC.Motion.Step then WC.Motion.Step({dt}) end")
        self.bridge.ensure_layout()

    def inspect_at(self, sx: float, sy: float) -> Dict[str, Any]:
        """Frame Inspector: return full hit stack & metadata at screen pixel (sx, sy)."""
        stack = self.hit_stack(sx, sy, include_regions=True)
        wx, wy = self._to_wow(sx, sy)
        sh = self.session.screen_h
        g = self.lua.globals()
        entries: List[Dict[str, Any]] = []
        for nid, f, r in stack[:25]:
            kind = str(f.kind or "Frame")
            owner = f.parent if kind in ("Texture", "FontString", "Line") and f.parent is not None else f
            sx0, sy0, sx1, sy1 = r.to_screen_box(sh)
            anchors = []
            if f.allPoints:
                anchors.append("ALL_POINTS")
            elif f.points is not None:
                for i in range(1, len(f.points) + 1):
                    pt = f.points[i]
                    anchors.append(str(pt[1] or "CENTER"))
            info: Dict[str, Any] = {
                "id": nid,
                "name": str(f.name or ""),
                "kind": kind,
                "strata": str(owner.GetFrameStrata(owner) or "MEDIUM"),
                "level": int(owner.GetFrameLevel(owner) or 1),
                "layer": str(f.drawLayer or "") if kind in ("Texture", "FontString", "Line") else "",
                "alpha": round(r.eff_alpha, 3),
                "mouse": _frame_accepts_mouse(f),
                "wow_rect": [round(r.left, 1), round(r.bottom, 1), round(r.width, 1), round(r.height, 1)],
                "screen_box": [round(sx0, 1), round(sy0, 1), round(sx1, 1), round(sy1, 1)],
                "clip_rect": [round(v, 1) for v in r.clip_rect] if r.clip_rect else None,
                "anchors": anchors,
            }
            if kind == "FontString":
                info["text"] = str(f.text or "")[:80]
                info["font"] = str(f.font or f.fontFile or "")
            elif kind == "Texture":
                info["asset"] = str(f.atlas or f.texture or ("color" if f.colour is not None else ""))
            entries.append(info)
        return {
            "screen_xy": [round(sx, 1), round(sy, 1)],
            "wow_xy": [round(wx, 1), round(wy, 1)],
            "count": len(entries),
            "stack": entries,
        }

    def _trigger_safe(self, frame: Any, script: str, *args: Any) -> None:
        g = self.lua.globals()
        try:
            g.TRIGGER(frame, script, *args)
        except Exception as exc:
            errs = g.LUA_ERRORS
            if errs is not None:
                errs[len(errs) + 1] = f"{script}: {exc}"
