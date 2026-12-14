"""CLI Offline WoW Companion UI Renderer & Full Matrix Auditor.

Usage:
    # Render a single screen:
    python -I tools/guard.py tools/ui_render/cli.py --screen compendium:home --size medium --mode controller --out S:\\wc-think\\offline-ui-goal\\proof\\home.png

    # Render & audit the full 23-screen Companion matrix (+ S/M/L & Mouse/Controller variants):
    python -I tools/guard.py tools/ui_render/cli.py --matrix --out-dir S:\\wc-think\\offline-ui-goal\\proof\\matrix
"""
from __future__ import annotations

import argparse
import json
import os
import statistics
import sys
import time
from typing import Any, Dict, List, Tuple

import numpy as np

_TOOLS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _TOOLS not in sys.path:
    sys.path.insert(0, _TOOLS)

from ui_render.scenes import ALL_SCREENS, SIZE_PRESETS, CompanionSession, parse_display_spec  # noqa: E402

DEFAULT_PROOF_DIR = r"S:\wc-think\offline-ui-goal\proof"

# Representative S/M/L and Mouse/Controller variant sweeps in addition to the full 23-screen Medium/Controller pass
VARIANT_SWEEP: List[Tuple[str, str, str]] = [
    ("compendium:home", "small", "controller"),
    ("compendium:home", "large", "controller"),
    ("compendium:home", "medium", "mouse"),
    ("compendium:item", "large", "mouse"),
    ("counter:sell", "small", "controller"),
    ("counter:sell", "medium", "mouse"),
    ("errands:plan", "medium", "mouse"),
    ("panel", "medium", "mouse"),
    ("settings", "medium", "mouse"),
    ("chat", "small", "controller"),
]


def _check_not_blank(img) -> Tuple[bool, float]:
    """Verify rendered window is not blank/flat (measures interior luminance stddev)."""
    arr = np.asarray(img.convert("RGB"), dtype=np.float32)
    h, w = arr.shape[:2]
    if h < 40 or w < 40:
        return False, 0.0
    # Sample interior body well (avoiding outer glow border alone)
    inner = arr[int(h * 0.12):int(h * 0.88), int(w * 0.06):int(w * 0.94)]
    lum = 0.299 * inner[..., 0] + 0.587 * inner[..., 1] + 0.114 * inner[..., 2]
    std = float(np.std(lum))
    return std >= 5.0, round(std, 2)


def render_one(
    session: CompanionSession,
    screen: str,
    size: str,
    mode: str,
    out_path: str,
    combat: bool = False,
    crop: bool = True,
) -> Dict[str, Any]:
    if session.size_name != size:
        session.set_size(size)
    if session.mode != mode:
        session.set_mode(mode)
    if session.combat != combat:
        session.set_combat(combat)

    t0 = time.perf_counter()
    session.goto(screen)
    t1 = time.perf_counter()
    img = session.render(crop_window=crop, pad=20)
    t2 = time.perf_counter()

    # Warm steady-state redraw timing on the same frame (cached textures/fonts)
    t3 = time.perf_counter()
    _ = session.render(crop_window=crop, pad=20)
    t4 = time.perf_counter()

    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    img.save(out_path)

    audit = session.bridge.audit()
    not_blank, luma_std = _check_not_blank(img)
    miss_tex = len(session.assets.missing_textures)
    miss_atl = len(session.assets.missing_atlases)
    miss_fnt = len(session.assets.missing_fonts)
    return {
        "screen": screen,
        "size": size,
        "mode": mode,
        "combat": combat,
        "display": {
            "width": session.screen_w,
            "height": session.screen_h,
            "ui_scale": session.ui_scale,
            "pixel_ratio": round(session.pixel_ratio, 4),
            "hidpi": session.hidpi,
        },
        "out": out_path,
        "image_size": list(img.size),
        "goto_ms": round((t1 - t0) * 1000.0, 1),
        "cold_render_ms": round((t2 - t1) * 1000.0, 1),
        "steady_render_ms": round((t4 - t3) * 1000.0, 1),
        "visible_fontstrings": audit["visible_fontstrings"],
        "overlap_count": audit["overlap_count"],
        "overlaps": audit["overlaps"],
        "overflow_count": audit["overflow_count"],
        "overflows": audit["overflows"],
        "missing_textures": miss_tex,
        "missing_atlases": miss_atl,
        "missing_fonts": miss_fnt,
        "not_blank": not_blank,
        "luma_std": luma_std,
    }


