"""One-shot live + disk diagnostic triage for WoW Companion agents.

Gives any agent a compact, low-token, machine-readable health & error snapshot in ~1s:
  - Daemon health: watch-daemon PID, ledger.json active leaders, recent audit/timing errors
  - SV Doctor: exact Lua 5.1 constant pool count vs 262,143 ceiling, MiB, top table offenders
    across EVERY SavedVariables file (Harvest, Harvest_Checklist, WowCompanion*, SimpleController*)
  - Saved diagnostics: Harvest_Checklist checkpointError/LoadLog, WowCompanionNavDrops,
    WCArrowIncidents, Harvest chunk count vs archive count
  - Live WoW memory (--live, zero /reload, via `wow-companion.exe strip --send`):
    WowCompanion_ErrorsText, WC.ProviderProblems, WC.StartupText, HarvestChecklist.LoadLog,
    WC.Arrow.Observation, WowCompanionNavDrops, WC.Trade.PostTrace, combat & mouse/pad mode

Usage:
    python -I tools/guard.py tools/triage.py                 # disk + daemon + SV doctor
    python -I tools/guard.py tools/triage.py --live          # also query live WoW memory
    python -I tools/guard.py tools/triage.py --sv-only       # SV Doctor breakdown only
    python -I tools/guard.py tools/triage.py --json          # JSON output
"""
import argparse
import collections
import json
import os
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
LUA51_CONST_LIMIT = 262_143
SV_WARN_PCT = 50.0
SV_CRIT_PCT = 75.0

# Matches Lua double-quoted strings (with escapes) or numeric literals in SavedVariables.
LUA_CONST_RE = re.compile(r'"(?:\\.|[^"\\])*"|-?\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b')

LIVE_LUA = r"""
local out = {}
local function add(k, v)
	if v ~= nil and v ~= "" then out[#out + 1] = k .. ": " .. tostring(v) end
end
add("combat", tostring(InCombatLockdown and InCombatLockdown() or false))
add("input", WC and WC.Mouse and (WC.Mouse() and "mouse" or "pad") or "unknown")
if WowCompanion_ErrorsText then
	add("errors", WowCompanion_ErrorsText(5))
end
if WC and WC.ProviderProblems then
	local ps = WC.ProviderProblems()
	if ps and #ps > 0 then
		local parts = {}
		for _, p in ipairs(ps) do parts[#parts + 1] = p.cap .. "/" .. p.provider .. "=" .. tostring(p.why) end
		add("provider_problems", table.concat(parts, "; "))
	else
		add("provider_problems", "0")
	end
end
if WC and WC.StartupText then
	add("startup", WC.StartupText())
end
if HarvestChecklist and HarvestChecklist.LoadLog then
	local ll = HarvestChecklist.LoadLog
	add("checklist_ready", tostring(HarvestChecklist.Ready and HarvestChecklist.Ready()))
	add("checklist_err", ll.checkpointError or "none")
	if ll.read then
		add("checklist_read", string.format("chunks=%s restored=%s frames=%s work=%s wall=%s",
			tostring(ll.read.chunks), tostring(ll.read.restored), tostring(ll.read.frames),
			tostring(ll.read.work), tostring(ll.read.wallMS)))
	end
end
if WC and WC.Arrow and WC.Arrow.Observation then
	local id, name, why, blank, r = WC.Arrow.Observation()
	if id then
		add("arrow", string.format("dest=%s mode=%s why=%s blank=%s",
			tostring(name), tostring(r and r[2]), tostring(why), tostring(blank)))
	else
		add("arrow", "idle")
	end
end
if WowCompanionNavDrops and WowCompanionNavDrops.rows then
	local rows = WowCompanionNavDrops.rows
	local tail = {}
	for i = math.max(1, #rows - 2), #rows do
		local d = rows[i]
		if d then tail[#tail + 1] = tostring(d.reason or d[1]) .. "@" .. tostring(d.c or d[2]) end
	end
	add("nav_drops", string.format("n=%d recent=[%s]", #rows, table.concat(tail, ", ")))
end
if WC and WC.Trade and WC.Trade.PostTrace then
	local tr = WC.Trade.PostTrace()
	if type(tr) == "table" and #tr > 0 then
		local last = tr[#tr]
		add("post_trace", string.format("n=%d last=%s", #tr, tostring(last and (last.step or last.why or last))))
	end
end
WowCompanion_Strip.Send(table.concat(out, "\n"), 6)
""".strip()


