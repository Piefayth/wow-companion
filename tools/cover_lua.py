"""On-demand wc-dev coverage run only. No hooks in verify, CI or ordinary tests."""
import ctypes
import hashlib
import json
import os
from pathlib import Path
import sys
from functools import cache

import guard
import inputs

HERE = Path(__file__).resolve().parent


@cache
def observe_storyboard(module):
    capture = module._capture_one

    def observe(sim, screen, state, *args, **kwargs):
        sim.lua.globals().__wc.story(screen, state)
        return capture(sim, screen, state, *args, **kwargs)

    module._capture_one = observe


def start():
    sys.path.append(guard.packages())
    from lupa import lua51

    root = Path(os.environ["WC_COVERAGE_ROOT"])
    traces = Path(os.environ["WC_COVERAGE"])
    sources = json.loads((root / "sources.json").read_bytes())
    hook = os.environ["WC_COVERAGE_HOOK"]
    # Keep the process's bitmap alive across Lua state destruction and reloads.
    library = ctypes.CDLL(hook)
    observe = (HERE / "cover.lua").read_bytes()
    cells = (traces / f"{os.getpid()}.cells").open("ab", buffering=0)

    def emit(row):
        cells.write(row if isinstance(row, bytes) else row.encode())

    def chunk(text, name):
        if isinstance(text, str):
            text = text.encode("utf-8", "surrogateescape")
        if not text or text.startswith(b"\x1bLua"):
            return
        code = text.removeprefix(b"\xef\xbb\xbf").replace(b"\r\n", b"\n").replace(b"\r", b"\n")
        paths = sources.get(hashlib.sha1(code).hexdigest())
        if not paths:
            return
        if len(paths) == 1:
            path, = paths
        else:
            label = os.fsdecode(name or "").replace("\\", "/").lstrip("@")
            path = next((p for p in paths if label == p or label.endswith("/" + p)), None)
            if not path:
                raise ValueError(f"ambiguous unnamed Lua chunk: {paths}")
        # Lua 5.1 dumps store one source string after the 12-byte header.
        # Children inherit it. Keep the caller's name for debug.getinfo readers.
        data = (root / "chunks" / path).read_bytes()
        source = os.fsencode(name if name is not None else text) + b"\0"
        return data[:12] + len(source).to_bytes(8, "little") + source + data[20 + int.from_bytes(data[12:20], "little"):]

    class LuaRuntime(lua51.LuaRuntime):
        def __init__(self, *args, **kwargs):
            if "wowsim.storyboard" in sys.modules:
                observe_storyboard(sys.modules["wowsim.storyboard"])
            self.library = library
            super().execute(observe, os.fsencode(hook), chunk, emit, name="@cover.lua")

        def execute(self, code, *args, **kwargs):
            return super().execute(chunk(code, kwargs.get("name", "<python>")) or code, *args, **kwargs)

        def compile(self, code, **kwargs):
            return super().compile(chunk(code, kwargs.get("name", "<python>")) or code, **kwargs)

    lua51.LuaRuntime = LuaRuntime
    inputs.instrument_children(
        f"import sys; sys.path.insert(0,{str(HERE)!r}); import cover_lua,inputs; cover_lua.start(); inputs.launch()"
    )


if __name__ == "__main__":
    from wowsim.forced_yields import GUARDS, forced_source
    variants = {key: forced_source(HERE.parent / "addon" / key, key, set()) for key in GUARDS}
    Path(sys.argv[1]).write_text(json.dumps(variants), encoding="utf-8")
