"""test_all.py's unchanged checks can be trusted (python -I tools/test_inputs.py): tools/inputs.py records what a
check reads by every route, and a check is taken as unchanged only while all it read is as it was.

1. Each route of a read is recorded, in checks made here: a module imported (and the name an import looked for
   where nothing was), a file opened, one outside this checkout, a folder listed, a path stat'ed that is missing,
   an environment variable, a registry value, and Lua's (lupa) loadfile, io.open and require; a Python the
   check starts records from its first line (what it wrote itself is no input); a process not recorded from
   its start (a program not Python, a Python started from a command line string) makes the check unknowable,
   never unchanged; what the check wrote (a file, an environment variable) and then read is no input.
2. A check reruns when, and only when, something it read changed: two checks, each reading a file of its own and
   one they share, run as test_all runs them. Changing one's file reruns that one alone; the shared file both; a
   new file in a folder only one listed, that one; a file shadowing a name one imported, that one; a new file no
   import looked for, neither; an environment variable one read, that one; what a check wrote and then read is
   its own output, never an input.
"""
import os
import shutil
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import guard  # noqa: E402,F401
import inputs  # noqa: E402
import test_all  # noqa: E402

fails = []


def check(what, ok):
    if not ok:
        fails.append(what)


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


ROUTES = r'''
import os, subprocess, sys, winreg
T = %(T)r
sys.path.insert(0, os.path.join(T, "mods"))
import routed_module
try:
    import never_there
except ImportError:
    pass
open(os.path.join(T, "data.txt")).read()
open(%(outside)r).read()
os.listdir(os.path.join(T, "listed"))
os.path.exists(os.path.join(T, "missing.txt"))
os.environ.get("WC_TEST_INPUTS_VAR")
with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\Microsoft\Windows NT\CurrentVersion") as key:
    winreg.QueryValueEx(key, "CurrentBuild")
from lupa import lua51
lua = lua51.LuaRuntime()
lua.globals().loadfile(os.path.join(T, "chunk.lua").replace("\\", "/"))()
lua.execute('local f = io.open("%(lua_open)s") f:read("*a") f:close()')
lua.execute('package.path = "%(lua_dir)s/?.lua" require("required")')
open(os.path.join(T, "made.txt"), "w").write("mine")
open(os.path.join(T, "made.txt")).read()
os.environ["WC_TEST_INPUTS_SET"] = "mine"
os.environ["WC_TEST_INPUTS_SET"]
subprocess.run([sys.executable, "-I", "-c", %(child)r], check=True)
%(stranger)s
'''


# a child that makes and reads its own file before anything of ours, then reads one of the check's
CHILD = """import os, tempfile
own = os.path.join(tempfile.mkdtemp(), "own.txt")
open(own, "w").write("1")
open(own).read()
open(%r).read()
os.environ.get("WC_TEST_INPUTS_SET")
"""
# processes no record can be kept of: a program not Python, and a Python started from a command line
# string (never through LAUNCH) that imports guard, so records only from then
STRANGERS = {
    "program": 'subprocess.run(["cmd", "/c", "exit 0"], check=True)',
    "late": 'subprocess.run(subprocess.list2cmdline([sys.executable, "-I", "-c", "import sys; sys.path.insert(0, %r); import guard"]), check=True)' % HERE,
}


def routes(T, stranger=""):
    outside = os.path.join(tempfile.gettempdir(), "wc-test-inputs-outside-%d.txt" % os.getpid())
    write(outside, "outside")
    script = os.path.join(T, "routes.py")
    write(script, ROUTES % dict(T=T, outside=outside, lua_open=os.path.join(T, "lua_opened.txt").replace("\\", "/"),
                                lua_dir=os.path.join(T, "lua").replace("\\", "/"), stranger=stranger,
                                child=CHILD % os.path.join(T, "child.txt")))
    for name in ("mods/routed_module.py", "data.txt", "listed/one.txt", "chunk.lua", "lua_opened.txt", "lua/required.lua", "child.txt"):
        write(os.path.join(T, name), "return 1" if name.endswith(".lua") else "")
    roots, _ = test_all.environment()
    ok, *_, text, read, why = test_all.run("routes", [sys.executable, "-I", script], roots)
    # read back as it was kept: each input's fingerprint now is the one kept
    same = read is not None and inputs.changed(read, test_all.check_env(), {}) is None
    os.remove(outside)
    return ok, text, read, why, outside, same


