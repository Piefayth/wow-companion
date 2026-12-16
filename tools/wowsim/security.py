"""Combat lockdown enforcement, RegisterStateDriver, hardware-event traps, real TaintAudit.lua, and draw-loop frame-leak sentinel."""
from __future__ import annotations

import copy
import re
from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional, Tuple


BLIZZARD_TAINT_ROOTS: Tuple[str, ...] = (
    "UIParent",
    "C_Sound",
    "C_Timer",
    "C_CVar",
    "C_Map",
    "C_Item",
    "C_Container",
    "C_Spell",
    "C_QuestLog",
    "GameTooltip",
    "MenuUtil",
    "Enum",
    "C_AddOns",
    "C_AuctionHouse",
    "C_CurrencyInfo",
    "C_GossipInfo",
    "C_TooltipInfo",
    "C_RestrictedActions",
    "C_GameRules",
    "C_Calendar",
    "C_QuestLine",
    "C_TaxiMap",
    "C_PlayerInteractionManager",
    "C_SuperTrack",
    "C_Navigation",
    "PixelUtil",
)

_SECURITY_LUA = r"""
local SEC_PY, ROOT_NAMES = ...

SIM_COMBAT_VIOLATIONS = {}
SIM_HW_VIOLATIONS = {}
SIM_STATE_DRIVERS = {}

local PROTECTED_METHODS = {
	"Show", "Hide", "SetShown",
	"SetPoint", "ClearAllPoints", "SetAllPoints",
	"SetSize", "SetWidth", "SetHeight", "SetScale",
	"SetParent", "SetAttribute", "Enable", "Disable",
}

local function checkCombatMutation(f, op)
	if LOCKDOWN and not SECURE_EXEC and f and f.isProtected then
		local msg = "ADDON_ACTION_BLOCKED: " .. tostring(op) .. " on " .. tostring(f.name or f.kind) .. " during combat lockdown"
		SIM_COMBAT_VIOLATIONS[#SIM_COMBAT_VIOLATIONS + 1] = msg
		error(msg, 3)
	end
end

-- Wrap every protected mutation method on the shared frame metatable cleanly once
do
	local mt = getmetatable(UIParent)
	local m = mt and mt.__index
	if type(m) == "table" and not m._simSecurityWrapped then
		m._simSecurityWrapped = true
		for _, mname in ipairs(PROTECTED_METHODS) do
			local orig = m[mname]
			if type(orig) == "function" then
				m[mname] = function(s, ...)
					checkCombatMutation(s, mname)
					return orig(s, ...)
				end
			end
		end
		-- Hardware-event trap on SecureActionButton:Click() for protected action types
		local origClick = m.Click
		m.Click = function(s, btn, down)
			if s and s.isProtected and s.attrs then
				local atype = tostring(s.attrs.type or s.attrs.type1 or ""):lower()
				if atype == "macro" or atype == "spell" or atype == "item" or atype == "action"
					or atype == "target" or atype == "focus" or atype == "cancelaura" then
					if SEC_PY and SEC_PY.check_hw_event then
						SEC_PY.check_hw_event("SecureActionButton:" .. atype)
					end
				end
			end
			if type(origClick) == "function" then
				return origClick(s, btn, down)
			end
			local fn = s and s.scripts and s.scripts.OnClick
			if fn then fn(s, btn or "LeftButton", down) end
		end
	end
end

-- Mark frames created with Secure* templates as protected
do
	local origCF = CreateFrame
	function CreateFrame(kind, name, parent, template)
		local f = origCF(kind, name, parent, template)
		if type(template) == "string" and (
			template:find("SecureActionButton", 1, true)
			or template:find("SecureHandler", 1, true)
			or template:find("SecureFrameTemplate", 1, true)
		) then
			f.isProtected = true
		end
		return f
	end
end

-- Real macro-conditional state driver evaluator (works inside combat under SECURE_EXEC)
local function evalConditional(expr)
	local combat = LOCKDOWN == true
	for clause in tostring(expr or ""):gmatch("[^;]+") do
		clause = clause:match("^%s*(.-)%s*$")
		local conds, val = clause:match("^(%[.*%])%s*(.*)$")
		if not conds then
			return clause
		end
		local anyGroupMatched = false
		for group in conds:gmatch("%[(.-)%]") do
			local allTrue = true
			for tok in group:gmatch("[^,]+") do
				tok = tok:match("^%s*(.-)%s*$"):lower()
				if tok == "combat" then
					if not combat then allTrue = false break end
				elseif tok == "nocombat" then
					if combat then allTrue = false break end
				elseif tok == "exists" or tok == "harm" or tok == "help" then
					allTrue = false break
				end
			end
			if allTrue then anyGroupMatched = true break end
		end
		if anyGroupMatched then
			return val:match("^%s*(.-)%s*$")
		end
	end
	return nil
end

function _SIM_EVAL_STATE_DRIVERS()
	local prev = SECURE_EXEC
	SECURE_EXEC = true
	local ok, err = pcall(function()
		for _, drv in ipairs(SIM_STATE_DRIVERS) do
			if drv.active and drv.frame then
				local val = evalConditional(drv.values)
				if val ~= drv.lastVal then
					drv.lastVal = val
					if drv.state == "visibility" then
						if val == "show" then drv.frame:Show()
						elseif val == "hide" then drv.frame:Hide() end
					else
						drv.frame:SetAttribute("state-" .. drv.state, val)
					end
				end
			end
		end
	end)
	SECURE_EXEC = prev
	if not ok then error(err, 0) end
end

function RegisterStateDriver(frame, state, values)
	if not frame then return end
	checkCombatMutation(frame, "RegisterStateDriver")
	frame.isProtected = true
	for _, drv in ipairs(SIM_STATE_DRIVERS) do
		if drv.frame == frame and drv.state == state then
			drv.values = values
			drv.active = true
			_SIM_EVAL_STATE_DRIVERS()
			return
		end
	end
	SIM_STATE_DRIVERS[#SIM_STATE_DRIVERS + 1] = {
		frame = frame, state = tostring(state), values = tostring(values or ""), active = true, lastVal = nil
	}
	_SIM_EVAL_STATE_DRIVERS()
end

function UnregisterStateDriver(frame, state)
	if not frame then return end
	checkCombatMutation(frame, "UnregisterStateDriver")
	for _, drv in ipairs(SIM_STATE_DRIVERS) do
		if drv.frame == frame and (state == nil or drv.state == state) then
			drv.active = false
		end
	end
end

-- Snapshot Blizzard-owned global roots BEFORE any addon runs so TaintAudit.lua's
-- real issecurevariable(tbl, key) detects any addon write to Blizzard tables!
local BLIZZ_ROOT_SET = {}
local BLIZZ_SNAP = {} -- table -> { [key] = baseline_value_sentinel }
local NIL_SENTINEL = {}

local function snapTable(t, seen)
	if type(t) ~= "table" or seen[t] then return end
	seen[t] = true
	local snap = {}
	for k, v in next, t do
		snap[k] = (v == nil) and NIL_SENTINEL or v
		-- Descend into nested Blizzard subtables (e.g. Enum.*), skip simulator-internal frame trees
		if type(v) == "table" and rawget(v, "kind") == nil and not (rawget(t, "kind") ~= nil and k == "children") then
			snapTable(v, seen)
		end
	end
	BLIZZ_SNAP[t] = snap
end

function _SIM_SNAPSHOT_BLIZZARD_ROOTS()
	BLIZZ_ROOT_SET = {}
	BLIZZ_SNAP = {}
	local seen = {}
	for i = 1, #ROOT_NAMES do
		local name = ROOT_NAMES[i]
		local val = rawget(_G, name)
		if val ~= nil then
			BLIZZ_ROOT_SET[name] = val
			if type(val) == "table" then
				snapTable(val, seen)
			end
		end
	end
end

function issecurevariable(a, b)
	if b == nil then
		-- 1-arg global lookup: issecurevariable("UIParent")
		local name = a
		local base = BLIZZ_ROOT_SET[name]
		if base ~= nil then
			if rawget(_G, name) == base then
				return true, nil
			end
			return false, "addon"
		end
		return false, "addon"
	end
	-- 2-arg table field lookup: issecurevariable(tbl, key)
	local tbl, key = a, b
	local snap = BLIZZ_SNAP[tbl]
	if not snap then
		-- Non-Blizzard table
		return true, nil
	end
	-- Ignore UIParent geometry owned by the simulator
	if tbl == UIParent and (key == "children" or key == "w" or key == "h" or key == "top" or key == "left"
		or key == "scale" or (type(key) == "string" and key:sub(1, 1) == "_")) then
		return true, nil
	end
	-- Ignore GameTooltip runtime display/layout fields populated legitimately by Blizzard's C++ layout & Tooltip APIs
	if tbl == GameTooltip and (key == "lines" or key == "owner" or key == "ownerAnchor" or key == "ownerX"
		or key == "ownerY" or key == "link" or key == "sets" or key == "itemID" or key == "bag" or key == "slot"
		or key == "unit" or key == "shown" or key == "points" or key == "children"
		or key == "w" or key == "h" or key == "left" or key == "top"
		or (type(key) == "string" and key:sub(1, 1) == "_")) then
		return true, nil
	end
	local orig = snap[key]
	if orig == nil then
		return false, "addon"
	end
	local cur = rawget(tbl, key)
	if cur ~= orig then
		return false, "addon"
	end
	return true, nil
end
"""


