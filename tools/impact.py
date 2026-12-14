"""Impact & minimal test selector for WoW Companion.

Given one or more changed files (or `--git` for current working-tree/staged changes),
prints in <0.5s:
  - Addon ownership, reverse .toc dependents, WC.Send -> :On bus listeners,
    WC.Provide -> WC.Use/WC.Has capability callers
  - Rust reverse module dependents and `cargo test` module filters
  - Python reverse import dependents
  - Whether docs/shipping.md (packaging/index.ps1 + the_shipping_index_is_current) is affected
  - Exact ordered minimal list of tools/test_*.py suites + linters to run

Usage:
    python -I tools/guard.py tools/impact.py addon/WowCompanion_Nav/Arrow.lua
    python -I tools/guard.py tools/impact.py --git
    python -I tools/guard.py tools/impact.py --git --json
"""
import argparse
import ast
import glob
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import check_deps as cd  # noqa: E402

PROVIDE_RE = re.compile(r"""\bWC\.Provide\s*\(\s*["']([^"']+)["']""")
USE_CAP_RE = re.compile(r"""\bWC\.(?:Use|Has)\s*\(\s*["']([^"']+)["']""")
ADDON_PATH_RE = re.compile(r"""addon[/\\]([A-Za-z0-9_]+)(?:[/\\]([A-Za-z0-9_.-]+\.(?:lua|toc)))?""")
QUOTED_STR_RE = re.compile(r"""["']([A-Za-z0-9_./\\-]+)["']""")


def _norm(path):
    p = path.replace("\\", "/")
    if os.path.isabs(path):
        try:
            p = os.path.relpath(path, ROOT).replace("\\", "/")
        except ValueError:
            pass
    return p.lstrip("./")


def git_changed():
    """Return uncommitted (staged + unstaged + untracked) repo-relative paths."""
    p = subprocess.run(
        ["git", "-C", ROOT, "status", "--porcelain"],
        capture_output=True, text=True, encoding="utf-8", check=True,
    )
    out = []
    for line in p.stdout.splitlines():
        if len(line) < 4:
            continue
        rel = line[3:].strip()
        if " -> " in rel:
            rel = rel.split(" -> ", 1)[1]
        out.append(_norm(rel.strip('"')))
    return sorted(set(out))


def _capability_graph(parts):
    """Return ({cap: {provider addons}}, {cap: {consumer addons}}, {addon: {provides}}, {addon: {uses}})."""
    providers, consumers = {}, {}
    by_addon_prov, by_addon_use = {a: set() for a in parts}, {a: set() for a in parts}
    for name, a in parts.items():
        folder = os.path.join(ROOT, "addon", name)
        for rel in a["files"]:
            if cd._is_data_pack(name, rel):
                continue
            raw, _ = cd._read_lua_source(os.path.join(folder, rel), name, rel)
            nocom = cd.COMMENTS.sub("", raw)
            for m in PROVIDE_RE.finditer(nocom):
                cap = m.group(1)
                providers.setdefault(cap, set()).add(name)
                by_addon_prov[name].add(cap)
            for m in USE_CAP_RE.finditer(nocom):
                cap = m.group(1)
                consumers.setdefault(cap, set()).add(name)
                by_addon_use[name].add(cap)
    return providers, consumers, by_addon_prov, by_addon_use


def _tool_paths():
    paths = {}
    for p in glob.glob(os.path.join(HERE, "*.py")):
        paths[os.path.basename(p)[:-3]] = p
    for sub in ("art", "data", "nav", "wowsim"):
        for p in glob.glob(os.path.join(HERE, sub, "*.py")):
            paths[f"{sub}/{os.path.basename(p)[:-3]}"] = p
    return paths


INFRA_MODS = {"luagame", "game", "guard", "check_deps", "verify", "impact", "saves"}


