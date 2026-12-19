"""Visual Anchor Design Packets and Before/After/Diff Review Packs for UI design loops."""
from __future__ import annotations

from dataclasses import asdict
import json
import subprocess
import sys
import time
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence

from PIL import Image

TOOLS_DIR = Path(__file__).resolve().parent.parent
REPO_ROOT = TOOLS_DIR.parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

from ui_design.invariants import (  # noqa: E402
    check_screen_invariants,
    crawl_screen_input,
)
from ui_design.taste import load_taste_ledger  # noqa: E402
from wowsim.native import executable, populated_session  # noqa: E402
from wowsim.storyboard import (  # noqa: E402
    CaptureEntry,
    _render_contact_sheet,
    capture_slug,
)

STYLE_PART_QUICK_REF = """## WC.Style Quick Part Catalog (addon/WowCompanion/Style.lua)
Compose ONLY these parts — never ad-hoc SetColorTexture / custom fonts / foreign frames:
- Lists & Rows: `Style.List`, `Style.Container`, `Style.Lamp`, `Style.Ember`, `Style.RowHover`, `Style.Inert`, `Style.StateRow`, `Style.Charge`
- Headers & Nav: `WC.PageHeader`, `Style.Trail`, `Style.Chips`, `Style.Heading`, `Style.Legend`
- Controls: `Style.Button` / `Style.ButtonLook` (`SetLabel(text, also)` fixes width), `Style.Field`, `Style.FieldBox`, `Style.AreaBox`, `Style.MoneyField`, `Style.NumberField`
- Details & Info: `Style.TipBlock` / `Style.ItemTip`, `Style.Summary`, `Style.Bar`, `Style.Progress`, `Style.Icon` / `Style.IconDim`, `WC.Chart`
- Grounds & Rules: `Style.Well`, `Style.Stone`, `Style.PageRock`, `Style.VineLine`, `Style.VineJoin`, `Style.Spine`, `Style.Hairline`, `Style.Hairframe`
- Formatters & Constants: `Style.UNKNOWN` ("?"), `Style.Money`, `Style.Count`, `Style.Yards`, `Style.Ago`, `Style.Clock`, `Style.PANEL_PAD`, `Style.CLEAR`, `Style.HEAD_PAD`, `Style.HEAD_END`, `Style.SPLIT`
"""


def _capture_screen_set(
    screens: Sequence[str],
    out_dir: Path,
    *,
    window_size: str = "medium",
    states: Sequence[str] = ("populated",),
    crawl: bool = False,
    sim: Any = None,
) -> Dict[str, Any]:
    """Capture crisp 1:1 PNGs + invariant & crawl telemetry for a set of screens."""
    out_dir.mkdir(parents=True, exist_ok=True)
    if sim is None:
        sim = populated_session(window_size)

    entries: List[CaptureEntry] = []
    sheet_items: List[tuple] = []
    invariants_by_screen: Dict[str, Any] = {}
    crawls_by_screen: Dict[str, Any] = {}
    png_map: Dict[str, str] = {}

    for scr in screens:
        for st in states:
            sim.clear_errors()
            if st == "mouse":
                sim.set_input_mode("mouse")
            else:
                sim.set_input_mode("gamepad")
            sim.goto(scr)
            sim.tick(0.05, frames=4)

            t0 = time.perf_counter()
            slug = capture_slug(scr, st)
            png_path = out_dir / f"{slug}.png"
            viols, mets = check_screen_invariants(sim, scr, st, png_path=png_path)
            wall_ms = (time.perf_counter() - t0) * 1000.0
            img = Image.open(png_path)
            has_err = any(v.severity == "error" for v in viols)
            has_warn = any(v.severity == "warn" for v in viols)
            invariants_by_screen[f"{scr}@{st}"] = {
                "passed": not has_err,
                "violations": [v.to_dict() for v in viols],
                "metrics": mets,
            }
            audit = sim.audit_layout()
            if crawl and st == "populated" and scr != "agent:chat":
                cr = crawl_screen_input(sim, scr)
                crawls_by_screen[scr] = cr.to_dict()

            png_map[f"{scr}@{st}"] = str(png_path)
            entry = CaptureEntry(
                screen=scr,
                state=st,
                slug=slug,
                title=f"{scr} ({st})",
                png_path=png_path.name,
                width=img.width,
                height=img.height,
                wall_ms=round(wall_ms, 1),
                **audit,
                lua_errors=list(sim.lua_errors),
                wc_problems=list(sim.wc_problems),
                non_blank_coverage=mets["non_bg"],
                pixel_std=mets["std_luma"],
                status="FAIL" if has_err else ("WARN" if has_warn else "PASS"),
            )
            entries.append(entry)
            sheet_items.append((entry, img))

    sheet_path = out_dir / "contact_sheet.png"
    if sheet_items:
        _render_contact_sheet(
            sheet_items,
            sheet_path,
            header_title=f"Companion UI Packet ({len(sheet_items)} captures)",
            header_sub=", ".join(screens),
            cols=min(3, len(sheet_items)),
            thumb_w=600,
            thumb_h=400,
        )

    entry_dicts = [asdict(e) for e in entries]
    manifest = {
        "out_dir": str(out_dir),
        "sheet_path": str(sheet_path) if entries else "",
        "entries": entry_dicts,
        "pngs": png_map,
        "invariants": invariants_by_screen,
        "crawls": crawls_by_screen,
    }
    text = json.dumps(manifest, indent=2) + "\n"
    (out_dir / "manifest.json").write_text(text, encoding="utf-8")
    (out_dir / "storyboard.json").write_text(text, encoding="utf-8")
    return manifest


