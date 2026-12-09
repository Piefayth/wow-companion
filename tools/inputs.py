"""What a check reads, recorded while it runs, so tools/test_all.py runs again only the checks whose
inputs changed: never a list written by hand, which would be a guess that goes stale.

With WC_INPUTS naming a folder, every Python process of a check records into it, one file a process,
from its first line: test_all.py starts the check through LAUNCH, and a recording process starts each
Python it starts (subprocess with a list of arguments, multiprocessing's workers) through LAUNCH too.
A process that imports guard without it (another way of starting) records from then, which counts as
unrecorded. Recorded, each with the moment (perf_counter_ns, one clock for every process on this
machine) it happened:

    F  a file read: any open for reading (io.open, os.open, a module's source or its .pyc, sqlite),
       with its size and mtime then, and Lua's (lupa: loadfile, dofile, io.open, io.lines, require)
    W  a file or folder written, made, renamed onto or removed: a read after it of that path or under
       it is the check's own output, not an input
    S  a path's stat (os.stat, os.lstat, os.path.isdir, so exists, isfile, getmtime...): missing, a
       folder, or a file's size and mtime, as it was then
    D  a folder listed (os.listdir, os.scandir, so glob and os.walk): its names and which are folders, then
    I  an import's lookup of a name in a folder (folder|name): the entries that name could be, then (so a new file
       elsewhere in tools/ changes nothing, one that would shadow an import does)
    E  an environment variable read (os.environ, os.getenv, Lua's os.getenv), its value's hash;
       E* the whole environment iterated
    X  an environment variable set or removed: a read after it of that variable, in that process or one
       it started later, is the check's own, not an input
    R  a registry value read (winreg), its value's hash
    V  what cannot be recorded: a Lua popen or execute, the network
    P  the process itself, recorded from its start or late, so the reader can count them against the
       job's (an unrecorded process, cargo, git, powershell, makes the check unknowable)

fingerprints() reads a check's records back after it ends into {input: fingerprint}, or the reason
none can be kept; changed() says which input no longer matches. Not recorded: what native code
reads by itself (ctypes calls, a C library opening a file), and what a check draws rather than
reads (a random seed, the time of day, the order of a hash): a cached pass is one draw of those,
and `test_all.py --all` draws again.
"""
import os
import sys
import threading

ENV = "WC_INPUTS"
_fd = None
_seen = set()
_clock = None
_handles = {}  # winreg handle -> (root, path)


class _Busy(threading.local):
    on = False  # this thread is in the recorder: what the recorder itself reads is not the check's


_busy = _Busy()


def _put(*fields):
    line = "\t".join(str(f).replace("\t", " ").replace("\n", " ") for f in fields) + "\n"
    os.write(_fd, line.encode("utf-8", "surrogateescape"))


def _norm(path):
    try:
        path = os.fsdecode(os.fspath(path))
    except TypeError:
        return None
    if not path:
        return None
    return os.path.normcase(os.path.abspath(path))


_stat = os.stat
_lstat = os.lstat
_isdir = os.path.isdir


def _now_stat(path):
    """(size, mtime_ns) of a file, "dir", or "missing", without being recorded"""
    try:
        st = _stat(path)
    except (OSError, ValueError):
        return "missing"
    import stat as _st
    if _st.S_ISDIR(st.st_mode):
        return "dir"
    return "%d %d" % (st.st_size, st.st_mtime_ns)


def _source(path):
    """a module's .pyc read stands for its source"""
    head, name = os.path.split(path)
    if name.endswith(".pyc") and os.path.basename(head) == "__pycache__":
        return os.path.join(os.path.dirname(head), name.split(".")[0] + ".py")
    return path


def _note(kind, path, extra=None):
    path = _norm(path)
    if path is None or (kind, path) in _seen:
        return
    _seen.add((kind, path))
    if kind == "F":
        path = _source(path)
        extra = _now_stat(path)
    elif kind == "S":
        extra = _now_stat(path)
    elif kind == "D":
        extra = _listing(path)
    _put(kind, _clock(), path, extra if extra is not None else "")


def _hook(event, args):
    if _busy.on:
        return
    handler = _EVENTS.get(event)
    if handler is None:
        return
    _busy.on = True
    try:
        handler(args)
    except Exception:  # a recorder never breaks the check; a lost record only makes it rerun
        _put("V", _clock(), "recorder failed on %s" % event)
    finally:
        _busy.on = False