def _code_strings(path):
    """Yield string literals in code (excluding module/class/function docstrings and comments)."""
    src = open(path, encoding="utf-8-sig", errors="replace").read()
    tree = ast.parse(src, filename=path)
    doc_ids = set()
    for node in ast.walk(tree):
        if isinstance(node, (ast.Module, ast.ClassDef, ast.FunctionDef, ast.AsyncFunctionDef)):
            if node.body and isinstance(node.body[0], ast.Expr):
                val = node.body[0].value
                if isinstance(val, ast.Constant) and isinstance(val.value, str):
                    doc_ids.add(id(val))
    for node in ast.walk(tree):
        if isinstance(node, ast.Constant) and isinstance(node.value, str) and id(node) not in doc_ids:
            yield node.value


def _test_coverage_map(parts, tool_graph, tool_paths):
    """Map each tool module to the addon files and addon folders it references (transitively)."""
    addon_names = set(parts)
    by_base = {}
    for aname, a in parts.items():
        for rel in a["files"]:
            by_base.setdefault(rel, set()).add(f"addon/{aname}/{rel}")
    unique_lua = {rel: next(iter(s)) for rel, s in by_base.items() if len(s) == 1}

    direct_addons, direct_files = {}, {}
    for mod, path in tool_paths.items():
        addons_hit, files_hit = set(), set()
        if mod not in INFRA_MODS and (
            mod.rsplit("/", 1)[-1].startswith("test_")
            or mod.startswith("harness_")
            or mod.startswith("wowsim/")
        ):
            for literal in _code_strings(path):
                matched_specific = False
                for m in ADDON_PATH_RE.finditer(literal):
                    aname, rel = m.group(1), m.group(2)
                    if aname in addon_names:
                        if rel and rel.endswith(".lua"):
                            files_hit.add(f"addon/{aname}/{rel}")
                            matched_specific = True
                        else:
                            addons_hit.add(aname)
                if matched_specific:
                    continue
                tok = literal.replace("\\", "/")
                if tok in addon_names:
                    addons_hit.add(tok)
                elif tok in unique_lua:
                    files_hit.add(unique_lua[tok])
                elif tok.endswith(".lua") and "/" in tok:
                    cand = tok if tok.startswith("addon/") else f"addon/{tok}"
                    parts_c = cand.split("/")
                    if len(parts_c) >= 3 and parts_c[1] in addon_names:
                        files_hit.add(cand)
        direct_addons[mod] = addons_hit
        direct_files[mod] = files_hit

    # Transitive closure over Python imports
    def closure(mod):
        seen, stack = {mod}, [mod]
        while stack:
            cur = stack.pop()
            for nxt in tool_graph.get(cur, ()):
                if nxt not in seen:
                    seen.add(nxt)
                    stack.append(nxt)
        return seen

    tests = {}
    for mod in sorted(tool_paths):
        base = mod.rsplit("/", 1)[-1]
        if not base.startswith("test_"):
            continue
        deps = closure(mod)
        t_addons, t_files = set(), set()
        for d in deps:
            t_addons |= direct_addons.get(d, set())
            t_files |= direct_files.get(d, set())
        tests[mod] = {"mods": deps, "addons": t_addons, "files": t_files}
    return tests


def _reverse_graph(graph):
    rev = {k: set() for k in graph}
    for src, dsts in graph.items():
        for d in dsts:
            rev.setdefault(d, set()).add(src)
    return rev


_REPO_INDEX = None