def run_matrix(
    out_dir: str,
    use_real_saves: bool = False,
    include_variants: bool = True,
    crop: bool = True,
    screen_w: int = 1280,
    screen_h: int = 800,
    ui_scale: float = 1.0,
    hidpi: bool = False,
) -> Dict[str, Any]:
    os.makedirs(out_dir, exist_ok=True)
    session = CompanionSession(
        screen_w=screen_w,
        screen_h=screen_h,
        ui_scale=ui_scale,
        hidpi=hidpi,
        size="medium",
        mode="controller",
        use_real_saves=use_real_saves,
    )
    results: List[Dict[str, Any]] = []

    # 1. Full 23-screen primary matrix (medium / controller)
    for scr in ALL_SCREENS:
        fn = scr.replace(":", "_") + ".png"
        rec = render_one(session, scr, "medium", "controller", os.path.join(out_dir, fn), crop=crop)
        results.append(rec)
        print(
            f"[MATRIX] {scr:20s} medium/ctrl  goto={rec['goto_ms']:5.0f}ms "
            f"steady={rec['steady_render_ms']:5.0f}ms fs={rec['visible_fontstrings']:3d} "
            f"ov={rec['overlap_count']} of={rec['overflow_count']} "
            f"miss={rec['missing_textures'] + rec['missing_atlases'] + rec['missing_fonts']} "
            f"std={rec['luma_std']:4.1f}"
        )

    # 2. Size (S/M/L) & Input Mode (Mouse/Controller) variant sweep
    if include_variants:
        for scr, sz, md in VARIANT_SWEEP:
            fn = f"var_{scr.replace(':', '_')}_{sz}_{md}.png"
            rec = render_one(session, scr, sz, md, os.path.join(out_dir, fn), crop=crop)
            results.append(rec)
            print(
                f"[VAR]    {scr:20s} {sz:6s}/{md[:4]:4s}  goto={rec['goto_ms']:5.0f}ms "
                f"steady={rec['steady_render_ms']:5.0f}ms fs={rec['visible_fontstrings']:3d} "
                f"ov={rec['overlap_count']} of={rec['overflow_count']} "
                f"miss={rec['missing_textures'] + rec['missing_atlases'] + rec['missing_fonts']} "
                f"std={rec['luma_std']:4.1f}"
            )

    steady_times = [r["steady_render_ms"] for r in results]
    total_overlaps = sum(r["overlap_count"] for r in results)
    total_overflows = sum(r["overflow_count"] for r in results)
    blank_screens = [r["screen"] for r in results if not r["not_blank"]]
    missing_assets = (
        len(session.assets.missing_textures)
        + len(session.assets.missing_atlases)
        + len(session.assets.missing_fonts)
    )
    lua_errors = session.lua_errors()

    summary = {
        "boot_ms": session.boot_ms,
        "screens_rendered": len(results),
        "primary_screens": len(ALL_SCREENS),
        "variant_screens": len(results) - len(ALL_SCREENS),
        "missing_assets": missing_assets,
        "missing_textures": sorted(session.assets.missing_textures),
        "missing_atlases": sorted(session.assets.missing_atlases),
        "missing_fonts": sorted(session.assets.missing_fonts),
        "total_overlaps": total_overlaps,
        "total_overflows": total_overflows,
        "blank_screens": blank_screens,
        "lua_error_count": len(lua_errors),
        "lua_errors": lua_errors[:20],
        "median_steady_ms": round(statistics.median(steady_times), 1) if steady_times else 0.0,
        "max_steady_ms": round(max(steady_times), 1) if steady_times else 0.0,
        "results": results,
    }
    report_path = os.path.join(out_dir, "matrix_report.json")
    with open(report_path, "w", encoding="utf-8") as fh:
        json.dump(summary, fh, indent=2)
    print(
        f"\nMatrix complete: {summary['screens_rendered']} renders | "
        f"boot={summary['boot_ms']}ms | median_steady={summary['median_steady_ms']}ms | "
        f"max_steady={summary['max_steady_ms']}ms | missing_assets={missing_assets} | "
        f"overlaps={total_overlaps} | overflows={total_overflows} | "
        f"blank={len(blank_screens)} | lua_errors={len(lua_errors)}"
    )
    print(f"Report: {report_path}")
    return summary