def _open(args):
    path, mode, flags = args[0], args[1], args[2]
    if isinstance(path, int):
        return
    if mode is None:  # os.open: its flags say
        flags = flags or 0
        acc = flags & 3
        if flags & (os.O_CREAT | os.O_TRUNC):
            _note("W", path)
        elif acc != os.O_WRONLY:
            _note("F", path)
        return
    mode = mode or "r"
    if "r" in mode or ("a" in mode and "+" in mode):
        _note("F", path)
    if "w" in mode or "x" in mode or "a" in mode or "+" in mode:
        _note("W", path)


def _listed(args):
    if sys._getframe(2).f_code.co_filename == "<frozen importlib._bootstrap_external>":
        return  # the import system's own listing: its lookups are recorded by name (I)
    _note("D", args[0] if args and args[0] is not None else ".")


def _named(folder, name):
    """the entries of folder an import of name could be (name itself, a package, or name.<suffix>)"""
    try:
        names = sorted((e.name, e.is_dir()) for e in os.scandir(folder) if e.name == name or e.name.startswith(name + "."))
    except OSError:
        return "missing"
    import hashlib
    return hashlib.sha1(repr(names).encode("utf-8", "surrogateescape")).hexdigest()


def _finder():
    """every import's lookup in a folder recorded by the name it looked for"""
    from importlib.machinery import FileFinder
    find = FileFinder.find_spec

    def find_spec(self, fullname, target=None):
        if not _busy.on:
            _busy.on = True
            try:
                folder, name = _norm(self.path or "."), fullname.rpartition(".")[2]
                if ("I", folder, name) not in _seen:
                    _seen.add(("I", folder, name))
                    _put("I", _clock(), folder + "|" + name, _named(folder, name))
            finally:
                _busy.on = False
        return find(self, fullname, target)
    FileFinder.find_spec = find_spec


def _made(args):
    _note("W", args[0])


def _moved(args):
    _note("W", args[0])
    _note("W", args[1])


def _reg_open(args):
    key, sub = args[0], args[1]
    root, path = _handles.get(key, (key, ""))
    _handles["next"] = (root, "\\".join(p for p in (path, sub or "") if p))


def _reg_opened(args):
    if "next" in _handles:
        _handles[int(args[0])] = _handles.pop("next")


def _reg_query(args):
    key, sub, name = args[0], args[1], args[2]
    root, path = _handles.get(key, (key, ""))
    path = "\\".join(p for p in (path, sub or "") if p)
    _put("R", _clock(), "%s|%s|%s" % (root, path, name or ""), registry(root, path, name))


def _volatile(why):
    return lambda args: _put("V", _clock(), why)


_EVENTS = {
    "open": _open,
    "sqlite3.connect": lambda args: _note("F", args[0]),
    "os.listdir": _listed,
    "os.scandir": _listed,
    "os.mkdir": _made,
    "os.remove": _made,
    "os.rmdir": _made,
    "os.rename": _moved,
    "os.replace": _moved,
    "shutil.rmtree": _made,
    "winreg.OpenKey": _reg_open,
    "winreg.OpenKey/result": _reg_opened,
    "winreg.QueryValue": _reg_query,
    "winreg.EnumKey": _volatile("enumerates the registry"),
    "winreg.EnumValue": _volatile("enumerates the registry"),
    "socket.connect": _volatile("the network"),
    "socket.getaddrinfo": _volatile("the network"),
}


def registry(root, path, name):
    """a registry value's fingerprint: its value's hash, or missing"""
    import hashlib
    import winreg
    try:
        with winreg.OpenKey(int(root), path) as key:
            value = winreg.QueryValueEx(key, name)
    except OSError:
        return "missing"
    return hashlib.sha1(repr(value).encode()).hexdigest()


def _env_items(items):
    """an environment's (name, value) pairs as one string, names as Windows compares them"""
    out = []
    for k, v in items:
        k, v = (os.fsdecode(x) if isinstance(x, bytes) else x for x in (k, v))
        out.append((k.upper() if os.name == "nt" else k, v))
    return repr(sorted(out))


def env_value(value):
    import hashlib
    return "missing" if value is None else hashlib.sha1(value.encode("utf-8", "surrogateescape")).hexdigest()


class _Probe:
    """os.stat, os.lstat, os.path.isdir recorded (an object, not a function: pathlib keeps os.stat as a class
    attribute, where a function would be bound as a method)"""

    def __init__(self, real):
        self.real = real

    def __call__(self, path, *args, **kw):
        if not isinstance(path, int) and not kw.get("dir_fd") and not _busy.on:
            _busy.on = True
            try:
                _note("S", path)
            finally:
                _busy.on = False
        return self.real(path, *args, **kw)


