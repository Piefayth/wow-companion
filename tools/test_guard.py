"""Our Python processes are contained (python -I tools/test_guard.py): tools/guard.py's limits hold.

- A process past its memory limit stops alone with the limit said (a contained Python given 256 MB
  allocating 512 MB), and this one, its parent, goes on.
- A process started by a contained one is held by the same job, though it imports nothing of ours.
- The priority: below normal, for the contained and for what it starts.
- Every script of tools/ (a file that runs as __main__) imports guard, directly or through what it imports
  of ours (game, luagame...): none runs uncontained.
"""
import ast
import glob
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import guard  # noqa: E402,F401

PY = [sys.executable, "-I"]
GROW = """
import sys
sys.path.insert(0, %r)
import guard
guard.contain(process_gb=0.25)
held = []
for _ in range(64):
    held.append(bytearray(8 * 2 ** 20))  # 512 MB in all, touched
print("ALLOCATED")
"""
CHILD = """
import subprocess, sys
sys.path.insert(0, %r)
import guard
guard.contain(process_gb=0.25)
grow = "held = [bytearray(8 * 2 ** 20) for _ in range(64)]\nprint('ALLOCATED')"
sys.exit(subprocess.call([sys.executable, "-I", "-c", grow]))
"""
PRIORITY = """
import ctypes, subprocess, sys
sys.path.insert(0, %r)
import guard
k = ctypes.windll.kernel32
k.GetCurrentProcess.restype = ctypes.c_void_p
k.GetPriorityClass.argtypes = [ctypes.c_void_p]
mine = k.GetPriorityClass(k.GetCurrentProcess())
child = subprocess.run([sys.executable, "-I", "-c", "import ctypes; k = ctypes.windll.kernel32; k.GetCurrentProcess.restype = ctypes.c_void_p; k.GetPriorityClass.argtypes = [ctypes.c_void_p]; print(k.GetPriorityClass(k.GetCurrentProcess()))"], capture_output=True, text=True).stdout.strip()
print(mine, child)
"""


def main():
    fails = []
    p = subprocess.run(PY + ["-c", GROW % HERE], capture_output=True, text=True)
    if p.returncode == 0 or "ALLOCATED" in p.stdout or "memory limit" not in p.stderr:
        fails.append("past its limit, a contained process went on or did not say it (%d: %s)" % (p.returncode, (p.stderr or p.stdout)[-300:]))
    p = subprocess.run(PY + ["-c", CHILD % HERE], capture_output=True, text=True)
    if "ALLOCATED" in p.stdout or p.returncode == 0:
        fails.append("a process started by a contained one went past the job's limit (%d: %s)" % (p.returncode, p.stdout[-200:]))
    if os.name == "nt":
        p = subprocess.run(PY + ["-c", PRIORITY % HERE], capture_output=True, text=True)
        if p.stdout.split() != ["16384", "16384"]:
            fails.append("priority, the contained and its child: %r (want below normal, 16384, both)" % p.stdout.strip())
    # every script (and every test_*.py, even without __main__) reaches guard through its imports
    scripts = {}
    for path in glob.glob(os.path.join(HERE, "*.py")) + glob.glob(os.path.join(HERE, "*", "*.py")):
        text = open(path, encoding="utf-8-sig", errors="replace").read()
        try:
            tree = ast.parse(text)
        except SyntaxError as err:
            fails.append("%s failed to parse: %s" % (os.path.relpath(path, HERE), err))
            continue
        names = set()
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                names |= {a.name.split(".")[0] for a in node.names}
            elif isinstance(node, ast.ImportFrom) and node.module:
                names.add(node.module.split(".")[0])
        stem = os.path.basename(path)[:-3]
        # a script: a module-level `if` asking whether __name__ is "__main__" (a mention of "__main__" elsewhere is none)
        main_ = any(isinstance(node, ast.If) and any(
            isinstance(c, ast.Compare) and isinstance(c.left, ast.Name) and c.left.id == "__name__"
            and any(isinstance(v, ast.Constant) and v.value == "__main__" for v in c.comparators)
            for c in ast.walk(node.test)) for node in tree.body)
        scripts[stem] = (path, names, main_ or stem.startswith("test_"))
    reach = {"guard"}
    grew = True
    while grew:
        grew = False
        for name, (_, names, _) in scripts.items():
            if name not in reach and names & reach:
                reach.add(name)
                grew = True
    for name, (path, _, main_) in sorted(scripts.items()):
        if main_ and name not in reach:
            fails.append("%s runs uncontained: it imports nothing that imports guard" % os.path.relpath(path, HERE))
    for f in fails:
        print("FAIL", f)
    print("guard: %d failed" % len(fails))
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
