"""Standalone Python launcher and shared helpers for packages, workers and atomic publication.
wc-dev owns native commands, Cargo, verification and job accounting. Its test processes
already have limits when guard.run sets up the interpreter.
"""
from contextlib import contextmanager
import os
import sys

PROCESS_GB = 4
_job = None
_limits = {}


def _say_limit(kind, value, tb):
    if kind is MemoryError or kind.__name__.endswith("MemoryError"):
        sys.stderr.write("allocation failed (process memory limit %s GB, system commit may also be exhausted): %s\n"
                         % (_limits.get("process_gb", PROCESS_GB), value))
    _excepthook(kind, value, tb)


_excepthook = sys.excepthook


def _jobs():
    """Windows limits used by the standalone launcher."""
    import ctypes
    from ctypes import wintypes

    class BASIC(ctypes.Structure):
        _fields_ = [("PerProcessUserTimeLimit", ctypes.c_int64), ("PerJobUserTimeLimit", ctypes.c_int64),
                    ("LimitFlags", wintypes.DWORD), ("MinimumWorkingSetSize", ctypes.c_size_t),
                    ("MaximumWorkingSetSize", ctypes.c_size_t), ("ActiveProcessLimit", wintypes.DWORD),
                    ("Affinity", ctypes.c_size_t), ("PriorityClass", wintypes.DWORD), ("SchedulingClass", wintypes.DWORD)]

    class IO(ctypes.Structure):
        _fields_ = [(name, ctypes.c_uint64) for name in ("r", "w", "o", "rb", "wb", "ob")]

    class EXTENDED(ctypes.Structure):
        _fields_ = [("BasicLimitInformation", BASIC), ("IoInfo", IO), ("ProcessMemoryLimit", ctypes.c_size_t),
                    ("JobMemoryLimit", ctypes.c_size_t), ("PeakProcessMemoryUsed", ctypes.c_size_t),
                    ("PeakJobMemoryUsed", ctypes.c_size_t)]

    k32 = ctypes.WinDLL("kernel32", use_last_error=True)
    k32.CreateJobObjectW.restype = wintypes.HANDLE
    k32.GetCurrentProcess.restype = wintypes.HANDLE
    k32.SetInformationJobObject.argtypes = [wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD]
    k32.QueryInformationJobObject.argtypes = [wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD, ctypes.c_void_p]
    k32.AssignProcessToJobObject.argtypes = [wintypes.HANDLE, wintypes.HANDLE]
    return k32, EXTENDED


def _windows(process_gb):
    import ctypes
    k32, EXTENDED = _jobs()
    BELOW_NORMAL = 0x4000
    PROCESS_MEMORY, JOB_MEMORY, PRIORITY_CLASS, KILL_ON_CLOSE = 0x100, 0x200, 0x20, 0x2000
    global _job
    first = _job is None
    if first:
        _job = k32.CreateJobObjectW(None, None)
        if not _job:
            raise OSError("tools/guard.py: no job object: %d" % ctypes.get_last_error())
    info = EXTENDED()
    info.BasicLimitInformation.LimitFlags = PROCESS_MEMORY | PRIORITY_CLASS | KILL_ON_CLOSE | JOB_MEMORY
    info.BasicLimitInformation.PriorityClass = BELOW_NORMAL
    info.ProcessMemoryLimit = int(process_gb * 2 ** 30)
    info.JobMemoryLimit = 8 * 2 ** 30
    if not k32.SetInformationJobObject(_job, 9, ctypes.byref(info), ctypes.sizeof(info)):  # JobObjectExtendedLimitInformation
        raise OSError("tools/guard.py: the job's limits refused: %d" % ctypes.get_last_error())
    if first and not k32.AssignProcessToJobObject(_job, k32.GetCurrentProcess()):
        raise OSError("tools/guard.py: this process not put in its job: %d" % ctypes.get_last_error())


def _posix(process_gb):
    import resource
    limit = int(process_gb * 2 ** 30)
    soft, hard = resource.getrlimit(resource.RLIMIT_AS)
    if hard != resource.RLIM_INFINITY:
        limit = min(limit, hard)
    resource.setrlimit(resource.RLIMIT_AS, (limit, hard))
    if "niced" not in _limits:
        os.nice(10)


