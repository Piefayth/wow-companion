"""Every Python process of ours runs contained: a hard memory limit and below-normal priority, so a
leak or a busy loop stops that process alone, never the player's game or the machine (the player's
rule, 2026-12-05: agents may work while they play, but never crash an application; a test's leak
grew one Python to 16 GB and Windows killed the desktop's compositor, the browser and Battle.net).

Launch a tool with `python -I tools/guard.py <script.py|program.exe> [args]`.
Windows executables run directly in the same job.
The launcher joins the job before it creates the tool's interpreter. Its children inherit the
limits before Python starts. The worker sets up the package path before executing the tool.
Call contain(total_gb=8) for a tighter shared budget (builds and the test suite).

On Windows the process joins a Job Object of its own (a process already in one, verify's, nests
inside it): the job's per-process limit makes an allocation past it fail (Python's MemoryError,
lupa's LuaMemoryError), said by the excepthook below as the memory limit it is; its priority class
is BELOW_NORMAL for this process and every one it starts. Elsewhere RLIMIT_AS and nice do the same.
"""
from contextlib import contextmanager
import os
import sys

PROCESS_GB = 4  # one process's most: four times the largest a check of ours needs (book_replay, about 1 GB)
_job = None
_limits = {}


def _say_limit(kind, value, tb):
    if kind is MemoryError or kind.__name__.endswith("MemoryError"):
        sys.stderr.write("memory limit: this process reached its %s GB (tools/guard.py) and stopped alone: %s\n"
                         % (_limits.get("process_gb", PROCESS_GB), value))
    _excepthook(kind, value, tb)


_excepthook = sys.excepthook


def _jobs():
    """kernel32, ntdll and a job's structures (JOBOBJECT_EXTENDED_LIMIT_INFORMATION, its basic accounting)."""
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

    class ACCOUNTING(ctypes.Structure):
        _fields_ = [("TotalUserTime", ctypes.c_int64), ("TotalKernelTime", ctypes.c_int64),
                    ("ThisPeriodTotalUserTime", ctypes.c_int64), ("ThisPeriodTotalKernelTime", ctypes.c_int64),
                    ("TotalPageFaultCount", wintypes.DWORD), ("TotalProcesses", wintypes.DWORD),
                    ("ActiveProcesses", wintypes.DWORD), ("TotalTerminatedProcesses", wintypes.DWORD)]

    k32 = ctypes.WinDLL("kernel32", use_last_error=True)
    k32.CreateJobObjectW.restype = wintypes.HANDLE
    k32.GetCurrentProcess.restype = wintypes.HANDLE
    k32.OpenProcess.restype = wintypes.HANDLE
    k32.SetInformationJobObject.argtypes = [wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD]
    k32.QueryInformationJobObject.argtypes = [wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD, ctypes.c_void_p]
    k32.AssignProcessToJobObject.argtypes = [wintypes.HANDLE, wintypes.HANDLE]
    k32.TerminateJobObject.argtypes = [wintypes.HANDLE, ctypes.c_uint]
    k32.SetPriorityClass.argtypes = [wintypes.HANDLE, wintypes.DWORD]
    k32.CloseHandle.argtypes = [wintypes.HANDLE]
    ntdll = ctypes.WinDLL("ntdll")
    ntdll.NtResumeProcess.argtypes = [wintypes.HANDLE]
    return k32, ntdll, EXTENDED, ACCOUNTING


def _windows(process_gb, total_gb):
    import ctypes
    k32, _, EXTENDED, _ = _jobs()
    BELOW_NORMAL = 0x4000
    PROCESS_MEMORY, JOB_MEMORY, PRIORITY_CLASS = 0x100, 0x200, 0x20
    global _job
    first = _job is None
    if first:
        _job = k32.CreateJobObjectW(None, None)
        if not _job:
            raise OSError("tools/guard.py: no job object: %d" % ctypes.get_last_error())
    info = EXTENDED()
    info.BasicLimitInformation.LimitFlags = PROCESS_MEMORY | PRIORITY_CLASS | (JOB_MEMORY if total_gb else 0)
    info.BasicLimitInformation.PriorityClass = BELOW_NORMAL
    info.ProcessMemoryLimit = int(process_gb * 2 ** 30)
    if total_gb:
        info.JobMemoryLimit = int(total_gb * 2 ** 30)
    if not k32.SetInformationJobObject(_job, 9, ctypes.byref(info), ctypes.sizeof(info)):  # JobObjectExtendedLimitInformation
        raise OSError("tools/guard.py: the job's limits refused: %d" % ctypes.get_last_error())
    if first and not k32.AssignProcessToJobObject(_job, k32.GetCurrentProcess()):
        raise OSError("tools/guard.py: this process not put in its job: %d" % ctypes.get_last_error())
    k32.SetPriorityClass(k32.GetCurrentProcess(), BELOW_NORMAL)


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


