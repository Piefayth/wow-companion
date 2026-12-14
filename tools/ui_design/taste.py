"""Self-improving Taste Ledger for the multi-agent UI design loop.

Stores approved gold-standard screens, rejected anti-patterns, critic rubrics,
and critic blind spots in docs/ui-taste.json so every player verdict permanently
improves future design runs across all models (Claude, Gemini, Codex, etc.).
"""
from __future__ import annotations

import datetime as dt
import json
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence

TOOLS_DIR = Path(__file__).resolve().parent.parent
REPO_ROOT = TOOLS_DIR.parent
DEFAULT_LEDGER_PATH = REPO_ROOT / "docs" / "ui-taste.json"


@dataclass
class TasteLedger:
    path: Path
    data: Dict[str, Any] = field(default_factory=dict)

    def save(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.path.write_text(json.dumps(self.data, indent=2) + "\n", encoding="utf-8")

    def relevant_antipatterns(self, screens: Optional[Sequence[str]] = None) -> List[Dict[str, Any]]:
        all_ap = self.data.get("rejected_antipatterns", [])
        if not screens:
            return list(all_ap)
        want = set(screens)
        want_prefixes = {s.split(":", 1)[0] for s in want}
        out = []
        for ap in all_ap:
            ap_screens = ap.get("screens", [])
            if "*" in ap_screens or any(s in want or s.split(":", 1)[0] in want_prefixes for s in ap_screens):
                out.append(ap)
        return out

    def relevant_gold(self, screens: Optional[Sequence[str]] = None) -> List[Dict[str, Any]]:
        all_gold = self.data.get("gold_references", [])
        if not screens:
            return list(all_gold)
        want = set(screens)
        # Always include matching screens plus up to 2 sibling gold references so any model sees the visual language
        exact = [g for g in all_gold if g.get("screen") in want]
        others = [g for g in all_gold if g.get("screen") not in want]
        return exact + others[: max(2, 4 - len(exact))]

    def format_designer_brief(self, screens: Optional[Sequence[str]] = None) -> str:
        """Compact, model-agnostic design constraints derived from the Taste Ledger."""
        lines = ["## Companion UI Design Laws (Executable + Taste Ledger)"]
        for p in self.data.get("design_principles", []):
            enforced = f" [ENFORCED: {p['enforced_by']}]" if p.get("enforced_by") else ""
            lines.append(f"- **{p['id']}**{enforced}: {p['rule']}")

        gold = self.relevant_gold(screens)
        if gold:
            lines.append("\n## Gold-Standard Reference Screens (Match This Aesthetic & Density)")
            for g in gold:
                lines.append(f"- `{g['screen']}`: {g['why_kept']}")

        aps = self.relevant_antipatterns(screens)
        if aps:
            lines.append("\n## Hard-Rejected Anti-Patterns (Never Repeat These)")
            for ap in aps:
                lines.append(f"- **{ap['id']}** ({ap.get('date', '')}): \"{ap.get('player_quote', '')}\"")
                for rc in ap.get("root_causes", []):
                    lines.append(f"  - Root cause: {rc}")
        return "\n".join(lines)

    def format_critic_brief(self, role: str, screens: Optional[Sequence[str]] = None) -> str:
        """Role-specific rubric + past critic misses for an adversarial UI critic."""
        rubrics = self.data.get("critic_rubrics", {})
        if role not in rubrics:
            raise ValueError(f"Unknown critic role {role!r}; expected one of {sorted(rubrics)}")
        lines = [f"## Adversarial Critic Rubric: {role}"]
        for item in rubrics[role]:
            lines.append(f"- {item}")

        # Include principles for this role
        rel_principles = [p for p in self.data.get("design_principles", []) if p.get("category") == role]
        if rel_principles:
            lines.append("\n### Governing Principles")
            for p in rel_principles:
                lines.append(f"- **{p['id']}**: {p['rule']}")

        # Include past misses where this critic let a player-rejected flaw slip through
        misses = [m for m in self.data.get("critic_misses", []) if m.get("critic_role") in (role, "*")]
        if misses:
            lines.append("\n### Past Critic Blind Spots (Do NOT Miss These Again)")
            for m in misses[-10:]:
                lines.append(f"- [{m.get('date', '')}] {m.get('lesson', '')} (verdict: {m.get('player_feedback', '')})")

        aps = self.relevant_antipatterns(screens)
        if aps:
            lines.append("\n### Known Rejected Anti-Patterns")
            for ap in aps:
                lines.append(f"- **{ap['id']}**: \"{ap.get('player_quote', '')}\"")
        return "\n".join(lines)


def load_taste_ledger(path: Path = DEFAULT_LEDGER_PATH) -> TasteLedger:
    p = Path(path)
    if not p.is_file():
        raise FileNotFoundError(f"Taste ledger not found at {p}")
    data = json.loads(p.read_text(encoding="utf-8"))
    return TasteLedger(path=p, data=data)


def record_verdict(
    *,
    verdict: str,  # "approved" | "rejected" | "revised"
    screens: Sequence[str],
    feedback: str,
    design_id: str,
    root_causes: Optional[Sequence[str]] = None,
    promoted_invariants: Optional[Sequence[str]] = None,
    missed_by_critics: Optional[Sequence[str]] = None,
    critic_lesson: Optional[str] = None,
    screenshot_path: Optional[str] = None,
    model: Optional[str] = None,
    ledger_path: Path = DEFAULT_LEDGER_PATH,
) -> Dict[str, Any]:
    """Ingest a player verdict and self-improve the Taste Ledger & critic rubrics."""
    if verdict not in ("approved", "rejected", "revised"):
        raise ValueError(f"Invalid verdict {verdict!r}; must be approved, rejected, or revised")
    ledger = load_taste_ledger(ledger_path)
    today = dt.date.today().isoformat()
    entry: Dict[str, Any] = {
        "id": design_id,
        "date": today,
        "verdict": verdict,
        "screens": list(screens),
        "feedback": feedback,
        "model": model or "",
        "screenshot": screenshot_path or "",
        "promoted_invariants": list(promoted_invariants or []),
    }
    ledger.data.setdefault("verdict_history", []).append(entry)

    if verdict == "approved":
        for scr in screens:
            existing = next((g for g in ledger.data.setdefault("gold_references", []) if g.get("screen") == scr), None)
            if existing:
                existing["why_kept"] = f"{existing['why_kept']} | [{today}] {feedback}"
                if screenshot_path:
                    existing["screenshot"] = screenshot_path
            else:
                ledger.data["gold_references"].append({
                    "id": f"gold-{design_id}-{scr.replace(':', '-')}",
                    "screen": scr,
                    "why_kept": feedback,
                    "screenshot": screenshot_path or "",
                    "tags": [scr.split(":", 1)[0]],
                })
    elif verdict == "rejected":
        ledger.data.setdefault("rejected_antipatterns", []).append({
            "id": f"reject-{today}-{design_id}",
            "date": today,
            "screens": list(screens),
            "verdict": "rejected",
            "player_quote": feedback,
            "root_causes": list(root_causes or [feedback]),
            "promoted_invariants": list(promoted_invariants or []),
            "screenshot": screenshot_path or "",
        })

    # Record critic blind spots & auto-append lesson to critic rubric if provided
    if missed_by_critics:
        lesson = critic_lesson or feedback
        for role in missed_by_critics:
            ledger.data.setdefault("critic_misses", []).append({
                "date": today,
                "design_id": design_id,
                "critic_role": role,
                "player_feedback": feedback,
                "lesson": lesson,
            })
            rubric_list = ledger.data.setdefault("critic_rubrics", {}).get(role)
            if isinstance(rubric_list, list) and lesson not in rubric_list:
                rubric_list.append(f"[Learned {today}] {lesson}")

    ledger.save()
    return entry
