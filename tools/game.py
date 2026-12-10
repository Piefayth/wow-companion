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
    game.DATA        # the player's data, player/: every tool's path to it starts here (from a
                     # worktree, the main checkout's, read only: a write there is refused loudly)
    game.UI_SOURCE   # Blizzard's UI source for this build (docs/wow-ui-source), or None
    game.companion() # the companion's exe a tool runs (`strip --send` reaches the running one through it)
    game.money(31046)     # "3g10s46c": every money value a tool says, its coins named (310 is "3s10c")
    game.copper("3s10c")  # 310: money words read back, the way an agent writes them

Money is said one way by every tool and by the game's own text for the agents (Market's
Coins.lua's `WC.Trade.Coins`, held to this by tools/test_money_words.py): bare copper read 100 times
too high, 2026-12-05. A table's column of plain copper says so in its name (`_copper`).

And this PC's Python packages for the tools (tools/requirements.txt, checked by
tools/test_requirements.py), in PACKAGES (python/<version> in the companion's folder, HOME), which
importing game puts on the path: a tool imports game before any of them. The setup
window installs them there (pip --target): `python -I`, which every tool runs under,
never reads the user's own site-packages, where `pip install --user` puts them.

    python -I tools/game.py packages    PACKAGES, then each requirement not in reach
"""
import math
import os
import re
import sys

_TOOLS = os.path.dirname(os.path.abspath(__file__))
if _TOOLS not in sys.path:
    sys.path.insert(0, _TOOLS)
import guard  # noqa: E402, F401 (every tool contained: a memory limit and below-normal priority)

HOME = os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion")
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
CHECKOUT = _checkout(_ROOT)
UI_SOURCE = next((p for p in (os.path.join(r, "docs", "wow-ui-source") for r in (_ROOT, _checkout(_ROOT)))
                  if os.path.isdir(os.path.join(p, "Interface"))), None)
UI_SOURCE_MISSING = ("Blizzard's UI source is not cloned: git clone --depth 1 -b forever "
                     "https://github.com/Gethe/wow-ui-source docs/wow-ui-source (in the main checkout)")


def companion():
    """The companion's exe for a tool's command (`strip --send` puts its ask through the running
    companion, whichever exe asks): the checkout's own build, else the main checkout's (a worktree
    builds none), else the newest running copy's."""
    for root in (_ROOT, CHECKOUT):
        for build in ("release", "debug"):
            exe = os.path.join(root, "target", build, "wow-companion.exe")
            if os.path.exists(exe):
                return exe
    base = os.path.join(HOME, "bin")
    exes = [os.path.join(base, d, f) for d in (os.listdir(base) if os.path.isdir(base) else []) if d.startswith("companion-")
            for f in os.listdir(os.path.join(base, d)) if f.startswith("companion-") and f.endswith(".exe")]
    if not exes:
        sys.exit("no companion found: build it, or start it once")
    return max(exes, key=os.path.getmtime)


def rel(path, root):
    """path relative to root when it lies under root, else whole: the player's data read from a worktree
    lies outside the worktree, maybe on another drive, where a relative path does not exist
    (os.path.relpath across drives raised, and luacheck stopped, 2026-12-05)."""
    whole, base = os.path.abspath(path), os.path.abspath(root)
    if os.path.normcase(whole) == os.path.normcase(base) or os.path.normcase(whole).startswith(os.path.normcase(base) + os.sep):
        return os.path.relpath(whole, base)
    return whole


# the data folder's name, in a checkout and in the main one
FOLDER = "player"


def data_dir(root):
    """The player's data for a checkout at root: (its player/, False); a worktree with none (player/ is
    never tracked, it lives in the main checkout) reads the main checkout's: (that one, True), read only."""
    own = os.path.join(root, FOLDER)
    main = _checkout(root)
    if os.path.isdir(own) or os.path.normcase(main) == os.path.normcase(root):
        return own, False
    return os.path.join(main, FOLDER), True


def guard(data):
    """Refuse, in this process, every write under data: a file opened to write, made, moved, removed.
    Python's audit hooks see every such call of every tool, so no write of one slips past."""
    root = os.path.normcase(os.path.abspath(data))

    def under(path):
        if isinstance(path, int):
            return False
        p = os.path.normcase(os.path.abspath(os.fsdecode(path)))
        return p == root or p.startswith(root + os.sep)

    def refuse(path):
        raise PermissionError("the player's data (%s) is the main checkout's, read from a worktree: never written "
                              "here; write it from the main checkout (%s)" % (data, os.fsdecode(path)))

    writing = os.O_WRONLY | os.O_RDWR | os.O_APPEND | os.O_CREAT | os.O_TRUNC

    def hook(event, args):
        if event == "open":
            path, mode, flags = args
            if under(path) and ((mode and any(c in mode for c in "wax+")) or (mode is None and flags & writing)):
                refuse(path)
        elif event in ("os.remove", "os.rmdir", "os.mkdir", "os.truncate", "os.chmod", "shutil.rmtree", "os.utime"):
            if args and under(args[0]):
                refuse(args[0])
        elif event == "os.rename":
            if under(args[0]) or under(args[1]):
                refuse(args[0])
    sys.addaudithook(hook)


# the player's data (src/data.rs): a git repository of its own, which the companion commits after
# every agent run and the watcher every 5 minutes; read only from a worktree (its writes are the main
# checkout's, where the companion commits them)
DATA, DATA_READ_ONLY = data_dir(_ROOT)
if DATA_READ_ONLY:
    guard(DATA)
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


def money(copper):
    """Copper as coins, each named: 31046 "3g10s46c", 310 "3s10c", 50000 "5g", 0 "0c", -310
    "-3s10c"; a fraction rounds to the nearest copper, a half up (as Coins.lua's)."""
    c = math.floor(copper + 0.5)
    sign, c = ("-" if c < 0 else ""), abs(c)
    g, s, k = c // 10000, c // 100 % 100, c % 100
    out = (f"{g}g" if g else "") + (f"{s}s" if s else "")
    return sign + out + (f"{k}c" if k or not out else "")


MONEY = re.compile(r"(-?)(?=\d+[gsc])(?:(\d+)g)?(?:(\d+)s)?(?:(\d+)c)?$")


def copper(words):
    """Money words read back as copper ("3s10c" 310, "1g" 10000), or None when they are not
    money: a bare number is not, it names no coin."""
    m = MONEY.match(words.strip())
    if not m:
        return None
    sign, g, s, k = m.groups()
    return (-1 if sign else 1) * (int(g or 0) * 10000 + int(s or 0) * 100 + int(k or 0))


def lacking():
    """Each requirement (tools/requirements.txt) no package in reach provides."""
    import importlib.metadata
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "requirements.txt")
    wanted = [line.strip() for line in open(path, encoding="utf-8") if line.strip() and not line.startswith("#")]
    out = []
    for spec in wanted:
        name = re.split(r"[<>=!~;\s\[]", spec, 1)[0]
        try:
            importlib.metadata.version(name)
        except importlib.metadata.PackageNotFoundError:
            out.append(name)
    return out


if __name__ == "__main__" and sys.argv[1:] == ["packages"]:
    print(PACKAGES)
    print(*lacking())