def _environ():
    cls = type(os.environ)
    get, contains, it, put, drop = cls.__getitem__, cls.__contains__, cls.__iter__, cls.__setitem__, cls.__delitem__

    def getitem(self, key):
        try:
            value = get(self, key)
        except KeyError:
            if self is os.environ:
                _env(key, None)
            raise
        if self is os.environ:
            _env(key, value)
        return value

    def has(self, key):
        found = contains(self, key)
        if self is os.environ:
            _env(key, get(self, key) if found else None)
        return found

    def iterate(self):
        if self is os.environ and ("E*", "") not in _seen:
            _seen.add(("E*", ""))
            _put("E*", _clock(), "", env_value(_env_items(self._data.items())))
        return it(self)

    def setitem(self, key, value):
        if self is os.environ:
            _put("X", _clock(), _env_key(key), "")
        put(self, key, value)

    def delitem(self, key):
        if self is os.environ:
            _put("X", _clock(), _env_key(key), "")
        drop(self, key)

    cls.__getitem__, cls.__contains__, cls.__iter__, cls.__setitem__, cls.__delitem__ = getitem, has, iterate, setitem, delitem


def _env_key(key):
    return str(key).upper() if os.name == "nt" else str(key)


def _env(key, value):
    key = _env_key(key)
    if key != ENV and ("E", key) not in _seen:  # (the record's own folder is no input)
        _seen.add(("E", key))
        _put("E", _clock(), key, env_value(value))


# Lua's own ways to the world, each told to Python first (a chunk run in every LuaRuntime made)
LUA = r"""
local read, write, find, env, volatile = ...
local function name(p) return type(p) == "string" and p or nil end
local lf, df = loadfile, dofile
loadfile = function(p, ...) if name(p) then read(p) end return lf(p, ...) end
dofile = function(p, ...) if name(p) then read(p) end return df(p, ...) end
if io then
  local o, l, po = io.open, io.lines, io.popen
  io.open = function(p, m, ...)
    m = m or "r"
    if name(p) then
      if m:find("r") or (m:find("a") and m:find("+")) then read(p) end
      if m:find("[wax+]") then write(p) end
    end
    return o(p, m, ...)
  end
  io.lines = function(p, ...) if name(p) then read(p) end return l(p, ...) end
  if po then io.popen = function(...) volatile("a Lua popen") return po(...) end end
end
if os then
  local g, ex, rm, rn = os.getenv, os.execute, os.remove, os.rename
  os.getenv = function(k) env(k, g(k)) return g(k) end
  if ex then os.execute = function(...) volatile("a Lua os.execute") return ex(...) end end
  if rm then os.remove = function(p, ...) if name(p) then write(p) end return rm(p, ...) end end
  if rn then os.rename = function(a, b, ...) if name(a) then write(a) end if name(b) then write(b) end return rn(a, b, ...) end end
end
if package and package.loaders then
  -- require's searchers open what they find in C: each candidate is told first, the first found read
  for i = 2, #package.loaders do
    local loader, field = package.loaders[i], i == 2 and "path" or "cpath"
    package.loaders[i] = function(mod, ...)
      local file = tostring(mod):gsub("%.", "/")
      for t in tostring(package[field]):gmatch("[^;]+") do
        if find((t:gsub("%?", file))) then break end
      end
      return loader(mod, ...)
    end
  end
end
"""


def _found(path):
    """a file require looks for: its stat, and its content when there"""
    _note("S", path)
    if _now_stat(_norm(path)) in ("missing", "dir"):
        return False
    _note("F", path)
    return True


def _lua_runtime(module):
    base = module.LuaRuntime
    if getattr(base, "_recorded", False):
        return

    def lua_str(p):
        return os.fsdecode(p) if isinstance(p, (bytes, bytearray)) else str(p)

    def guarded(f):
        def call(*args):
            if _busy.on:
                return None
            _busy.on = True
            try:
                return f(*args)
            finally:
                _busy.on = False
        return call

    hooks = (guarded(lambda p: _note("F", lua_str(p))), guarded(lambda p: _note("W", lua_str(p))),
             guarded(lambda p: _found(lua_str(p))),
             guarded(lambda k, v: _env(lua_str(k), None if v is None else lua_str(v))),
             guarded(lambda why: _put("V", _clock(), lua_str(why))))

    class LuaRuntime(base):
        _recorded = True

        def __init__(self, *args, **kw):  # lupa's own set-up is its __cinit__, given the same arguments
            self.execute(LUA, *hooks)

    LuaRuntime.__name__ = LuaRuntime.__qualname__ = base.__name__
    module.LuaRuntime = LuaRuntime


