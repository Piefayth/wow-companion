"""Paths for game tools in a worktree and a release (python -I tools/guard.py tools/test_game_data.py).

Player data lives outside the program folder in <data_home>/player (game.DATA). A linked git
worktree still reads it read-only (game.guard: Python's audit hooks see each file opened to write,
made, moved or removed), so worktree tools never mutate live player data.
"""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import game  # noqa: E402

TRY = r"""
import os, sys
sys.path.insert(0, sys.argv[1])
import game
data, elsewhere = sys.argv[2], sys.argv[3]
game.guard(data)
out = []
def attempt(name, fn):
    try:
        fn()
        out.append(name + ":allowed")
    except PermissionError:
        out.append(name + ":refused")
attempt("read", lambda: open(os.path.join(data, "profile.md"), encoding="utf-8").read())
attempt("write", lambda: open(os.path.join(data, "profile.md"), "w").write("x"))
attempt("append", lambda: open(os.path.join(data, "new.txt"), "a").write("x"))
attempt("create", lambda: open(os.path.join(data, "sub", "..", "made.txt"), "x").close())
attempt("os.open", lambda: os.close(os.open(os.path.join(data, "low.txt"), os.O_WRONLY | os.O_CREAT)))
attempt("remove", lambda: os.remove(os.path.join(data, "profile.md")))
attempt("rename", lambda: os.replace(os.path.join(elsewhere, "mine.txt"), os.path.join(data, "moved.txt")))
attempt("mkdir", lambda: os.mkdir(os.path.join(data, "dir")))
attempt("elsewhere", lambda: open(os.path.join(elsewhere, "ok.txt"), "w").write("x"))
print(" ".join(out))
"""


def check_companion(root, binary):
    tools = root / "tools"
    tools.mkdir()
    shutil.copy2(game.__file__, tools)
    binary.parent.mkdir(parents=True, exist_ok=True)
    binary.touch()
    override = root / "agent.exe"
    probe = "import sys; sys.path[:0] = sys.argv[1:]; import game; print(game.companion())"

    def resolve(value):
        return subprocess.run([sys.executable, "-I", "-c", probe, tools, HERE], capture_output=True, text=True,
                              env=dict(os.environ, WOW_COMPANION_EXE=value))

    result = resolve("")
    assert result.returncode == 0 and Path(result.stdout.strip()) == binary, result
    result = resolve(str(override))
    assert result.returncode != 0 and str(override) in result.stderr, result
    override.touch()
    result = resolve(str(override))
    assert result.returncode == 0 and Path(result.stdout.strip()) == override, result


def main():
    fails = []
    tmp = tempfile.mkdtemp(prefix="wc-game-data-")
    try:
        local = os.path.join(tmp, "local")
        default_home = os.path.join(local, "wow-companion")
        off_c = os.path.join(tmp, "off-c", "wow-companion")
        os.makedirs(os.path.join(default_home, game.FOLDER))
        open(os.path.join(default_home, game.FOLDER, "profile.md"), "w", encoding="utf-8").write("terms")
        main_ = os.path.join(tmp, "main")
        os.makedirs(os.path.join(main_, ".git", "worktrees", "w"))
        open(os.path.join(main_, ".git", "worktrees", "w", "commondir"), "w").write("../..\n")
        wt = os.path.join(main_, ".claude", "worktrees", "w")
        os.makedirs(wt)
        open(os.path.join(wt, ".git"), "w").write("gitdir: " + os.path.join(main_, ".git", "worktrees", "w") + "\n")
        # a worktree's tools run the player's companion: the main checkout's player build
        check_companion(Path(wt), Path(main_) / "target/companion/wow-companion.exe")
        check_companion(Path(tmp), Path(tmp) / "wow-companion.exe")
        old_local = os.environ.get("LOCALAPPDATA")
        old_data = os.environ.pop("WOW_COMPANION_DATA", None)
        os.environ["LOCALAPPDATA"] = local
        try:
            data, ro = game.data_dir(main_)
            if (os.path.normcase(data), ro) != (os.path.normcase(os.path.join(default_home, game.FOLDER)), False):
                fails.append(f"the main checkout's data is {data}, read only {ro}")
            data, ro = game.data_dir(wt)
            if (os.path.normcase(data), ro) != (os.path.normcase(os.path.join(default_home, game.FOLDER)), True):
                fails.append(f"a worktree's data is {data}, read only {ro}: not the unified data home, read only")
            # Configured off-C: pointer redirects both HOME and DATA.
            open(os.path.join(default_home, "data-home.txt"), "w", encoding="utf-8").write(off_c + "\n")
            data, ro = game.data_dir(main_)
            if (os.path.normcase(data), ro) != (os.path.normcase(os.path.join(off_c, game.FOLDER)), False):
                fails.append(f"pointer-configured data is {data}, read only {ro}")
            # WOW_COMPANION_DATA overrides the pointer.
            env_home = os.path.join(tmp, "env-home")
            os.environ["WOW_COMPANION_DATA"] = env_home
            data, ro = game.data_dir(wt)
            if (os.path.normcase(data), ro) != (os.path.normcase(os.path.join(env_home, game.FOLDER)), True):
                fails.append(f"env-overridden worktree data is {data}, read only {ro}")
        finally:
            if old_local is None:
                os.environ.pop("LOCALAPPDATA", None)
            else:
                os.environ["LOCALAPPDATA"] = old_local
            if old_data is None:
                os.environ.pop("WOW_COMPANION_DATA", None)
            else:
                os.environ["WOW_COMPANION_DATA"] = old_data
        # a path under the data, from a worktree on another drive: whole, never relative (none exists)
        inside = os.path.join(wt, "addon", "x.lua")
        if game.rel(inside, wt) != os.path.join("addon", "x.lua"):
            fails.append(f"a path under the checkout is {game.rel(inside, wt)}, not relative to it")
        if os.name == "nt":
            other = ("Q:" if not wt.upper().startswith("Q:") else "R:") + os.sep + os.path.join(game.FOLDER, "modules", "M.lua")
            try:
                if game.rel(other, wt) != other:
                    fails.append(f"a path on another drive is {game.rel(other, wt)}, not whole")
            except ValueError as e:
                fails.append(f"a path on another drive raised: {e}")
        elsewhere = os.path.join(tmp, "elsewhere")
        os.makedirs(elsewhere)
        open(os.path.join(elsewhere, "mine.txt"), "w").write("x")
        r = subprocess.run([sys.executable, "-I", "-c", TRY, HERE, os.path.join(default_home, game.FOLDER), elsewhere],
                           capture_output=True, text=True, timeout=60)
        said = dict(p.split(":") for p in r.stdout.split())
        want = {"read": "allowed", "write": "refused", "append": "refused", "create": "refused", "os.open": "refused",
                "remove": "refused", "rename": "refused", "mkdir": "refused", "elsewhere": "allowed"}
        for k, v in want.items():
            if said.get(k) != v:
                fails.append(f"guarded, {k} was {said.get(k, 'not tried: ' + r.stderr.strip()[-200:])}, not {v}")
        if open(os.path.join(default_home, game.FOLDER, "profile.md"), encoding="utf-8").read() != "terms":
            fails.append("the guarded data was changed")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    for f in fails:
        print("FAIL", f)
    print("game data: unified data home, worktree writes refused: " + ("ok" if not fails else f"{len(fails)} problems"))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
