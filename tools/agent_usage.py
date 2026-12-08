"""Read the configured agents' own quota reports, without starting a model turn.
Called by the companion: agent_usage.py state-dir slots-json claude-cli codex-cli agy-cli.
Output is per conversation; empty/missing windows are unknown, never zero.
"""
import json
import math
import sqlite3
from contextlib import closing
from datetime import datetime
import subprocess
import sys
import threading
from pathlib import Path
from uuid import UUID

sys.path.insert(0, str(Path(__file__).resolve().parent))
import guard  # noqa: E402


def percent(value):
    if type(value) not in (float, int) or not 0 <= value <= 100:
        return None
    return math.floor(value + 0.5)


def left(used):
    return percent(100 - used) if type(used) in (float, int) else None


def epoch(value):
    if isinstance(value, str):
        try:
            stamp = datetime.fromisoformat(value.replace("Z", "+00:00"))
            value = int(stamp.timestamp()) if stamp.tzinfo else None
        except (ValueError, OSError, OverflowError):
            return None
    return value if type(value) is int and 0 < value < 253402300800 else None


def context_counts(n, cap):
    if type(n) is int and type(cap) is int and n >= 0 and cap > 0:
        return dict(context=left(min(100, n / cap * 100)), tokens=n, window=cap)
    return {}


def run(exe, *args, data=None):
    return subprocess.run([exe, *args], input=data or "", capture_output=True, check=True,
                          timeout=12, encoding="utf-8", creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0)).stdout


def claude(exe):
    req = {"type": "control_request", "request_id": "quota", "request": {"subtype": "get_usage", "skip_behaviors": True}}
    out = run(exe, "-p", "--no-session-persistence", "--strict-mcp-config", "--verbose", "--input-format",
              "stream-json", "--output-format", "stream-json", data=json.dumps(req) + "\n")
    for line in out.splitlines():
        try:
            msg = json.loads(line)
        except ValueError:
            continue
        if not isinstance(msg, dict) or msg.get("type") != "control_response":
            continue
        resp = msg.get("response")
        if isinstance(resp, dict) and resp.get("request_id") == "quota":
            inner = resp.get("response") if isinstance(resp.get("response"), dict) else {}
            limits = inner.get("rate_limits") if isinstance(inner.get("rate_limits"), dict) else {}
            result = {}
            for key, k in (("five", "five_hour"), ("week", "seven_day")):
                w = limits.get(k)
                if not isinstance(w, dict):
                    w = {}
                result[key] = left(w.get("utilization"))
                result[key + "Reset"] = epoch(w.get("resets_at"))
            return result
    return {}


def resolve_codex_exe(exe):
    path = Path(exe)
    if path.suffix.lower() != ".cmd":
        return exe
    base = path.parent / "node_modules"
    for pattern in (
        "@openai/codex/node_modules/@openai/codex-win32-*/vendor/*/bin/codex.exe",
        "@openai/codex-win32-*/vendor/*/bin/codex.exe",
    ):
        found = next(base.glob(pattern), None)
        if found:
            return str(found)
    return exe


def codex(exe):
    # npm on Windows installs a .cmd launcher. Use its native executable so EOF
    # and the deadline close this read-only RPC session, not just the launcher.
    exe = resolve_codex_exe(exe)
    with subprocess.Popen([exe, "app-server"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, encoding="utf-8",
                          creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0)) as proc:
        timer = threading.Timer(12, proc.kill)
        timer.start()
        def send(msg):
            proc.stdin.write(json.dumps(msg) + "\n")
            proc.stdin.flush()
        def rpc(i, method, params):
            send(dict(method=method, id=i, params=params))
            for line in proc.stdout:
                try:
                    msg = json.loads(line)
                except ValueError:
                    continue
                if isinstance(msg, dict) and msg.get("id") == i:
                    res = msg.get("result")
                    if not isinstance(res, dict):
                        raise ValueError("RPC returned non-object result")
                    return res
            raise ValueError("RPC ended")
        try:
            home = rpc(1, "initialize", {"clientInfo": {"name": "wow-companion", "version": "1"}})["codexHome"]
            send({"method": "initialized"})
            limits = rpc(2, "account/rateLimits/read", {}).get("rateLimits")
            if not isinstance(limits, dict):
                limits = {}
        finally:
            timer.cancel()
            proc.kill()
    result = {}
    for w in (limits.get("primary"), limits.get("secondary")):
        if not isinstance(w, dict):
            continue
        key = {300: "five", 10080: "week"}.get(w.get("windowDurationMins"))
        if key:
            result[key] = left(w.get("usedPercent"))
            result[key + "Reset"] = epoch(w.get("resetsAt"))
    return result, Path(home) / "sessions"


