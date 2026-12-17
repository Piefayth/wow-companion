"""On-demand wc-dev coverage run only. No hooks in verify, CI or ordinary tests."""
import atexit
from collections import Counter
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
REPO = HERE.parent


@cache
def observe_storyboard(module):
    capture = module._capture_one

    def observe(sim, screen, *args, **kwargs):
        sim.lua.globals().__wc.story(screen)
        return capture(sim, screen, *args, **kwargs)

    module._capture_one = observe


def _spawn_executable(event, args):
    if event == "subprocess.Popen":
        executable = args[0] if len(args) > 0 else None
        cmd = args[1] if len(args) > 1 else None
        if executable:
            try:
                return os.fsdecode(os.fspath(executable))
            except TypeError:
                return None
        if isinstance(cmd, (list, tuple)) and cmd:
            try:
                return os.fsdecode(os.fspath(cmd[0]))
            except TypeError:
                return None
        if isinstance(cmd, (str, bytes)):
            text = os.fsdecode(cmd).lstrip()
            if not text:
                return None
            if text[0] == '"':
                end = text.find('"', 1)
                return text[1:end] if end > 1 else text[1:]
            return text.split(None, 1)[0]
        return None
    if event == "os.system":
        cmd = args[0] if args else ""
        return f"os.system:{os.fsdecode(cmd)}"
    if event == "os.spawn":
        target = args[1] if len(args) > 1 else None
        if target:
            try:
                return os.fsdecode(os.fspath(target))
            except TypeError:
                return None
    if event == "os.startfile":
        target = args[0] if args else None
        if target:
            try:
                return os.fsdecode(os.fspath(target))
            except TypeError:
                return None
    return None


def _audit_spawns(traces):
    def audit_spawn(event, args):
        if event not in ("subprocess.Popen", "os.system", "os.spawn", "os.startfile"):
            return
        exe = _spawn_executable(event, args)
        if not exe:
            return
        with (traces / f"{os.getpid()}.spawns").open("a", encoding="utf-8") as f:
            f.write(exe + "\n")

    sys.addaudithook(audit_spawn)


