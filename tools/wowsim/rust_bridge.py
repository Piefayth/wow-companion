"""Full-stack headless bridge wiring real compiled `wow-companion.exe` into `WoWSim`.

Closes the Rust <-> Lua seam without launching World of Warcraft:
  JSON-RPC tools/call (panel_draft / patch / clear)
    -> real `wow-companion.exe mcp` (schema validation + PanelStore on disk)
    -> real `wow-companion.exe sim-stream` (real Queue + wire.rs + ttf.rs -> Bank/NNNNN.ttf)
    -> FreeType (`PIL.ImageFont.truetype`) measuring real glyph advance widths
    -> real Lua `Stream.lua` + `StreamDecode.lua` + `Inflate.lua` + `Panel.lua` + `PanelBuild.lua`
    -> optional `wowsim-core` pixel PNG of the live rendered panel.
"""
from __future__ import annotations

import io
import json
import os
import re
import subprocess
import tempfile
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

from PIL import ImageFont

from .client import WoWSim
from .link import LinkBridge

REPO_ROOT = Path(__file__).resolve().parents[2]


def find_companion_exe(explicit: Optional[Path] = None) -> Path:
    """Locate the compiled `wow-companion.exe` binary."""
    if explicit is not None:
        p = Path(explicit)
        if not p.is_file():
            raise FileNotFoundError(f"wow-companion binary not found at {p}")
        return p
    for rel in (
        "target/debug/wow-companion.exe",
        "target/release/wow-companion.exe",
        "target/debug/wow-companion",
        "target/release/wow-companion",
    ):
        cand = REPO_ROOT / rel
        if cand.is_file():
            return cand
    raise FileNotFoundError("wow-companion binary not built; run wc-dev cargo build -j 2 --bin wow-companion --no-default-features")


class RustLinkBridge(LinkBridge):
    """LinkBridge backed by REAL Rust-emitted FSB2 `.ttf` files measured via FreeType."""

    _SNAPSHOT_EXCLUDE = (*LinkBridge._SNAPSHOT_EXCLUDE, "_font_cache")

    def __init__(self, ttf_dir: Path, build: str = "fullstack-sim") -> None:
        super().__init__(build=build)
        self.ttf_dir = Path(ttf_dir)
        self._font_cache: Dict[Tuple[Path, int], ImageFont.FreeTypeFont] = {}

    def _resolve_ttf(self, lua_path: str) -> Optional[Path]:
        low = lua_path.replace("/", "\\").lower()
        if low.endswith("\\cal.ttf"):
            p = self.ttf_dir / "Cal.ttf"
            return p if p.is_file() else None
        m = re.search(r"\\bank\\(\d{5})\.ttf$", low)
        if m:
            p = self.ttf_dir / "Bank" / f"{int(m.group(1)):05d}.ttf"
            return p if p.is_file() else None
        return None

    def _measure_glyph(self, lua_path: str, idx: int, scale: float) -> Optional[float]:
        ttf = self._resolve_ttf(lua_path)
        if ttf is None:
            return None
        px = max(1, round(64.0 * float(scale)))
        key = (ttf, px)
        font = self._font_cache.get(key)
        if font is None:
            # Read bytes into BytesIO so FreeType never holds an open Windows handle on Bank/*.ttf
            font = ImageFont.truetype(io.BytesIO(ttf.read_bytes()), px, layout_engine=ImageFont.Layout.BASIC)
            self._font_cache[key] = font
        return float(font.getlength(chr(0xE000 + idx) + "\uE002"))

    def _py_callbacks(self) -> Dict[str, Any]:
        cb = super()._py_callbacks()

        def stream_set_font(path: str, size: float, flags: str) -> bool:
            if abs(size - 64.0) > 0.1 or flags != "":
                return False
            return self._resolve_ttf(path) is not None

        def stream_glyph_width(path: str, idx: int, scale: float) -> Optional[float]:
            return self._measure_glyph(path, idx, scale)

        cb["stream_set_font"] = stream_set_font
        cb["stream_glyph_width"] = stream_glyph_width
        return cb

    def ingest_rust_emission(self, emitted: List[Dict[str, Any]], pump: bool = True) -> None:
        """Register real Rust-emitted `.ttf` batches and pump `Stream.lua` until decoded."""
        self.ensure_stream_armed()
        for batch in emitted:
            seq = int(batch["seq"])
            bell_idx = int(batch["bell"])
            frames = batch["frames"]
            first_slot = int(batch["first_slot"])
            self.stream_next_slot = max(self.stream_next_slot, first_slot + len(frames))
            self.stream_next_seq = max(self.stream_next_seq, seq + 1)
            self.stream_seq_ready[bell_idx] = True
            # Evict stale cached font handles if any slot were reused
            for fr in frames:
                f = Path(fr["file"])
                for k in [k for k in self._font_cache if k[0] == f]:
                    del self._font_cache[k]
            if pump and self.sim is not None and self.sim.lua is not None:
                self.pump_stream()


