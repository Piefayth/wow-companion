"""Fast parallel-cluster UI & State-Machine Audit workflow for `run_workflow`.

Avoids single-agent read bottlenecks by fanning out narrow code-module cluster readers
in parallel with a Visual Filmstrip Auditor, then synthesizing into root-cause classes.

Args (JSON passed to run_workflow Args):
  - title (str): audit title (e.g. "Compendium Loading Audit" or "Filtering Redesign Audit")
  - focus (str): specific failure modes / questions to investigate
  - clusters (list[dict]): [{"name": "BookTab + PageChrome", "files": ["addon/WowCompanion_Compendium/BookTab.lua", ...]}]
  - filmstrip_dir (str, optional): directory containing *_filmstrip.png + suite_report.json / all_scenarios.json
  - reader_model (str, default "inherit"): model tier for narrow parallel readers ("flash" or "inherit")
  - synth_model (str, default "inherit"): model tier for the Architecture Synthesizer
"""
import json

title = args["title"]
focus = args["focus"]
clusters = list(args["clusters"])
filmstrip_dir = args.get("filmstrip_dir") or ""
reader_model = args.get("reader_model", "inherit")
synth_model = args.get("synth_model", "inherit")

CLUSTER_SCHEMA = {
    "type": "object",
    "properties": {
        "cluster": {"type": "string"},
        "state_machines": {"type": "array", "items": {"type": "string"}},
        "flaws": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "id": {"type": "string"},
                    "title": {"type": "string"},
                    "files": {"type": "array", "items": {"type": "string"}},
                    "mechanism": {"type": "string"},
                    "symptom": {"type": "string"},
                },
                "required": ["id", "title", "files", "mechanism", "symptom"],
            },
        },
    },
    "required": ["cluster", "flaws"],
}

VISUAL_SCHEMA = {
    "type": "object",
    "properties": {
        "filmstrips_inspected": {"type": "array", "items": {"type": "string"}},
        "defects": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "scenario": {"type": "string"},
                    "frame": {"type": "string"},
                    "defect_class": {"type": "string"},
                    "description": {"type": "string"},
                    "severity": {"type": "string"},
                },
                "required": ["scenario", "frame", "defect_class", "description", "severity"],
            },
        },
    },
    "required": ["filmstrips_inspected", "defects"],
}

SYNTH_SCHEMA = {
    "type": "object",
    "properties": {
        "root_cause_classes": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "class_id": {"type": "string"},
                    "title": {"type": "string"},
                    "enabling_structure": {"type": "string"},
                    "clean_fix": {"type": "string"},
                    "code_deleted": {"type": "string"},
                },
                "required": ["class_id", "title", "enabling_structure", "clean_fix"],
            },
        },
        "unified_architecture": {"type": "string"},
        "execution_order": {"type": "array", "items": {"type": "string"}},
    },
    "required": ["root_cause_classes", "unified_architecture", "execution_order"],
}

phase(f"Parallel Cluster & Visual Audit: {title}")

tasks = []
for cl in clusters:
    flist = "\n".join(f"- `{f}`" for f in cl["files"])
    prompt = (
        f"You are a focused read-only Code Auditor for cluster **{cl['name']}** in `{title}`.\n"
        f"Read ONLY these files thoroughly:\n{flist}\n\n"
        f"Audit focus:\n{focus}\n\n"
        "Cite exact `file:line` references for every flaw or state-machine contradiction. Call `finish` with JSON."
    )
    tasks.append(("code", cl["name"], prompt, CLUSTER_SCHEMA))

if filmstrip_dir:
    vprompt = (
        f"You are a ruthless Visual Filmstrip Auditor for `{title}`.\n"
        f"Inspect ALL `*_filmstrip.png` contact sheets and `suite_report.json` / `all_scenarios.json` inside `{filmstrip_dir}` using `read_file`.\n"
        f"Also read `docs/ui-taste.json`.\n"
        f"Audit focus:\n{focus}\n\n"
        "Report ONLY defects actually visible in the PNGs and telemetry. Call `finish` with JSON."
    )
    tasks.append(("visual", "Visual Filmstrips", vprompt, VISUAL_SCHEMA))

results = await parallel(
    tasks,
    lambda t: agent(t[2], t[3], role=f"Auditor: {t[1]}", type_name="research", model=reader_model),
)

code_results = [r for t, r in zip(tasks, results) if t[0] == "code"]
visual_result = next((r for t, r in zip(tasks, results) if t[0] == "visual"), None)
log("Cluster audits done:", len(code_results), "| visual:", visual_result is not None)

phase("Root-Cause Architecture Synthesis")
synth_prompt = (
    f"You are a Principal UI Systems Architect synthesizing `{title}`.\n"
    "Standing rules: REMOVING code is top priority; identify WHY the architecture permitted each whole CLASS of defect and remove the enabling structure.\n\n"
    f"## Focus\n{focus}\n\n"
    f"## Parallel Code Cluster Audits\n{json.dumps(code_results, indent=2)}\n\n"
    f"## Visual Filmstrip Audit\n{json.dumps(visual_result, indent=2)}\n\n"
    "Collapse all findings into the minimal set of root-cause classes, a single unified architecture, and an ordered fix plan. Call `finish`."
)
synthesis = await agent(synth_prompt, SYNTH_SCHEMA, role="Architecture Synthesizer", type_name="research", model=synth_model)

print(json.dumps({
    "title": title,
    "code_clusters": code_results,
    "visual_audit": visual_result,
    "synthesis": synthesis,
}, indent=2))