def main(argv: List[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Offline 1:1 WoW Companion UI Renderer")
    ap.add_argument("--screen", default="compendium:home", help="Screen ID to render (see --list-screens)")
    ap.add_argument("--size", default="medium", choices=list(SIZE_PRESETS.keys()), help="Window size preset")
    ap.add_argument("--mode", default="controller", choices=["controller", "mouse"], help="Input mode")
    ap.add_argument("--res", default="", help="Display resolution preset (default, 720p, 1080p, 1440p, 4k) or WxH")
    ap.add_argument("--ui-scale", type=float, default=None, help="WoW UI scale factor (e.g. 0.71 for 4K, 1.0 for 1080p)")
    ap.add_argument("--hidpi", action="store_true", help="Enable WoW phys_h/768 HiDPI pixel ratio scaling")
    ap.add_argument("--combat", action="store_true", help="Render in Combat Lockdown state")
    ap.add_argument("--real-saves", action="store_true", help="Read read-only WoW SavedVariables instead of fixtures")
    ap.add_argument("--out", default="", help="Output PNG path for single-screen render")
    ap.add_argument("--matrix", action="store_true", help="Render & audit the full 23-screen matrix (+ variants)")
    ap.add_argument("--no-variants", action="store_true", help="Skip S/M/L & Mouse variant sweep in --matrix")
    ap.add_argument("--out-dir", default=os.path.join(DEFAULT_PROOF_DIR, "matrix"), help="Output directory for --matrix")
    ap.add_argument("--no-crop", action="store_true", help="Render full display canvas instead of cropping to window")
    ap.add_argument("--list-screens", action="store_true", help="List all supported screen IDs and exit")
    args = ap.parse_args(argv)

    if args.list_screens:
        for s in ALL_SCREENS:
            print(s)
        return 0

    screen_w, screen_h, ui_scale, hidpi = parse_display_spec(
        args.res or None,
        ui_scale=args.ui_scale,
        hidpi=True if args.hidpi else None,
    )

    if args.matrix:
        summary = run_matrix(
            out_dir=args.out_dir,
            use_real_saves=args.real_saves,
            include_variants=not args.no_variants,
            crop=not args.no_crop,
            screen_w=screen_w,
            screen_h=screen_h,
            ui_scale=ui_scale,
            hidpi=hidpi,
        )
        ok = (
            summary["missing_assets"] == 0
            and summary["total_overlaps"] == 0
            and summary["total_overflows"] == 0
            and len(summary["blank_screens"]) == 0
            and summary["lua_error_count"] == 0
            and summary["max_steady_ms"] < 400.0
        )
        return 0 if ok else 1

    out_path = args.out or os.path.join(DEFAULT_PROOF_DIR, f"{args.screen.replace(':', '_')}_{args.size}_{args.mode}.png")
    session = CompanionSession(
        screen_w=screen_w,
        screen_h=screen_h,
        ui_scale=ui_scale,
        hidpi=hidpi,
        size=args.size,
        mode=args.mode,
        use_real_saves=args.real_saves,
    )
    rec = render_one(session, args.screen, args.size, args.mode, out_path, combat=args.combat, crop=not args.no_crop)
    print(json.dumps(rec, indent=2))
    return 0 if (rec["missing_textures"] + rec["missing_atlases"] + rec["missing_fonts"] == 0 and rec["overlap_count"] == 0) else 1


if __name__ == "__main__":
    raise SystemExit(main())