def used_mb():
    """This process's memory in use now (committed: what the job's limit counts), in MB."""
    if os.name == "nt":
        import ctypes
        from ctypes import wintypes

        class COUNTERS(ctypes.Structure):
            _fields_ = [("cb", wintypes.DWORD), ("PageFaultCount", wintypes.DWORD)] + [
                (name, ctypes.c_size_t) for name in ("PeakWorkingSetSize", "WorkingSetSize", "QuotaPeakPagedPoolUsage",
                                                     "QuotaPagedPoolUsage", "QuotaPeakNonPagedPoolUsage",
                                                     "QuotaNonPagedPoolUsage", "PagefileUsage", "PeakPagefileUsage")]
        k32 = ctypes.WinDLL("kernel32")
        k32.GetCurrentProcess.restype = wintypes.HANDLE
        psapi = ctypes.WinDLL("psapi")
        psapi.GetProcessMemoryInfo.argtypes = [wintypes.HANDLE, ctypes.POINTER(COUNTERS), wintypes.DWORD]
        c = COUNTERS()
        c.cb = ctypes.sizeof(c)
        psapi.GetProcessMemoryInfo(k32.GetCurrentProcess(), ctypes.byref(c), c.cb)
        return c.PagefileUsage / 2 ** 20
    with open("/proc/self/statm") as f:
        return int(f.read().split()[1]) * os.sysconf("SC_PAGE_SIZE") / 2 ** 20


def contain(process_gb=PROCESS_GB):
    """Apply inherited memory limits and below-normal priority before launching Python."""
    if os.name == "nt":
        _windows(process_gb)
    else:
        _posix(process_gb)
    _limits.update(process_gb=process_gb, niced=True)
    sys.excepthook = _say_limit


@contextmanager
def locked(path):
    """Serialize publishers of a shared file, including separate verifier processes."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(os.fspath(path) + ".lock", "a+b") as handle:
        if os.name == "nt":
            import errno
            import msvcrt
            while True:
                try:
                    msvcrt.locking(handle.fileno(), msvcrt.LK_LOCK, 1)
                    break
                except OSError as error:
                    # The CRT reports EDEADLK when LK_LOCK exhausts its retries.
                    if error.errno not in (errno.EACCES, errno.EDEADLK):
                        raise
        else:
            import fcntl
            fcntl.flock(handle, fcntl.LOCK_EX)
        yield


@contextmanager
def produce(path):
    """Yield a private stream only to the first producer of an immutable cache entry."""
    import tempfile
    if os.path.exists(path):
        yield None
        return
    with locked(path):
        if os.path.exists(path):
            yield None
            return
        stage = tempfile.NamedTemporaryFile(dir=os.path.dirname(path), delete=False)
        try:
            with stage:
                yield stage
            os.replace(stage.name, path)
        finally:
            if os.path.exists(stage.name):
                os.unlink(stage.name)


def wc_dev(*args, **kw):
    """Run wc-dev from this checkout root, falling back to the main checkout's binary in linked worktrees."""
    from pathlib import Path
    import subprocess
    root = Path(__file__).resolve().parents[1]
    name = "wc-dev.exe" if os.name == "nt" else "wc-dev"
    dev = root / "crates/wc-dev/target/bin" / name
    if not dev.is_file():
        dotgit = root / ".git"
        if dotgit.is_file():
            line = dotgit.read_text(encoding="utf-8", errors="ignore").strip()
            if line.startswith("gitdir:"):
                gdir = (root / line.split(":", 1)[1].strip()).resolve()
                # <main>/.git/worktrees/<name> -> <main>
                if gdir.parent.name == "worktrees" and gdir.parent.parent.name == ".git":
                    main_dev = gdir.parent.parent.parent / "crates/wc-dev/target/bin" / name
                    if main_dev.is_file():
                        dev = main_dev
    return subprocess.run([dev, *args], cwd=root, check=True, **kw)


def build_release(crate, *args):
    """Build a standalone tool under this checkout's wc-dev limits."""
    wc_dev("cargo", "build", "--quiet", "--locked", "--release", "--manifest-path", crate / "Cargo.toml", *args)


def workers(default=4):
    """Parallel worker count for a test, capped for the player's PC and overridden by WC_TEST_WORKERS."""
    return max(1, min(int(os.environ.get("WC_TEST_WORKERS", str(default))), os.cpu_count() or 2))


def data_home():
    """The companion's update-safe data home: WOW_COMPANION_DATA, else the path in
    %LOCALAPPDATA%\\wow-companion\\data-home.txt, else %LOCALAPPDATA%\\wow-companion."""
    override = os.environ.get("WOW_COMPANION_DATA", "").strip()
    if override:
        if not os.path.isabs(override):
            raise ValueError(f"WOW_COMPANION_DATA must be an absolute path: {override!r}")
        return override
    default = os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion")
    pointer = os.path.join(default, "data-home.txt")
    try:
        text = open(pointer, encoding="utf-8-sig").read().strip()
    except FileNotFoundError:
        return default
    if not text:
        return default
    if "\n" in text or "\r" in text or not os.path.isabs(text):
        raise ValueError(f"{pointer}: data home must be a single absolute path")
    return text


