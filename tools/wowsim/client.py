"""Unified simulated World of Warcraft client runtime (`WoWSim`).

Boots all production addons in exact .toc topological order inside a real Lua 5.1 VM
(tools/luagame.py), supports real SavedVariables serialization + full VM teardown
sim.reload(), and integrates seamlessly with world state (M2), security/taint traps (M3),
PC <-> Game Link/FSB2 wire bridge (M4), and native screenshot capture.
"""
from __future__ import annotations

import os
import sys
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Sequence, Tuple

_TOOLS = str(Path(__file__).resolve().parents[1])
if _TOOLS not in sys.path:
    sys.path.insert(0, _TOOLS)

import luagame  # noqa: E402
from wowsim.boot import (  # noqa: E402
    LUA51_CONST_LIMIT,
    AddonSpec,
    count_lua51_constants,
    discover_all_addons,
)
from wowsim.blizzard_data import install_enums_and_constants, install_global_strings  # noqa: E402
from wowsim.blizzard_shared import boot_blizzard_shared, install_shared_xml_templates  # noqa: E402
from wowsim.blizzard_ui import boot_blizzard_ui  # noqa: E402
from wowsim.framexml import _apply_element_body, apply_template, load_xml_file  # noqa: E402
from wowsim.world import (  # noqa: E402
    AuctionListing,
    ItemDef,
    MailEntry,
    MailItem,
    MerchantEntry,
    QuestEntry,
    QuestObjective,
    WorldState,
)
from wowsim.link import LinkBridge  # noqa: E402
from wowsim.security import SecurityEnforcer, TaintReport  # noqa: E402

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_ADDON_ROOT = REPO_ROOT / "addon"
STYLE_FILES: Tuple[str, ...] = (
    "WowCompanion/Style.lua",
    "WowCompanion/StyleControls.lua",
    "WowCompanion/StyleTip.lua",
    "WowCompanion/StyleSummary.lua",
    "WowCompanion/StyleList.lua",
)
_SIM_BASE_BC: Optional[bytes] = None


def _run_sim_base_lua(lua, py_api_table, specs, files, event):
    """Install the base UI, deterministic instruction clock, and the same addon API used by native WoWSim."""
    global _SIM_BASE_BC
    if _SIM_BASE_BC is None:
        _SIM_BASE_BC = luagame.bytecode(_SIM_BASE_LUA, "@sim_base.lua")
    lua.execute(_SIM_BASE_BC, py_api_table)
    import work_budget

    work_budget.install_clock(lua)
    plan = luagame.addon_loader(lua, specs, files, event)
    lua.execute("""
        LoadAddOn = C_AddOns.LoadAddOn
        IsAddOnLoaded = C_AddOns.IsAddOnLoaded
        GetAddOnMetadata = C_AddOns.GetAddOnMetadata
        GetNumAddOns = C_AddOns.GetNumAddOns
        GetAddOnInfo = C_AddOns.GetAddOnInfo
        DisableAddOn = C_AddOns.DisableAddOn
        EnableAddOn = C_AddOns.EnableAddOn
    """)
    return plan


def spawn_base_vm(mouse_mode: bool = False, screen_w: int = 1280, screen_h: int = 800, **ui_kwargs: Any) -> Any:
    """Spawn a lightweight Lua 5.1 UI runtime pre-populated with WoWSim's baseline Blizzard APIs."""
    lua = luagame.ui(**ui_kwargs)
    lua.execute(luagame.ENCODING, name="@luagame_encoding.lua")
    lua.execute(luagame.DEBUGSTACK, name="@luagame_debugstack.lua")
    install_enums_and_constants(lua)
    install_global_strings(lua)
    g = lua.globals()
    g.SIM_MOUSE_MODE = bool(mouse_mode)
    g.SIM_LOGGED_IN = False
    g.UIParent._pw = screen_w
    g.UIParent._ph = screen_h
    _run_sim_base_lua(lua, lua.table(), {}, None, None)
    boot_blizzard_shared(lua)
    return lua


def load_addon_files(lua: Any, rel_paths: Sequence[str], addon_root: Path = DEFAULT_ADDON_ROOT) -> None:
    """Execute addon Lua files using the shared Lua 5.1 bytecode cache."""
    for rel in rel_paths:
        luagame.execute_file(lua, addon_root / rel, rel, rel.split("/", 1)[0], lua.table())