def companion_dir() -> Path:
    return Path(os.environ.get("LOCALAPPDATA", ".")) / "wow-companion"


def find_sv_dir(override: str | None = None) -> Path | None:
    if override:
        p = Path(override)
        return p if p.is_dir() else None
    # Check settings.toml addons path first, then standard Forever install
    cfg = companion_dir() / "settings.toml"
    candidates = []
    if cfg.is_file():
        m = re.search(r'addons\s*=\s*"([^"]+)"', cfg.read_text(encoding="utf-8", errors="replace"))
        if m:
            addons = Path(m.group(1).replace("\\\\", "\\"))
            wtf = addons.parent.parent / "WTF" / "Account"
            if wtf.is_dir():
                candidates.append(wtf)
    default_wtf = Path(r"S:\World of Warcraft\_forever_\WTF\Account")
    if default_wtf.is_dir() and default_wtf not in candidates:
        candidates.append(default_wtf)
    best, best_mtime = None, -1.0
    for wtf in candidates:
        for sv in wtf.glob("*/SavedVariables"):
            if sv.parent.name == "SavedVariables" or not sv.is_dir():
                continue
            link = sv / "WowCompanion_Link.lua"
            mt = link.stat().st_mtime if link.is_file() else sv.stat().st_mtime
            if mt > best_mtime:
                best, best_mtime = sv, mt
    return best


def sv_top_tables(text: str, depth: int = 4, limit: int = 5) -> list[dict]:
    """Break down a SavedVariables file's largest sub-tables by line count and bytes."""
    stack = []
    counts = collections.Counter()
    bytes_by = collections.Counter()
    for line in text.splitlines():
        s = line.strip()
        if s.endswith(" = {"):
            k = s[:-4]
            if k.startswith('["') and k.endswith('"]'):
                k = k[2:-2]
            stack.append(k)
        key = "/".join(stack[:depth]) or "root"
        counts[key] += 1
        bytes_by[key] += len(line) + 1
        if s in ("}", "},") and stack:
            stack.pop()
    return [
        {"path": k, "lines": n, "mib": round(bytes_by[k] / 1048576, 2)}
        for k, n in counts.most_common(limit)
    ]


def inspect_sv_file(path: Path) -> dict:
    """Measure bytes, lines, unique Lua 5.1 constants vs 262,143 ceiling, and top tables if heavy."""
    raw = path.read_text(encoding="utf-8", errors="replace")
    size = path.stat().st_size
    lines = raw.count("\n") + (1 if raw and not raw.endswith("\n") else 0)
    consts = len(set(LUA_CONST_RE.findall(raw)))
    pct = round(100.0 * consts / LUA51_CONST_LIMIT, 1)
    status = "CRIT" if pct >= SV_CRIT_PCT else ("WARN" if pct >= SV_WARN_PCT else "ok")
    info = {
        "file": path.name,
        "mib": round(size / 1048576, 2),
        "lines": lines,
        "constants": consts,
        "const_pct": pct,
        "status": status,
    }
    if pct >= 20.0 or size >= 5 * 1048576:
        info["top_tables"] = sv_top_tables(raw)
    return info


def scan_saved_variables(sv_dir: Path | None) -> dict:
    if not sv_dir or not sv_dir.is_dir():
        return {"dir": None, "files": [], "alerts": []}
    prefixes = ("Harvest", "WowCompanion", "SimpleController")
    files = []
    for p in sorted(sv_dir.glob("*.lua")):
        if any(p.name.startswith(pref) for pref in prefixes):
            files.append(inspect_sv_file(p))
    files.sort(key=lambda x: (-x["constants"], -x["mib"]))
    alerts = [
        f"{f['file']}: {f['constants']:,}/{LUA51_CONST_LIMIT:,} Lua 5.1 constants ({f['const_pct']}%)"
        for f in files if f["status"] != "ok"
    ]
    return {"dir": str(sv_dir), "files": files, "alerts": alerts}


