"""Unified CLI for the self-improving WoWSim UI design harness.

Subcommands:
  check      Run executable mechanical invariants + gamepad/mouse input crawl
  packet     Capture Visual Anchor Design Packet (Before PNGs + Gold Siblings + Taste Ledger)
  compare    Capture After PNGs, run invariants + crawl, build Before/After/Diff Review Pack
  filmstrip  Run a scored async loading filmstrip suite and optional Before/After comparison
  rubric     Print the Taste Ledger brief for designer or a specific adversarial critic role
  verdict    Ingest a player approval/rejection into docs/ui-taste.json (self-improvement step)
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import List, Optional

TOOLS_DIR = Path(__file__).resolve().parent.parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

from ui_design.filmstrips import (  # noqa: E402
    SUITES,
    compare_filmstrip_suites,
)
from ui_design.invariants import DEFAULT_SWEEP_SCREENS, run_invariant_sweep  # noqa: E402
from ui_design.packet import build_design_packet, build_review_pack  # noqa: E402
from ui_design.taste import load_taste_ledger, record_verdict  # noqa: E402


def cmd_check(args: argparse.Namespace) -> int:
    screens = args.screens or list(DEFAULT_SWEEP_SCREENS)
    purity_paths = [Path(p) for p in (args.purity or [])]
    report = run_invariant_sweep(
        screens=screens,
        crawl_input=not args.no_crawl,
        check_purity_paths=purity_paths or None,
        window_size=args.size,
    )
    payload = report.to_dict()
    if args.json:
        print(json.dumps(payload, indent=2))
    else:
        status = "PASS" if report.passed else "FAIL"
        print(f"UI Invariant Sweep: {status} ({len(report.errors)} errors, {len(report.warnings)} warnings, {len(report.screens_checked)} screens)")
        for v in report.violations:
            print(f"  [{v.severity.upper()}] {v.rule} ({v.screen}): {v.message}")
        for cr in report.crawls:
            cstatus = "PASS" if cr.passed else "FAIL"
            print(
                f"  [CRAWL {cstatus}] {cr.screen}: stops={len(cr.pad_unique_stops)} "
                f"door_push={cr.door_pushed} pop_restored={cr.door_pop_restored_ident} "
                f"mouse_hovers={cr.mouse_hovers} legend_hidden={cr.mouse_legend_hidden}"
            )
            for v in cr.violations:
                print(f"    [{v.severity.upper()}] {v.rule}: {v.message}")
    if args.out:
        Path(args.out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.out).write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    return 0 if report.passed else 1


def cmd_packet(args: argparse.Namespace) -> int:
    screens = args.screens or ["compendium:home", "compendium:zone", "counter:sell"]
    packet = build_design_packet(
        screens,
        Path(args.out),
        goal_text=args.goal or "",
        include_gold_siblings=not args.no_gold,
        states=tuple(args.states) if args.states else ("populated", "mouse"),
    )
    print(json.dumps({
        "brief_path": packet["brief_path"],
        "before_dir": packet["before_dir"],
        "before_sheet": packet["before_manifest"]["sheet_path"],
        "gold_sheet": packet["gold_manifest"].get("sheet_path", ""),
        "target_screens": packet["target_screens"],
        "gold_screens": packet["gold_screens"],
    }, indent=2))
    return 0


def cmd_compare(args: argparse.Namespace) -> int:
    screens = args.screens or ["compendium:home", "compendium:zone", "counter:sell"]
    purity_paths = [Path(p) for p in (args.purity or [])]
    res = build_review_pack(
        Path(args.before),
        screens,
        Path(args.out),
        design_id=args.id,
        states=tuple(args.states) if args.states else ("populated", "mouse"),
        purity_paths=purity_paths or None,
    )
    print(json.dumps({
        "design_id": res["design_id"],
        "mechanical_passed": res["mechanical_passed"],
        "error_count": res["error_count"],
        "diff_sheet_path": res["diff_sheet_path"],
        "review_md": res["review_md"],
    }, indent=2))
    return 0 if res["mechanical_passed"] else 1


def cmd_rubric(args: argparse.Namespace) -> int:
    ledger = load_taste_ledger()
    if args.role == "designer":
        print(ledger.format_designer_brief(args.screens))
    else:
        print(ledger.format_critic_brief(args.role, args.screens))
    return 0


def cmd_verdict(args: argparse.Namespace) -> int:
    entry = record_verdict(
        verdict=args.verdict,
        screens=args.screens,
        feedback=args.feedback,
        design_id=args.id,
        root_causes=args.root_cause,
        promoted_invariants=args.promoted_invariant,
        missed_by_critics=args.missed_by,
        critic_lesson=args.critic_lesson,
        screenshot_path=args.screenshot,
        model=args.model,
    )
    print(json.dumps(entry, indent=2))
    return 0


def cmd_filmstrip(args: argparse.Namespace) -> int:
    runner = SUITES[args.suite]
    report = runner(Path(args.out), only=args.only)
    payload = {
        "suite": report["suite"],
        "out_dir": report["out_dir"],
        "passed": report["passed"],
        "total_violations": report["total_violations"],
        "scenarios": [
            {
                "name": s["name"],
                "passed": s["passed"],
                "violation_count": s["violation_count"],
                "sheet_path": s["sheet_path"],
                "rules": [v["rule"] for v in s["violations"]],
            }
            for s in report["scenarios"]
        ],
    }
    if args.compare:
        payload["comparison"] = compare_filmstrip_suites(
            Path(args.compare),
            Path(args.out) / "suite_report.json",
        )
    print(json.dumps(payload, indent=2))
    return 0 if report["passed"] else 1


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="ui_design", description="WoWSim Self-Improving UI Design Harness")
    sub = p.add_subparsers(dest="cmd", required=True)

    pc = sub.add_parser("check", help="Run mechanical UI invariants and live gamepad/mouse input crawl")
    pc.add_argument("--screens", nargs="+", help="Screens to check (default: core Companion sweep)")
    pc.add_argument("--purity", nargs="+", help="Lua files to lint for Style.lua purity")
    pc.add_argument("--size", default="medium", choices=("small", "medium", "large"))
    pc.add_argument("--no-crawl", action="store_true", help="Skip live gamepad/mouse input crawl")
    pc.add_argument("--json", action="store_true", help="Emit JSON output")
    pc.add_argument("--out", help="Optional path to write JSON report")
    pc.set_defaults(func=cmd_check)

    pp = sub.add_parser("packet", help="Build a Visual Anchor Design Packet")
    pp.add_argument("--screens", nargs="+", required=True)
    pp.add_argument("--out", required=True)
    pp.add_argument("--goal", default="")
    pp.add_argument("--states", nargs="+")
    pp.add_argument("--no-gold", action="store_true")
    pp.set_defaults(func=cmd_packet)

    pm = sub.add_parser("compare", help="Capture After state, verify invariants, and render Before/After/Diff Review Pack")
    pm.add_argument("--before", required=True, help="Path to packet's before/ directory")
    pm.add_argument("--screens", nargs="+", required=True)
    pm.add_argument("--out", required=True)
    pm.add_argument("--id", required=True, help="Short design slug")
    pm.add_argument("--states", nargs="+")
    pm.add_argument("--purity", nargs="+")
    pm.set_defaults(func=cmd_compare)

    pr = sub.add_parser("rubric", help="Print Taste Ledger brief for designer or critic role")
    pr.add_argument("--role", required=True, choices=("designer", "style_craft", "info_value", "nav_flow"))
    pr.add_argument("--screens", nargs="+")
    pr.set_defaults(func=cmd_rubric)

    pv = sub.add_parser("verdict", help="Ingest a human verdict into docs/ui-taste.json")
    pv.add_argument("--id", required=True)
    pv.add_argument("--verdict", required=True, choices=("approved", "rejected", "revised"))
    pv.add_argument("--screens", nargs="+", required=True)
    pv.add_argument("--feedback", required=True)
    pv.add_argument("--root-cause", action="append", default=[])
    pv.add_argument("--promoted-invariant", action="append", default=[])
    pv.add_argument("--missed-by", action="append", choices=("style_craft", "info_value", "nav_flow"), default=[])
    pv.add_argument("--critic-lesson", default=None)
    pv.add_argument("--screenshot", default=None)
    pv.add_argument("--model", default=None)
    pv.set_defaults(func=cmd_verdict)

    pf = sub.add_parser("filmstrip", help="Run a scored async loading filmstrip suite and optional BEFORE comparison")
    pf.add_argument("--suite", default="compendium_loading", choices=sorted(SUITES.keys()))
    pf.add_argument("--out", required=True)
    pf.add_argument("--only", nargs="+", help="Optional subset of scenario names")
    pf.add_argument("--compare", default=None, help="Optional BEFORE suite_report.json / all_scenarios.json to diff violations")
    pf.set_defaults(func=cmd_filmstrip)
    return p


def main(argv: Optional[List[str]] = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    return int(args.func(args))


if __name__ == "__main__":
    sys.exit(main())