def build_design_packet(
    target_screens: Sequence[str],
    out_dir: Path,
    *,
    goal_text: str = "",
    include_gold_siblings: bool = True,
    states: Sequence[str] = ("populated", "mouse"),
    sim: Any = None,
) -> Dict[str, Any]:
    """Assemble a complete model-agnostic Visual Anchor Design Packet before any Lua edits."""
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    ledger = load_taste_ledger()

    gold_entries = ledger.relevant_gold(target_screens) if include_gold_siblings else []
    gold_screens = [g["screen"] for g in gold_entries if g.get("screen") not in target_screens]

    before_dir = out_dir / "before"
    before_manifest = _capture_screen_set(target_screens, before_dir, states=states, crawl=True, sim=sim)

    gold_manifest: Dict[str, Any] = {}
    if gold_screens:
        gold_dir = out_dir / "gold_siblings"
        gold_manifest = _capture_screen_set(gold_screens, gold_dir, states=("populated",), crawl=False, sim=sim)

    brief_lines = [
        "# UI Design Anchor Packet",
        "",
        f"**Target screens:** {', '.join(f'`{s}`' for s in target_screens)}",
    ]
    if goal_text:
        brief_lines.extend(["", "## Design Goal", goal_text])

    brief_lines.extend([
        "",
        "## Rendered Visual References (INSPECT THESE WITH `read_file` BEFORE CODING)",
        f"- Before contact sheet: `{before_manifest['sheet_path']}`",
    ])
    for key, path in before_manifest["pngs"].items():
        brief_lines.append(f"- Target `{key}`: `{path}`")
    if gold_manifest:
        brief_lines.append(f"- Gold-standard sibling sheet: `{gold_manifest['sheet_path']}`")
        for key, path in gold_manifest["pngs"].items():
            brief_lines.append(f"- Gold reference `{key}`: `{path}`")

    brief_lines.extend([
        "",
        STYLE_PART_QUICK_REF,
        "",
        ledger.format_designer_brief(target_screens),
        "",
        "## Mandatory Verification Command Before Submitting Candidate",
        f"```powershell\npython -I tools/guard.py tools/ui_design/cli.py check --screens {' '.join(target_screens)}\n```",
    ])

    brief_path = out_dir / "DESIGN_PACKET.md"
    brief_path.write_text("\n".join(brief_lines) + "\n", encoding="utf-8")

    packet = {
        "brief_path": str(brief_path),
        "before_dir": str(before_dir),
        "before_manifest": before_manifest,
        "gold_manifest": gold_manifest,
        "target_screens": list(target_screens),
        "gold_screens": gold_screens,
    }
    (out_dir / "packet.json").write_text(json.dumps(packet, indent=2) + "\n", encoding="utf-8")
    return packet


