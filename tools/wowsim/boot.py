"""Exact WoW .toc parser, topological dependency resolver, and SavedVariables Lua 5.1 serializer."""
from __future__ import annotations

import os
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, FrozenSet, Iterable, List, Optional, Sequence, Set, Tuple

LUA51_CONST_LIMIT = 262_143
_LUA_CONST_RE = re.compile(r'"(?:\\.|[^"\\])*"|-?\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b')
_WALK_ADDON_RE = re.compile(r"^WowCompanion_Walk\d")
FOREVER_GAME_TYPES: FrozenSet[str] = frozenset({"camelot", "mainline"})
_TOC_TAG_RE = re.compile(r"\[([A-Za-z]+)\s+([^\]]+)\]")


def _parse_toc_file_line(line: str, game_types: FrozenSet[str] = FOREVER_GAME_TYPES) -> Optional[str]:
    """Parse a TOC file line, evaluating [Family] and [AllowLoadGameType ...]/[ExcludeLoadGameType ...] directives."""
    if "[Family]" in line:
        line = line.replace("[Family]", "Mainline")
    if "[Game]" in line:
        line = line.replace("[Game]", "Camelot")
    tags = _TOC_TAG_RE.findall(line)
    if tags:
        for directive, raw_vals in tags:
            vals = {v.strip().lower() for v in raw_vals.replace(",", " ").split() if v.strip()}
            d = directive.lower()
            if d == "allowloadgametype" and not (vals & game_types):
                return None
            if d == "excludeloadgametype" and (vals & game_types):
                return None
        line = _TOC_TAG_RE.sub("", line).strip()
    return line or None


@dataclass(frozen=True)
class AddonSpec:
    name: str
    path: Path
    toc_path: Path
    group: str = ""
    dependencies: Tuple[str, ...] = ()
    optional_deps: Tuple[str, ...] = ()
    load_on_demand: bool = False
    saved_variables: Tuple[str, ...] = ()
    saved_variables_per_char: Tuple[str, ...] = ()
    lua_files: Tuple[Path, ...] = ()
    files: Tuple[Path, ...] = ()
    missing_files: Tuple[str, ...] = ()
    title: str = ""
    version: str = ""
    metadata: Tuple[Tuple[str, str], ...] = ()


def _split_csv(raw: str) -> List[str]:
    return [part.strip() for part in raw.split(",") if part.strip()]


def _find_toc_path(addon_dir: Path) -> Optional[Path]:
    """Locate `<Addon>.toc` or Forever/Classic flavor `.toc` (`_Vanilla.toc`, `_Classic.toc`, `_Mainline.toc`)."""
    name = addon_dir.name
    for suffix in ("", "_Vanilla", "_Classic", "_Mainline"):
        cand = addon_dir / f"{name}{suffix}.toc"
        if cand.is_file():
            return cand
    return None


def parse_toc(addon_dir: Path) -> AddonSpec:
    """Parse a real WoW .toc file (headers + ordered .lua/.xml file list)."""
    name = addon_dir.name
    toc_path = _find_toc_path(addon_dir)
    if toc_path is None:
        raise FileNotFoundError(f"Missing .toc file in: {addon_dir}")

    group = ""
    title = ""
    version = ""
    deps: List[str] = []
    opt_deps: List[str] = []
    lod = False
    sv: List[str] = []
    sv_char: List[str] = []
    lua_files: List[Path] = []
    all_files: List[Path] = []
    missing_files: List[str] = []
    meta_dict: Dict[str, str] = {}

    text = toc_path.read_text(encoding="utf-8-sig", errors="replace")
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        if line.startswith("##"):
            body = line[2:].strip()
            if ":" not in body:
                continue
            key, val = body.split(":", 1)
            key = key.strip()
            val = val.strip()
            parsed_val = _parse_toc_file_line(val)
            if parsed_val is None:
                continue
            val = parsed_val
            meta_dict[key.lower()] = val
            if key == "Group":
                group = val
            elif key == "Title":
                title = val
            elif key == "Version":
                version = val
            elif key in ("Dependencies", "RequiredDeps", "Deps", "Dep"):
                deps.extend(_split_csv(val))
            elif key == "OptionalDeps":
                opt_deps.extend(_split_csv(val))
            elif key == "LoadOnDemand":
                lod = val.lower() in ("1", "true", "yes")
            elif key == "SavedVariables":
                sv.extend(_split_csv(val))
            elif key == "SavedVariablesPerCharacter":
                sv_char.extend(_split_csv(val))
            continue
        if line.startswith("#"):
            continue
        parsed_rel = _parse_toc_file_line(line)
        if not parsed_rel:
            continue
        rel = parsed_rel.replace("\\", "/")
        low = rel.lower()
        if low.endswith(".lua") or low.endswith(".xml"):
            fpath = addon_dir / rel
            if fpath.is_file():
                all_files.append(fpath)
                if low.endswith(".lua"):
                    lua_files.append(fpath)
            else:
                missing_files.append(rel)

    return AddonSpec(
        name=name,
        path=addon_dir,
        toc_path=toc_path,
        group=group,
        dependencies=tuple(dict.fromkeys(deps)),
        optional_deps=tuple(dict.fromkeys(opt_deps)),
        load_on_demand=lod,
        saved_variables=tuple(dict.fromkeys(sv)),
        saved_variables_per_char=tuple(dict.fromkeys(sv_char)),
        lua_files=tuple(lua_files),
        files=tuple(all_files),
        missing_files=tuple(missing_files),
        title=title,
        version=version,
        metadata=tuple(meta_dict.items()),
    )


