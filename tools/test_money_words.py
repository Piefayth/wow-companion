"""The game's Coins.lua and game.money must agree. Rust exercises claim and report prices."""
import os
import sys

TOOLS = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, TOOLS)


def check_formatters(failures):
    import game
    import luagame
    lua = luagame.runtime()
    lua.execute("WC = {} date = os.date")
    lua.execute(open(os.path.join(os.path.dirname(TOOLS), "addon", "WowCompanion_Market", "Coins.lua"),
                     encoding="utf-8").read())
    coins = lua.eval("WC.Trade.Coins")
    for c in [0, 1, 99, 100, 101, 310, 9999, 10000, 10001, 31046, 62046, 1000000, 123456789, -310, -1, 2.5, 99.5,
              -2.5, 0.4, 13759.5]:
        py, lu = game.money(c), coins(c)
        if py != lu:
            failures.append(f"money({c}): tools say {py}, the game {lu}")
        if game.copper(py) != int(__import__("math").floor(c + 0.5)):
            failures.append(f"copper({py!r}) is {game.copper(py)}, not {c}")
    for bare in ("300", "3 10", "3g10", "", "g"):
        if game.copper(bare) is not None:
            failures.append(f"copper({bare!r}) read a bare number as money")


if __name__ == "__main__":
    failures = []
    check_formatters(failures)
    if failures:
        print("\n".join(failures))
        sys.exit(1)
    print("money words: every money value says its coins")