def build_review_pack(
    before_dir: Path,
    target_screens: Sequence[str],
    out_dir: Path,
    *,
    design_id: str,
    states: Sequence[str] = ("populated", "mouse"),
    purity_paths: Optional[Sequence[Path]] = None,
    critic_results: Optional[List[Dict[str, Any]]] = None,
    sim: Any = None,
) -> Dict[str, Any]:
    """Capture After state, compute pixel/SSIM diff sheet vs Before, and emit Markdown Review Carousel."""
    before_dir = Path(before_dir)
    out_dir = Path(out_dir)
    after_dir = out_dir / "after"
    diff_dir = out_dir / "diff"

    after_manifest = _capture_screen_set(target_screens, after_dir, states=states, crawl=True, sim=sim)
    diff = subprocess.run(
        [executable(), "diff", "--before", before_dir, "--after", after_dir,
         "--out", diff_dir, "--include-identical", "--json"],
        stdout=subprocess.PIPE,
    )
    if not diff.stdout:
        diff.check_returncode()
    diff_report = json.loads(diff.stdout)

    purity_viols = []
    if purity_paths:
        from ui_design.invariants import check_style_purity
        purity_viols = [v.to_dict() for v in check_style_purity(purity_paths)]

    all_errors = [v for v in purity_viols if v["severity"] == "error"]
    for key, inv in after_manifest["invariants"].items():
        all_errors.extend(v for v in inv["violations"] if v["severity"] == "error")
    for scr, cr in after_manifest["crawls"].items():
        all_errors.extend(v for v in cr["violations"] if v["severity"] == "error")

    md = [
        f"# UI Review Pack: {design_id}",
        "",
        f"- **Mechanical Gate:** {'PASS (0 errors)' if not all_errors else f'FAIL ({len(all_errors)} errors)'}",
        f"- **Diff Sheet:** `{diff_report['diff_sheet']}`",
        f"- **After Contact Sheet:** `{after_manifest['sheet_path']}`",
        "",
    ]

    if all_errors:
        md.append("## Blocking Mechanical Violations")
        for err in all_errors:
            md.append(f"- `{err['rule']}` on `{err['screen']}`: {err['message']}")
        md.append("")

    md.append("## Visual Before / After / Diff Summary")
    for entry in diff_report["entries"]:
        md.append(
            f"- `{entry['screen']}@{entry['state']}`: status=`{entry['status']}`, "
            f"SSIM=`{entry['ssim']:.4f}`, diff_pixels=`{entry['changed_ratio'] * 100:.2f}%`"
        )
    md.append("")

    if critic_results:
        md.append("## Adversarial Critic Panel")
        for cr in critic_results:
            verdict = "APPROVED" if cr.get("approved") else "CHANGES REQUESTED"
            md.append(f"- **{cr.get('role', 'Critic')}**: {verdict}")
            for d in cr.get("blocking_defects", []):
                md.append(f"  - Blocking: {d}")
        md.append("")

    md.extend([
        "## Record Verdict (Feeds Back Into Self-Improving Taste Ledger)",
        "```powershell",
        f"python -I tools/guard.py tools/ui_design/cli.py verdict --id {design_id} --verdict approved --screens {' '.join(target_screens)} --feedback \"...\"",
        "```",
    ])

    review_md = out_dir / "REVIEW.md"
    review_md.write_text("\n".join(md) + "\n", encoding="utf-8")

    result = {
        "design_id": design_id,
        "mechanical_passed": len(all_errors) == 0,
        "error_count": len(all_errors),
        "errors": all_errors,
        "after_manifest": after_manifest,
        "diff_sheet_path": diff_report["diff_sheet"],
        "diff_entries": diff_report["entries"],
        "review_md": str(review_md),
    }
    (out_dir / "review.json").write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    return result