def _repo_index():
    global _REPO_INDEX
    if _REPO_INDEX is None:
        parts = cd.addons()
        _, addon_graph = cd.addon_violations(parts)
        _, rust_graph = cd.rust()
        _, tool_graph = cd.tools()
        tool_paths = _tool_paths()
        # Include wowsim/* imports in tool_graph so impact tracks migrated harnesses accurately.
        tool_graph = {k: set(v) for k, v in tool_graph.items()}
        for mod, path in tool_paths.items():
            tool_graph.setdefault(mod, set())
            try:
                tree = ast.parse(open(path, encoding="utf-8-sig", errors="replace").read(), filename=path)
            except SyntaxError:
                continue
            for node in ast.walk(tree):
                if isinstance(node, ast.Import):
                    for alias in node.names:
                        tgt = alias.name.replace(".", "/")
                        if tgt in tool_paths and tgt != mod:
                            tool_graph[mod].add(tgt)
                elif isinstance(node, ast.ImportFrom) and node.module and not node.level:
                    base = node.module.replace(".", "/")
                    if base in tool_paths and base != mod:
                        tool_graph[mod].add(base)
                    for alias in node.names:
                        cand = f"{base}/{alias.name}"
                        if cand in tool_paths and cand != mod:
                            tool_graph[mod].add(cand)
        _, cap_consumers, by_addon_prov, _ = _capability_graph(parts)
        bus_listeners = {}
        for aname, a in parts.items():
            for msg in a["listens"]:
                bus_listeners.setdefault(msg, set()).add(aname)
        _REPO_INDEX = (
            parts,
            rust_graph,
            tool_paths,
            _reverse_graph(addon_graph),
            _reverse_graph(rust_graph),
            _reverse_graph(tool_graph),
            cap_consumers,
            by_addon_prov,
            bus_listeners,
            _test_coverage_map(parts, tool_graph, tool_paths),
        )
    return _REPO_INDEX


def analyze(files):
    normed = sorted({_norm(f) for f in files if f.strip()})
    (
        parts,
        rust_graph,
        tool_paths,
        rev_addon,
        rev_rust,
        rev_tool,
        cap_consumers,
        by_addon_prov,
        bus_listeners,
        tests_map,
    ) = _repo_index()

    touched_addons = set()
    touched_addon_files = set()
    touched_rust = set()
    touched_tools = set()
    shipping_impact = False
    lua_touched = False

    for f in normed:
        if f.startswith("addon/"):
            segs = f.split("/")
            if len(segs) >= 2:
                aname = segs[1]
                if aname in parts:
                    touched_addons.add(aname)
                touched_addon_files.add(f)
                if f.endswith(".toc"):
                    shipping_impact = True
                if f.endswith(".lua"):
                    lua_touched = True
        elif f.startswith("src/") or f.startswith("crates/"):
            if f.startswith("src/"):
                rel = f[4:]
                mod = rel.split("/")[0]
                mod = mod[:-3] if mod.endswith(".rs") else mod
                if mod in rust_graph:
                    touched_rust.add(mod)
            else:
                segs = f.split("/")
                if len(segs) >= 4 and segs[2] == "src":
                    mod = segs[3][:-3] if segs[3].endswith(".rs") else segs[3]
                    full = f"{segs[1]}/{mod}"
                    if full in rust_graph:
                        touched_rust.add(full)
        elif f.startswith("tools/") and f.endswith(".py"):
            rel = f[6:-3]
            if rel in tool_paths:
                touched_tools.add(rel)
        elif f in ("packaging/index.ps1", "docs/shipping.md"):
            shipping_impact = True

    # Reverse dependents
    addon_dependents = sorted({d for a in touched_addons for d in rev_addon.get(a, ())} - touched_addons)
    bus_impact = {}
    for a in sorted(touched_addons):
        for msg in sorted(parts[a]["sends"]):
            ls = sorted(bus_listeners.get(msg, set()) - {a})
            if ls:
                bus_impact[f"{a}:{msg}"] = ls
    cap_impact = {}
    for a in sorted(touched_addons):
        for cap in sorted(by_addon_prov.get(a, ())):
            cs = sorted(cap_consumers.get(cap, set()) - {a})
            if cs:
                cap_impact[f"{a}:{cap}"] = cs

    rust_dependents = sorted({d for m in touched_rust for d in rev_rust.get(m, ())} - touched_rust)
    tool_dependents = sorted({d for m in touched_tools for d in rev_tool.get(m, ())} - touched_tools)

    # Select minimal tests
    direct_tests, addon_tests, tool_tests = set(), set(), set()
    for tmod, info in tests_map.items():
        if tmod in touched_tools or (info["mods"] & touched_tools):
            tool_tests.add(tmod)
        if info["files"] & touched_addon_files:
            direct_tests.add(tmod)
        elif info["addons"] & touched_addons:
            addon_tests.add(tmod)

    # Linters
    linters = []
    if lua_touched or touched_addons:
        linters.extend(["tools/luarules.py", "tools/luaglobals.py", "tools/check_deps.py"])
    elif touched_rust or touched_tools:
        linters.append("tools/check_deps.py")

    def _to_path(mod):
        return f"tools/{mod}.py"

    selected_tests = sorted({_to_path(m) for m in (direct_tests | addon_tests | tool_tests)})
    cargo_filters = []
    for m in sorted(touched_rust):
        if "/" not in m and m not in ("main", "lib"):
            cargo_filters.append(f"{m}::")
    if shipping_impact:
        cargo_filters.append("the_shipping_index_is_current")

    return {
        "files": normed,
        "addons": sorted(touched_addons),
        "addon_dependents": addon_dependents,
        "bus_consumers": bus_impact,
        "capability_consumers": cap_impact,
        "rust_modules": sorted(touched_rust),
        "rust_dependents": rust_dependents,
        "tool_modules": sorted(touched_tools),
        "tool_dependents": tool_dependents,
        "shipping_index_affected": shipping_impact,
        "linters": linters,
        "tests_direct": sorted(_to_path(m) for m in direct_tests),
        "tests_addon": sorted(_to_path(m) for m in (addon_tests - direct_tests)),
        "tests_tool": sorted(_to_path(m) for m in (tool_tests - direct_tests - addon_tests)),
        "tests": selected_tests,
        "cargo_filters": cargo_filters,
    }