def start_non_lua():
    traces = Path(os.environ["WC_COVERAGE"])
    _audit_spawns(traces)
    inputs.instrument_children(
        f"import os,sys; sys.path.insert(0,{str(HERE)!r}); import cover_lua,inputs; "
        f"(inputs.record(os.environ['WC_INPUTS'], start=True) if os.environ.get('WC_INPUTS') else None); "
        f"cover_lua.start_non_lua(); inputs.launch()"
    )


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
    cells_handle = [None]
    nondet_seen = set()

    def mark_nondet(reason):
        reason = str(reason)
        if reason not in nondet_seen:
            nondet_seen.add(reason)
            with (traces / f"{os.getpid()}.nondet").open("a", encoding="utf-8") as f:
                f.write(reason + "\n")

    def patch_luagame(mod):
        if getattr(mod, "_wc_cov_clock_wrapped", False):
            return
        orig = getattr(mod, "cpu_ms", None)
        if orig is None:
            return

        def wrapped_cpu_ms():
            mark_nondet("luagame.cpu_ms")
            return orig()

        mod.cpu_ms = wrapped_cpu_ms
        mod._wc_cov_clock_wrapped = True

    if "luagame" in sys.modules:
        patch_luagame(sys.modules["luagame"])

    class _ClockPatch:
        def find_spec(self, name, path, target=None):
            if name != "luagame":
                return None
            for finder in sys.meta_path:
                if finder is self or not hasattr(finder, "find_spec"):
                    continue
                spec = finder.find_spec(name, path, target)
                if spec is not None and spec.loader is not None:
                    orig_exec = spec.loader.exec_module

                    def exec_module(module):
                        orig_exec(module)
                        patch_luagame(module)

                    spec.loader.exec_module = exec_module
                    return spec
            return None

    sys.meta_path.insert(0, _ClockPatch())
    _audit_spawns(traces)

    addon_dir = os.path.normcase(os.path.abspath(str(REPO / "addon"))) + os.sep
    opened = Counter()
    matched = Counter()
    pending_compile = Counter()

    def audit_open(event, args):
        if event != "open":
            return
        path, mode, flags = args[0], args[1], args[2]
        if isinstance(path, int):
            return
        if mode is None:
            if ((flags or 0) & 3) == os.O_WRONLY:
                return
        else:
            mode = mode or "r"
            if "r" not in mode and not ("a" in mode and "+" in mode):
                return
        try:
            full = os.path.normcase(os.path.abspath(os.fsdecode(os.fspath(path))))
        except TypeError:
            return
        if full.startswith(addon_dir) and full.endswith(".lua"):
            opened[full[len(addon_dir):].replace("\\", "/")] += 1

    sys.addaudithook(audit_open)

    def flush_opaque():
        extra = sorted("addon/" + rel for rel, count in opened.items() if count > matched[rel])
        if extra:
            (traces / f"{os.getpid()}.opaque").write_text("\n".join(extra) + "\n", encoding="utf-8")

    atexit.register(flush_opaque)

    def emit(row):
        handle = cells_handle[0]
        if handle is None:
            handle = (traces / f"{os.getpid()}.cells").open("ab", buffering=0)
            cells_handle[0] = handle
        handle.write(row if isinstance(row, bytes) else row.encode())

    use_probes = os.environ.get("WC_COVERAGE_PROBES") != "0"

    def chunk(text, name, *, compiled=False):
        if isinstance(text, str):
            text = text.encode("utf-8", "surrogateescape")
        if not text:
            return
        if text.startswith(b"\x1bLua"):
            # Cached tagged bytecode re-executed across VMs (luagame.execute_file):
            # pair the first execution with its compile, and count subsequent cached
            # executions so execute_file's cache-validation reads are not flagged opaque.
            if not compiled and len(text) >= 20:
                slen = int.from_bytes(text[12:20], "little")
                if slen > 1 and 20 + slen <= len(text):
                    label = os.fsdecode(text[20:20 + slen - 1]).replace("\\", "/").lstrip("@")
                    label = label.removeprefix("Interface/AddOns/")
                    key = os.path.normcase(label).replace("\\", "/")
                    if pending_compile[key] > 0:
                        pending_compile[key] -= 1
                    elif key in matched:
                        matched[key] += 1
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
        rel = path.removeprefix("forced/")
        key = os.path.normcase(rel).replace("\\", "/")
        matched[key] += 1
        if compiled:
            pending_compile[key] += 1
        # Lua 5.1 dumps store one source string after the 12-byte header.
        # Children inherit it. Keep the caller's name for debug.getinfo readers.
        data = (root / "chunks" / path).read_bytes()
        source = os.fsencode(name if name is not None else text) + b"\0"
        return data[:12] + len(source).to_bytes(8, "little") + source + data[20 + int.from_bytes(data[12:20], "little"):]

    base = lua51.LuaRuntime

    class LuaRuntime(base):
        def __init__(self, *args, **kwargs):
            if use_probes and "wowsim.storyboard" in sys.modules:
                observe_storyboard(sys.modules["wowsim.storyboard"])
            self.library = library
            super().execute(
                observe,
                os.fsencode(hook),
                chunk,
                emit if use_probes else None,
                mark_nondet,
                name="@cover.lua",
            )
            if getattr(base, "_recorded", False):
                base.__init__(self, *args, **kwargs)

        def execute(self, code, *args, **kwargs):
            return super().execute(chunk(code, kwargs.get("name", "<python>")) or code, *args, **kwargs)

        def compile(self, code, **kwargs):
            return super().compile(chunk(code, kwargs.get("name", "<python>"), compiled=True) or code, **kwargs)

    lua51.LuaRuntime = LuaRuntime
    inputs.instrument_children(
        f"import os,sys; sys.path.insert(0,{str(HERE)!r}); import cover_lua,inputs; "
        f"(inputs.record(os.environ['WC_INPUTS'], start=True) if os.environ.get('WC_INPUTS') else None); "
        f"cover_lua.start(); inputs.launch()"
    )


if __name__ == "__main__":
    from wowsim.forced_yields import GUARDS, forced_source
    variants = {key: forced_source(HERE.parent / "addon" / key, key, set()) for key in GUARDS}
    Path(sys.argv[1]).write_text(json.dumps(variants), encoding="utf-8")
