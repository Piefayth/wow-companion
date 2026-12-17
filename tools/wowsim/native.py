"""One trusted wowsim process per live session. All geometry, input and paint stay native."""

import io
import json
import os
import subprocess
import tempfile
import weakref
from pathlib import Path

from PIL import Image
from wowsim.blizzard_data import executable
from wowsim.pack_assets import pack

ROOT = Path(__file__).resolve().parents[2]


def work_inputs():
    """The executable contains the simulator, probe, Lua VM and rich fixtures."""
    yield executable()
    directory = pack()
    yield directory / "native.json"
    yield directory / "atlases.json"
    yield directory / "maps.tsv"
    yield from (directory / "fonts").glob("*")
    yield from (directory / "atlases").glob("*.png")
    yield from (directory / "textures").glob("*.png")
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
            [executable(), "stdio", pack()],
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
        return json.loads((pack() / "native.json").read_bytes())["art"]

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
    sim.call("boot", rich=True)
    sim.call("size", size=window_size)
    sim.settle()
    return sim
