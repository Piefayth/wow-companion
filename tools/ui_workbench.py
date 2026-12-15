"""Interactive 1:1 Offline WoW Companion UI Hot-Reload Browser Workbench.

Zero third-party web dependencies (pure Python stdlib http.server + pure HTML5/JS).
Runs the real WoW Companion addon Lua against real CASC fonts, textures, atlases,
and SavedVariables/fixtures with live mouse, keyboard, controller pad (incl. 0.8s holds),
Combat Lockdown toggle, S/M/L/custom resize, Frame Inspector, auto hot-reload (< 500 ms),
and optional --compare side-by-side A/B + pixel-diff overlay against another worktree.

Usage:
    python -I tools/guard.py tools/ui_workbench.py --port 8765
    python -I tools/guard.py tools/ui_workbench.py --port 8765 --compare S:\\github\\wow-companion
"""
from __future__ import annotations

import argparse
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import io
import json
import os
import sys
import threading
import time
from typing import Any, Dict, List, Optional, Tuple
from urllib.parse import parse_qs, urlparse
import webbrowser

import numpy as np
from PIL import Image

_TOOLS = os.path.dirname(os.path.abspath(__file__))
if _TOOLS not in sys.path:
    sys.path.insert(0, _TOOLS)

from ui_render.assets import AssetStore, get_store  # noqa: E402
from ui_render.input import InputController  # noqa: E402
from ui_render.scenes import ALL_SCREENS, SIZE_PRESETS, CompanionSession, WORKTREE_ROOT, parse_display_spec  # noqa: E402

THINK_DIR = os.environ.get("WC_UI_THINK_DIR", r"S:\wc-think\offline-ui-goal")
SNAPSHOT_DIR = os.path.join(THINK_DIR, "proof", "snapshots")


def _png_bytes(img: Image.Image) -> bytes:
    buf = io.BytesIO()
    img.save(buf, format="PNG", compress_level=1)
    return buf.getvalue()


def _pixel_diff_png(img_a: Image.Image, img_b: Image.Image) -> Tuple[bytes, float]:
    """Build a red-highlighted pixel diff overlay PNG and return (png_bytes, diff_percent)."""
    a = np.asarray(img_a.convert("RGBA"), dtype=np.uint8)
    b = np.asarray(img_b.convert("RGBA"), dtype=np.uint8)
    if a.shape != b.shape:
        img_b = img_b.resize(img_a.size, Image.Resampling.NEAREST)
        b = np.asarray(img_b.convert("RGBA"), dtype=np.uint8)
    delta = np.abs(a.astype(np.int16) - b.astype(np.int16)).max(axis=-1)
    mask = delta > 4
    diff_pct = round(float(mask.mean()) * 100.0, 3)
    out = (a.astype(np.float32) * 0.35).astype(np.uint8)
    out[..., 3] = 255
    out[mask, 0] = 255
    out[mask, 1] = 48
    out[mask, 2] = 64
    out[mask, 3] = 255
    return _png_bytes(Image.fromarray(out, "RGBA")), diff_pct


def _scan_addon_mtimes(worktree: str) -> Dict[str, float]:
    out: Dict[str, float] = {}
    addon_root = os.path.join(worktree, "addon")
    if not os.path.isdir(addon_root):
        return out
    for dirpath, _dirnames, filenames in os.walk(addon_root):
        for fn in filenames:
            if fn.endswith(".lua"):
                fp = os.path.join(dirpath, fn)
                try:
                    out[fp] = os.path.getmtime(fp)
                except OSError:
                    pass
    return out