def inspect_daemon(cdir: Path | None = None) -> dict:
    cdir = cdir or companion_dir()
    out = {"dir": str(cdir), "ledger_leaders": None, "audit_errors": [], "timing_slow": []}
    ledger = cdir / "ledger.json"
    if ledger.is_file():
        try:
            data = json.loads(ledger.read_text(encoding="utf-8", errors="replace"))
            leaders = data.get("leaders") or {}
            out["ledger_leaders"] = list(leaders.keys()) if isinstance(leaders, dict) else leaders
        except Exception as exc:
            out["ledger_error"] = str(exc)
    audit = cdir / "audit.log"
    if audit.is_file():
        tail = audit.read_text(encoding="utf-8", errors="replace").splitlines()[-400:]
        errs = [
            ln for ln in tail
            if re.search(r"\b(error|fail|panic|timeout|rejected|crash)\b", ln, re.I)
            and 'pc main send { kind = "lua"' not in ln
        ]
        out["audit_errors"] = errs[-6:]
    timing = cdir / "timing.log"
    if timing.is_file():
        tail = timing.read_text(encoding="utf-8", errors="replace").splitlines()[-200:]
        out["timing_recent"] = tail[-4:]
    # Harvest archive count
    hdir = cdir / "harvest"
    if hdir.is_dir():
        archived = {}
        for sub in sorted(hdir.iterdir()):
            if sub.is_dir():
                chunks = list(sub.glob("*.txt"))
                archived[sub.name] = {
                    "chunks": len(chunks),
                    "mib": round(sum(f.stat().st_size for f in chunks) / 1048576, 2),
                }
        out["harvest_archive"] = archived
    return out


def inspect_saved_diagnostics(sv_dir: Path | None) -> dict:
    if not sv_dir or not sv_dir.is_dir():
        return {}
    diag = {}
    hc = sv_dir / "Harvest_Checklist.lua"
    if hc.is_file():
        txt = hc.read_text(encoding="utf-8", errors="replace")
        m_err = re.search(r'\["checkpointError"\]\s*=\s*"([^"]*)"', txt)
        m_cut = re.search(r'\["cut"\]\s*=\s*(\d+)', txt)
        m_fmt = re.search(r'\["format"\]\s*=\s*(\d+)', txt)
        diag["harvest_checklist"] = {
            "checkpointError": m_err.group(1) if m_err else None,
            "checkpointCut": int(m_cut.group(1)) if m_cut else None,
            "checkpointFormat": int(m_fmt.group(1)) if m_fmt else None,
        }
    nav = sv_dir / "WowCompanion_Nav.lua"
    if nav.is_file():
        txt = nav.read_text(encoding="utf-8", errors="replace")
        reasons = re.findall(r'\["reason"\]\s*=\s*"([^"]+)"', txt)
        diag["nav_drops"] = {"count": len(reasons), "recent": reasons[-5:]}
    prefs = sv_dir / "WowCompanion_Preferences.lua"
    if prefs.is_file():
        txt = prefs.read_text(encoding="utf-8", errors="replace")
        causes = re.findall(r'\["cause"\]\s*=\s*"([^"]+)"', txt)
        diag["arrow_incidents"] = {"count": len(causes), "recent": causes[-5:]}
    return diag