def python_child(args):
    """A Python's command line (a list) run through LAUNCH, so it records from its first line: the
    interpreter's own flags kept, then LAUNCH, then what it runs (a script, -c code or -m module) and its
    arguments. One that runs nothing (no script) is left as it is."""
    i = 1
    while i < len(args):
        a = args[i]
        if a in ("-c", "-m"):
            break
        if a in ("-X", "-W"):
            i += 2
        elif a.startswith("-") and a != "-":
            i += 1
        else:
            break
    if i >= len(args):
        return args
    return args[:i] + ["-c", LAUNCH] + args[i:]


def _this_python(program):
    try:
        return os.path.normcase(os.path.abspath(os.fspath(program))) == os.path.normcase(os.path.abspath(sys.executable))
    except TypeError:
        return False


def _subprocess(module):
    """every Python started through subprocess with a list of arguments started through LAUNCH"""
    start = module.Popen.__init__

    def __init__(self, args, *more, **kw):
        if isinstance(args, (list, tuple)) and args and not more and not kw.get("shell") and kw.get("executable") is None \
                and _this_python(args[0]):
            args = python_child([os.fspath(a) for a in args])
        start(self, args, *more, **kw)
    module.Popen.__init__ = __init__


def _spawn(module):
    """multiprocessing's workers started through LAUNCH"""
    line = module.get_command_line

    def get_command_line(**kw):
        cmd = line(**kw)
        return python_child(list(cmd)) if cmd and _this_python(cmd[0]) else cmd
    module.get_command_line = get_command_line


def _patch(name, module):
    if name.startswith("lupa.lua"):
        _lua_runtime(module)
    elif name == "subprocess":
        _subprocess(module)
    elif name == "multiprocessing.spawn":
        _spawn(module)


class _Patching:
    """the modules whose ways to the world are recorded (lupa's runtimes, subprocess, multiprocessing's
    spawn) patched as each loads"""

    def find_spec(self, name, path, target=None):
        if not (name.startswith("lupa.lua") or name in ("subprocess", "multiprocessing.spawn")):
            return None
        for finder in sys.meta_path:
            if finder is self or not hasattr(finder, "find_spec"):
                continue
            spec = finder.find_spec(name, path, target)
            if spec is not None:
                run = spec.loader.exec_module

                def exec_module(module):
                    run(module)
                    _patch(name, module)
                spec.loader.exec_module = exec_module
                return spec
        return None


def record(folder, start=False):
    """Record this process's reads into folder (one file, named by its pid) from here on; start: from its
    first line (LAUNCH), else from now, which counts as a process unrecorded (what it did before is unknown)."""
    global _fd, _clock
    if _fd is not None:
        return
    import time
    _clock = time.perf_counter_ns
    _fd = os.open(os.path.join(folder, "%d.txt" % os.getpid()), os.O_WRONLY | os.O_CREAT | os.O_APPEND | getattr(os, "O_BINARY", 0))
    _put("P", _clock(), "%d %d" % (os.getpid(), os.getppid()), "start" if start else "late")
    _seen.add(("F", _norm(os.path.join(folder, "%d.txt" % os.getpid()))))
    for module in list(sys.modules.values()):  # what this process loaded before
        f = getattr(module, "__file__", None)
        if f:
            _note("F", f)
    os.stat, os.lstat, os.path.isdir = _Probe(_stat), _Probe(_lstat), _Probe(_isdir)
    if "pathlib" in sys.modules:
        acc = sys.modules["pathlib"]._NormalAccessor
        acc.stat, acc.lstat = os.stat, os.lstat
    _environ()
    for name, module in list(sys.modules.items()):
        _patch(name, module)
    sys.meta_path.insert(0, _Patching())
    _finder()
    sys.addaudithook(_hook)


# A Python run recorded from its first line: python <flags> -c LAUNCH (<script> | -c <code> | -m <module>) <args>.
# It adds nothing to the run (tools/ left off sys.path again, guard not imported: the child imports what it
# would anyway).
LAUNCH = ("import sys; sys.path.insert(0, %r); import inputs; sys.path.pop(0); inputs.launch()"
          % os.path.dirname(os.path.abspath(__file__)))


