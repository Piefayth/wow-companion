"""Module separation, held: what each part reads of another is declared, nothing is circular,
and nothing is declared that is never used. The player's rule (2026-12-04): "keep module
separation clean, no cyclic dependencies, no dependencies that we could cleanly have without".

    python -I tools/guard.py tools/check_deps.py           check; exit 1 on a violation not in the known list
    python -I tools/guard.py tools/check_deps.py --graph   also print the addons', Rust modules' and tools' graphs
    python -I tools/guard.py tools/check_deps.py --bus     also report cross-addon WC.Send -> :On bus directions

Three graphs:
  addons (addon/*): an addon reads another's globals (its own globals, a WC.<Name> table it
    makes, a frame it names, its saved table) only when its .toc names that addon
    (Dependencies, RequiredDeps or OptionalDeps); another addon's saved table is never read
    at all (its API is); the declared graph among ours has no cycle; a declared addon of ours
    that nothing reads is a dependency we could cleanly have without. Other authors' addons
    read (Polestar, DungeonNav...) must be declared too (OptionalDeps).
  Rust (src/ and crates/*/src/): the module graph (`crate::x` paths and use trees); a top-level
    glob (`use super::*`, `use crate::*`, `use x::*` in main.rs) hides it, so one fails; a cycle
    not in the known list fails.
  tools (tools/*.py, tools/data/*.py, tools/nav/*.py): the AST import graph among our tools has
    no cycle; a tool importing another only for its constants (names in capitals) could own them,
    and is reported.

Known violations are listed once, in tools/deps_known.txt: a new one fails, and a listed one
that is gone fails too until its line is deleted, so the list only shrinks.
"""
import ast
import glob
import os
import re
import subprocess
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
KNOWN = os.path.join(HERE, "deps_known.txt")

# globals of other authors' addons we may read, and the addon that owns each
THEIRS = {
    "Polestar": "Polestar", "DungeonNav": "DungeonNav",
    "DungeonNavFrame": "DungeonNav", "DungeonNavLocator": "DungeonNav", "DungeonNavUrlBox": "DungeonNav",
    "GearQuest": "GearQuestForever", "GearQuestForever": "GearQuestForever", "Questie": "Questie",
    "QuestieTrace": "QuestieTrace", "TomTom": "TomTom", "Auctionator": "Auctionator", "LayerSwap": "LayerSwap",
}

IDENT = r"[A-Za-z_][A-Za-z0-9_]*"


TOKENS = re.compile(
    r"""--\[(=*)\[.*?\]\1\]|--[^\n]*|\[(=*)\[.*?\]\2\]|"[^"\\\n]*(?:\\.[^"\\\n]*)*"|'[^'\\\n]*(?:\\.[^'\\\n]*)*'""",
    re.S,
)
COMMENTS = re.compile(r"""--\[(=*)\[.*?\]\1\]|--[^\n]*""", re.S)
ADDON_LOAD_CALL = re.compile(r"""\b(?:IsAddOnLoaded|LoadAddOn)\s*\(\s*["']([^"']+)["']\s*\)""")
BUS_SEND = re.compile(r"""\b(?:WC\.Send|g\.send)\s*\(\s*["']([^"']+)["']""")
BUS_LISTEN = re.compile(r""":On\s*\(\s*["']([^"']+)["']""")
THEIR_ADDONS = set(THEIRS.values())


def strip_lua(text):
    """Lua source without comments and string contents (so names in them are not reads)."""
    return TOKENS.sub(lambda m: "" if m.group(0).startswith("--") else '""', text)


def _is_data_pack(addon_name, rel):
    """Generated pure-data packs (megabytes of packed literals) whose header lines carry all refs."""
    if addon_name.startswith("WowCompanion_Walk") and rel in ("Map.lua", "Tiles.lua"):
        return True
    if addon_name.startswith("Compendium_") and rel.startswith("Data_"):
        return True
    if addon_name == "WowCompanion_Items" and rel in ("Data.lua", "Availability.lua"):
        return True
    return False


def _read_lua_source(path, addon_name, rel):
    """Read raw Lua source; for megabyte generated data packs, inspect only the header prefix."""
    if _is_data_pack(addon_name, rel):
        with open(path, encoding="utf-8", errors="replace") as fh:
            head = []
            for _ in range(5):
                line = fh.readline(1024)
                if not line:
                    break
                # Truncate huge single-line string literals (e.g. Map.lua's reach="eNr...")
                eq_q = re.search(r'=\s*(?:"|\[=+\[)', line)
                if eq_q and len(line) >= 256:
                    line = line[:eq_q.start()] + '= ""\n'
                head.append(line)
            return "".join(head), True
    with open(path, encoding="utf-8", errors="replace") as fh:
        return fh.read(), False