def codex_context(sessions, thread_file):
    if not thread_file.exists():
        return None
    thread = str(UUID(thread_file.read_text().strip()))
    file = next(sessions.glob("*/*/*/rollout-*-" + thread + ".jsonl"), None)
    if not file:
        return None
    # Read backwards to the latest actual context measurement, not cumulative billing.
    with file.open("rb") as f:
        pos, rest = f.seek(0, 2), b""
        while pos:
            size = min(pos, 65536)
            pos -= size
            f.seek(pos)
            lines = (f.read(size) + rest).split(b"\n")
            rest = lines.pop(0) if pos else b""
            for line in reversed(lines):
                if b'"token_count"' not in line:
                    continue
                try:
                    msg = json.loads(line)
                except ValueError:
                    continue
                p = msg.get("payload") or {}
                if msg.get("type") == "event_msg" and p.get("type") == "token_count" and p.get("info"):
                    info = p["info"]
                    n = (info.get("last_token_usage") or {}).get("total_tokens")
                    cap = info.get("model_context_window")
                    return context_counts(n, cap)


def _field(message, number, wire):
    """Read one field of a protobuf without copying prompt text in sibling fields."""
    data = memoryview(message)
    i = 0

    def varint():
        nonlocal i
        value = 0
        for shift in range(0, 70, 7):
            if i >= len(data):
                break
            byte = data[i]
            i += 1
            value |= (byte & 127) << shift
            if byte < 128:
                return value
        raise ValueError("invalid protobuf integer")

    while i < len(data):
        tag = varint()
        kind = tag & 7
        if kind == 0:
            value = varint()
        elif kind in (1, 2, 5):
            size = varint() if kind == 2 else (8 if kind == 1 else 4)
            if i + size > len(data):
                raise ValueError("truncated protobuf field")
            value = data[i:i + size]
            i += size
        else:
            raise ValueError("unexpected protobuf wire type")
        if tag == number * 8 + wire:
            return value


def agy_context(sessions, thread_file):
    """Last model invocation's own context estimate and effective window (agy 1.5.25)."""
    thread = str(UUID(thread_file.read_text().strip()))
    uri = (sessions / (thread + ".db")).as_uri() + "?mode=ro"
    with closing(sqlite3.connect(uri, uri=True, timeout=0.1)) as db:
        for blob, in db.execute("SELECT data FROM gen_metadata ORDER BY idx DESC"):
            # CortexStepGeneratorMetadata.chat_model -> ChatModelMetadata.chat_start_metadata
            # -> ChatStartMetadata.context_window_metadata; field numbers from agy's descriptor.
            chat = _field(blob, 1, 2)
            if chat is None:
                continue
            start = _field(chat, 9, 2)
            window = _field(start or b"", 10, 2)
            used = _field(window or b"", 1, 0)  # estimated_tokens_used
            cap = _field(window or b"", 4, 0)   # max_context_tokens
            counts = context_counts(used, cap)
            if counts:
                counts["estimated"] = True
            return counts


def agy(exe):
    doc = json.loads(run(exe, "usage", "--json"))
    groups = (((doc if isinstance(doc, dict) else {}).get("command") or {}).get("data") or {}).get("groups") or []
    out = {}
    for g in groups:
        if not isinstance(g, dict):
            continue
        for b in g.get("buckets") or []:
            if isinstance(b, dict) and b.get("id") and type(b.get("remaining_fraction")) in (float, int):
                out[b["id"]] = (percent(b["remaining_fraction"] * 100), epoch(b.get("reset_time")))
    return out


def collect(directory, slots, programs):
    rows = []
    for engine, reader in (("claude", claude), ("codex", codex), ("agy", agy)):
        picked = [(s, m) for s, e, m in slots if e == engine]
        if not picked or not programs[engine]:
            continue
        sessions = Path.home() / ".gemini/antigravity-cli/conversations"
        try:
            data = reader(programs[engine])
            if engine == "codex":
                data, sessions = data
        except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError, AttributeError) as err:
            print(f"quota: {engine}: {type(err).__name__}", file=sys.stderr)
            data = None
            if engine == "codex":
                sessions = None
        for slot, model in picked:
            vals = (data or {}).copy()
            if engine == "agy":
                prefix = (model or "").strip().lower().partition("-")[0]
                pool = {"": "gemini", "gemini": "gemini", "claude": "3p", "gpt": "3p"}.get(prefix)
                vals = {}
                for k, suffix in (("five", "5h"), ("week", "weekly")):
                    if pool and (bucket := (data or {}).get(f"{pool}-{suffix}")):
                        vals[k], vals[k + "Reset"] = bucket
            if engine in ("agy", "codex") and sessions is not None:
                suffix = "" if slot == "main" else "-" + slot
                ref = directory / f"thread-{engine}{suffix}.txt"
                context = agy_context if engine == "agy" else codex_context
                if ref.is_file():
                    try:
                        vals.update(context(sessions, ref) or {})
                    except (ValueError, OSError, TypeError, sqlite3.Error):
                        pass  # Keep valid account windows if this conversation cannot be read.
            vals = {k: n for k, n in vals.items() if n is not None}
            if vals or data is not None:
                rows.append(dict(slot="" if slot == "main" else slot, engine=engine, **vals))
    return rows


if __name__ == "__main__":
    print(json.dumps(collect(Path(sys.argv[1]), json.loads(sys.argv[2]), dict(zip(("claude", "codex", "agy"), sys.argv[3:])))))
