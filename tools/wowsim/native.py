"""One trusted wowsim process per live session. All geometry, input and paint stay native."""

import io
import json
import os
import subprocess
import tempfile
import weakref
from functools import cache
from pathlib import Path

from PIL import Image
import guard

ROOT = Path(__file__).resolve().parents[2]
CRATE = ROOT / "crates" / "wowsim-core"
PACK = Path(os.environ.get("WC_UI_CACHE", r"S:\wc-think\offline-ui-goal\cache")) / "native.json"


@cache
def executable():
    pre = os.environ.get("WC_WOWSIM_EXE")
    if pre:
        binary = Path(pre)
    else:
        binary = CRATE / "target" / "release" / ("wowsim.exe" if os.name == "nt" else "wowsim")
        guard.build_release(CRATE)
    if not PACK.exists():
        from wowsim.pack_assets import AssetStore, pack

        pack(AssetStore())
    return binary


def fixtures(worktree=ROOT):
    """Use the messages defined by the same checkout as the addons under comparison."""
    return str(Path(worktree) / "crates/wowsim-core/src/fixtures.lua")


def work_inputs():
    yield executable()
    yield Path(fixtures())
    yield PACK
    yield PACK.parent / "maps.tsv"
    yield from (PACK.parent / "fonts").glob("*")
    yield from (PACK.parent / "atlases").glob("*.png")
    yield from (PACK.parent / "textures").glob("*.png")
    symbols = Path(r"C:\Windows\Fonts\seguisym.ttf")
    if symbols.is_file():
        yield symbols


class Session:
    def __init__(self, addons=ROOT / "addon", extra=()):
        env = dict(os.environ, WOWSIM_ADDONS=str(addons))
        if extra:
            env["WOWSIM_EXTRA_ADDONS"] = os.pathsep.join(str(p) for p in extra)
        else:
            env.pop("WOWSIM_EXTRA_ADDONS", None)
        self.process = subprocess.Popen(
            [executable(), "stdio"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            env=env,
        )

        self.close = weakref.finalize(self, self._stop, self.process)

    @staticmethod
    def _stop(process):
        process.stdin.close()
        process.wait()
        process.stdout.close()

    @staticmethod
    def map_art():
        return json.loads(PACK.read_bytes())["art"]

    def call(self, op, **data):
        stream = self.process.stdin
        stream.write(json.dumps(dict(data, op=op)).encode() + b"\n")
        stream.flush()
        line = self.process.stdout.readline()
        if not line:
            raise RuntimeError(f"wowsim exited with {self.process.wait()} during {op}")
        reply = json.loads(line)
        if "error" in reply:
            raise RuntimeError(reply["error"])
        return reply["result"]

    def script(self, code, name="@session", args=None):
        return self.call("script", code=code, name=name, args=args)

    def snapshot(self, name="default"):
        return self.call("snapshot", name=name)

    def restore(self, name="default"):
        return self.call("restore", name=name)

    def tick(self, dt=1 / 60, frames=1):
        self.call("tick", dt=dt, frames=frames)

    def capture(self, path=None, crop_window=False, pad=40):
        if path is None:
            with tempfile.TemporaryDirectory() as tmp:
                return self.capture(Path(tmp) / "frame.png", crop_window, pad)
        self.call("render", path=str(path), crop=crop_window, pad=pad)
        return Path(path).read_bytes()

    def screenshot(self, path=None, crop_window=False, pad=40):
        return Image.open(io.BytesIO(self.capture(path, crop_window, pad)))

    def audit_layout(self):
        return self.call("audit")

    @property
    def lua_errors(self):
        return self.script("return Diagnostics().errors") or []

    @property
    def wc_problems(self):
        return self.script("return Diagnostics().problems") or []

    def clear_errors(self):
        self.script("Diagnostics(true)")

    def settle(self, frames=120):
        self.tick(frames=frames)

    def goto(self, screen):
        self.call("goto", screen=screen, arg=13468 if screen == "compendium:item" else None)

    def set_input_mode(self, mode):
        self.call("mode", mode=mode)


def design_session(size="medium", frames=3):
    sim = Session()
    sim.call("boot", frames=frames)
    sim.call("size", size=size)
    return sim


def populated_session(window_size):
    sim = Session()
    sim.call("boot", fixtures=fixtures())
    sim.call("size", size=window_size)
    sim.settle()
    return sim