class WorkbenchApp:
    """Thread-safe live UI session + auto hot-reloader + optional A/B compare worktree."""

    def __init__(
        self,
        worktree: str = WORKTREE_ROOT,
        compare_worktree: Optional[str] = None,
        screen: str = "compendium:home",
        size: str = "medium",
        mode: str = "controller",
        screen_w: int = 1280,
        screen_h: int = 800,
        ui_scale: float = 1.0,
        hidpi: bool = False,
        use_real_saves: bool = False,
        watch: bool = True,
    ):
        self.worktree = os.path.abspath(worktree)
        self.compare_worktree = os.path.abspath(compare_worktree) if compare_worktree else None
        self.lock = threading.Lock()
        self.assets: AssetStore = get_store()

        self.session = CompanionSession(
            worktree_root=self.worktree,
            screen_w=screen_w,
            screen_h=screen_h,
            ui_scale=ui_scale,
            hidpi=hidpi,
            size=size,
            mode=mode,
            use_real_saves=use_real_saves,
            assets=self.assets,
        )
        self.input = InputController(self.session)
        self.session.goto(screen)

        self.compare_session: Optional[CompanionSession] = None
        self.compare_input: Optional[InputController] = None
        if self.compare_worktree and os.path.isdir(os.path.join(self.compare_worktree, "addon")):
            self.assets.add_addon_root(os.path.join(self.compare_worktree, "addon"), fallback=True)
            self.compare_session = CompanionSession(
                worktree_root=self.compare_worktree,
                screen_w=screen_w,
                screen_h=screen_h,
                ui_scale=ui_scale,
                hidpi=hidpi,
                size=size,
                mode=mode,
                use_real_saves=use_real_saves,
                assets=self.assets,
            )
            self.compare_input = InputController(self.compare_session)
            self.compare_session.goto(screen)

        self.frame_seq = 1
        self.last_render_ms = 0.0
        self.last_hot_reload_ms = 0.0
        self.last_reload_files: List[str] = []
        self.last_diff_pct = 0.0
        self._cached_seq = -1
        self._cached_main_img: Optional[Image.Image] = None
        self._cached_main_png: Optional[bytes] = None
        self._cached_cmp_png: Optional[bytes] = None
        self._cached_diff_png: Optional[bytes] = None

        self._stop_watch = threading.Event()
        self._mtimes = _scan_addon_mtimes(self.worktree)
        self._watcher: Optional[threading.Thread] = None
        if watch:
            self._watcher = threading.Thread(target=self._watch_loop, daemon=True)
            self._watcher.start()

    def stop(self) -> None:
        self._stop_watch.set()

    def _bump(self) -> None:
        self.frame_seq += 1

    def _watch_loop(self) -> None:
        while not self._stop_watch.wait(0.2):
            cur = _scan_addon_mtimes(self.worktree)
            changed = [fp for fp, mt in cur.items() if self._mtimes.get(fp) != mt]
            self._mtimes = cur
            if changed:
                self.hot_reload(changed)

    def hot_reload(self, files: Optional[List[str]] = None) -> Dict[str, Any]:
        with self.lock:
            t0 = time.perf_counter()
            targets = files or []
            if not targets:
                cur = _scan_addon_mtimes(self.worktree)
                targets = [fp for fp, mt in cur.items() if self._mtimes.get(fp) != mt]
                self._mtimes = cur
            errs = self.session.hot_reload_files(targets)
            self.last_hot_reload_ms = round((time.perf_counter() - t0) * 1000.0, 1)
            self.last_reload_files = [os.path.relpath(p, self.worktree).replace("\\", "/") for p in targets]
            self._bump()
            return {
                "reloaded": self.last_reload_files,
                "hot_reload_ms": self.last_hot_reload_ms,
                "errors": errs,
            }

    def _render_locked(self) -> None:
        if self._cached_seq == self.frame_seq and self._cached_main_png is not None:
            return
        t0 = time.perf_counter()
        img = self.session.render(crop_window=False)
        png = _png_bytes(img)
        self.last_render_ms = round((time.perf_counter() - t0) * 1000.0, 1)
        self._cached_main_img = img
        self._cached_main_png = png
        if self.compare_session is not None:
            cimg = self.compare_session.render(crop_window=False)
            self._cached_cmp_png = _png_bytes(cimg)
            self._cached_diff_png, self.last_diff_pct = _pixel_diff_png(img, cimg)
        else:
            self._cached_cmp_png = None
            self._cached_diff_png = None
            self.last_diff_pct = 0.0
        self._cached_seq = self.frame_seq

    def get_frame(self, which: str = "main", crop: bool = False) -> Tuple[bytes, int, float]:
        with self.lock:
            self._render_locked()
            if crop and which == "main":
                img = self.session.render(crop_window=True, pad=20)
                return _png_bytes(img), self.frame_seq, self.last_render_ms
            if which == "compare" and self._cached_cmp_png is not None:
                return self._cached_cmp_png, self.frame_seq, self.last_render_ms
            if which == "diff" and self._cached_diff_png is not None:
                return self._cached_diff_png, self.frame_seq, self.last_render_ms
            return self._cached_main_png or b"", self.frame_seq, self.last_render_ms

    def get_state(self) -> Dict[str, Any]:
        with self.lock:
            self._render_locked()
            s = self.session
            audit = s.bridge.audit()
            live = s.lua.execute(r"""
                local w = WC and WC.Companion and WC.Companion.built and WC.Companion.built()
                local tab = w and w.currentTab or 0
                local compTop = HarvestChecklist and HarvestChecklist.BookNav and HarvestChecklist.BookNav:Top()
                local compId = compTop and compTop.place and compTop.place.id or ""
                local cTool = WC and WC.AuctionBuying and WC.AuctionBuying.Tool and WC.AuctionBuying.Tool()
                local cTop = cTool and cTool:Top()
                local cName = cTop and (cTop.title or cTop.name or cTop.key) or ""
                local panelOpen = WC and WC.Panel and WC.Panel.IsOpen and WC.Panel.IsOpen() or false
                local panelFocused = WC and WC.Panel and WC.Panel.Focused and WC.Panel.Focused() or false
                local menuOpen = (WC and WC.ConvMenu and WC.ConvMenu.Open and WC.ConvMenu.Open()) or (_UI_ACTIVE_MENU ~= nil and _UI_ACTIVE_MENU:IsShown()) or false
                local tipShown = GameTooltip and GameTooltip:IsShown() or false
                local query = HarvestChecklist and HarvestChecklist.BookIndex and HarvestChecklist.BookIndex.query or ""
                local buyQuery = WC and WC.AuctionBuying and WC.AuctionBuying.query or ""
                local posted = _UI_POSTED and #_UI_POSTED or 0
                local bought = _UI_BOUGHT and #_UI_BOUGHT or 0
                local eb = _UI_FOCUSED_EDITBOX and _UI_FOCUSED_EDITBOX()
                local ebText = eb and eb:GetText() or ""
                local wl, wb, ww, wh = 0, 0, 0, 0
                if w then wl, wb, ww, wh = w:GetRect() end
                return {
                    tab = tab, comp_top = compId, counter_top = tostring(cName),
                    panel_open = panelOpen, panel_focused = panelFocused,
                    menu_open = menuOpen, tooltip_shown = tipShown,
                    comp_query = tostring(query or ""), buy_query = tostring(buyQuery or ""),
                    posted_count = posted, bought_count = bought,
                    focused_editbox = eb ~= nil, editbox_text = tostring(ebText or ""),
                    win_w = math.floor((ww or 0) + 0.5), win_h = math.floor((wh or 0) + 0.5),
                }
            """)
            return {
                "screen": s.current_screen,
                "size": s.size_name,
                "mode": s.mode,
                "combat": s.combat,
                "real_saves": s.use_real_saves,
                "canvas_size": [s.screen_w, s.screen_h],
                "ui_scale": s.ui_scale,
                "pixel_ratio": round(s.pixel_ratio, 4),
                "hidpi": s.hidpi,
                "frame_seq": self.frame_seq,
                "boot_ms": s.boot_ms,
                "render_ms": self.last_render_ms,
                "hot_reload_ms": self.last_hot_reload_ms,
                "last_reload_files": self.last_reload_files,
                "compare_enabled": self.compare_session is not None,
                "compare_worktree": self.compare_worktree or "",
                "diff_pct": self.last_diff_pct,
                "missing_assets": len(self.assets.missing_textures) + len(self.assets.missing_atlases) + len(self.assets.missing_fonts),
                "overlaps": audit["overlap_count"],
                "overflows": audit["overflow_count"],
                "visible_fontstrings": audit["visible_fontstrings"],
                "lua_error_count": len(s.lua_errors()),
                "lua_errors": s.lua_errors()[:10],
                "screens": ALL_SCREENS,
                "live": {k: live[k] for k in live},
            }

    def goto(self, screen: str) -> Dict[str, Any]:
        with self.lock:
            self.session.goto(screen)
            if self.compare_session is not None:
                self.compare_session.goto(screen)
            self._bump()
        return self.get_state()

    def set_size(self, size: Any) -> Dict[str, Any]:
        with self.lock:
            self.session.set_size(size)
            if self.compare_session is not None:
                self.compare_session.set_size(size)
            self._bump()
        return self.get_state()

    def set_mode(self, mode: str) -> Dict[str, Any]:
        with self.lock:
            self.session.set_mode(mode)
            if self.compare_session is not None:
                self.compare_session.set_mode(mode)
            self._bump()
        return self.get_state()

    def set_combat(self, combat: bool) -> Dict[str, Any]:
        with self.lock:
            self.session.set_combat(combat)
            if self.compare_session is not None:
                self.compare_session.set_combat(combat)
            self._bump()
        return self.get_state()

    def set_display(
        self,
        screen_w: int,
        screen_h: int,
        ui_scale: float = 1.0,
        hidpi: bool = True,
    ) -> Dict[str, Any]:
        with self.lock:
            self.session.set_display(screen_w, screen_h, ui_scale=ui_scale, hidpi=hidpi)
            if self.compare_session is not None:
                self.compare_session.set_display(screen_w, screen_h, ui_scale=ui_scale, hidpi=hidpi)
            self._bump()
        return self.get_state()

    def set_real_saves(self, use_real_saves: bool) -> Dict[str, Any]:
        with self.lock:
            scr = self.session.current_screen
            sz = self.session.size_name
            md = self.session.mode
            sw, sh = self.session.screen_w, self.session.screen_h
            sc, hd = self.session.ui_scale, self.session.hidpi
            self.session = CompanionSession(
                worktree_root=self.worktree,
                screen_w=sw,
                screen_h=sh,
                ui_scale=sc,
                hidpi=hd,
                size=sz,
                mode=md,
                use_real_saves=bool(use_real_saves),
                assets=self.assets,
            )
            self.input = InputController(self.session)
            self.session.goto(scr)
            self._bump()
        return self.get_state()

    def handle_mouse(self, payload: Dict[str, Any]) -> Dict[str, Any]:
        action = str(payload.get("action", "move")).lower()
        x = float(payload.get("x", 0))
        y = float(payload.get("y", 0))
        btn = str(payload.get("button", "LeftButton"))
        shift = bool(payload.get("shift", False))
        ctrl = bool(payload.get("ctrl", False))
        alt = bool(payload.get("alt", False))
        delta = int(payload.get("delta", 0))

        def _dispatch(inp: InputController) -> None:
            if action == "move":
                inp.mouse_move(x, y, shift=shift, ctrl=ctrl, alt=alt)
            elif action == "down":
                inp.mouse_down(x, y, button=btn, shift=shift, ctrl=ctrl, alt=alt)
            elif action == "up":
                inp.mouse_up(x, y, button=btn, shift=shift, ctrl=ctrl, alt=alt)
            elif action == "click":
                inp.click(x, y, button=btn, shift=shift, ctrl=ctrl, alt=alt)
            elif action == "dblclick":
                inp.double_click(x, y, button=btn)
            elif action == "wheel":
                inp.mouse_wheel(x, y, delta=delta)

        with self.lock:
            _dispatch(self.input)
            if self.compare_input is not None:
                _dispatch(self.compare_input)
            self._bump()
        return self.get_state()

    def handle_key(self, payload: Dict[str, Any]) -> Dict[str, Any]:
        key = str(payload.get("key", ""))
        text = str(payload.get("text", ""))
        shift = bool(payload.get("shift", False))
        ctrl = bool(payload.get("ctrl", False))
        alt = bool(payload.get("alt", False))
        with self.lock:
            if text and len(text) > 1 and not key:
                self.input.type_text(text)
                if self.compare_input is not None:
                    self.compare_input.type_text(text)
            else:
                self.input.key_down(key, text=text, shift=shift, ctrl=ctrl, alt=alt)
                if self.compare_input is not None:
                    self.compare_input.key_down(key, text=text, shift=shift, ctrl=ctrl, alt=alt)
            self._bump()
        return self.get_state()

    def handle_pad(self, payload: Dict[str, Any]) -> Dict[str, Any]:
        button = str(payload.get("button", ""))
        action = str(payload.get("action", "press")).lower()
        hold_s = float(payload.get("hold_s", 0.0))

        def _dispatch(inp: InputController) -> None:
            if action == "down":
                inp.pad_down(button)
            elif action == "up":
                inp.pad_up(button)
            else:
                inp.pad_press(button, hold_s=hold_s)

        with self.lock:
            _dispatch(self.input)
            if self.compare_input is not None:
                _dispatch(self.compare_input)
            self._bump()
        return self.get_state()

    def handle_tick(self, seconds: float) -> Dict[str, Any]:
        with self.lock:
            self.input.step_clock(max(0.01, min(5.0, float(seconds))))
            if self.compare_input is not None:
                self.compare_input.step_clock(max(0.01, min(5.0, float(seconds))))
            self._bump()
        return self.get_state()

    def inspect(self, x: float, y: float) -> Dict[str, Any]:
        with self.lock:
            return self.input.inspect_at(x, y)

    def save_snapshot(self, name: str = "") -> Dict[str, Any]:
        with self.lock:
            os.makedirs(SNAPSHOT_DIR, exist_ok=True)
            stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
            safe = "".join(c if c.isalnum() or c in "-_" else "_" for c in (name or self.session.current_screen))
            out_path = os.path.join(SNAPSHOT_DIR, f"{safe}_{self.session.size_name}_{self.session.mode}_{stamp}.png")
            img = self.session.render(crop_window=True, pad=20)
            img.save(out_path)
            return {"saved": out_path, "size": list(img.size)}


