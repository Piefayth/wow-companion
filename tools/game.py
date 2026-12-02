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
"""
import os
import re
import sys

SETTINGS = os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion", "settings.toml")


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
    home = os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion")
    slot = os.environ.get("WOW_COMPANION_SLOT")
    for name in ([f"character-{slot}.txt"] if slot else []) + ["character.txt"]:
        try:
            text = open(os.path.join(home, name), encoding="utf-8").read()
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