def launch():
    if os.environ.get(ENV):
        record(os.environ[ENV], start=True)
    import runpy
    args = sys.argv[1:]
    if args[:1] == ["-c"]:
        sys.argv = ["-c"] + args[2:]
        exec(compile(args[1], "<string>", "exec"), sys.modules["__main__"].__dict__)
    elif args[:1] == ["-m"]:
        sys.argv = args[1:]
        runpy.run_module(args[1], run_name="__main__", alter_sys=True)
    else:
        sys.argv = args
        if not sys.flags.isolated and sys.path[:1] == [""]:  # (a script's own folder first, as python puts it)
            sys.path[0] = os.path.dirname(os.path.abspath(args[0]))
        runpy.run_path(args[0], run_name="__main__")


# ---- read back, by test_all.py, after a check ends

def _hash(path, memo):
    if path not in memo:
        import hashlib
        h = hashlib.sha1()
        try:
            with open(path, "rb") as f:
                for block in iter(lambda: f.read(1 << 20), b""):
                    h.update(block)
            memo[path] = h.hexdigest()
        except OSError:
            memo[path] = "missing"
    return memo[path]


def _listing(path):
    try:
        names = sorted((e.name, e.is_dir()) for e in os.scandir(path))
    except OSError:
        return "missing"
    import hashlib
    return hashlib.sha1(repr(names).encode("utf-8", "surrogateescape")).hexdigest()


def _under(path, roots):
    return any(path == r or path.startswith(r.rstrip("\\/") + os.sep) for r in roots)


def fingerprints(folder, processes, environment, memo):
    """A finished check's inputs read back from folder: ({"F path": hash, "S path": stat, "D path": listing,
    "E name": value hash, "R key": value hash}, None), or (None, why they cannot be known). processes is
    the job's count of the processes the check ran (None where it cannot be counted); paths under
    environment (the interpreter and its packages) are left to the caller's fingerprint of them."""
    rows, pids, parent = [], 0, {}
    for name in os.listdir(folder):
        pid = int(name.split(".")[0])
        with open(os.path.join(folder, name), encoding="utf-8", errors="surrogateescape") as f:
            for line in f:
                kind, t, what, extra = (line.rstrip("\n").split("\t", 3) + ["", "", ""])[:4]
                if kind == "P":
                    pids += extra == "start"
                    parent[pid] = int(what.split()[1])
                elif kind == "V":
                    return None, what
                else:
                    rows.append((int(t), kind, what, extra, pid))
    if processes is None:
        return None, "its processes cannot be counted here"
    if pids < processes:
        return None, "%d of its %d processes unrecorded (a program not ours, or a Python not started through LAUNCH)" % (
            processes - pids, processes)
    rows.sort()
    written = []  # (moment, path) of what the check wrote or made
    setting = {}  # environment variable: [(moment, process)] the check set or removed it
    out = {}

    def lineage(pid):
        """the process and those that started it, within the check"""
        line = []
        while pid in parent and pid not in line:
            line.append(pid)
            pid = parent[pid]
        return line
    for t, kind, what, extra, pid in rows:
        if kind == "W":
            written.append((t, what))
            continue
        if kind == "X":
            setting.setdefault(what, []).append((t, pid))
            continue
        if kind == "E" and any(x < t and p in lineage(pid) for x, p in setting.get(what, ())):
            continue
        where = what.split("|")[0]  # (an import's lookup: folder|name)
        if kind in ("F", "S", "D", "I") and (_under(where, environment) or any(w < t and _under(where, [p]) for w, p in written)):
            continue
        key = kind + " " + what
        if key in out:
            continue
        if kind == "F":
            if _now_stat(what) != extra:
                return None, "%s changed while it ran" % what
            out[key] = _hash(what, memo)
        else:  # S, D, I, E, E*, R: as they were when read
            out[key] = extra
    return out, None


def current(key, env, memo):
    """An input's fingerprint now, as fingerprints() keeps it (env: the environment the check would be given)."""
    kind, _, what = key.partition(" ")
    if kind == "F":
        return _hash(what, memo)
    if kind == "S":
        return _now_stat(what)
    if kind == "D":
        return _listing(what)
    if kind == "I":
        return _named(*what.split("|"))
    if kind == "E":
        return env_value(next((v for k, v in env.items() if (k.upper() if os.name == "nt" else k) == what), None))
    if kind == "E*":
        return env_value(_env_items(env.items()))
    if kind == "R":
        root, path, name = what.split("|")
        return registry(root, path, name)
    return None


def changed(inputs, env, memo):
    """The first input whose fingerprint is not what was kept, or None."""
    for key, kept in inputs.items():
        if current(key, env, memo) != kept:
            return key
    return None