@dataclass
class TaintReport:
    done: bool
    count: int
    hits: List[str] = field(default_factory=list)
    tables: int = 0
    entries: int = 0


class SecurityEnforcer:
    """Enforces WoW combat lockdown, hardware events, state drivers, taint auditing, and draw-loop frame tracking."""

    def __init__(self, enforce_hardware_events: bool = True) -> None:
        self.enforce_hardware_events = enforce_hardware_events
        self._sim: Any = None
        self.hw_violations: List[str] = []

    def snapshot(self) -> Dict[str, Any]:
        return {
            "enforce_hardware_events": self.enforce_hardware_events,
            "hw_violations": copy.deepcopy(self.hw_violations),
        }

    def restore(self, snap: Dict[str, Any]) -> None:
        self.enforce_hardware_events = snap["enforce_hardware_events"]
        self.hw_violations = copy.deepcopy(snap["hw_violations"])

    def py_callbacks(self) -> Dict[str, Any]:
        return {
            "check_hw_event": self.check_hardware_event,
        }

    def check_hardware_event(self, op: str) -> None:
        if not self.enforce_hardware_events:
            return
        if self._sim is not None and not self._sim.in_hardware_event:
            msg = f"ADDON_ACTION_FORBIDDEN: {op} requires hardware event"
            self.hw_violations.append(msg)
            if self._sim.lua is not None:
                g = self._sim.lua.globals()
                g.SIM_HW_VIOLATIONS[len(g.SIM_HW_VIOLATIONS) + 1] = msg
            raise RuntimeError(msg)

    def bind(self, sim: Any) -> None:
        self._sim = sim
        self.hw_violations = []
        cb = self.py_callbacks()
        self._cb_ref = cb
        roots_tbl = sim.lua.table_from(list(BLIZZARD_TAINT_ROOTS))
        setup = sim.lua.eval(f"function(...) {_SECURITY_LUA} end")
        setup(sim.lua.table_from(cb), roots_tbl)
        # Snapshot Blizzard roots right before any addon Lua runs
        sim.lua.globals()._SIM_SNAPSHOT_BLIZZARD_ROOTS()

    def snapshot_roots(self) -> None:
        if self._sim is not None and self._sim.lua is not None:
            self._sim.lua.globals()._SIM_SNAPSHOT_BLIZZARD_ROOTS()

    def evaluate_state_drivers(self) -> None:
        if self._sim is not None and self._sim.lua is not None:
            self._sim.lua.globals()._SIM_EVAL_STATE_DRIVERS()

    @property
    def combat_violations(self) -> List[str]:
        if self._sim is None or self._sim.lua is None:
            return []
        t = self._sim.lua.globals().SIM_COMBAT_VIOLATIONS
        return [str(t[i]) for i in range(1, len(t) + 1)]

    def start_draw_tracking(self) -> None:
        self._sim.lua.execute("SIM_DRAW_FRAMES = {} SIM_TRACKING_DRAW = true")

    def stop_draw_tracking(self) -> List[Dict[str, Any]]:
        self._sim.lua.execute("SIM_TRACKING_DRAW = false")
        t = self._sim.lua.globals().SIM_DRAW_FRAMES
        out: List[Dict[str, Any]] = []
        for i in range(1, len(t) + 1):
            row = t[i]
            out.append({"kind": str(row.kind), "name": row.name, "source": str(row.source)})
        return out

    def run_taint_audit(self, max_frames: int = 120) -> TaintReport:
        """Run the REAL addon/WowCompanion_Agent/TaintAudit.lua walk to completion."""
        g = self._sim.lua.globals()
        if g.WowCompanion_TaintAudit is None:
            raise RuntimeError("WowCompanion_TaintAudit not loaded (boot WowCompanion_Agent first)")
        g.WowCompanion_TaintAudit.Start()
        for _ in range(max_frames):
            res = g.WowCompanion_TaintAudit.result
            if res is not None and res.done:
                break
            self._sim.tick(1.0 / 60.0, frames=1, shown_only=True)
        res = g.WowCompanion_TaintAudit.result
        hits = [str(res.hits[i]) for i in range(1, len(res.hits) + 1)] if res is not None else []
        return TaintReport(
            done=bool(res and res.done),
            count=int(res.count) if res is not None else -1,
            hits=hits,
            tables=int(res.tables) if res is not None else 0,
            entries=int(res.entries) if res is not None else 0,
        )