def _tracked_addon_files():
    """Set of git-tracked paths under addon/ (forward-slashed), or None outside a git checkout."""
    try:
        p = subprocess.run(
            ["git", "-C", ROOT, "ls-files", "--", "addon"],
            capture_output=True, text=True, encoding="utf-8", check=True,
        )
        return {line.strip().replace("\\", "/") for line in p.stdout.splitlines() if line.strip()}
    except (OSError, subprocess.CalledProcessError):
        return None


def toc(folder):
    path = os.path.join(folder, os.path.basename(folder) + ".toc")
    fields, files = {}, []
    for line in open(path, encoding="utf-8-sig", errors="replace").read().splitlines():
        line = line.strip()
        if line.startswith("##"):
            key, _, value = line[2:].partition(":")
            fields[key.strip()] = [v.strip() for v in value.split(",") if v.strip()]
        elif line and not line.startswith("#"):
            files.append(line.replace("\\", "/"))
    return fields, files


def addons():
    """{name: {deps, optional, saves, files: {path: stripped source}, string_deps, sends, listens}}"""
    tracked = _tracked_addon_files()
    out = {}
    for folder in sorted(glob.glob(os.path.join(ROOT, "addon", "*"))):
        name = os.path.basename(folder)
        toc_rel = f"addon/{name}/{name}.toc"
        if tracked is not None and toc_rel not in tracked:
            continue
        if not os.path.exists(os.path.join(folder, name + ".toc")):
            continue
        fields, listed = toc(folder)
        files = {}
        string_deps, sends, listens = set(), set(), set()
        for rel in listed:
            if not rel.endswith(".lua"):
                continue
            repo_rel = f"addon/{name}/{rel}"
            if tracked is not None and repo_rel not in tracked:
                continue
            path = os.path.join(folder, rel)
            if os.path.exists(path):
                raw, is_pack = _read_lua_source(path, name, rel)
                files[rel] = strip_lua(raw)
                if not is_pack:
                    nocom = COMMENTS.sub("", raw)
                    for m in ADDON_LOAD_CALL.finditer(nocom):
                        string_deps.add(m.group(1))
                    for m in BUS_SEND.finditer(nocom):
                        sends.add(m.group(1))
                    for m in BUS_LISTEN.finditer(nocom):
                        listens.add(m.group(1))
        out[name] = {
            "deps": set(fields.get("Dependencies", []) + fields.get("RequiredDeps", [])),
            "optional": set(fields.get("OptionalDeps", [])),
            "saves": set(fields.get("SavedVariables", []) + fields.get("SavedVariablesPerCharacter", [])),
            "files": files,
            "string_deps": string_deps,
            "sends": sends,
            "listens": listens,
        }
    return out


def locals_of(text):
    """The names a file declares local (its own, never a global it defines or reads)."""
    out = set()
    for m in re.finditer(rf"\blocal\s+function\s+({IDENT})|\blocal\s+({IDENT}(?:\s*,\s*{IDENT})*)", text):
        if m.group(1):
            out.add(m.group(1))
        else:
            out |= {w.strip() for w in m.group(2).split(",")}
    for m in re.finditer(rf"\bfunction\b[^(]*\(([^)]*)\)", text):
        out |= {w.strip() for w in m.group(1).split(",") if w.strip() and w.strip() != "..."}
    for m in re.finditer(rf"\bfor\s+({IDENT}(?:\s*,\s*{IDENT})*)\s+(?:in|=)", text):
        out |= {w.strip() for w in m.group(1).split(",")}
    return out


def owners(parts):
    """{global name: set of our addons defining it}, and {WC sub-table: set of addons making it}"""
    names, subs = {}, {}
    for name, a in parts.items():
        for save in a["saves"]:
            names.setdefault(save, set()).add(name)
        for text in a["files"].values():
            mine = locals_of(text)
            for m in re.finditer(rf"^(?:function\s+({IDENT})\s*\(|({IDENT})\s*=(?!=))", text, re.M):
                word = m.group(1) or m.group(2)
                if word not in mine:
                    names.setdefault(word, set()).add(name)
            for m in re.finditer(rf"\bWC\.({IDENT})\s*=(?!=)", text):
                subs.setdefault(m.group(1), set()).add(name)
    names.pop("WC", None)
    names.setdefault("WC", {"WowCompanion"})
    return names, subs