def discover_all_addons(addon_root: Path) -> Dict[str, AddonSpec]:
    """Discover every addon directory containing a matching `.toc` file."""
    specs: Dict[str, AddonSpec] = {}
    if not addon_root.is_dir():
        return specs
    for entry in sorted(addon_root.iterdir(), key=lambda p: p.name):
        if entry.is_dir() and _find_toc_path(entry) is not None:
            specs[entry.name] = parse_toc(entry)
    return specs


def controller_addons(root: Path) -> List[str]:
    return sorted(name for name in discover_all_addons(root) if name.startswith("SimpleController"))


def compatibility_stack(root: Path) -> List[str]:
    """The broad compatibility test also boots standalone addons outside the Companion group."""
    return sorted(name for name, spec in discover_all_addons(root).items()
                  if not spec.load_on_demand and not name.startswith("WowCompanion_Walk")
                  and name.startswith(("WowCompanion", "SimpleController", "Compendium_", "Harvest")))


def discover_companion_addons(
    addon_root: Path,
    include_walk: bool = False,
    include_lod: bool = False,
) -> Dict[str, AddonSpec]:
    """Exact Python mirror of packaging/addons.ps1 Get-CompanionAddons:
    every addon with `## Group: WowCompanion` plus transitive Dependencies/RequiredDeps.
    By default returns all eager non-Walk production addons (set include_lod/include_walk to include LoD/Walk)."""
    all_specs = discover_all_addons(addon_root)
    wanted: List[str] = [
        name for name, spec in all_specs.items()
        if spec.group == "WowCompanion"
    ]
    seen: Set[str] = set(wanted)
    idx = 0
    while idx < len(wanted):
        spec = all_specs[wanted[idx]]
        idx += 1
        for dep in spec.dependencies:
            if dep not in all_specs:
                raise KeyError(f"Addon {spec.name} requires {dep}, which is not in {addon_root}")
            if dep not in seen:
                seen.add(dep)
                wanted.append(dep)

    out: Dict[str, AddonSpec] = {}
    for name in sorted(wanted):
        spec = all_specs[name]
        if not include_walk and _WALK_ADDON_RE.match(name):
            continue
        if not include_lod and spec.load_on_demand:
            continue
        out[name] = spec
    return out


def resolve_load_order(
    specs: Dict[str, AddonSpec],
    target_names: Optional[Iterable[str]] = None,
) -> List[str]:
    """Topologically sort addons by Dependencies + present OptionalDeps, preserving ordinal tie-break.
    Fails loudly on missing required dependencies or dependency cycles."""
    targets: List[str] = sorted(specs.keys() if target_names is None else set(target_names))
    target_set: Set[str] = set(targets)

    # Validate required dependencies exist in target_set (or specs)
    for name in targets:
        if name not in specs:
            raise KeyError(f"Unknown addon in load set: {name}")
        spec = specs[name]
        for dep in spec.dependencies:
            if dep not in target_set:
                raise ValueError(
                    f"Addon {name!r} requires {dep!r} (Dependencies/RequiredDeps), "
                    f"which is missing from the boot set"
                )

    # DFS topological sort with explicit cycle stack for clear diagnostics
    state: Dict[str, int] = {}  # 0=unvisited, 1=visiting, 2=done
    order: List[str] = []
    stack: List[str] = []

    def visit(name: str) -> None:
        st = state.get(name, 0)
        if st == 2:
            return
        if st == 1:
            cyc = stack[stack.index(name):] + [name]
            raise ValueError("Addon .toc dependency cycle detected: " + " -> ".join(cyc))
        state[name] = 1
        stack.append(name)
        spec = specs[name]
        # Required dependencies first, then present OptionalDeps, in deterministic order
        edges: List[str] = list(spec.dependencies)
        for opt in spec.optional_deps:
            if opt in target_set and opt not in edges:
                edges.append(opt)
        for dep in edges:
            visit(dep)
        stack.pop()
        state[name] = 2
        order.append(name)

    for name in targets:
        visit(name)
    return order


def count_lua51_constants(lua_text: str) -> int:
    """Count distinct Lua 5.1 string and numeric literal constants in a SavedVariables chunk."""
    seen: Set[str] = set()
    # Strip single-line comments cleanly without breaking inside string literals
    i = 0
    n = len(lua_text)
    while i < n:
        ch = lua_text[i]
        if ch == "-" and i + 1 < n and lua_text[i + 1] == "-":
            nl = lua_text.find("\n", i + 2)
            i = n if nl == -1 else nl + 1
            continue
        if ch == '"':
            j = i + 1
            while j < n:
                c = lua_text[j]
                if c == "\\":
                    j += 2
                elif c == '"':
                    j += 1
                    break
                else:
                    j += 1
            seen.add("s:" + lua_text[i:j])
            i = j
            continue
        if ch.isdigit() or (ch == "-" and i + 1 < n and lua_text[i + 1].isdigit()):
            prev_ident = i > 0 and (lua_text[i - 1].isalnum() or lua_text[i - 1] == "_")
            if not prev_ident:
                m = _LUA_CONST_RE.match(lua_text, i)
                if m:
                    seen.add("n:" + m.group(0))
                    i = m.end()
                    continue
        i += 1
    return len(seen)