def _fmt_human(res):
    lines = [f"Impact for {len(res['files'])} file(s): {', '.join(res['files'])}"]
    if res["addons"]:
        lines.append(f"  Addons: {', '.join(res['addons'])}")
    if res["addon_dependents"]:
        lines.append(f"  Reverse .toc dependents: {', '.join(res['addon_dependents'])}")
    if res["bus_consumers"]:
        lines.append("  Bus (WC.Send -> :On):")
        for k, vs in sorted(res["bus_consumers"].items()):
            lines.append(f"    {k} -> {', '.join(vs)}")
    if res["capability_consumers"]:
        lines.append("  Capabilities (WC.Provide -> WC.Use/Has):")
        for k, vs in sorted(res["capability_consumers"].items()):
            lines.append(f"    {k} -> {', '.join(vs)}")
    if res["rust_modules"]:
        lines.append(f"  Rust modules: {', '.join(res['rust_modules'])}")
    if res["rust_dependents"]:
        lines.append(f"  Reverse Rust dependents: {', '.join(res['rust_dependents'])}")
    if res["tool_modules"]:
        lines.append(f"  Tool modules: {', '.join(res['tool_modules'])}")
    if res["tool_dependents"]:
        lines.append(f"  Reverse tool dependents: {', '.join(res['tool_dependents'])}")
    if res["shipping_index_affected"]:
        lines.append("  Shipping index: AFFECTED (run packaging/index.ps1 + cargo test the_shipping_index_is_current)")
    if res["linters"]:
        lines.append(f"  Linters: {' '.join(res['linters'])}")
    if res["tests"]:
        lines.append(f"  Tests ({len(res['tests'])}):")
        for t in res["tests"]:
            tag = "direct" if t in res["tests_direct"] else ("addon" if t in res["tests_addon"] else "tool")
            lines.append(f"    [{tag}] {t}")
    else:
        lines.append("  Tests: (none directly mapped)")
    if res["cargo_filters"]:
        lines.append(f"  Cargo filters: {', '.join(res['cargo_filters'])}")
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser(description="Compute cross-addon/Rust/tool impact and minimal tests.")
    ap.add_argument("files", nargs="*", help="Repo-relative or absolute paths")
    ap.add_argument("--git", action="store_true", help="Include uncommitted git changes")
    ap.add_argument("--json", action="store_true", help="Emit JSON")
    args = ap.parse_args()

    files = list(args.files)
    if args.git:
        files.extend(git_changed())
    if not files:
        ap.error("pass one or more files or --git")

    res = analyze(files)
    if args.json:
        print(json.dumps(res, indent=2))
    else:
        print(_fmt_human(res))


if __name__ == "__main__":
    main()