def measured(argv, cwd=None, env=None, timeout=None):
    """argv run to its end, and what it cost: (exit code, None when it ran past timeout seconds and was
    stopped; its output, stdout and stderr; wall seconds; CPU seconds of it and of every process it
    started; the most memory its largest process held, MB; how many processes it ran, itself included;
    None for any of the last three where it cannot be read).
    On Windows it runs in a job of its own (nested in this process's), started suspended and put in
    the job before its first instruction, so nothing it starts escapes the count; elsewhere the CPU is
    its own and its waited children's."""
    import subprocess
    import time
    start = time.perf_counter()
    if os.name != "nt":
        import resource
        before = resource.getrusage(resource.RUSAGE_CHILDREN)
        p = subprocess.Popen(argv, cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        code, out = _finish(p, timeout, p.kill)
        after = resource.getrusage(resource.RUSAGE_CHILDREN)
        cpu = (after.ru_utime + after.ru_stime) - (before.ru_utime + before.ru_stime)
        return code, out, time.perf_counter() - start, cpu, None, None
    import ctypes
    k32, ntdll, EXTENDED, ACCOUNTING = _jobs()
    job = k32.CreateJobObjectW(None, None)
    CREATE_SUSPENDED, ALL_ACCESS = 0x4, 0x1F0FFF
    p = subprocess.Popen(argv, cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, creationflags=CREATE_SUSPENDED)
    handle = k32.OpenProcess(ALL_ACCESS, False, p.pid)
    joined = bool(job and handle and k32.AssignProcessToJobObject(job, handle))
    ntdll.NtResumeProcess(handle)
    k32.CloseHandle(handle)
    # past its time, everything it started stops with it
    code, out = _finish(p, timeout, (lambda: k32.TerminateJobObject(job, 1)) if joined else p.kill)
    wall = time.perf_counter() - start
    cpu = peak = processes = None
    if joined:
        acc, ext = ACCOUNTING(), EXTENDED()
        if k32.QueryInformationJobObject(job, 1, ctypes.byref(acc), ctypes.sizeof(acc), None):  # its basic accounting
            cpu = (acc.TotalUserTime + acc.TotalKernelTime) / 1e7
            processes = acc.TotalProcesses
        if k32.QueryInformationJobObject(job, 9, ctypes.byref(ext), ctypes.sizeof(ext), None):  # its extended limits
            peak = ext.PeakProcessMemoryUsed / 2 ** 20
    if job:
        k32.CloseHandle(job)
    return code, out, wall, cpu, peak, processes


def _finish(p, timeout, stop):
    import subprocess
    try:
        out, _ = p.communicate(timeout=timeout)
        code = p.returncode
    except subprocess.TimeoutExpired:
        stop()
        out, _ = p.communicate()
        code = None
    return code, out.decode("utf-8", "replace")


def contain(process_gb=PROCESS_GB, total_gb=None):
    """This process (and every one it starts) at most process_gb, all of them together at most
    total_gb when given, below-normal priority. Called again, the limits are changed."""
    if os.name == "nt":
        _windows(process_gb, total_gb)
    else:
        _posix(process_gb)
    _limits.update(process_gb=process_gb, total_gb=total_gb, niced=True)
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
        sys.exit("usage: python -I tools/guard.py <script.py|program.exe> [args]")
    prefix = [] if sys.argv[1].lower().endswith(".exe") else child()
    sys.exit(subprocess.call(prefix + sys.argv[1:]))
elif os.environ.get("WC_INPUTS"):
    import inputs
    inputs.record(os.environ["WC_INPUTS"])
