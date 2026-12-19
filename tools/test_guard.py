"""Our Python processes are contained (python -I tools/guard.py tools/test_guard.py): tools/guard.py's limits hold.

- A process past its memory limit stops alone with the limit said (a contained Python given 256 MB
  allocating 512 MB), and this one, its parent, goes on.
- A process started by a contained one is held by the same job, though it imports nothing of ours.
- The priority: below normal, for the contained and for what it starts.
- The first import in a new tool sees its packages and the inherited job.
"""
from concurrent.futures import ThreadPoolExecutor
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from threading import Barrier
import unittest

import guard

HERE = os.path.dirname(guard.__file__)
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
CHILD = r"""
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


class Guard(unittest.TestCase):
    def test_publication(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "pack"
            with self.assertRaises(InterruptedError):
                with guard.produce(path) as stage:
                    stage.write(b"partial")
                    raise InterruptedError
            self.assertFalse(path.exists())
            gate = Barrier(2)

            def build(value):
                gate.wait()
                with guard.produce(path) as stage:
                    if stage is not None:
                        stage.write(value)
                        return True
                    return False

            with ThreadPoolExecutor(2) as pool:
                self.assertCountEqual(pool.map(build, [b"a", b"b"]), [True, False])
            self.assertIn(path.read_bytes(), [b"a", b"b"])

    def test_limits(self):
        fails = []
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            packages = root / "wow-companion" / "python" / ("%d.%d" % sys.version_info[:2])
            packages.mkdir(parents=True)
            (packages / "first_import.py").write_text(
                "import os\n"
                "assert os.environ['OPENBLAS_NUM_THREADS'] == '1'\n"
                "if os.name == 'nt':\n"
                "    import ctypes\n"
                "    k = ctypes.windll.kernel32\n"
                "    k.GetPriorityClass.argtypes = [ctypes.c_void_p]\n"
                "    assert k.GetPriorityClass(ctypes.c_void_p(-1)) == 0x4000\n"
                "    from guard import _jobs, PROCESS_GB\n"
                "    k, limits = _jobs()\n"
                "    job = limits()\n"
                "    assert k.QueryInformationJobObject(None, 9, ctypes.byref(job), ctypes.sizeof(job), None)\n"
                "    assert job.ProcessMemoryLimit == PROCESS_GB * 2**30\n"
                "    ids = (ctypes.c_size_t * 12)()\n"
                "    assert k.QueryInformationJobObject(None, 3, ids, ctypes.sizeof(ids), None)\n"
                "    assert os.getppid() in ids and os.getpid() in ids\n"
                f"    assert {os.getpid()} not in ids\n"
                "else:\n"
                "    import resource\n"
                "    assert resource.getrlimit(resource.RLIMIT_AS)[0] <= 4 * 2**30\n"
                "print('contained first import')\n")
            script = root / "tool.py"
            script.write_text("import first_import\n")
            clean_env = dict(os.environ, LOCALAPPDATA=scratch, OPENBLAS_NUM_THREADS="4")
            clean_env.pop("WOW_COMPANION_SLOT", None)
            clean_env.pop("WOW_COMPANION_DATA", None)
            probe = subprocess.run(PY + [guard.__file__, str(script)],
                                   env=clean_env, capture_output=True, text=True)
            if probe.returncode or probe.stdout.strip() != "contained first import":
                fails.append("launcher did not run the first import in the job with packages available: " + probe.stderr)
        p = subprocess.run(PY + ["-c", GROW % HERE], capture_output=True, text=True)
        if p.returncode == 0 or "ALLOCATED" in p.stdout or "allocation failed (process memory limit 0.25 GB" not in p.stderr:
            fails.append("past its limit, a contained process went on or did not say it (%d: %s)" % (p.returncode, (p.stderr or p.stdout)[-300:]))
        p = subprocess.run(PY + ["-c", CHILD % HERE], capture_output=True, text=True)
        if "ALLOCATED" in p.stdout or p.returncode == 0 or "MemoryError" not in p.stderr:
            fails.append("a process started by a contained one went past the job's limit (%d: %s)" % (p.returncode, p.stdout[-200:]))
        if os.name == "nt":
            p = subprocess.run(PY + ["-c", PRIORITY % HERE], capture_output=True, text=True)
            if p.stdout.split() != ["16384", "16384"]:
                fails.append("priority, the contained and its child: %r (want below normal, 16384, both)" % p.stdout.strip())
        self.assertFalse(fails, "\n".join(fails))

    def test_player_guardrail(self):
        """Player conversations (WOW_COMPANION_SLOT set without active dev_load) cannot run
        -c, -m, or any script resolving outside tools/; dev_load conversations keep access via
        Rust's authoritative `wow-companion dev-permission` decision (failing closed on malformed
        settings.toml or WOW_COMPANION_TOOL)."""
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            cfg_dir = root / "wow-companion"
            cfg_dir.mkdir(parents=True)
            settings = cfg_dir / "settings.toml"
            settings.write_text(
                'schema_version = "1"\n'
                'conversations = "main l1 -quick c2"\n'
                'dev_load_l1 = "on"\n'
                'dev_load_quick = "on"\n',
                encoding="utf-8",
            )
            outside = root / "scratch.py"
            outside.write_text("print('OUTSIDE_RAN')\n", encoding="utf-8")

            def run_guard(slot, args, extra_env=None):
                env = dict(os.environ, LOCALAPPDATA=scratch)
                env.pop("WOW_COMPANION_DATA", None)
                if slot is None:
                    env.pop("WOW_COMPANION_SLOT", None)
                else:
                    env["WOW_COMPANION_SLOT"] = slot
                if extra_env:
                    env.update(extra_env)
                return subprocess.run(PY + [guard.__file__, *args], env=env, capture_output=True, text=True)

            # Player conversation (c2: active, no dev_load_c2): refuses -c, -m, outside script, and .. escape
            for bad in (["-c", "print('NO')"], ["-m", "timeit", "-n", "1", "pass"], [str(outside)],
                        [os.path.join(HERE, "..", "README.md")]):
                p = run_guard("c2", bad)
                self.assertNotEqual(p.returncode, 0, f"player c2 should refuse {bad}: {p.stdout} {p.stderr}")
                self.assertIn("refused", p.stderr)
                self.assertNotIn("OUTSIDE_RAN", p.stdout)

            # Player main conversation (WOW_COMPANION_SLOT=""): also refused when dev_load_main is off
            p = run_guard("", ["-c", "print('NO')"])
            self.assertNotEqual(p.returncode, 0)
            self.assertIn("refused", p.stderr)

            # Archived conversation with dev_load_quick = "on" is NOT active -> refused (matches dev_load)
            p = run_guard("quick", [str(outside)])
            self.assertNotEqual(p.returncode, 0)
            self.assertIn("refused", p.stderr)

            # Player conversation CAN still run shipped scripts inside tools/
            p = run_guard("c2", [os.path.join(HERE, "game.py"), "packages"])
            self.assertEqual(p.returncode, 0, f"player c2 should allow shipped tools/ script: {p.stderr}")

            # Active developer conversation (l1 with dev_load_l1 = "on"): allowed -m and external scripts
            p = run_guard("l1", [str(outside)])
            self.assertEqual(p.returncode, 0, f"dev l1 should allow external script: {p.stderr}")
            self.assertEqual(p.stdout.strip(), "OUTSIDE_RAN")
            p = run_guard("l1", ["-m", "timeit", "-n", "1", "-r", "1", "pass"])
            self.assertEqual(p.returncode, 0, f"dev l1 should allow -m: {p.stderr}")

            # WOW_COMPANION_TOOL set (one-way boundary): fails closed even for dev l1
            p = run_guard("l1", [str(outside)], extra_env={"WOW_COMPANION_TOOL": "test"})
            self.assertNotEqual(p.returncode, 0, f"WOW_COMPANION_TOOL must fail closed: {p.stdout} {p.stderr}")
            self.assertIn("refused", p.stderr)

            # Malformed settings.toml (trailing garbage after quoted value) MUST be rejected by
            # Rust's Settings::read() rather than accepted by a permissive fallback parser.
            settings.write_text(
                'schema_version = "1"\n'
                'dev_load_main = "on" junk\n',
                encoding="utf-8",
            )
            p = run_guard("", [str(outside)])
            self.assertNotEqual(p.returncode, 0, f"malformed settings.toml must fail closed: {p.stdout} {p.stderr}")
            self.assertIn("refused", p.stderr)
            self.assertNotIn("OUTSIDE_RAN", p.stdout)

            # Developer terminal (WOW_COMPANION_SLOT unset): allowed
            p = run_guard(None, [str(outside)])
            self.assertEqual(p.returncode, 0, f"developer terminal should allow external script: {p.stderr}")
            self.assertEqual(p.stdout.strip(), "OUTSIDE_RAN")


if __name__ == "__main__":
    unittest.main()