class RustFullStackSim:
    """Runs real `wow-companion.exe mcp` + `sim-stream` against a booted `WoWSim` client."""

    def __init__(
        self,
        exe: Optional[Path] = None,
        enable_ui: bool = False,
        screen_w: int = 1280,
        screen_h: int = 800,
    ) -> None:
        self.exe = find_companion_exe(exe)
        self._tmp = tempfile.TemporaryDirectory(prefix="wc-fullstack-")
        self.root = Path(self._tmp.name)
        self.localappdata = self.root / "localappdata"
        self.stream_dir = self.root / "stream"
        self.localappdata.mkdir(parents=True, exist_ok=True)
        self.stream_dir.mkdir(parents=True, exist_ok=True)

        self._env = os.environ.copy()
        self._env["LOCALAPPDATA"] = str(self.localappdata)
        self._env["WOW_COMPANION_EXE"] = str(self.exe)

        self._mcp_id = 0
        self._mcp: Optional[subprocess.Popen[str]] = None
        self._pump: Optional[subprocess.Popen[str]] = None

        self.bridge = RustLinkBridge(self.stream_dir)
        self.sim = WoWSim(
            link=self.bridge,
            enable_ui=enable_ui,
            screen_w=screen_w,
            screen_h=screen_h,
            reuse_base_vm=True,
        )

    def start(self) -> Dict[str, Any]:
        """Spawn real Rust MCP + sim-stream processes, boot WoWSim, and establish Link + Stream."""
        self._pump = subprocess.Popen(
            [str(self.exe), "sim-stream", str(self.stream_dir)],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            env=self._env,
        )
        assert self._pump.stdout is not None
        ready_line = self._pump.stdout.readline()
        if not ready_line:
            err = self._pump.stderr.read() if self._pump.stderr else ""
            raise RuntimeError(f"sim-stream failed to start: {err}")
        ready = json.loads(ready_line)
        join = ready["join"]
        self.bridge.stream_generation = int(join["generation"])
        self.bridge.stream_next_slot = int(join["next_slot"])
        self.bridge.stream_next_seq = int(join["next_seq"])

        self._mcp = subprocess.Popen(
            [str(self.exe), "mcp"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            env=self._env,
        )
        init_resp = self.mcp_request("initialize", {
            "protocolVersion": "2024-11-05",
            "capabilities": {},
            "clientInfo": {"name": "wowsim-fullstack", "version": "1.0"},
        })

        self.bridge.connect(pump=False)
        report = self.sim.boot()
        if report.lua_errors:
            raise RuntimeError(f"WoWSim boot errors: {report.lua_errors}")
        self.sim.settle()
        self.sim.snapshot("boot")
        self.bridge.connect(pump=True)
        self.bridge.ensure_stream_armed()
        return init_resp

    def reset_sim(self) -> None:
        """Restore WoWSim to its clean boot snapshot while keeping Rust stream cursors aligned."""
        slot = self.bridge.stream_next_slot
        seq = self.bridge.stream_next_seq
        gen = self.bridge.stream_generation
        self.sim.restore("boot")
        self.bridge.stream_generation = gen
        self.bridge.stream_next_slot = slot
        self.bridge.stream_next_seq = seq
        self.bridge._font_cache.clear()
        self.bridge.connect(pump=True)
        self.bridge.ensure_stream_armed()

    def mcp_request(self, method: str, params: Dict[str, Any]) -> Dict[str, Any]:
        assert self._mcp is not None and self._mcp.stdin is not None and self._mcp.stdout is not None
        self._mcp_id += 1
        req = {"jsonrpc": "2.0", "id": self._mcp_id, "method": method, "params": params}
        self._mcp.stdin.write(json.dumps(req) + "\n")
        self._mcp.stdin.flush()
        line = self._mcp.stdout.readline()
        if not line:
            err = self._mcp.stderr.read() if self._mcp.stderr else ""
            raise RuntimeError(f"mcp process closed on {method}: {err}")
        return json.loads(line)

    def mcp_call(self, name: str, arguments: Dict[str, Any]) -> Dict[str, Any]:
        return self.mcp_request("tools/call", {"name": name, "arguments": arguments})

    def _stream_op(self, payload: Dict[str, Any], pump: bool = True) -> List[Dict[str, Any]]:
        assert self._pump is not None and self._pump.stdin is not None and self._pump.stdout is not None
        self._pump.stdin.write(json.dumps(payload) + "\n")
        self._pump.stdin.flush()
        line = self._pump.stdout.readline()
        if not line:
            err = self._pump.stderr.read() if self._pump.stderr else ""
            raise RuntimeError(f"sim-stream exited on {payload.get('op')}: {err}")
        resp = json.loads(line)
        emitted = resp.get("emitted", [])
        if emitted:
            self.bridge.ingest_rust_emission(emitted, pump=pump)
        return emitted

    def poll_panels(self, pump: bool = True) -> List[Dict[str, Any]]:
        """Run real Rust `draft::poll_panels()` -> real `.ttf` frames -> Lua `Stream.lua` + `Panel.lua`."""
        return self._stream_op({"op": "poll"}, pump=pump)

    def send_view(
        self,
        slot: str = "main",
        lead: int = 101,
        attempt: int = 1,
        round_: int = 0,
        revision: int = 1,
        phase: int = 1,
        detail: str = "",
        caption: str = "",
        preview: str = "",
        pump: bool = True,
    ) -> List[Dict[str, Any]]:
        """Send a real Rust `stream::View` (activity + chat Markdown preview) through real `.ttf` -> Lua."""
        return self._stream_op({
            "op": "view",
            "slot": slot,
            "lead": lead,
            "attempt": attempt,
            "round": round_,
            "revision": revision,
            "phase": phase,
            "detail": detail,
            "caption": caption,
            "preview": preview,
        }, pump=pump)

    def snapshot_stream(self, pump: bool = True) -> List[Dict[str, Any]]:
        """Trigger real Rust `Queue::snapshot()` resync -> `.ttf` -> Lua."""
        return self._stream_op({"op": "snapshot"}, pump=pump)

    def close(self) -> None:
        if self._pump is not None:
            try:
                if self._pump.stdin:
                    self._pump.stdin.write('{"op":"quit"}\n')
                    self._pump.stdin.flush()
                    self._pump.stdin.close()
                self._pump.wait(timeout=3)
            except Exception:
                self._pump.kill()
            finally:
                for pipe in (self._pump.stdout, self._pump.stderr):
                    if pipe:
                        pipe.close()
            self._pump = None
        if self._mcp is not None:
            try:
                if self._mcp.stdin:
                    self._mcp.stdin.close()
                self._mcp.wait(timeout=3)
            except Exception:
                self._mcp.kill()
            finally:
                for pipe in (self._mcp.stdout, self._mcp.stderr):
                    if pipe:
                        pipe.close()
            self._mcp = None
        self.sim.close()
        self.bridge._font_cache.clear()
        self._tmp.cleanup()

    def __enter__(self) -> "RustFullStackSim":
        self.start()
        return self

    def __exit__(self, exc_type: Any, exc: Any, tb: Any) -> None:
        self.close()