def run_security_audit(sim: Any) -> Dict[str, Any]:
    """Exercise lockdown, hardware events, taint and drawing (boots `sim` if not already booted)."""
    if sim.lua is None:
        sim.boot()
    sim.open_companion(tab="Compendium")

    # Track parented frame creations during steady draw/tick loop
    sim.security.start_draw_tracking()
    sim.tick(1.0 / 60.0, frames=10)
    draw_frames = sim.security.stop_draw_tracking()

    # Combat transition stress on live production addons
    sim.enter_combat()
    sim.tick(1.0 / 60.0, frames=5)
    sim.leave_combat()
    sim.tick(1.0 / 60.0, frames=5)
    prod_combat_violations = len(sim.security.combat_violations)
    prod_hw_violations = len(sim.security.hw_violations)

    # Taint audit on clean production session (negative control -> 0 writes)
    clean_taint = sim.security.run_taint_audit()

    # Positive control 1: deliberate Blizzard-root taint write MUST be caught by TaintAudit.lua
    sim.lua.execute("C_Sound.probe = 1")
    pos_taint = sim.security.run_taint_audit()
    taint_pos_ok = pos_taint.done and pos_taint.count >= 1 and any("C_Sound.probe" in h for h in pos_taint.hits)
    sim.lua.execute("C_Sound.probe = nil")

    # Positive control 2: deliberate protected-frame mutation during combat MUST raise ADDON_ACTION_BLOCKED
    sim.lua.execute('local f = CreateFrame("Button", "SecTestBtn", UIParent, "SecureActionButtonTemplate") f:SetAttribute("type", "macro")')
    sim.enter_combat()
    combat_trapped = False
    try:
        sim.lua.execute("SecTestBtn:Show()")
    except Exception as exc:
        combat_trapped = "ADDON_ACTION_BLOCKED" in str(exc)
    sim.leave_combat()

    # Positive control 3: deliberate protected action outside hardware event MUST raise ADDON_ACTION_FORBIDDEN
    hw_trapped = False
    try:
        sim.lua.execute("ReloadUI()")
    except Exception as exc:
        hw_trapped = "ADDON_ACTION_FORBIDDEN" in str(exc)

    return {
        "combat_trap_enforced": combat_trapped,
        "combat_violations": prod_combat_violations,
        "hw_event_trap_enforced": hw_trapped,
        "hw_event_violations": prod_hw_violations,
        "taint_positive_control": taint_pos_ok,
        "taint_writes": clean_taint.count,
        "taint_hits": clean_taint.hits[:20],
        "draw_loop_parented_frames": len(draw_frames),
        "draw_loop_frames_sample": draw_frames[:10],
    }