BUILTIN = set("""_G self true false nil and or not end then do if else elseif for while repeat until
function local return break in""".split())


def compendium_violations(files):
    """The Compendium's module references must follow its .toc, including reads inside functions."""
    modules = {path[:-4] for path in files if path.startswith("Book") or path == "Fused.lua"}
    modules.update(("BookNav", "BookUI"))
    ui = {"BookMap", "BookGuide", "BookList", "BookPreview", "BookTab", "BookNav", "BookUI"}
    loaded = set()
    for path, source in files.items():
        loaded.add(path[:-4])
        if path == "BookTab.lua":
            loaded.update(("BookNav", "BookUI"))
        reads = set(re.findall(r"\b(?:C|HarvestChecklist)\.(\w+)", source))
        model = path.endswith("Model.lua") or path in ("BookStore.lua", "BookPlaces.lua", "BookMarket.lua", "BookIndex.lua")
        for module in sorted(reads & modules):
            if model and module in ui:
                yield f"model reads UI Harvest_Checklist/{path} -> {module}"
            elif module not in loaded:
                yield f"forward reference Harvest_Checklist/{path} -> {module}"


def addon_violations(parts):
    names, subs = owners(parts)
    out, used = [], {name: set() for name in parts}
    for name, a in parts.items():
        if name == "Harvest_Checklist":
            out.extend(compendium_violations(a["files"]))
        declared = a["deps"] | a["optional"]
        shard = re.fullmatch(r"WowCompanion_Walk(\d+)_\d+", name)
        if shard:
            parent = f"WowCompanion_Walk{shard.group(1)}"
            if parent in a["deps"] and parent in parts:
                used[name].add(parent)
                declared = declared | parts[parent]["deps"]
        for rel, text in a["files"].items():
            seen = locals_of(text)
            for m in re.finditer(rf"(?<![.:\w])({IDENT})\b(?!\s*=(?!=))", text):
                # (a name followed by one "=" is a table's key or a global written, not a read)
                word = m.group(1)
                if word in BUILTIN or word in seen:
                    continue
                if word in THEIRS:
                    seen.add(word)
                    if THEIRS[word] not in declared:
                        out.append(f"undeclared {name} -> {THEIRS[word]} ({word})")
                    continue
                own = names.get(word)
                if not own or name in own:
                    continue
                seen.add(word)
                if any(word in parts[o]["saves"] for o in own):
                    out.append(f"save {name}/{rel} -> {'/'.join(sorted(own))} ({word})")
                for o in own:
                    used[name].add(o)
                if not own & declared:
                    out.append(f"undeclared {name} -> {'/'.join(sorted(own))} ({word})")
            seen_sub = set()
            for m in re.finditer(rf"\bWC\.({IDENT})", text):
                sub = m.group(1)
                own = subs.get(sub)
                if not own or name in own or sub in seen_sub:
                    continue
                seen_sub.add(sub)
                for o in own:
                    used[name].add(o)
                if not own & declared:
                    out.append(f"undeclared {name} -> {'/'.join(sorted(own))} (WC.{sub})")
        for target in sorted(a["string_deps"]):
            if target == name:
                continue
            if target in parts:
                used[name].add(target)
                if target not in declared:
                    out.append(f"undeclared {name} -> {target} (IsAddOnLoaded/LoadAddOn)")
            elif target in THEIR_ADDONS and target not in declared:
                out.append(f"undeclared {name} -> {target} (IsAddOnLoaded/LoadAddOn)")
    for name, a in parts.items():
        for dep in sorted((a["deps"] | a["optional"]) & set(parts)):
            if dep not in used[name]:
                out.append(f"unused {name} -> {dep}")
    graph = {name: (a["deps"] | a["optional"]) & set(parts) for name, a in parts.items()}
    for cycle in cycles(graph):
        out.append("cycle addons " + " -> ".join(cycle))
    return sorted(set(out)), graph


def cycles(graph):
    """The strongly connected components of more than one node (or a self loop), each sorted."""
    index, low, stack, on, out, counter = {}, {}, [], set(), [], [0]

    def visit(v):
        index[v] = low[v] = counter[0]
        counter[0] += 1
        stack.append(v)
        on.add(v)
        for w in graph.get(v, ()):
            if w not in index:
                visit(w)
                low[v] = min(low[v], low[w])
            elif w in on:
                low[v] = min(low[v], index[w])
        if low[v] == index[v]:
            comp = []
            while True:
                w = stack.pop()
                on.discard(w)
                comp.append(w)
                if w == v:
                    break
            if len(comp) > 1 or v in graph.get(v, ()):
                out.append(sorted(comp))

    sys.setrecursionlimit(10000)
    for v in sorted(graph):
        if v not in index:
            visit(v)
    return sorted(out)