def query_live(exe: Path | None = None, seconds: int = 6) -> dict:
    exe = exe or (ROOT / "target" / "debug" / "wow-companion.exe")
    if not exe.is_file():
        return {"ok": False, "error": f"binary not found: {exe}"}
    try:
        proc = subprocess.run(
            [str(exe), "strip", "--send", LIVE_LUA, str(seconds)],
            capture_output=True, text=True, encoding="utf-8", errors="replace",
            timeout=seconds + 15,
        )
    except Exception as exc:
        return {"ok": False, "error": str(exc)}
    if proc.returncode != 0:
        err = (proc.stderr or proc.stdout).strip() or f"exit {proc.returncode}"
        return {"ok": False, "error": err}
    raw = proc.stdout.strip()
    parsed = {}
    for line in raw.splitlines():
        if ": " in line:
            k, v = line.split(": ", 1)
            parsed[k.strip()] = v.strip()
    return {"ok": True, "fields": parsed, "raw": raw}


def format_human(report: dict) -> str:
    lines = []
    if "live" in report:
        live = report["live"]
        lines.append("=== LIVE WOW MEMORY ===")
        if live.get("ok"):
            for k, v in live.get("fields", {}).items():
                lines.append(f"  {k}: {v}")
        else:
            lines.append(f"  unavailable: {live.get('error')}")
    if "daemon" in report:
        d = report["daemon"]
        lines.append("=== DAEMON & ARCHIVE ===")
        lines.append(f"  ledger leaders: {d.get('ledger_leaders')}")
        if d.get("harvest_archive"):
            for inst, st in d["harvest_archive"].items():
                lines.append(f"  harvest archive [{inst[:8]}]: {st['chunks']} chunks ({st['mib']} MiB)")
        if d.get("audit_errors"):
            lines.append("  recent audit errors:")
            for e in d["audit_errors"]:
                lines.append(f"    {e[:160]}")
        else:
            lines.append("  recent audit errors: none")
    if "saved_diagnostics" in report and report["saved_diagnostics"]:
        sd = report["saved_diagnostics"]
        lines.append("=== SAVED DIAGNOSTICS ===")
        if "harvest_checklist" in sd:
            hc = sd["harvest_checklist"]
            lines.append(f"  Harvest_Checklist: format={hc['checkpointFormat']} cut={hc['checkpointCut']} error={hc['checkpointError']}")
        if "nav_drops" in sd:
            nd = sd["nav_drops"]
            lines.append(f"  WowCompanionNavDrops: {nd['count']} recent={nd['recent']}")
        if "arrow_incidents" in sd:
            ai = sd["arrow_incidents"]
            lines.append(f"  WCArrowIncidents: {ai['count']} recent={ai['recent']}")
    if "sv" in report:
        sv = report["sv"]
        lines.append(f"=== SV DOCTOR ({sv.get('dir') or 'not found'}) ===")
        for a in sv.get("alerts", []):
            lines.append(f"  ALERT: {a}")
        for f in sv.get("files", []):
            lines.append(
                f"  [{f['status']:4s}] {f['file']:30s} {f['constants']:7,d} / {LUA51_CONST_LIMIT:,d} "
                f"({f['const_pct']:5.1f}%)  {f['mib']:6.2f} MiB  {f['lines']:7,d} lines"
            )
            for t in f.get("top_tables", [])[:4]:
                lines.append(f"         - {t['path']:46s} {t['lines']:6,d} lines  {t['mib']:5.2f} MiB")
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser(description="Live + disk triage and SV Doctor for WoW Companion.")
    ap.add_argument("--live", action="store_true", help="Also query live WoW memory via strip --send")
    ap.add_argument("--sv-only", action="store_true", help="Only run the SavedVariables Doctor")
    ap.add_argument("--sv-dir", help="Override SavedVariables directory")
    ap.add_argument("--json", action="store_true", help="Emit JSON")
    args = ap.parse_args()

    sv_dir = find_sv_dir(args.sv_dir)
    report = {}
    if args.live and not args.sv_only:
        report["live"] = query_live()
    if not args.sv_only:
        report["daemon"] = inspect_daemon()
        report["saved_diagnostics"] = inspect_saved_diagnostics(sv_dir)
    report["sv"] = scan_saved_variables(sv_dir)

    if args.json:
        print(json.dumps(report, indent=2))
    else:
        print(format_human(report))


if __name__ == "__main__":
    main()