_INDEX_HTML = r"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>WoW Companion Offline UI Workbench</title>
<style>
* { box-sizing: border-box; }
body { margin: 0; background: #0b0d12; color: #e5dcc5; font: 13px/1.4 system-ui, -apple-system, sans-serif; display: flex; flex-direction: column; height: 100vh; overflow: hidden; }
header { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; padding: 6px 10px; background: #141821; border-bottom: 1px solid #3c3222; }
header .brand { font-weight: 700; color: #f0c96a; margin-right: 6px; letter-spacing: 0.3px; }
select, button, input[type=number] { background: #1e2430; color: #ece2c8; border: 1px solid #52432a; border-radius: 4px; padding: 4px 8px; font-size: 12px; cursor: pointer; }
button:hover { background: #2c3445; border-color: #c8a24c; }
button.active { background: #4a3a1d; border-color: #f0c96a; color: #ffe7a3; }
button.danger.active { background: #5a1f1f; border-color: #f06a6a; color: #ffd4d4; }
.pill { padding: 3px 7px; border-radius: 99px; background: #1b222e; border: 1px solid #354054; font-size: 11px; color: #b7c3d6; }
.pill.ok { border-color: #2f6c3f; color: #7ee29a; }
.pill.err { border-color: #8c2f2f; color: #ff8c8c; }
main { flex: 1; display: flex; overflow: hidden; }
#stage { flex: 1; position: relative; display: flex; align-items: center; justify-content: center; overflow: auto; background: #07080c; padding: 8px; gap: 8px; }
.canvas-wrap { position: relative; display: inline-block; line-height: 0; border: 1px solid #2b261d; }
canvas { display: block; max-width: 100%; height: auto; cursor: default; }
#overlay { position: absolute; left: 0; top: 0; pointer-events: none; }
aside { width: 290px; background: #12151e; border-left: 1px solid #3c3222; display: flex; flex-direction: column; overflow: auto; padding: 10px; gap: 10px; }
h3 { margin: 0 0 6px 0; font-size: 11px; text-transform: uppercase; letter-spacing: 0.8px; color: #c8a24c; }
.pad-grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 4px; }
.pad-row { display: flex; gap: 4px; margin-bottom: 4px; }
.pad-row button { flex: 1; }
#inspector { font: 11px/1.35 Consolas, monospace; background: #0c0e14; border: 1px solid #2a303d; border-radius: 4px; padding: 6px; max-height: 360px; overflow: auto; white-space: pre-wrap; color: #c7d4e6; }
.cmp-label { position: absolute; top: 6px; left: 8px; background: rgba(10,12,18,0.8); padding: 2px 6px; border-radius: 3px; font-size: 11px; color: #f0c96a; }
</style>
</head>
<body>
<header>
  <span class="brand">WoW UI Workbench</span>
  <select id="screenSel" title="Jump to screen"></select>
  <button id="szSmall" data-size="small">S</button>
  <button id="szMed" data-size="medium">M</button>
  <button id="szLarge" data-size="large">L</button>
  <select id="resSel" title="Display resolution">
    <option value="default">1280x800 (1x)</option>
    <option value="720p">1280x720 (720p)</option>
    <option value="1080p">1920x1080 (1080p)</option>
    <option value="1440p">2560x1440 (1440p)</option>
    <option value="4k">3840x2160 (4K HiDPI)</option>
  </select>
  <select id="scaleSel" title="WoW UI scale">
    <option value="0.65">Scale 0.65</option>
    <option value="0.71">Scale 0.71</option>
    <option value="0.85">Scale 0.85</option>
    <option value="1.0">Scale 1.00</option>
    <option value="1.25">Scale 1.25</option>
  </select>
  <button id="modeBtn">Controller</button>
  <button id="combatBtn" class="danger">Combat: OFF</button>
  <button id="savesBtn">Fixtures</button>
  <button id="inspBtn">Inspector</button>
  <button id="snapBtn">Save PNG</button>
  <button id="reloadBtn">Hot Reload</button>
  <select id="cmpSel" style="display:none">
    <option value="main">Main Only</option>
    <option value="side">A/B Side-by-Side</option>
    <option value="diff">A/B Pixel Diff</option>
  </select>
  <span id="statPill" class="pill ok">booting...</span>
</header>
<main>
  <div id="stage">
    <div class="canvas-wrap" id="mainWrap">
      <canvas id="canvas" width="1280" height="800"></canvas>
      <canvas id="overlay" width="1280" height="800"></canvas>
    </div>
    <div class="canvas-wrap" id="cmpWrap" style="display:none">
      <span class="cmp-label" id="cmpLabel">Compare</span>
      <canvas id="cmpCanvas" width="1280" height="800"></canvas>
    </div>
  </div>
  <aside>
    <div>
      <h3>Controller Pad</h3>
      <div class="pad-row">
        <button data-pad="L2">L2 Focus</button>
        <button data-pad="L1">L1 Tab-</button>
        <button data-pad="R1">R1 Tab+</button>
        <button data-pad="R2">R2 Focus</button>
      </div>
      <div class="pad-grid" style="margin-bottom:6px">
        <div></div><button data-pad="UP">Up</button><div></div>
        <button data-pad="LEFT">Left</button><button data-pad="CROSS">Cross (X)</button><button data-pad="RIGHT">Right</button>
        <div></div><button data-pad="DOWN">Down</button><div></div>
      </div>
      <div class="pad-row">
        <button data-pad="CIRCLE">Circle (O)</button>
        <button data-pad="SQUARE">Square</button>
        <button data-pad="TRIANGLE">Triangle</button>
      </div>
      <div class="pad-row">
        <button id="holdCrossBtn">Hold Cross (0.9s)</button>
        <button id="tapCrossBtn">Tap Cross (0.3s)</button>
      </div>
    </div>
    <div>
      <h3>Live State &amp; Frame Inspector</h3>
      <div id="inspector">Hover or click on the UI canvas to inspect frames.</div>
    </div>
  </aside>
</main>
<script>
const canvas = document.getElementById('canvas');
const ctx = canvas.getContext('2d');
const overlay = document.getElementById('overlay');
const octx = overlay.getContext('2d');
const cmpWrap = document.getElementById('cmpWrap');
const cmpCanvas = document.getElementById('cmpCanvas');
const cmpCtx = cmpCanvas.getContext('2d');
const cmpSel = document.getElementById('cmpSel');
const screenSel = document.getElementById('screenSel');
const resSel = document.getElementById('resSel');
const scaleSel = document.getElementById('scaleSel');
const statPill = document.getElementById('statPill');
const inspEl = document.getElementById('inspector');

let state = {};
let lastSeq = -1;
let inspectorOn = false;
let lastMoveTs = 0;

async function api(path, body) {
  const opts = body !== undefined ? { method: 'POST', headers: {'Content-Type':'application/json'}, body: JSON.stringify(body) } : {};
  const res = await fetch(path, opts);
  return await res.json();
}

function drawImageTo(targetCtx, targetCanvas, url) {
  return new Promise((resolve) => {
    const img = new Image();
    img.onload = () => {
      if (targetCanvas.width !== img.width || targetCanvas.height !== img.height) {
        targetCanvas.width = img.width; targetCanvas.height = img.height;
        if (targetCanvas === canvas) { overlay.width = img.width; overlay.height = img.height; }
      }
      targetCtx.clearRect(0, 0, targetCanvas.width, targetCanvas.height);
      targetCtx.drawImage(img, 0, 0);
      resolve();
    };
    img.onerror = () => resolve();
    img.src = url;
  });
}

async function refreshFrame(force) {
  if (!force && state.frame_seq === lastSeq) return;
  lastSeq = state.frame_seq;
  const q = '?seq=' + encodeURIComponent(lastSeq) + '&t=' + Date.now();
  await drawImageTo(ctx, canvas, '/api/frame' + q);
  if (state.compare_enabled && cmpSel.value !== 'main') {
    cmpWrap.style.display = 'inline-block';
    const which = cmpSel.value === 'diff' ? 'diff' : 'compare';
    document.getElementById('cmpLabel').textContent = which === 'diff'
      ? ('Diff (' + state.diff_pct + '% changed)') : ('Compare: ' + state.compare_worktree);
    await drawImageTo(cmpCtx, cmpCanvas, '/api/frame?which=' + which + '&seq=' + lastSeq);
  } else {
    cmpWrap.style.display = 'none';
  }
}

function applyState(st) {
  state = st;
  if (screenSel.options.length === 0 && st.screens) {
    st.screens.forEach(s => {
      const opt = document.createElement('option');
      opt.value = s; opt.textContent = s;
      screenSel.appendChild(opt);
    });
  }
  screenSel.value = st.screen;
  ['small','medium','large'].forEach(sz => {
    const id = sz === 'small' ? 'szSmall' : (sz === 'medium' ? 'szMed' : 'szLarge');
    document.getElementById(id).classList.toggle('active', st.size === sz);
  });
  const modeBtn = document.getElementById('modeBtn');
  modeBtn.textContent = st.mode === 'mouse' ? 'Mode: Mouse' : 'Mode: Controller';
  modeBtn.classList.toggle('active', st.mode === 'mouse');
  const combatBtn = document.getElementById('combatBtn');
  combatBtn.textContent = st.combat ? 'Combat: ON' : 'Combat: OFF';
  combatBtn.classList.toggle('active', !!st.combat);
  const savesBtn = document.getElementById('savesBtn');
  savesBtn.textContent = st.real_saves ? 'Real Saves' : 'Fixtures';
  savesBtn.classList.toggle('active', !!st.real_saves);
  if (st.canvas_size) {
    const [cw, ch] = st.canvas_size;
    const p = (!st.hidpi && cw === 1280 && ch === 800) ? 'default'
      : (cw === 1280 && ch === 720) ? '720p'
      : (cw === 1920 && ch === 1080) ? '1080p'
      : (cw === 2560 && ch === 1440) ? '1440p'
      : (cw === 3840 && ch === 2160) ? '4k' : 'default';
    resSel.value = p;
  }
  if (st.ui_scale !== undefined) {
    scaleSel.value = String(st.ui_scale);
  }
  cmpSel.style.display = st.compare_enabled ? 'inline-block' : 'none';
  const ok = st.lua_error_count === 0 && st.missing_assets === 0 && st.overlaps === 0;
  statPill.className = 'pill ' + (ok ? 'ok' : 'err');
  statPill.textContent = `${st.render_ms}ms | ov:${st.overlaps} | miss:${st.missing_assets} | err:${st.lua_error_count}` +
    (st.hot_reload_ms ? ` | reload:${st.hot_reload_ms}ms` : '');
  refreshFrame(false);
}

function canvasXY(ev) {
  const r = canvas.getBoundingClientRect();
  return [
    (ev.clientX - r.left) * (canvas.width / r.width),
    (ev.clientY - r.top) * (canvas.height / r.height),
  ];
}
function wowBtn(b) { return b === 2 ? 'RightButton' : (b === 1 ? 'MiddleButton' : 'LeftButton'); }

canvas.addEventListener('contextmenu', ev => ev.preventDefault());
canvas.addEventListener('mousemove', async (ev) => {
  const now = performance.now();
  if (now - lastMoveTs < 90) return;
  lastMoveTs = now;
  const [x, y] = canvasXY(ev);
  if (inspectorOn) {
    const data = await api('/api/inspect', { x, y });
    octx.clearRect(0, 0, overlay.width, overlay.height);
    if (data.stack && data.stack.length > 0) {
      const top = data.stack[0];
      const [x0, y0, x1, y1] = top.screen_box;
      octx.strokeStyle = '#ffcf48'; octx.lineWidth = 2;
      octx.strokeRect(x0, y0, x1 - x0, y1 - y0);
      inspEl.textContent = `Cursor: (${data.screen_xy}) WoW: (${data.wow_xy})\n` +
        data.stack.slice(0, 8).map((e, i) =>
          `${i+1}. ${e.kind} ${e.name||''} [${e.strata}:${e.level} ${e.layer}] ` +
          `a=${e.alpha} m=${e.mouse?1:0} rect=${JSON.stringify(e.wow_rect)}` +
          (e.text ? ` txt="${e.text}"` : '') + (e.asset ? ` art=${e.asset}` : '')
        ).join('\n');
    }
    return;
  }
  applyState(await api('/api/mouse', { action: 'move', x, y, shift: ev.shiftKey, ctrl: ev.ctrlKey, alt: ev.altKey }));
});
canvas.addEventListener('mousedown', async (ev) => {
  const [x, y] = canvasXY(ev);
  applyState(await api('/api/mouse', { action: 'down', x, y, button: wowBtn(ev.button), shift: ev.shiftKey, ctrl: ev.ctrlKey, alt: ev.altKey }));
});
canvas.addEventListener('mouseup', async (ev) => {
  const [x, y] = canvasXY(ev);
  applyState(await api('/api/mouse', { action: 'up', x, y, button: wowBtn(ev.button), shift: ev.shiftKey, ctrl: ev.ctrlKey, alt: ev.altKey }));
});
canvas.addEventListener('wheel', async (ev) => {
  ev.preventDefault();
  const [x, y] = canvasXY(ev);
  applyState(await api('/api/mouse', { action: 'wheel', x, y, delta: ev.deltaY < 0 ? 1 : -1 }));
}, { passive: false });

window.addEventListener('keydown', async (ev) => {
  if (ev.target && (ev.target.tagName === 'SELECT' || ev.target.tagName === 'INPUT')) return;
  const text = ev.key.length === 1 ? ev.key : '';
  if (['ArrowUp','ArrowDown','ArrowLeft','ArrowRight','Backspace','Enter','Escape','Tab'].includes(ev.key) || text) {
    ev.preventDefault();
    applyState(await api('/api/key', { key: ev.key, text, shift: ev.shiftKey, ctrl: ev.ctrlKey, alt: ev.altKey }));
  }
});

screenSel.onchange = async () => applyState(await api('/api/goto', { screen: screenSel.value }));
resSel.onchange = async () => applyState(await api('/api/display', { preset: resSel.value }));
scaleSel.onchange = async () => applyState(await api('/api/display', {
  width: state.canvas_size ? state.canvas_size[0] : 1280,
  height: state.canvas_size ? state.canvas_size[1] : 800,
  ui_scale: parseFloat(scaleSel.value),
  hidpi: !!state.hidpi,
}));
document.querySelectorAll('[data-size]').forEach(b => b.onclick = async () => applyState(await api('/api/size', { size: b.dataset.size })));
document.getElementById('modeBtn').onclick = async () => applyState(await api('/api/mode', { mode: state.mode === 'mouse' ? 'controller' : 'mouse' }));
document.getElementById('combatBtn').onclick = async () => applyState(await api('/api/combat', { combat: !state.combat }));
document.getElementById('savesBtn').onclick = async () => applyState(await api('/api/saves', { real_saves: !state.real_saves }));
document.getElementById('inspBtn').onclick = (ev) => {
  inspectorOn = !inspectorOn;
  ev.target.classList.toggle('active', inspectorOn);
  if (!inspectorOn) octx.clearRect(0, 0, overlay.width, overlay.height);
};
document.getElementById('snapBtn').onclick = async () => {
  const r = await api('/api/snapshot', {});
  inspEl.textContent = 'Saved snapshot:\n' + r.saved + ' (' + r.size.join('x') + ')';
};
document.getElementById('reloadBtn').onclick = async () => {
  const r = await api('/api/reload', {});
  inspEl.textContent = 'Hot-reload (' + r.hot_reload_ms + ' ms):\n' + (r.reloaded.length ? r.reloaded.join('\n') : 'no changed files');
  applyState(await api('/api/state'));
};
cmpSel.onchange = () => refreshFrame(true);
document.querySelectorAll('[data-pad]').forEach(b => b.onclick = async () => applyState(await api('/api/pad', { button: b.dataset.pad, action: 'press' })));
document.getElementById('holdCrossBtn').onclick = async () => applyState(await api('/api/pad', { button: 'CROSS', action: 'press', hold_s: 0.9 }));
document.getElementById('tapCrossBtn').onclick = async () => applyState(await api('/api/pad', { button: 'CROSS', action: 'press', hold_s: 0.3 }));

async function poll() {
  try {
    const st = await api('/api/state');
    if (st.frame_seq !== lastSeq) applyState(st);
  } catch (e) {}
  setTimeout(poll, 500);
}
api('/api/state').then(st => { applyState(st); setTimeout(poll, 500); });
</script>
</body>
</html>
"""


def make_handler(app: WorkbenchApp):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt: str, *args: Any) -> None:
            pass  # Quiet clean server output

        def _send_json(self, data: Any, status: int = 200) -> None:
            raw = json.dumps(data).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(raw)

        def _read_json(self) -> Dict[str, Any]:
            n = int(self.headers.get("Content-Length", "0") or 0)
            if n <= 0:
                return {}
            raw = self.rfile.read(n)
            try:
                return json.loads(raw.decode("utf-8"))
            except Exception:
                return {}

        def do_GET(self) -> None:
            parsed = urlparse(self.path)
            path = parsed.path
            qs = parse_qs(parsed.query)

            if path == "/" or path == "/index.html":
                raw = _INDEX_HTML.encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)
                return

            if path == "/api/state":
                self._send_json(app.get_state())
                return

            if path == "/api/frame":
                which = qs.get("which", ["main"])[0]
                crop = qs.get("crop", ["0"])[0] in ("1", "true", "yes")
                png, seq, rms = app.get_frame(which=which, crop=crop)
                self.send_response(200)
                self.send_header("Content-Type", "image/png")
                self.send_header("Content-Length", str(len(png)))
                self.send_header("Cache-Control", "no-store")
                self.send_header("X-Frame-Seq", str(seq))
                self.send_header("X-Render-Ms", str(rms))
                self.end_headers()
                self.wfile.write(png)
                return

            self._send_json({"error": "not found"}, status=404)

        def do_POST(self) -> None:
            path = urlparse(self.path).path
            body = self._read_json()

            if path == "/api/goto":
                self._send_json(app.goto(str(body.get("screen", "compendium:home"))))
            elif path == "/api/size":
                if "width" in body and "height" in body:
                    self._send_json(app.set_size((int(body["width"]), int(body["height"]))))
                else:
                    self._send_json(app.set_size(str(body.get("size", "medium"))))
            elif path == "/api/mode":
                self._send_json(app.set_mode(str(body.get("mode", "controller"))))
            elif path == "/api/display":
                if "preset" in body and body["preset"]:
                    w, h, sc, hd = parse_display_spec(
                        str(body["preset"]),
                        ui_scale=float(body["ui_scale"]) if "ui_scale" in body and body["ui_scale"] is not None else None,
                        hidpi=bool(body["hidpi"]) if "hidpi" in body and body["hidpi"] is not None else None,
                    )
                    self._send_json(app.set_display(w, h, ui_scale=sc, hidpi=hd))
                else:
                    w = int(body.get("width", app.session.screen_w))
                    h = int(body.get("height", app.session.screen_h))
                    sc = float(body.get("ui_scale", app.session.ui_scale))
                    hd = bool(body.get("hidpi", True))
                    self._send_json(app.set_display(w, h, ui_scale=sc, hidpi=hd))
            elif path == "/api/combat":
                self._send_json(app.set_combat(bool(body.get("combat", False))))
            elif path == "/api/saves":
                self._send_json(app.set_real_saves(bool(body.get("real_saves", False))))
            elif path == "/api/mouse":
                self._send_json(app.handle_mouse(body))
            elif path == "/api/key":
                self._send_json(app.handle_key(body))
            elif path == "/api/pad":
                self._send_json(app.handle_pad(body))
            elif path == "/api/tick":
                self._send_json(app.handle_tick(float(body.get("seconds", 0.2))))
            elif path == "/api/inspect":
                self._send_json(app.inspect(float(body.get("x", 0)), float(body.get("y", 0))))
            elif path == "/api/snapshot":
                self._send_json(app.save_snapshot(str(body.get("name", ""))))
            elif path == "/api/reload":
                files = body.get("files") if isinstance(body.get("files"), list) else None
                self._send_json(app.hot_reload(files))
            else:
                self._send_json({"error": "not found"}, status=404)

    return Handler


def start_server(
    app: WorkbenchApp,
    host: str = "127.0.0.1",
    port: int = 8765,
) -> Tuple[ThreadingHTTPServer, int]:
    server = ThreadingHTTPServer((host, port), make_handler(app))
    actual_port = server.server_address[1]
    return server, actual_port


def main(argv: Optional[List[str]] = None) -> int:
    ap = argparse.ArgumentParser(description="Interactive 1:1 Offline WoW Companion UI Workbench")
    ap.add_argument("--host", default="127.0.0.1", help="Bind host (default 127.0.0.1)")
    ap.add_argument("--port", type=int, default=8765, help="Port (0 for ephemeral)")
    ap.add_argument("--screen", default="compendium:home", help="Initial screen ID")
    ap.add_argument("--size", default="medium", choices=list(SIZE_PRESETS.keys()), help="Initial window size")
    ap.add_argument("--mode", default="controller", choices=["controller", "mouse"], help="Initial input mode")
    ap.add_argument("--res", default="", help="Display resolution preset (default, 720p, 1080p, 1440p, 4k) or WxH")
    ap.add_argument("--ui-scale", type=float, default=None, help="WoW UI scale factor")
    ap.add_argument("--hidpi", action="store_true", help="Enable WoW phys_h/768 HiDPI pixel ratio scaling")
    ap.add_argument("--real-saves", action="store_true", help="Load read-only WoW SavedVariables")
    ap.add_argument("--compare", default="", help="Optional second worktree path for live A/B compare & pixel diff")
    ap.add_argument("--no-watch", action="store_true", help="Disable addon/**/*.lua file watcher")
    ap.add_argument("--open", action="store_true", help="Open browser automatically on startup")
    args = ap.parse_args(argv)

    screen_w, screen_h, ui_scale, hidpi = parse_display_spec(
        args.res or None,
        ui_scale=args.ui_scale,
        hidpi=True if args.hidpi else None,
    )
    app = WorkbenchApp(
        worktree=WORKTREE_ROOT,
        compare_worktree=args.compare or None,
        screen=args.screen,
        size=args.size,
        mode=args.mode,
        screen_w=screen_w,
        screen_h=screen_h,
        ui_scale=ui_scale,
        hidpi=hidpi,
        use_real_saves=args.real_saves,
        watch=not args.no_watch,
    )
    server, actual_port = start_server(app, host=args.host, port=args.port)
    st = app.get_state()
    url = f"http://{args.host}:{actual_port}/"
    print(
        f"WoW Companion Offline UI Workbench ready at {url}\n"
        f"  worktree={app.worktree} | boot={st['boot_ms']}ms | draw={st['render_ms']}ms | "
        f"missing_assets={st['missing_assets']} | lua_errors={st['lua_error_count']}"
        + (f" | compare={app.compare_worktree}" if app.compare_worktree else ""),
        flush=True,
    )
    if args.open:
        webbrowser.open(url)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        app.stop()
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
