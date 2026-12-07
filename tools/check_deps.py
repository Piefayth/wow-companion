"""Module separation, held: what each part reads of another is declared, nothing is circular,
and nothing is declared that is never used. The player's rule (2026-12-04): "keep module
separation clean, no cyclic dependencies, no dependencies that we could cleanly have without".

    python -I tools/check_deps.py           check; exit 1 on a violation not in the known list
    python -I tools/check_deps.py --graph   also print the addons', Rust modules' and tools' graphs

Three graphs:
  addons (addon/*): an addon reads another's globals (its own globals, a WC.<Name> table it
    makes, a frame it names, its saved table) only when its .toc names that addon
    (Dependencies, RequiredDeps or OptionalDeps); another addon's saved table is never read
    at all (its API is); the declared graph among ours has no cycle; a declared addon of ours
    that nothing reads is a dependency we could cleanly have without. Other authors' addons
    read (Polestar, DungeonNav...) must be declared too (OptionalDeps).
  Rust (src/*.rs): the module graph (`crate::x` paths and use trees); a glob of the crate root or
    of a module of ours hides it, so one fails; a cycle not in the known list fails, so the
    cycles there are only ever the intrinsic ones listed.
  tools (tools/*.py): the import graph among our tools has no cycle; a tool importing another
    only for its constants (names in capitals) could own them, and is reported.

Known violations are listed once, in tools/deps_known.txt, each with the stage of the code
review's plan (player/research/code-review-2026-12-04.md) that removes it: a new one fails, and
a listed one that is gone fails too until its line is deleted, so the list only shrinks.
"""
import glob
import os
import re
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)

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


TOKENS = re.compile(r"""--\[(=*)\[.*?\]\1\]|--[^\n]*|\[(=*)\[.*?\]\2\]|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'""", re.S)


def strip_lua(text):
    """Lua source without comments and string contents (so names in them are not reads)."""
    return TOKENS.sub(lambda m: "" if m.group(0).startswith("--") else '""', text)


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
    """{name: {deps, optional, saves, files: {path: stripped source}}}"""
    out = {}
    for folder in sorted(glob.glob(os.path.join(ROOT, "addon", "*"))):
        name = os.path.basename(folder)
        if not os.path.exists(os.path.join(folder, name + ".toc")):
            continue
        fields, listed = toc(folder)
        files = {}
        for rel in listed:
            path = os.path.join(folder, rel)
            if rel.endswith(".lua") and os.path.exists(path):
                files[rel] = strip_lua(open(path, encoding="utf-8", errors="replace").read())
        out[name] = {
            "deps": set(fields.get("Dependencies", []) + fields.get("RequiredDeps", [])),
            "optional": set(fields.get("OptionalDeps", [])),
            "saves": set(fields.get("SavedVariables", []) + fields.get("SavedVariablesPerCharacter", [])),
            "files": files,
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


def addon_violations(parts):
    names, subs = owners(parts)
    out, used = [], {name: set() for name in parts}
    for name, a in parts.items():
        declared = a["deps"] | a["optional"]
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
                    out.append(f"save {name} -> {'/'.join(sorted(own))} ({word})")
                for o in own:
                    used[name].add(o)
                if not own & declared:
                    out.append(f"undeclared {name} -> {'/'.join(sorted(own))} ({word})")
            for m in re.finditer(rf"\bWC\.({IDENT})", text):
                sub = m.group(1)
                own = subs.get(sub)
                if not own or name in own or sub in seen:
                    continue
                seen.add(sub)
                for o in own:
                    used[name].add(o)
                if not own & declared:
                    out.append(f"undeclared {name} -> {'/'.join(sorted(own))} (WC.{sub})")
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


def rust():
    """Each module's uses of another: `crate::x` in a path or a use tree (`use crate::{x::y, z}`).
    A glob of the crate root or of a module of ours (`use super::*` outside a nested module,
    `use crate::*`, `use x::*` in main.rs) hides what is used, so it is a violation. A module's
    tests (`#[cfg(test)] mod`) are not the program: what they reach is no edge. Nothing but
    modules is reached through the crate root (`crate::x` names a module). A module's own
    submodules (`src/<module>/**/*.rs`) are part of it: what they reach, it reaches."""
    def read(p):
        return open(p, encoding="utf-8", errors="replace").read()
    mods = {os.path.basename(p)[:-3]: "\n".join([read(p)] + [read(sub) for sub in sorted(
                glob.glob(os.path.join(ROOT, "src", os.path.basename(p)[:-3], "**", "*.rs"), recursive=True))])
            for p in glob.glob(os.path.join(ROOT, "src", "*.rs"))}
    graph, out = {}, []
    for name, text in mods.items():
        text = re.sub(r"//[^\n]*", "", text)
        while (m := re.search(r"#\[cfg\(test\)\]\s*mod \w+ \{", text)):
            depth, i = 1, m.end()
            while depth:
                depth += {"{": 1, "}": -1}.get(text[i], 0)
                i += 1
            text = text[:m.start()] + text[i:]
        refs = set(re.findall(rf"\bcrate::({IDENT})", text))
        for m in re.finditer(r"\bcrate::\{", text):
            # the tree's first level: what stands before each of its commas, nested braces skipped
            depth, i, level = 1, m.end(), ""
            while depth:
                c = text[i]
                depth += {"{": 1, "}": -1}.get(c, 0)
                if depth == 1 and c != "}":
                    level += c
                i += 1
            refs |= set(re.findall(rf"(?:^|,)\s*({IDENT})", level))
        graph[name] = {r for r in refs if r in mods and r != name and r != "main"}
        # the crate root holds only `main` and the module list: an item of it reached from
        # a module is an edge no graph shows
        for r in sorted(refs - set(mods)):
            out.append(f"root rust {name} -> crate::{r}")
        if re.search(r"^use (super|crate)::\*;", text, re.M) or (
                name == "main" and any(m in mods for m in re.findall(rf"^use ({IDENT})::\*;", text, re.M))):
            out.append(f"glob rust {name}")
    return [f"cycle rust {' -> '.join(c)}" for c in cycles(graph)] + sorted(out), graph


def tools():
    paths = {os.path.basename(p)[:-3]: p for p in glob.glob(os.path.join(HERE, "*.py"))}
    graph, only_constants = {}, []
    for name, path in paths.items():
        text = open(path, encoding="utf-8", errors="replace").read()
        imported = set()
        for m in re.finditer(r"^\s*(?:import\s+([\w, ]+)|from\s+(\w+)\s+import)", text, re.M):
            for mod in (m.group(1) or m.group(2)).replace(" ", "").split(","):
                if mod in paths and mod != name:
                    imported.add(mod)
        graph[name] = imported
        for mod in imported - {"game"}:  # game.py is the one owner of paths and settings
            if re.search(rf"^\s*from\s+{mod}\s+import", text, re.M):
                continue
            attrs = set(re.findall(rf"\b{mod}\.(\w+)", text))
            if attrs and all(a.isupper() for a in attrs):
                only_constants.append(f"constants {name} -> {mod} ({', '.join(sorted(attrs))})")
    return [f"cycle tools {' -> '.join(c)}" for c in cycles(graph)] + sorted(only_constants), graph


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
    print(f"deps: {len(found)} known violations ({len(found_addons)} addons, {len(found_rust)} rust, "
          f"{len(found_tools)} tools), {len(new)} new, {len(gone)} fixed but still listed")
    for line in new:
        print("  NEW   " + line)
    for line in gone:
        print("  GONE  " + line + "   (delete its line in tools/deps_known.txt)")
    sys.exit(1 if new or gone else 0)


if __name__ == "__main__":
    main()