def packages():
    return os.path.join(data_home(), "python", "%d.%d" % sys.version_info[:2])


def child():
    """Command prefix for a tool interpreter started by an already contained parent."""
    here = os.path.dirname(os.path.abspath(__file__))
    flags = ["-I"] if sys.flags.isolated else []
    return [sys.executable, *flags, "-c", "import sys; sys.path.insert(0, %r); import guard; guard.run()" % here]


def _companion_exe():
    """Locate wow-companion.exe for authoritative permission checks (fails closed if absent)."""
    exe = os.environ.get("WOW_COMPANION_EXE") or os.environ.get("WOW_COMPANION_SOURCE_EXE")
    if exe and os.path.isfile(exe):
        return exe
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    # the player's companion (`wc-dev companion`): conversations run from the checkout that holds it
    folder = os.path.join(root, "target", "companion") if os.path.exists(os.path.join(root, ".git")) else root
    candidate = os.path.join(folder, "wow-companion.exe")
    return candidate if os.path.isfile(candidate) else None


def _has_dev_permission():
    """Ask the authoritative Rust settings reader (wow-companion dev-permission).
    Fails closed when invoked under WOW_COMPANION_TOOL (one-way Rust -> Python boundary)
    or when wow-companion.exe is unavailable or rejects settings.toml."""
    if os.environ.get("WOW_COMPANION_TOOL"):
        return False
    exe = _companion_exe()
    if not exe:
        return False
    import subprocess
    try:
        return subprocess.run([exe, "dev-permission"], capture_output=True, text=True).returncode == 0
    except OSError:
        return False


def _enforce_player_guardrail(args):
    """Launcher guardrail for player conversations (WOW_COMPANION_SLOT set without active
    dev_load): allow scripts under tools/ directly, and consult Rust's authoritative
    dev-permission check before allowing -c, -m, or paths outside tools/.
    This is a guardrail, not a hard security boundary: while agent clients retain shell
    execution for operations lacking MCP tools, a hard boundary requires host-level
    execution limits."""
    slot = os.environ.get("WOW_COMPANION_SLOT")
    if slot is None:
        return
    label = slot or "main"
    if args and not args[0].startswith("-"):
        tools_dir = os.path.normcase(os.path.realpath(os.path.dirname(os.path.abspath(__file__))))
        target = os.path.normcase(os.path.realpath(args[0]))
        try:
            inside = os.path.commonpath([tools_dir, target]) == tools_dir
        except ValueError:
            inside = False
        if inside and target != tools_dir and os.path.isfile(target):
            return
    if _has_dev_permission():
        return
    if not args:
        sys.exit(f"tools/guard.py: no script given for player conversation {label!r}")
    first = args[0]
    if first.startswith("-"):
        sys.exit(
            f"tools/guard.py: refused {first!r} for player conversation {label!r}; "
            "inline code and module execution are disabled for player conversations (use the companion's MCP tools)."
        )
    sys.exit(
        f"tools/guard.py: refused {first!r} for player conversation {label!r}; "
        "only shipped scripts under tools/ may run (use the companion's MCP tools)."
    )


def run():
    import runpy
    # Parallelism belongs to the gate and its workers. OpenBLAS pools in NumPy and SciPy
    # alone committed 1,500 MB per worker on the player's PC, versus 24 MB single-threaded.
    os.environ["OPENBLAS_NUM_THREADS"] = "1"
    sys.excepthook = _say_limit
    # The companion decodes redirected tool output as UTF-8 on every Windows locale.
    for stream in (sys.stdout, sys.stderr):
        if stream and not stream.isatty():
            stream.reconfigure(encoding="utf-8")
    sys.path.append(packages())
    args = sys.argv[1:]
    _enforce_player_guardrail(args)
    if args[:1] == ["-m"]:
        sys.argv = args[1:]
        runpy.run_module(sys.argv[0], run_name="__main__", alter_sys=True)
    else:
        sys.argv = [os.path.abspath(args[0]), *args[1:]]
        if not sys.flags.isolated:
            sys.path.insert(0, os.path.dirname(sys.argv[0]))
        runpy.run_path(sys.argv[0], run_name="__main__")


if __name__ == "__main__":
    contain()
    import subprocess
    if not sys.argv[1:]:
        sys.exit("usage: python -I tools/guard.py <script.py> [args]")
    _enforce_player_guardrail(sys.argv[1:])
    sys.exit(subprocess.call(child() + sys.argv[1:]))
