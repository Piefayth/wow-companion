"""Build the private Harvest_Archive from the journal, with the current client's build.

    python -I tools/guard.py tools/harvest_archive.py
    python -I tools/guard.py tools/harvest_archive.py --dry-run
    python -I tools/guard.py tools/harvest_archive.py --prune  # WoW closed, backs up Harvest.lua
"""
import argparse
import os
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import game
import saves
from wowsim import native


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true", help="Verify journal coverage without writing")
    mode.add_argument("--prune", action="store_true", help="Back up and prune the archived chunks after compiling")
    args = parser.parse_args()
    # Use the same account as the companion's journal copier (Account::latest).
    link, build = saves.newest("WowCompanion_Link"), game.db2_build()
    if not link or not build:
        sys.exit("Need the companion's account and one active Forever client in the configured installation")
    game.db2_table("UiMap")
    game.db2_table("UiMapAssignment")
    save = Path(link).with_name("Harvest.lua")
    action = "status" if args.dry_run else "prune" if args.prune else "build"
    subprocess.run([native.executable(), "harvest-archive", action, game.HOME, game.addons(),
                    save, build], check=True, env=dict(os.environ, WOWSIM_ADDONS=str(native.ROOT / "addon")))


if __name__ == "__main__":
    main()
