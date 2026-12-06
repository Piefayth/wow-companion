"""This PC's game, for every tool, never written into one: the AddOns folder the
setup window chose (settings.toml's `addons`) and the client folder above it
(`_forever_`), read the way the companion reads them; and the faction played,
whose house a tool reads unless told another.

    import game
    game.addons()    # ...\\_forever_\\Interface\\AddOns, or None before setup
    game.client()    # ...\\_forever_, or None
    game.need()      # the client folder, or exit saying setup has not run
    game.faction()   # "Horde", "Alliance", or None before the game's first export
    game.house()     # that faction, or exit asking for the house
    game.DATA        # the player's data, player/: every tool's path to it starts here
    game.UI_SOURCE   # Blizzard's UI source for this build (docs/wow-ui-source), or None

And this PC's Python packages for the tools (tools/requirements.txt, checked by
tools/test_requirements.py), in PACKAGES (python/<version> in the companion's folder, HOME), which
importing game puts on the path: a tool imports game before any of them. The setup
window installs them there (pip --target): `python -I`, which every tool runs under,
never reads the user's own site-packages, where `pip install --user` puts them.

    python -I tools/game.py packages    PACKAGES, then each requirement not in reach
"""
import os
import re
import sys

HOME = os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion")
# the player's data (src/data.rs): a git repository of its own, which the companion
# commits after every agent run and the watcher every 5 minutes
DATA = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "player")
SETTINGS = os.path.join(HOME, "settings.toml")


def _checkout(root):
    """The repository's main checkout: root itself, or, for a git worktree (an agent's, whose .git is
    a file naming its git folder), the checkout it was made from."""
    dotgit = os.path.join(root, ".git")
    if not os.path.isfile(dotgit):
        return root
    text = open(dotgit, encoding="utf-8").read()
    if not text.startswith("gitdir:"):
        return root
    gitdir = os.path.normpath(os.path.join(root, text[len("gitdir:"):].strip()))
    common = os.path.join(gitdir, "commondir")
    if os.path.isfile(common):
        gitdir = os.path.normpath(os.path.join(gitdir, open(common, encoding="utf-8").read().strip()))
    return os.path.dirname(gitdir)


# Blizzard's UI source for this build: never tracked, cloned into the main checkout's docs/ (CLAUDE.md),
# so a worktree reads that one (a fresh worktree had none, and the tests' stand-ins of the game's
# frames answered no widget method: "CopyFontObject (a nil value)", 2026-12-05); None when not cloned
_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
UI_SOURCE = next((p for p in (os.path.join(r, "docs", "wow-ui-source") for r in (_ROOT, _checkout(_ROOT)))
                  if os.path.isdir(os.path.join(p, "Interface"))), None)
UI_SOURCE_MISSING = ("Blizzard's UI source is not cloned: git clone --depth 1 -b forever "
                     "https://github.com/Gethe/wow-ui-source docs/wow-ui-source (in the main checkout)")
# one folder per Python version: a package's compiled parts are built for one
PACKAGES = os.path.join(HOME, "python", "%d.%d" % sys.version_info[:2])
if PACKAGES not in sys.path:
    sys.path.append(PACKAGES)


def addons():
    try:
        text = open(SETTINGS, encoding="utf-8").read()
    except OSError:
        return None
    m = re.search(r'^addons\s*=\s*"(.*)"', text, re.M)
    # settings.toml escapes as Settings::save does: \\ and \"
    return m.group(1).replace("\\\\", "\\").replace('\\"', '"') if m else None


def client():
    folder = addons()
    return os.path.dirname(os.path.dirname(folder)) if folder else None


def need():
    folder = client()
    if not folder:
        sys.exit("the game's folder is not set: choose it in the setup window (" + SETTINGS + ")")
    return folder


def faction():
    """The faction of the character played last, as the game's export said it
    (`faction: Horde` in the companion's character file: the conversation's own,
    character-<slot>.txt, when the tool runs in one), or None before any export."""
    slot = os.environ.get("WOW_COMPANION_SLOT")
    for name in ([f"character-{slot}.txt"] if slot else []) + ["character.txt"]:
        try:
            text = open(os.path.join(HOME, name), encoding="utf-8").read()
        except OSError:
            continue
        m = re.search(r"^faction: (\w+)", text, re.M)
        if m:
            return m.group(1)
    return None


def house():
    """The auction house a tool reads unless told another: the faction played last's."""
    played = faction()
    if not played:
        sys.exit("no character exported yet, so no house is the player's: pass the house (Horde, Alliance or Neutral)")
    return played


def lacking():
    """Each requirement (tools/requirements.txt) no package in reach provides."""
    import importlib.metadata
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "requirements.txt")
    wanted = [line.strip() for line in open(path, encoding="utf-8") if line.strip() and not line.startswith("#")]
    out = []
    for name in wanted:
        try:
            importlib.metadata.version(name)
        except importlib.metadata.PackageNotFoundError:
            out.append(name)
    return out


if __name__ == "__main__" and sys.argv[1:] == ["packages"]:
    print(PACKAGES)
    print(*lacking())