def _strip_rust_tests(text):
    text = re.sub(r"//[^\n]*", "", text)
    while (m := re.search(r"#\[cfg\(test\)\][^{;]*\{", text)):
        depth, i = 1, m.end()
        while depth and i < len(text):
            depth += {"{": 1, "}": -1}.get(text[i], 0)
            i += 1
        text = text[:m.start()] + text[i:]
    return text


def _rust_crate(src_dir, prefix="", check_root=False):
    def read(p):
        return open(p, encoding="utf-8", errors="replace").read()
    names = {os.path.basename(p)[:-3] for p in glob.glob(os.path.join(src_dir, "*.rs"))}
    names.update(os.path.basename(os.path.dirname(p)) for p in glob.glob(os.path.join(src_dir, "*", "mod.rs")))
    mods = {}
    for name in names:
        root = os.path.join(src_dir, name)
        paths = ([root + ".rs"] if os.path.isfile(root + ".rs") else [])
        paths.extend(sorted(glob.glob(os.path.join(root, "**", "*.rs"), recursive=True)))
        mods[name] = "\n".join(map(read, paths))
    graph, out = {}, []
    for name, raw in mods.items():
        text = _strip_rust_tests(raw)
        refs = set(re.findall(rf"\bcrate::({IDENT})", text))
        for m in re.finditer(r"\bcrate::\{", text):
            # the tree's first level: what stands before each of its commas, nested braces skipped
            depth, i, level = 1, m.end(), ""
            while depth and i < len(text):
                c = text[i]
                depth += {"{": 1, "}": -1}.get(c, 0)
                if depth == 1 and c != "}":
                    level += c
                i += 1
            refs |= set(re.findall(rf"(?:^|,)\s*({IDENT})", level))
        graph[name] = {r for r in refs if r in mods and r != name and r not in ("main", "lib")}
        label = f"{prefix}{name}"
        if check_root:
            # the crate root holds only `main` and the module list: an item of it reached from
            # a module is an edge no graph shows
            for r in sorted(refs - set(mods)):
                out.append(f"root rust {label} -> crate::{r}")
        if re.search(r"^use (super|crate)::\*;", text, re.M) or (
                name == "main" and any(m in mods for m in re.findall(rf"^use ({IDENT})::\*;", text, re.M))):
            out.append(f"glob rust {label}")
    cyc_prefix = f"cycle rust {prefix.rstrip('/')}: " if prefix else "cycle rust "
    return [f"{cyc_prefix}{' -> '.join(c)}" for c in cycles(graph)] + sorted(out), graph


def rust():
    """Each module's uses of another across src/ and crates/*/src/: `crate::x` in a path or use
    tree (`use crate::{x::y, z}`). A top-level glob (`use super::*`, `use crate::*`, `use x::*`
    in main.rs) hides what is used, so it fails. `#[cfg(test)] mod` blocks are excluded."""
    out, graph = _rust_crate(os.path.join(ROOT, "src"), check_root=True)
    for crate_src in sorted(glob.glob(os.path.join(ROOT, "crates", "*", "src"))):
        crate = os.path.basename(os.path.dirname(crate_src))
        c_out, c_graph = _rust_crate(crate_src, prefix=f"{crate}/", check_root=False)
        out.extend(c_out)
        for mod, edges in c_graph.items():
            graph[f"{crate}/{mod}"] = {f"{crate}/{e}" for e in edges}
    return out, graph


