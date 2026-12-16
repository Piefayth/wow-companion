"""Check the runtime import graph and exercise farm with only staged readers."""
import ast
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def check(files):
    files = set(files)
    local = {p.stem: p for d in (Path("tools"), Path("tools/data")) for p in d.glob("*.py")}
    for path in files:
        tree = ast.parse(path.read_bytes(), filename=str(path))
        # The publishing CLI is never invoked in the distribution.
        if path == Path("tools/data/eglink_pack.py"):
            tree.body = [n for n in tree.body if not (isinstance(n, ast.FunctionDef) and n.name == "write")]
        for node in ast.walk(tree):
            names = []
            if isinstance(node, ast.Import):
                names = [alias.name for alias in node.names]
            elif isinstance(node, ast.ImportFrom):
                names = [node.module] if node.module != "data" else [alias.name for alias in node.names]
            for name in names:
                need = local.get((name or "").split(".")[-1])
                if need and need not in files:
                    raise SystemExit(f"{path}:{node.lineno} imports missing {need}")


def farm_modes(root):
    os.environ["LOCALAPPDATA"] = str(root)
    sys.path[:0] = [str(root / "tools"), str(root / "tools/data")]
    import farm
    import eglink_pack
    from unittest.mock import patch
    from contextlib import redirect_stdout
    from io import StringIO

    assert Path(eglink_pack.__file__).is_relative_to(root)
    with (patch.object(eglink_pack.eglink, "builds", return_value=[]),
          patch.object(eglink_pack.game, "db2_table", return_value=[])):
        assert isinstance(eglink_pack.combined(), eglink_pack.Pack)
    Path(farm.game.HOME).mkdir(parents=True, exist_ok=True)
    Path(farm.game.HOME, "character.txt").write_text("name: Example\nlevel: 10\nfaction: Horde\n")
    with (patch.object(farm, "zones", return_value={}), patch.object(farm, "creature_types", return_value={}),
          patch.object(farm.game, "spell_names", return_value={}), patch.object(farm.recipes, "crafts", return_value={}),
          patch.object(farm, "loot_record", return_value=({}, 1)), patch.object(farm, "Values") as prices,
          patch.object(farm, "left_house", return_value=([{}], {}))):
        prices.return_value.scan = {"taken": 1}
        for run, args, expected in [(farm.rank, ["10"], "Farms for level 10"), (farm.one, ["1"], "no corpse"),
                                    (farm.sources, [], "What left")]:
            with redirect_stdout(StringIO()) as out:
                run(args)
            assert expected in out.getvalue()


if __name__ == "__main__":
    if len(sys.argv) == 1:
        farm_modes(Path.cwd())
        sys.exit()
    files = set(map(Path, sys.argv[1:]))
    check(p for p in files if p.suffix == ".py")
    with tempfile.TemporaryDirectory() as tmp:
        for path in files:
            target = Path(tmp) / path
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(path, target)
        shutil.copyfile(__file__, Path(tmp) / "check_tools.py")
        subprocess.run([sys.executable, "-I", "tools/guard.py", "check_tools.py"], cwd=tmp, check=True)