def main():
    T = tempfile.mkdtemp(prefix="wc-test-inputs-")
    test_all.CACHE = os.path.join(T, "cache")
    os.environ["WC_TEST_INPUTS_VAR"] = "one"
    try:
        n = lambda p: os.path.normcase(os.path.abspath(p))
        ok, text, read, why, outside, same = routes(os.path.join(T, "r"))
        check("the routes' check ran: " + text, ok)
        check("each route's input read back as it was kept", same)
        read = read or {}
        R = os.path.join(T, "r")
        for key, what in (("F " + n(os.path.join(R, "mods", "routed_module.py")), "a module imported"),
                          ("I " + n(os.path.join(R, "mods")) + "|never_there", "the name an import looked for"),
                          ("F " + n(os.path.join(R, "data.txt")), "a file opened"),
                          ("F " + n(outside), "a file outside the checkout"),
                          ("D " + n(os.path.join(R, "listed")), "a folder listed"),
                          ("S " + n(os.path.join(R, "missing.txt")), "a missing path stat'ed"),
                          ("E WC_TEST_INPUTS_VAR", "an environment variable"),
                          ("F " + n(os.path.join(R, "chunk.lua")), "Lua's loadfile"),
                          ("F " + n(os.path.join(R, "lua_opened.txt")), "Lua's io.open"),
                          ("F " + n(os.path.join(R, "lua", "required.lua")), "Lua's require"),
                          ("F " + n(os.path.join(R, "child.txt")), "a read by a Python it started"),
                          ("F " + n(os.path.join(R, "routes.py")), "the check's own file")):
            check("recorded: %s (%s): %s" % (what, key, why or ""), key in read)
        check("recorded: a registry value", any(k.startswith("R ") and "CurrentBuild" in k for k in read))
        check("not an input: a file the check wrote, then read", "F " + n(os.path.join(R, "made.txt")) not in read)
        check("not an input: an environment variable the check set, read by it and by a Python it started then",
              "E WC_TEST_INPUTS_SET" not in read)
        check("not an input: a file a Python it started wrote first, then read",
              not any(k.startswith("F ") and k.endswith("own.txt") for k in read))
        for name, code in STRANGERS.items():
            _, text2, read2, why2, _, _ = routes(os.path.join(T, name), code)
            check("a %s makes the check unknowable: %s %s" % (name, why2, text2), read2 is None and "unrecorded" in (why2 or ""))

        # two checks as test_all runs and keeps them
        C = os.path.join(T, "c")
        for name in ("a.txt", "b.txt", "shared.txt", "listed_b/x.txt", "first/README", "second/helper_a.py"):
            write(os.path.join(C, name), "1")
        check_text = r'''
import os, sys
C = %(C)r
sys.path[:0] = [os.path.join(C, "first"), os.path.join(C, "second")]
open(os.path.join(C, %(own)r)).read()
open(os.path.join(C, "shared.txt")).read()
%(more)s
'''
        A = os.path.join(C, "check_a.py")
        B = os.path.join(C, "check_b.py")
        write(A, check_text % dict(C=C, own="a.txt", more="import helper_a\nos.environ.get('WC_TEST_INPUTS_VAR')"))
        write(B, check_text % dict(C=C, own="b.txt", more="os.listdir(os.path.join(C, 'listed_b'))"))
        roots, fingerprint = test_all.environment()
        cache = {}
        for name, path in (("a", A), ("b", B)):
            argv = [sys.executable, "-I", path]
            ok, *_, text, read, why = test_all.run(name, argv, roots)
            check("check %s ran and was recorded: %s %s" % (name, text, why), ok and read is not None)
            cache[name] = (argv, {"argv": argv, "environment": fingerprint, "state": "ok", "inputs": read})

        def rerun():
            memo = {}
            return {name for name, (argv, entry) in cache.items()
                    if not test_all.unchanged(entry, argv, fingerprint, test_all.check_env(), memo)}

        check("nothing changed: neither reruns", rerun() == set())
        for change, want in ((lambda: write(os.path.join(C, "a.txt"), "2"), {"a"}),
                             (lambda: write(os.path.join(C, "b.txt"), "2"), {"b"}),
                             (lambda: write(os.path.join(C, "shared.txt"), "2"), {"a", "b"}),
                             (lambda: write(os.path.join(C, "listed_b", "y.txt"), ""), {"b"}),
                             (lambda: write(os.path.join(C, "first", "helper_a.py"), ""), {"a"}),
                             (lambda: write(os.path.join(C, "first", "unrelated.py"), ""), set()),
                             (lambda: os.environ.__setitem__("WC_TEST_INPUTS_VAR", "two"), {"a"}),
                             (lambda: write(A, open(A).read() + "\n"), {"a"})):
            snapshot = []
            for root, dirs, files in os.walk(C):
                snapshot += [os.path.join(root, f) for f in files]
            saved = {p: open(p, "rb").read() for p in snapshot}
            env = os.environ["WC_TEST_INPUTS_VAR"]
            change()
            got = rerun()
            check("after a change, the checks that read it rerun: want %s, got %s" % (sorted(want), sorted(got)), got == want)
            # back as it was: both unchanged again
            for p, data in saved.items():
                with open(p, "wb") as f:
                    f.write(data)
            for root, dirs, files in os.walk(C):
                for f in files:
                    if os.path.join(root, f) not in saved:
                        os.remove(os.path.join(root, f))
            os.environ["WC_TEST_INPUTS_VAR"] = env
            check("changed back, neither reruns: %s" % sorted(rerun()), rerun() == set())
    finally:
        shutil.rmtree(T, ignore_errors=True)
    for f in fails:
        print("FAIL", f)
    print("inputs: %d failed" % len(fails))
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