# Baseline Blizzard global environment required by production addons on a real .toc boot.
_SIM_BASE_LUA = Path(__file__).with_name("sim_base.lua").read_text(encoding="utf-8")


@dataclass
class BootReport:
    addons_loaded: List[str] = field(default_factory=list)
    wall_ms: float = 0.0
    lua_errors: List[str] = field(default_factory=list)
    wc_problems: List[str] = field(default_factory=list)
    provider_problems: List[str] = field(default_factory=list)
    sv_files: Dict[str, int] = field(default_factory=dict)  # filename -> Lua 5.1 const count
    max_sv_consts: int = 0
    is_reload: bool = False
    files_loaded: int = 0
    duplicate_files: List[str] = field(default_factory=list)
    boot_instructions: int = 0


class WoWSim:
    """Unified simulated World of Warcraft client."""

    def __init__(
        self,
        addon_root: Path = DEFAULT_ADDON_ROOT,
        addons: Optional[Sequence[str]] = None,
        include_walk: bool = False,
        include_lod_at_boot: bool = False,
        include_user_modules: bool = False,
        saved_vars: Optional[Dict[str, str]] = None,
        character: str = "Thrall",
        realm: str = "Dreamscythe",
        mouse_mode: bool = False,
        screen_w: int = 1280,
        screen_h: int = 800,
        ui_scale: float = 1.0,
        hidpi: bool = False,
        enable_ui: bool = False,
        blizzard_ui: bool = False,
        enable_security: bool = True,
        enforce_hardware_events: bool = True,
        world: Optional[WorldState] = None,
        link: Optional[LinkBridge] = None,
    ) -> None:
        self.addon_root = Path(addon_root)
        self.character = character
        self.realm = realm
        self.mouse_mode = mouse_mode
        self.screen_w = screen_w
        self.screen_h = screen_h
        self.ui_scale = ui_scale
        self.hidpi = hidpi
        self._ui_enabled = bool(enable_ui)
        self.blizzard_ui = bool(blizzard_ui)
        self._include_user_modules = bool(include_user_modules)
        self.in_hardware_event: bool = False

        self.all_specs: Dict[str, AddonSpec] = discover_all_addons(self.addon_root)
        self._roots = list(addons) if addons is not None else [
            name for name, spec in self.all_specs.items()
            if spec.group == "WowCompanion" and (include_walk or not name.startswith("WowCompanion_Walk"))
        ]
        self._demand = addons is not None or include_lod_at_boot

        # In-memory SavedVariables files: addon_name -> Lua source string (account + per-char)
        self.sv_account: Dict[str, str] = dict(saved_vars or {})
        self.sv_char: Dict[str, str] = {}
        self.sv_const_counts: Dict[str, int] = {}

        self.lua: Any = None
        self.loaded_addons: List[str] = []
        self._xml_templates: Dict[str, Any] = {}
        self._xml_intrinsics: Dict[str, Any] = {}
        self._defer_xml_onload: bool = False
        self.last_boot: Optional[BootReport] = None
        self.reload_count: int = 0

        # Authoritative game world, PC <-> Game link bridge, security sentinel & optional native renderer
        self.world: WorldState = world if world is not None else WorldState(player_name=character, realm=realm)
        self.link: LinkBridge = link if link is not None else LinkBridge()
        self.security: Optional[SecurityEnforcer] = (
            SecurityEnforcer(enforce_hardware_events=enforce_hardware_events) if enable_security else None
        )
        self._renderer = None

    # ---- Python callbacks exposed to Lua as SIM_PY ----
    _atlas_store: Any = None

    @classmethod
    def _get_atlas_store(cls) -> Any:
        if cls._atlas_store is None:
            from wowsim.pack_assets import AssetStore
            cls._atlas_store = AssetStore()
        return cls._atlas_store

    def _py_api(self) -> Dict[str, Any]:
        def get_atlas_info(name: str) -> Any:
            if not name:
                return None
            if self._renderer:
                info = self._renderer.script("return C_Texture.GetAtlasInfo(...)", args=name)
                if info:
                    return self.lua.table_from(info)
                atlas = self._get_atlas_store().get_atlas_info(str(name))
                if atlas is not None:
                    return self.lua.table_from({
                        "width": atlas.override_width or atlas.width,
                        "height": atlas.override_height or atlas.height,
                        "file": atlas.file_data_id,
                        "leftTexCoord": atlas.left_uv,
                        "rightTexCoord": atlas.right_uv,
                        "topTexCoord": atlas.top_uv,
                        "bottomTexCoord": atlas.bottom_uv,
                        "tilesHorizontally": atlas.tiles_h,
                        "tilesVertically": atlas.tiles_v,
                    })
                return None
            return self.lua.table_from({
                "width": 32, "height": 32, "file": 0,
                "leftTexCoord": 0.0, "rightTexCoord": 1.0,
                "topTexCoord": 0.0, "bottomTexCoord": 1.0,
                "tilesHorizontally": False, "tilesVertically": False,
            })

        def apply_xml_template(frame: Any, tmpl: str) -> None:
            if tmpl and self._xml_templates:
                apply_template(self, frame, str(tmpl), self._xml_templates)

        def resolve_xml_intrinsic(kind: str) -> Optional[str]:
            entry = self._xml_intrinsics.get(kind)
            return entry[0] if entry is not None else None

        def apply_xml_intrinsic(frame: Any, kind: str, has_template: bool = False) -> None:
            entry = self._xml_intrinsics.get(kind)
            if entry is not None:
                _apply_element_body(
                    self, frame, entry[1], Path(f"<{kind}>"), "", None, self._xml_templates,
                    run_onload=(not self._defer_xml_onload and not has_template),
                    is_intrinsic=True,
                )

        def get_xml_template_info(name: str) -> Any:
            elem = self._xml_templates.get(name)
            if elem is None:
                entry = self._xml_intrinsics.get(name)
                if entry is not None:
                    elem = entry[1]
            if elem is None:
                return None
            tag = elem.tag.split("}", 1)[-1]
            w = float(elem.attrib.get("width", 0) or 0)
            h = float(elem.attrib.get("height", 0) or 0)
            for child in elem:
                if child.tag.split("}", 1)[-1] == "Size":
                    w = float(child.attrib.get("x", w) or w)
                    h = float(child.attrib.get("y", h) or h)
            return self.lua.table_from({
                "type": tag,
                "width": w,
                "height": h,
                "inherits": elem.attrib.get("inherits", ""),
                "numPoints": 0,
            })

        def list_xml_templates() -> Any:
            names = sorted(set(self._xml_templates.keys()) | set(self._xml_intrinsics.keys()))
            return self.lua.table_from(names)

        api: Dict[str, Any] = {
            "get_atlas_info": get_atlas_info,
            "apply_xml_template": apply_xml_template,
            "resolve_xml_intrinsic": resolve_xml_intrinsic,
            "apply_xml_intrinsic": apply_xml_intrinsic,
            "get_xml_template_info": get_xml_template_info,
            "list_xml_templates": list_xml_templates,
            "register_state_driver": None,
            "unregister_state_driver": None,
            "check_hw_event": None,
            "is_secure_var": None,
        }
        if self.security is not None:
            api.update(self.security.py_callbacks())
        return api

    def _spawn_vm(self):
        self.lua = luagame.ui()
        self.lua.execute(luagame.ENCODING, name="@luagame_encoding.lua")
        self.lua.execute(luagame.DEBUGSTACK, name="@luagame_debugstack.lua")
        install_enums_and_constants(self.lua)
        install_global_strings(self.lua)
        g = self.lua.globals()
        g.SIM_MOUSE_MODE = bool(self.mouse_mode)
        g.SIM_LOGGED_IN = False
        g.UIParent._pw = self.screen_w
        g.UIParent._ph = self.screen_h

        self._xml_templates.clear()
        self._xml_intrinsics.clear()
        self._defer_xml_onload = False
        specs = {
            name: dict(meta=dict(spec.metadata), requires=spec.dependencies, optional=spec.optional_deps)
            for name, spec in self.all_specs.items()
        }
        for name in self.link.slot_names:
            specs[name] = dict(meta={"LoadOnDemand": "1"}, requires=(), optional=())
        plan = _run_sim_base_lua(self.lua, self.lua.table_from(self._py_api()), specs, self._load_files, self.fire_event)
        boot_blizzard_shared(self.lua)
        install_shared_xml_templates(self)
        if self.blizzard_ui:
            boot_blizzard_ui(self.lua)

        # Install the world and link before taking the security snapshot.
        if self.world is not None:
            self.world.bind(self)
        if self._ui_enabled:
            scale = self.ui_scale * (self.screen_h / 768 if self.hidpi else 1)
            g.UIParent.SetSize(g.UIParent, self.screen_w / scale, self.screen_h / scale)
            self._start_renderer()
            g.UIParent.SetScale(g.UIParent, self.ui_scale)
        if self.link is not None:
            self.link.bind(self)
        if self.security is not None:
            self.security.bind(self)
        return plan

    def _execute_lua_file(self, path: Path, addon_name: str, addon_ns: Any) -> None:
        rel = f"Interface/AddOns/{path.relative_to(self.addon_root).as_posix()}"
        luagame.execute_file(self.lua, path, rel, addon_name, addon_ns)

    def _restore_addon_sv(self, spec: AddonSpec) -> None:
        for store_label, store in (("account", self.sv_account), ("char", self.sv_char)):
            text = store.get(spec.name)
            if not text:
                continue
            self.lua.execute(text, name=f"@SavedVariables/{store_label}/{spec.name}.lua")

    def _hook_wc_problem(self) -> None:
        """Intercept WC.Problem after WowCompanion Core loads so every runtime problem is captured."""
        self.lua.execute(r"""
            if WC and type(WC.Problem) == "function" and not WC._simProblemHooked then
                local origProblem = WC.Problem
                WC._simProblemHooked = true
                function WC.Problem(text, ...)
                    SIM_PROBLEMS[#SIM_PROBLEMS + 1] = tostring(text)
                    return origProblem(text, ...)
                end
            end
        """, name="@sim_problem_hook.lua")

    def _load_files(self, name: str) -> None:
        if name in self.link.slot_names:
            self.link.load_slot()
            return
        spec = self.all_specs[name]
        g = self.lua.globals()
        ns = self.lua.table()
        g.SIM_ADDON_TABLES[name] = ns

        for fpath in spec.files:
            # Modules.lua is gitignored player-local agent code that may hook
            # arbitrary third-party addons outside the simulated boot set.
            if (
                not self._include_user_modules
                and name == "WowCompanion_Agent"
                and fpath.name == "Modules.lua"
            ):
                continue
            try:
                rel_file = f"{name}/{fpath.relative_to(spec.dir).as_posix()}" if hasattr(spec, "dir") else str(fpath.resolve())
                self._files_loaded.append(rel_file)
                if fpath.suffix.lower() == ".xml":
                    load_xml_file(self, fpath, name, ns, self._xml_templates)
                else:
                    self._execute_lua_file(fpath, name, ns)
            except Exception as exc:
                g.SIM_LUA_ERRORS[len(g.SIM_LUA_ERRORS) + 1] = f"{name}/{fpath.name}: {exc}"

        if name == "WowCompanion":
            self._hook_wc_problem()

        self._restore_addon_sv(spec)
        self.loaded_addons.append(name)

    def fire_event(self, event: str, *args: Any) -> None:
        """Dispatch a WoW event to all registered frames in creation order with per-handler error capture."""
        g = self.lua.globals()
        if g._SIM_FIRE is None:
            self.lua.execute(r"""
                function _SIM_FIRE(ev, ...)
                    local a1, a2, a3, a4, a5, a6 = ...
                    local eh = geterrorhandler()
                    for i = 1, #FRAMES do
                        local f = FRAMES[i]
                        local evs = _SIM_FRAME_EVENTS and _SIM_FRAME_EVENTS[f]
                        if (evs and evs[ev]) or f._allEvents then
                            local fn = f.scripts and f.scripts.OnEvent
                            if fn then xpcall(function() fn(f, ev, a1, a2, a3, a4, a5, a6) end, eh) end
                            local hooks = f.hooks and f.hooks.OnEvent
                            if hooks then
                                for _, h in ipairs(hooks) do
                                    xpcall(function() h(f, ev, a1, a2, a3, a4, a5, a6) end, eh)
                                end
                            end
                        end
                    end
                end
            """, name="@sim_fire.lua")
        g._SIM_FIRE(event, *args)

    def tick(
        self,
        dt: float = 1.0 / 60.0,
        frames: int = 1,
        shown_only: bool = True,
        steps: Optional[int] = None,
    ) -> None:
        """Advance client clock, OnUpdate scripts, and due C_Timers in deterministic steps."""
        n = steps if steps is not None else frames
        g = self.lua.globals()
        if g._SIM_TICK is None:
            self.lua.execute(r"""
                function _SIM_TICK(dt, shown)
                    local eh = geterrorhandler()
                    xpcall(function()
                        TICK(dt, shown)
                        if WC and WC.Motion and WC.Motion.Step then
                            WC.Motion.Step(dt)
                        end
                    end, eh)
                end
            """, name="@sim_tick.lua")
        for _ in range(n):
            g._SIM_TICK(dt, shown_only)

    def boot(self, is_reload: bool = False, initial_frames: int = 3) -> BootReport:
        """Boot all configured addons in exact .toc order and pump initial frames."""
        t0 = time.perf_counter()
        self.loaded_addons = []
        self._files_loaded: List[str] = []
        if self._renderer is not None:
            self._renderer.close()
            self._renderer = None

        plan = self._spawn_vm()
        w0 = int(self.lua.eval("WORK_INSTRUCTIONS()"))
        step, problem = plan(self.lua.table_from(self._roots), self._demand)
        if problem:
            raise ValueError(problem)
        self.boot_order = list(iter(step, None))

        g = self.lua.globals()
        if "WowCompanion_Link" in self.loaded_addons:
            self.link.startup_mail()
        g.SIM_LOGGED_IN = True
        if self.blizzard_ui and self.world is not None:
            for chat_type, (r, gr, b) in self.world.chat_colors.items():
                self.fire_event("UPDATE_CHAT_COLOR", chat_type, r, gr, b)
        self.fire_event("VARIABLES_LOADED")
        self.fire_event("PLAYER_LOGIN")
        self.fire_event("PLAYER_ENTERING_WORLD", not is_reload, is_reload)

        if initial_frames > 0:
            self.tick(1.0 / 60.0, frames=initial_frames, shown_only=True)

        boot_instructions = int(self.lua.eval("WORK_INSTRUCTIONS()")) - w0
        wall_ms = (time.perf_counter() - t0) * 1000.0
        report = self._collect_boot_report(wall_ms, is_reload=is_reload, boot_instructions=boot_instructions)
        self.last_boot = report
        return report

    def _serialize_var_list(self, var_names: Sequence[str]) -> str:
        if not var_names:
            return ""
        g = self.lua.globals()
        chunks: List[str] = []
        for vname in var_names:
            val = g[vname]
            if val is None:
                continue
            lit = g.SAVE_LITERAL(val)
            chunks.append(f"{vname} = {lit}\n")
        return "".join(chunks)

    def save_variables(self) -> Dict[str, int]:
        """Serialize every loaded addon's declared SavedVariables & SavedVariablesPerCharacter.
        Verifies Lua 5.1 syntax compilation and constant count (< 262,143) for every file."""
        counts: Dict[str, int] = {}
        for name in self.loaded_addons:
            spec = self.all_specs[name]
            if spec.saved_variables:
                text = self._serialize_var_list(spec.saved_variables)
                if text:
                    c = count_lua51_constants(text)
                    if c >= LUA51_CONST_LIMIT:
                        raise RuntimeError(
                            f"SavedVariables {name}.lua exceeded Lua 5.1 constant limit: {c} >= {LUA51_CONST_LIMIT}"
                        )
                    self.lua.compile(text, name=f"@SV/{name}.lua")
                    self.sv_account[name] = text
                    counts[f"account/{name}.lua"] = c
            if spec.saved_variables_per_char:
                text = self._serialize_var_list(spec.saved_variables_per_char)
                if text:
                    c = count_lua51_constants(text)
                    if c >= LUA51_CONST_LIMIT:
                        raise RuntimeError(
                            f"SavedVariablesPerCharacter {name}.lua exceeded Lua 5.1 constant limit: {c} >= {LUA51_CONST_LIMIT}"
                        )
                    self.lua.compile(text, name=f"@SV_char/{name}.lua")
                    self.sv_char[name] = text
                    counts[f"char/{name}.lua"] = c
        self.sv_const_counts = counts
        return counts

    def reload(self, initial_frames: int = 3) -> BootReport:
        """Real WoW /reload: fire PLAYER_LOGOUT, serialize SVs, tear down VM, boot fresh VM."""
        t0 = time.perf_counter()
        self.fire_event("PLAYER_LOGOUT")
        sv_counts = self.save_variables()
        # Complete VM teardown
        self.lua = None
        self.reload_count += 1
        report = self.boot(is_reload=True, initial_frames=initial_frames)
        report.wall_ms = (time.perf_counter() - t0) * 1000.0
        report.sv_files = sv_counts
        report.max_sv_consts = max(sv_counts.values(), default=0)
        self.last_boot = report
        return report

    def _collect_boot_report(self, wall_ms: float, is_reload: bool, boot_instructions: int = 0) -> BootReport:
        g = self.lua.globals()
        errors = [str(g.SIM_LUA_ERRORS[i]) for i in range(1, len(g.SIM_LUA_ERRORS) + 1)]
        problems = [str(g.SIM_PROBLEMS[i]) for i in range(1, len(g.SIM_PROBLEMS) + 1)]
        provider_problems: List[str] = []
        if g.WC is not None and g.WC.ProviderProblems is not None:
            ps = g.WC.ProviderProblems()
            if ps is not None:
                for i in range(1, len(ps) + 1):
                    p = ps[i]
                    provider_problems.append(f"{p.cap}/{p.provider}: {p.why}")
        seen: set[str] = set()
        dups: List[str] = []
        for entry in getattr(self, "_files_loaded", []):
            if entry in seen:
                dups.append(entry)
            seen.add(entry)
        return BootReport(
            addons_loaded=list(self.loaded_addons),
            wall_ms=round(wall_ms, 1),
            lua_errors=errors,
            wc_problems=problems,
            provider_problems=provider_problems,
            sv_files=dict(self.sv_const_counts),
            max_sv_consts=max(self.sv_const_counts.values(), default=0),
            is_reload=is_reload,
            files_loaded=len(getattr(self, "_files_loaded", [])),
            duplicate_files=dups,
            boot_instructions=boot_instructions,
        )

    @property
    def lua_errors(self) -> List[str]:
        g = self.lua.globals()
        return [str(g.SIM_LUA_ERRORS[i]) for i in range(1, len(g.SIM_LUA_ERRORS) + 1)]

    @property
    def wc_problems(self) -> List[str]:
        g = self.lua.globals()
        return [str(g.SIM_PROBLEMS[i]) for i in range(1, len(g.SIM_PROBLEMS) + 1)]

    def clear_errors(self) -> None:
        self.lua.execute("SIM_LUA_ERRORS = {} SIM_PROBLEMS = {}")

    # ---- Stateful Game World Mutators (fire real WoW events) ----
    def register_item(
        self,
        item_id: int,
        name: str,
        quality: int = 1,
        ilvl: int = 50,
        vendor_price: int = 100,
        icon: int = 134400,
        cached: bool = True,
        **kw: Any,
    ) -> ItemDef:
        idef = ItemDef(item_id=item_id, name=name, quality=quality, ilvl=ilvl, vendor_price=vendor_price, icon=icon, cached=cached, **kw)
        self.world.register_item(idef)
        return idef

    def deliver_item_info(self, item_id: Optional[int] = None) -> List[int]:
        return self.world.deliver_item_info(item_id)

    def deliver_ah_searches(self, item_id: Optional[int] = None) -> List[int]:
        return self.world.deliver_ah_searches(item_id)

    def move_to(
        self,
        map_id: int,
        x: float,
        y: float,
        facing: Optional[float] = None,
        zone: Optional[str] = None,
        subzone: Optional[str] = None,
    ) -> None:
        self.world.move_to(map_id, x, y, facing=facing, zone=zone, subzone=subzone)

    def set_money(self, copper: int) -> None:
        self.world.set_money(copper)

    def add_bag_item(self, item_id: int, count: int = 1, bag: int = 0, slot: Optional[int] = None) -> Tuple[int, int]:
        return self.world.add_bag_item(item_id, count=count, bag=bag, slot=slot)

    def remove_bag_item(self, bag: int, slot: int, count: Optional[int] = None) -> None:
        self.world.remove_bag_item(bag, slot, count=count)

    def equip_item(self, slot_id: int, item_id: Optional[int]) -> None:
        self.world.equip_item(slot_id, item_id)

    def open_ah(self) -> None:
        self.world.ah_open = True
        g = self.lua.globals()
        if g.AuctionFrame is not None:
            g.AuctionFrame.Show(g.AuctionFrame)
        self.fire_event("AUCTION_HOUSE_SHOW")
        self.fire_event("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 21)

    def close_ah(self) -> None:
        self.world.ah_open = False
        self.world.pending_ah_searches.clear()
        g = self.lua.globals()
        if g.AuctionFrame is not None:
            g.AuctionFrame.Hide(g.AuctionFrame)
        self.fire_event("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
        self.fire_event("AUCTION_HOUSE_CLOSED")
        self.fire_event("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 21)

    def seed_ah_listings(self, listings: Sequence[AuctionListing]) -> None:
        self.world.ah_listings = list(listings)
        if self.world.ah_open:
            self.fire_event("AUCTION_ITEM_LIST_UPDATE")

    def open_mailbox(self) -> None:
        self.world.mail_open = True
        g = self.lua.globals()
        if g.MailFrame is not None:
            g.MailFrame.Show(g.MailFrame)
        self.fire_event("MAIL_SHOW")
        self.fire_event("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 17)
        self.fire_event("MAIL_INBOX_UPDATE")

    def close_mailbox(self) -> None:
        self.world.close_mailbox()
        g = self.lua.globals()
        if g.MailFrame is not None:
            g.MailFrame.Hide(g.MailFrame)
        self.fire_event("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 17)
        self.fire_event("MAIL_CLOSED")

    def receive_mail(
        self,
        sender: str,
        subject: str,
        money: int = 0,
        items: Optional[List[Tuple[int, int]]] = None,
        body: str = "",
    ) -> MailEntry:
        mail_items = [MailItem(iid, cnt) for iid, cnt in (items or [])]
        return self.world.add_mail(sender=sender, subject=subject, money=money, items=mail_items, body=body)

    def open_vendor(
        self,
        items: Sequence[MerchantEntry] = (),
        can_repair: bool = True,
        repair_cost: int = 0,
    ) -> None:
        self.world.merchant_open = True
        self.world.merchant_items = list(items)
        self.world.merchant_can_repair = can_repair
        self.world.merchant_repair_cost = repair_cost
        g = self.lua.globals()
        if g.MerchantFrame is not None:
            g.MerchantFrame.Show(g.MerchantFrame)
        self.fire_event("MERCHANT_SHOW")
        self.fire_event("MERCHANT_UPDATE")

    def close_vendor(self) -> None:
        self.world.merchant_open = False
        g = self.lua.globals()
        if g.MerchantFrame is not None:
            g.MerchantFrame.Hide(g.MerchantFrame)
        self.fire_event("MERCHANT_CLOSED")

    def accept_quest(
        self,
        quest_id: int,
        title: str,
        objectives: Sequence[Tuple[str, int]] = (),
        level: int = 60,
    ) -> QuestEntry:
        entry = QuestEntry(
            quest_id=int(quest_id),
            title=title,
            level=level,
            objectives=[QuestObjective(text=t, required=int(r)) for t, r in objectives],
        )
        self.world.quests[entry.quest_id] = entry
        self.fire_event("QUEST_ACCEPTED", entry.quest_id)
        self.fire_event("QUEST_LOG_UPDATE")
        return entry

    def update_quest_objective(self, quest_id: int, index: int, fulfilled: int) -> None:
        q = self.world.quests.get(int(quest_id))
        if q is None or not (0 <= index < len(q.objectives)):
            return
        q.objectives[index].fulfilled = int(fulfilled)
        self.fire_event("QUEST_LOG_UPDATE")

    def complete_quest(self, quest_id: int) -> None:
        qid = int(quest_id)
        self.world.quests.pop(qid, None)
        self.world.completed_quests.add(qid)
        self.fire_event("QUEST_TURNED_IN", qid, 0, 0)
        self.fire_event("QUEST_LOG_UPDATE")

    def enter_combat(self) -> None:
        self.world.in_combat = True
        self.lua.globals().LOCKDOWN = True
        if self.security is not None:
            self.security.evaluate_state_drivers()
        self.fire_event("PLAYER_REGEN_DISABLED")

    def leave_combat(self) -> None:
        self.world.in_combat = False
        self.lua.globals().LOCKDOWN = False
        if self.security is not None:
            self.security.evaluate_state_drivers()
        self.fire_event("PLAYER_REGEN_ENABLED")

    def die(self) -> None:
        self.world.is_dead = True
        self.world.health = 0
        self.fire_event("PLAYER_DEAD")

    def resurrect(self) -> None:
        self.world.is_dead = False
        self.world.is_ghost = False
        self.world.health = self.world.health_max
        self.fire_event("PLAYER_ALIVE")
        self.fire_event("PLAYER_UNGHOST")

    def set_input_mode(self, mode: str) -> None:
        m = mode.strip().lower()
        self.mouse_mode = (m == "mouse")
        self.lua.globals().SIM_MOUSE_MODE = self.mouse_mode
        self.fire_event("INPUT_DEVICE_INTERFACE_TRANSITION")
        self.fire_event("INPUT_INTERFACE_STYLE_CHANGED")
        self.fire_event("INPUT_METHOD_CHANGED")
        self.lua.execute(r"""
            if WC and WC.Send then pcall(WC.Send, "INPUT_MODE_CHANGED", WC.Mouse()) end
            local w = (WC and WC.Window and WC.Window.Get and WC.Window.Get()) or (WC and WC.Companion and WC.Companion.window and WC.Companion.window())
            if w and w:IsShown() then
                if not SIM_MOUSE_MODE and GamepadMode and GamepadMode.FrameControlsManager then
                    GamepadMode.FrameControlsManager:SetFocus(w)
                end
                if WC.Window and WC.Window.LayoutRoom then pcall(WC.Window.LayoutRoom, w) end
                if WC.Window and WC.Window.RefreshTabs then pcall(WC.Window.RefreshTabs, w) end
                TRIGGER(w, "OnSizeChanged", w:GetWidth(), w:GetHeight())
            end
        """, name="@sim_input_mode.lua")
        self.tick(0.05, frames=6)

    def window_frame(self) -> Any:
        g = self.lua.globals()
        return g.WowCompanionLog

    def open_companion(self, tab: Optional[str] = None) -> Any:
        """Open WowCompanionLog via Blizzard ShowUIPanel and optionally switch to a tab."""
        self.lua.execute(r"""
            local w = (WC and WC.Window and WC.Window.Get and WC.Window.Get()) or (WC and WC.Companion and WC.Companion.window and WC.Companion.window())
            if not w and WC and WC.Window and WC.Window.Show then
                WC.Window.Show()
                w = WowCompanionLog
            end
            if w then
                w:ClearAllPoints()
                w:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
                ShowUIPanel(w)
                TRIGGER(w, "OnSizeChanged", w:GetWidth(), w:GetHeight())
            end
        """, name="@sim_open_companion.lua")
        if tab:
            self.lua.eval("function(t) if WC and WC.Pages and WC.Pages.ShowTab then WC.Pages.ShowTab(t) elseif WC and WC.Companion and WC.Companion.ShowTab then WC.Companion.ShowTab(t) end end")(tab)
        self.tick(1.0 / 60.0, frames=4)
        return self.window_frame()

    def _start_renderer(self):
        from wowsim.native import CRATE, Session

        renderer = self._renderer = Session(self.addon_root)
        renderer.call("display", width=self.screen_w, height=self.screen_h,
                      scale=self.ui_scale, hidpi=self.hidpi)

        def query(code):
            return tuple(renderer.script(code, name="@scenario.lua"))

        art = (CRATE / "src/art.lua").read_text(encoding="utf8")
        self.lua.execute(art, self.lua.table_from(renderer.map_art(), recursive=True))
        snapshot = Path(__file__).with_name("snapshot.lua").read_text(encoding="utf8")
        self._snapshot = self.lua.execute(snapshot, query)

    def _scene(self):
        if self._renderer is None:
            raise RuntimeError("Rendering requires WoWSim(enable_ui=True)")
        self._renderer.script(self._snapshot(), name="@scenario.lua")
        return self._renderer

    def screenshot(self, path=None, crop_window=False, pad=40):
        return self._scene().screenshot(path, crop_window, pad)

    def audit_layout(self):
        return self._scene().audit_layout()

    def hardware_event(self, fn: Any, *args: Any, **kw: Any) -> Any:
        """Run a callable inside a simulated WoW hardware event (click/key/pad)."""
        prev = self.in_hardware_event
        self.in_hardware_event = True
        if self.lua is not None:
            self.lua.globals().SIM_IN_HARDWARE_EVENT = True
        try:
            return fn(*args, **kw)
        finally:
            self.in_hardware_event = prev
            if self.lua is not None:
                self.lua.globals().SIM_IN_HARDWARE_EVENT = prev