def tools():
    """Import graph across tools/*.py, tools/data/*.py and tools/nav/*.py via Python's AST
    (so aliased imports like `import gamedata as gd` and package imports are seen accurately)."""
    paths = {}
    for p in glob.glob(os.path.join(HERE, "*.py")):
        paths[os.path.basename(p)[:-3]] = p
    for sub in ("art", "data", "nav"):
        for p in glob.glob(os.path.join(HERE, sub, "*.py")):
            paths[f"{sub}/{os.path.basename(p)[:-3]}"] = p

    def resolve(mod_name, current_dir):
        slash = mod_name.replace(".", "/")
        if slash in paths:
            return slash
        if current_dir and f"{current_dir}/{slash}" in paths:
            return f"{current_dir}/{slash}"
        return None
    graph, only_constants = {}, []
    for name, path in paths.items():
        current_dir = name.rsplit("/", 1)[0] if "/" in name else None
        source = open(path, encoding="utf-8-sig", errors="replace").read()
        tree = ast.parse(source, filename=path)
        imported = set()
        direct_aliases = {}  # target_mod -> set of local bound names from `import mod [as alias]`
        from_imported = set()
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                for alias in node.names:
                    target = resolve(alias.name, current_dir)
                    if target and target != name:
                        imported.add(target)
                        bound = alias.asname or alias.name.split(".")[0]
                        direct_aliases.setdefault(target, set()).add(bound)
            elif isinstance(node, ast.ImportFrom) and node.module and not node.level:
                base = resolve(node.module, current_dir)
                if base and base != name:
                    imported.add(base)
                    from_imported.add(base)
                for alias in node.names:
                    if alias.name == "*":
                        continue
                    sub_target = resolve(f"{node.module}.{alias.name}", current_dir)
                    if sub_target and sub_target != name:
                        imported.add(sub_target)
                        from_imported.add(sub_target)
        graph[name] = imported
        for mod in imported - {"game"}:  # game.py is the one owner of paths and settings
            if mod in from_imported:
                continue
            aliases = direct_aliases.get(mod, set())
            attrs = set()
            for bound in aliases:
                attrs |= set(re.findall(rf"\b{re.escape(bound)}\.(\w+)", source))
            if attrs and all(a.isupper() for a in attrs):
                only_constants.append(f"constants {name} -> {mod} ({', '.join(sorted(attrs))})")
    return [f"cycle tools {' -> '.join(c)}" for c in cycles(graph)] + sorted(only_constants), graph


def bus_report(parts, addon_graph):
    """Cross-addon WC.Send -> :On edges, flagging reverse-direction (against .toc) and cyclic edges."""
    # Reachability in declared .toc graph (a -> b means a depends on b)
    def reaches(src, dst):
        seen, stack = set(), [src]
        while stack:
            cur = stack.pop()
            for nxt in addon_graph.get(cur, ()):
                if nxt == dst:
                    return True
                if nxt not in seen:
                    seen.add(nxt)
                    stack.append(nxt)
        return False

    senders, listeners = {}, {}
    for name, a in parts.items():
        for msg in a["sends"]:
            senders.setdefault(msg, set()).add(name)
        for msg in a["listens"]:
            listeners.setdefault(msg, set()).add(name)

    edges, bus_graph = [], {}
    for msg in sorted(set(senders) & set(listeners)):
        for s in sorted(senders[msg]):
            for l in sorted(listeners[msg]):
                if s == l:
                    continue
                bus_graph.setdefault(s, set()).add(l)
                direction = "ok"
                if reaches(s, l):
                    direction = "REVERSE (sender depends on listener)"
                elif not reaches(l, s):
                    direction = "UNDECLARED (neither depends on the other)"
                edges.append((msg, s, l, direction))
    bus_cycles = cycles(bus_graph)
    return edges, bus_cycles


def main():
    parts = addons()
    found_addons, addon_graph = addon_violations(parts)
    found_rust, rust_graph = rust()
    found_tools, tool_graph = tools()
    found = set(found_addons + found_rust + found_tools)
    known = {}
    if os.path.exists(KNOWN):
        for line in open(KNOWN, encoding="utf-8").read().splitlines():
            entry, _, why = line.partition("#")
            if entry.strip():
                known[entry.strip()] = why.strip()
    new = sorted(found - set(known))
    gone = sorted(set(known) - found)
    if "--graph" in sys.argv:
        for title, graph in (("addons", addon_graph), ("rust", rust_graph), ("tools", tool_graph)):
            print(f"== {title}")
            for k in sorted(graph):
                if graph[k]:
                    print(f"  {k} -> {', '.join(sorted(graph[k]))}")
    if "--bus" in sys.argv:
        edges, bus_cycles = bus_report(parts, addon_graph)
        print("== bus (cross-addon WC.Send -> :On)")
        for msg, s, l, direction in edges:
            tag = "" if direction == "ok" else f"  [{direction}]"
            print(f"  {msg}: {s} -> {l}{tag}")
        for c in bus_cycles:
            print("  CYCLE: " + " -> ".join(c))
    print(f"deps: {len(found)} known violations ({len(found_addons)} addons, {len(found_rust)} rust, "
          f"{len(found_tools)} tools), {len(new)} new, {len(gone)} fixed but still listed")
    for line in new:
        print("  NEW   " + line)
    for line in gone:
        print("  GONE  " + line + "   (delete its line in tools/deps_known.txt)")
    sys.exit(1 if new or gone else 0)


if __name__ == "__main__":
    main()
