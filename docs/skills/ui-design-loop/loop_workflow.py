"""Reusable multi-agent UI Design Loop script for Antigravity `run_workflow`.

Args (JSON passed to run_workflow Args):
  - design_id (str): short slug for this design run (e.g. "filtering-redesign-v1")
  - goal (str): what UI change to design and implement
  - screens (list[str]): WoWSim screens affected (e.g. ["compendium:zone", "counter:sell"])
  - out_dir (str): scratch output directory for packets, renders, diffs, review.md
  - max_rounds (int, default 2): maximum Designer <-> Critic revision cycles
  - designer_model (str, default "inherit"): model tier for the Designer agent
  - critic_model (str, default "inherit"): model tier for the 3 Adversarial Critics
"""
import json

WOWSIM = "wc-dev cargo run --manifest-path crates/wowsim-core/Cargo.toml --release --locked --bin wowsim --"

design_id = args["design_id"]
goal = args["goal"]
screens = list(args["screens"])
out_dir = args["out_dir"]
max_rounds = int(args.get("max_rounds", 2))
designer_model = args.get("designer_model", "inherit")
critic_model = args.get("critic_model", "inherit")
screens_arg = " ".join(screens)

CRITIC_SCHEMA = {
    "type": "object",
    "properties": {
        "role": {"type": "string"},
        "approved": {"type": "boolean"},
        "blocking_defects": {"type": "array", "items": {"type": "string"}},
        "non_blocking_notes": {"type": "array", "items": {"type": "string"}},
    },
    "required": ["role", "approved", "blocking_defects"],
}

DESIGNER_SCHEMA = {
    "type": "object",
    "properties": {
        "summary": {"type": "string"},
        "edited_files": {"type": "array", "items": {"type": "string"}},
        "mechanical_passed": {"type": "boolean"},
        "diff_sheet_path": {"type": "string"},
        "review_md": {"type": "string"},
    },
    "required": ["summary", "edited_files", "mechanical_passed", "diff_sheet_path"],
}

phase("Anchor Packet")
packet_out = await call_tool(
    "run_command",
    CommandLine=f'{WOWSIM} design packet --screens {screens_arg} --out "{out_dir}" --goal {json.dumps(goal)}',
    WaitMsBeforeAsync=10000,
    toolSummary="Build UI Design Anchor Packet",
)
log("Anchor packet built:", packet_out[:500])

designer = agent(
    f"""You are the WoW Companion UI Designer working on `{design_id}`.
Read `{out_dir}/DESIGN_PACKET.md` AND visually inspect EVERY Before PNG and Gold-Standard sibling PNG listed in it using `read_file` BEFORE editing any Lua.
Rules:
1. Compose ONLY `WC.Style` parts — never ad-hoc `SetColorTexture`, custom fonts, or foreign chrome.
2. Every pixel must earn its space with actionable player information (zero filler panels, zero blank placeholders).
3. Never combine press-to-navigate with hold-to-action; preserve single cursor and gamepad/mouse parity.
4. After editing, run:
   `{WOWSIM} design compare --before "{out_dir}/before" --screens {screens_arg} --out "{out_dir}" --id {design_id} --purity <edited_lua_files>`
   and visually inspect the generated diff sheet and After PNGs with `read_file`. Do NOT call `finish` until `mechanical_passed` is true.""",
    role="UI Designer",
    type_name="self",
    workspace="inherit",
    model=designer_model,
)

CRITIC_ROLES = [
    ("style_craft", "Style & Craft Critic"),
    ("info_value", "Info Value & Space Critic"),
    ("nav_flow", "Navigation & Flow Critic"),
]

final_design = None
final_critics = []

for round_idx in range(1, max_rounds + 1):
    phase(f"Round {round_idx}: Design")
    if round_idx == 1:
        d_prompt = (
            f"Design and implement the goal:\n{goal}\n\n"
            f"Target screens: {screens_arg}\n"
            f"Anchor packet: `{out_dir}/DESIGN_PACKET.md`\n"
            f"Run `wowsim design compare` and visually verify your renders before calling `finish`."
        )
    else:
        defect_lines = []
        for c in final_critics:
            if not c.get("approved"):
                for d in c.get("blocking_defects", []):
                    defect_lines.append(f"- [{c.get('role')}] {d}")
        d_prompt = (
            "The independent Adversarial Critic Panel found blocking defects:\n"
            + "\n".join(defect_lines)
            + f"\n\nFix EVERY blocking defect cleanly from first principles, re-run `wowsim design compare` to `{out_dir}` "
            f"(passing `--purity` on all edited Lua files), visually verify the updated PNGs, and call `finish`."
        )

    final_design = await designer(d_prompt, DESIGNER_SCHEMA)
    log(f"Round {round_idx} Designer done:", json.dumps(final_design))

    phase(f"Round {round_idx}: Adversarial Critics")

    async def run_critic(item):
        role_key, role_title = item
        rubric = await call_tool(
            "run_command",
            CommandLine=f"{WOWSIM} design rubric --role {role_key} --screens {screens_arg}",
            WaitMsBeforeAsync=5000,
            toolSummary=f"Load {role_key} rubric",
        )
        c_prompt = (
            f"You are an independent, ruthless **{role_title}** reviewing candidate UI `{design_id}` (Round {round_idx}).\n"
            f"You MUST visually inspect these files with `read_file`:\n"
            f"1. Before/After/Diff sheet: `{final_design['diff_sheet_path']}`\n"
            f"2. After renders + crawl/invariant telemetry: `{out_dir}/after/storyboard.json` and `{out_dir}/review.json`\n"
            f"3. Gold-standard sibling sheet (if present): `{out_dir}/gold_siblings/contact_sheet.png`\n\n"
            f"Judge ONLY from the rendered pixels, layout geometry, and interaction trace. Ignore designer claims.\n"
            f"Approve ONLY if there are ZERO blocking defects for your role.\n\n{rubric}"
        )
        res = await agent(
            c_prompt,
            CRITIC_SCHEMA,
            role=role_title,
            type_name="research",
            model=critic_model,
        )
        res["role"] = role_key
        return res

    final_critics = await parallel(CRITIC_ROLES, run_critic)
    log(f"Round {round_idx} Critics:", json.dumps(final_critics))
    if all(c.get("approved") for c in final_critics):
        log(f"All 3 critics APPROVED in Round {round_idx}!")
        break

del designer

print(json.dumps({
    "design_id": design_id,
    "all_critics_approved": all(c.get("approved") for c in final_critics),
    "designer": final_design,
    "critics": final_critics,
    "review_md": f"{out_dir}/REVIEW.md",
    "diff_sheet": final_design["diff_sheet_path"] if final_design else "",
}, indent=2))
