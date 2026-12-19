---
name: ui-design-loop
description: Self-improving multi-agent UI design harness built on WoWSim and wowsim-core. Use whenever designing, restyling, refactoring, or reviewing any WoW Companion addon UI page (Compendium, Counter, Errands, Mailbox, Agent Chat/Panel, Settings) across any model (Claude, Gemini, Codex).
---

# WoW Companion Self-Improving UI Design Loop

Every UI design change follows this exact 5-step closed loop so any model (Claude, Gemini, Codex) matches our visual language, navigation laws, and information density standards before the user sees a single screenshot.

Build once if needed:
```powershell
wc-dev cargo build --manifest-path crates/wowsim-core/Cargo.toml --release --locked --bin wowsim
```
The examples below call `./crates/wowsim-core/target/release/wowsim.exe` directly as `wowsim`.

## Step 1: Build the Visual Anchor Packet (Before Touching Lua)

```powershell
wowsim design packet --screens <screen1> <screen2> --out <scratch_dir> --goal "<design goal>"
```

**Mandatory:** Open `<scratch_dir>/DESIGN_PACKET.md` and visually inspect EVERY Before PNG and Gold-Standard sibling PNG with `read_file` BEFORE editing any Lua. Never design blind from prose alone.

## Step 2: Implement Using `WC.Style` Parts Only

- Compose only `WC.Style` parts (`Style.Well`, `Style.List`, `Style.Container`, `Style.Lamp`, `Style.VineLine`, `Style.Spine`, `Style.Summary`, `Style.TipBlock`, `Style.Button`, `Style.Field`, `Style.UNKNOWN`).
- Never call `:SetColorTexture` or `CreateFont` directly inside page code.
- Never overload a row with both press-to-navigate and hold-to-action.
- Never replace an already-known layout with full-well placeholder loading screens — use inline loading indicators in place so geometry holds still.
- Every side panel must earn its pixels with actionable, non-redundant player information.

## Step 3: Run the Mechanical Gate & Before/After Visual Diff

```powershell
wowsim design compare --before "<scratch_dir>/before" --screens <screen1> <screen2> --out "<scratch_dir>" --id <design_id> --purity <edited_lua_files>
```

This runs:
- Static Style Purity lint (`style.no_raw_color_texture`, `style.no_raw_font_object`)
- Live `WoWSim` invariants (0 Lua errors, 0 `WC.Problem`, single cursor, zero press+hold collisions, zero focusable headings, `Style.UNKNOWN` `"?"`, side-panel preservation, non-blank render, `audit_layout()`)
- Live gamepad + mouse input crawl (`PADDOWN`/`PADUP`, `PAD1` door push + `PAD2` pop cursor restoration, mouse mode hides legend, mouse hover)
- Pixel/SSIM Before/After/Diff contact sheet + `REVIEW.md`

**Do NOT proceed to critics or user review while `mechanical_passed` is false.** Visually inspect the Diff Sheet and After PNGs with `read_file`.

## Step 4: Run the 3 Independent Adversarial Critics (or `loop_workflow.py`)

For Antigravity agents with `run_workflow`, run the full automated loop directly:
```python
run_workflow(
    ScriptPath="<checkout>/docs/skills/ui-design-loop/loop_workflow.py",
    Description="UI Design Loop: <design_id>",
    Args={"design_id": "<id>", "goal": "<goal>", "screens": ["..."], "out_dir": "<scratch_dir>"},
)
```

For single-agent CLIs (Claude Code / Codex), spawn 3 separate read-only reviewers (fresh context, seeing ONLY the Diff Sheet, After PNGs, `storyboard.json`, and their role rubric from `wowsim design rubric --role <style_craft|info_value|nav_flow>`):
1. **Style & Craft Critic** (`style_craft`)
2. **Info Value & Space Critic** (`info_value`)
3. **Navigation & Flow Critic** (`nav_flow`)

Revise until all 3 critics approve with zero blocking defects, then present the Before/After/Diff PNGs to the user.

## Async Loading Filmstrips & Fast Parallel Audits

For loading-state or multi-file UI audits, capture scored filmstrip sheets in one command (backed by `storyboard::loading::rules` — catches stuck `0%` bars, >8 px row jumps, frame-0 stale footers, and raw internal IDs):

```powershell
wowsim design filmstrip --suite compendium_loading --out <scratch_dir> [--compare <before/suite_report.json>]
```

Then run the fast parallel-cluster audit workflow (`docs/skills/ui-design-loop/audit_workflow.py`) so code reading fans out across 3–4 small module clusters in parallel with visual filmstrip inspection instead of bottlenecking on one sequential reader:

```python
run_workflow(
    ScriptPath="<checkout>/docs/skills/ui-design-loop/audit_workflow.py",
    Description="UI Audit: <title>",
    Args={
        "title": "<title>",
        "focus": "<questions/failure modes>",
        "clusters": [{"name": "Cluster A", "files": ["..."]}],
        "filmstrip_dir": "<scratch_dir>",
    },
)
```

## Step 5: Self-Improve From Every User Verdict

After the user approves, tweaks, or rejects a design, **always** ingest the verdict back into `docs/ui-taste.json`:

```powershell
wowsim design verdict `
  --id <design_id> `
  --verdict <approved|rejected|revised> `
  --screens <screen1> <screen2> `
  --feedback "<user's exact feedback>" `
  --missed-by <style_craft|info_value|nav_flow> `
  --critic-lesson "<concrete rule so critics never miss this again>" `
  --screenshot "<path/to/png>"
```

If a rejection reveals a rule that can be checked deterministically (e.g. a layout, cursor, loading, or input constraint), **also promote it into `crates/wowsim-core/src/bin/design/invariants.rs`** so no model can ever produce that defect class again.