_SANDBOX_LUA_ENV = r"""
WowCompanionAgentDB = {}
made = {}
local handlers, bus = {}, {}
WC = { Saved = function() end, Kept = function() return {} end,
	Send = function(msg, ...) for _, fn in ipairs(bus[msg] or {}) do fn(...) end end,
	Module = function() return { On = function(_, msg, fn) bus[msg] = bus[msg] or {}; bus[msg][#bus[msg] + 1] = fn end } end,
	Companion = { modules = function() return {} end, remember = function() end },
	Link = { Handle = function(kind, fn) handlers[kind] = fn end, Current = function() return "" end,
		As = function(_, fn, ...) return fn(...) end },
	AfterCombat = function(fn) fn() end, Held = function() end, StartSecureModules = function() end,
	Trade = { LiveText = function(id) return "held " .. id end },
	Market = { Latest = function() return "latest" end } }
function InCombatLockdown() return false end
Enum = {}
function time() return 0 end
function date() return "00:00:00" end
local PROTECTED_TEMPLATES = { SecureActionButtonTemplate = true, SomeProtectedXmlTemplate = true }
function CreateFrame(kind, name, parent, template)
	local f = { kind = kind, template = template, shown = true, parent = parent }
	local forbidden = kind == "AuraContainer"
	local protected = PROTECTED_TEMPLATES[template or ""] or (parent and parent.protected) or false
	f.protected = protected
	local function guard(fn) return function(self, ...)
		if forbidden then error("Attempt to access forbidden object from code tainted by an AddOn") end
		return fn(self, ...)
	end end
	f.IsForbidden = function() return forbidden end
	f.IsProtected = guard(function() return protected, protected end)
	f.Hide = guard(function(self) self.shown = false end)
	f.ClearAllPoints = guard(function() end)
	f.SetParent = guard(function(self, p) self.parent = p end)
	f.SetScript = guard(function(self, s, fn) self[s] = fn end)
	f.HookScript = guard(function() end)
	f.RegisterEvent = function() end
	made[#made + 1] = f
	return f
end
C_AuraContainerUtil = { ProcessAuraTooltipBackdropOptions = function(o) return o end }
MARK = true
function UnitName() return "Name" end
function SendChatMessage() SENT = true end
function GetCurrentEnvironment() return _G end
function GetGlobalEnvironment() return _G end
function SwapToGlobalEnvironment() setfenv(2, _G) end
function getglobal(name) return _G[name] end
function setglobal(name, value) _G[name] = value end
function RunScript(text) loadstring(text)() end
function securecall(f, ...) if type(f) == "string" then f = _G[f] end return f(...) end
function securecallfunction(f, ...) return f(...) end
function hooksecurefunc(name, fn) fn() end
C_Timer = { After = function(_, fn) fn() end }
C_Map = { GetBestMapForUnit = function() return 1415 end }
C_AuctionHouse = { PostItem = function() POSTED = true end, GetNumOwnedAuctions = function() return 3 end }
Enum = { ItemQuality = { Poor = 0, Common = 1 } }
function dispatch(inbox) return handlers.lua(inbox) end
function run(code)
	handlers.lua({ code = code })
	local runs = WowCompanionAgentDB.runs
	return runs[#runs].outcome
end
"""


def sandbox_runtime() -> Any:
    """Fast isolated Lua 5.1 VM running real `addon/WowCompanion_Agent/Sandbox.lua` with Core's gate."""
    from pathlib import Path
    import luagame

    lua = luagame.runtime()
    lua.execute(_SANDBOX_LUA_ENV, name="@wowsim_sandbox_env.lua")
    luagame.gate(lua)
    agent_dir = Path(__file__).resolve().parents[2] / "addon" / "WowCompanion_Agent"
    lua.execute((agent_dir / "AgentStore.lua").read_text(encoding="utf-8"), name="@WowCompanion_Agent/AgentStore.lua")
    lua.execute((agent_dir / "Sandbox.lua").read_text(encoding="utf-8"), name="@WowCompanion_Agent/Sandbox.lua")
    return lua

