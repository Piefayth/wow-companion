"""Exercise all Python and Lua audit routes. wc-dev tests consume records and check cache invalidation."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import inputs  # noqa: E402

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
'''


# a child that makes and reads its own file before anything of ours, then reads one of the check's
CHILD = """import os, tempfile
own = os.path.join(tempfile.mkdtemp(dir=os.getcwd()), "own.txt")
open(own, "w").write("1")
open(own).read()
open(%r).read()
os.environ.get("WC_TEST_INPUTS_SET")
"""


def routes(T):
    outside = os.path.join(tempfile.gettempdir(), "wc-test-inputs-outside-%d.txt" % os.getpid())
    write(outside, "outside")
    script = os.path.join(T, "routes.py")
    write(script, ROUTES % dict(T=T, outside=outside, lua_open=os.path.join(T, "lua_opened.txt").replace("\\", "/"),
                                lua_dir=os.path.join(T, "lua").replace("\\", "/"),
                                child=CHILD % os.path.join(T, "child.txt")))
    for name in ("mods/routed_module.py", "data.txt", "listed/one.txt", "chunk.lua", "lua_opened.txt", "lua/required.lua", "child.txt"):
        write(os.path.join(T, name), "return 1" if name.endswith(".lua") else "")
    folder = Path(T, "audit")
    folder.mkdir()
    try:
        subprocess.run(inputs.python_child([sys.executable, "-I", script]), cwd=T, check=True,
                       env=dict(os.environ, WC_INPUTS=str(folder)))
        rows = [line.split("\t") for path in folder.glob("*.txt")
                for line in path.read_text(encoding="utf-8").splitlines()]
        check("both interpreters recorded from startup", [row[3] for row in rows if row[0] == "P"] == ["start"] * 2)
        check("no lost records", not any(row[0] == "V" for row in rows))
        return {row[0] + " " + row[2] for row in rows}, outside
    finally:
        os.remove(outside)


def main():
    T = tempfile.mkdtemp(prefix="wc-test-inputs-")
    os.environ["WC_TEST_INPUTS_VAR"] = "one"
    try:
        n = lambda p: os.path.normcase(os.path.abspath(p))
        read, outside = routes(os.path.join(T, "r"))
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
            check("recorded: %s (%s)" % (what, key), key in read)
        check("recorded: a registry value", any(k.startswith("R ") and "CurrentBuild" in k for k in read))
        check("output write recorded", "W " + n(os.path.join(R, "made.txt")) in read)
        check("environment change recorded", "X WC_TEST_INPUTS_SET" in read)
        check("child output recorded", any(k.startswith("W ") and k.endswith("own.txt") for k in read))
    finally:
        shutil.rmtree(T, ignore_errors=True)
    for f in fails:
        print("FAIL", f)
    print("inputs: %d failed" % len(fails))
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
