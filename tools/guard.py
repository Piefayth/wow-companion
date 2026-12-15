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
        sys.stderr.write("memory limit: this process reached its %s GB (tools/guard.py) and stopped alone: %s\n"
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
                    if error.errno != errno.EACCES:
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


def workers(default=4):
    """Parallel worker count for a test, capped for the player's PC and overridden by WC_TEST_WORKERS."""
    return max(1, min(int(os.environ.get("WC_TEST_WORKERS", str(default))), os.cpu_count() or 2))


def packages():
    return os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion", "python", "%d.%d" % sys.version_info[:2])


def child():
    """Command prefix for a tool interpreter started by an already contained parent."""
    here = os.path.dirname(os.path.abspath(__file__))
    flags = ["-I"] if sys.flags.isolated else []
    return [sys.executable, *flags, "-c", "import sys; sys.path.insert(0, %r); import guard; guard.run()" % here]


def run():
    import runpy
    sys.excepthook = _say_limit
    # The companion decodes redirected tool output as UTF-8 on every Windows locale.
    for stream in (sys.stdout, sys.stderr):
        if stream and not stream.isatty():
            stream.reconfigure(encoding="utf-8")
    sys.path.append(packages())
    if os.environ.get("WC_INPUTS"):
        import inputs
        inputs.distributions()
    args = sys.argv[1:]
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
    sys.exit(subprocess.call(child() + sys.argv[1:]))
elif os.environ.get("WC_INPUTS"):
    import inputs
    inputs.record(os.environ["WC_INPUTS"])
