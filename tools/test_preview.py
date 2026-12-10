"""What tools/preview.py shows live of a file's change, and what it says needs a reload
(python -I tools/test_preview.py): a literal value a global path reaches is a patch, anything else
changed is listed by its lines; Style.lua's own aliases resolve."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import preview  # noqa: E402

BASE = """local Style = {}
WC.Style = Style
local S = WC.Style
local SIZE = 20
Style.NAME = { 0.78, 0.69, 0.53 }
S.CHIP_H = 24
local TILE = { h = 108 }
function Style.Part(parent)
	return SIZE
end
Other.Value = "a"
"""


def check(new, patches, lines):
    got = preview.changes(BASE, new)
    assert got == (patches, lines), (got, patches, lines)


def main():
    check(BASE, [], [])
    # a colour: a patch on the global path Style stands for, nothing else
    check(BASE.replace("0.78, 0.69", "0.30, 0.90"), [("WC.Style.NAME", "{ 0.30 , 0.90 , 0.53 }")], [])
    # through the other alias, a new field, a removed one, a string on a global table
    check(BASE.replace("S.CHIP_H = 24", "S.CHIP_H = 26\nStyle.NEW = { a = { -1, true } }").replace('Other.Value = "a"\n', ""),
          [("Other.Value", None), ("WC.Style.CHIP_H", "26"), ("WC.Style.NEW", "{ a = { - 1 , true } }")], [])
    # a local, a function's body, a local table: not live, said by line
    check(BASE.replace("local SIZE = 20", "local SIZE = 22"), [], [(4, 4)])
    check(BASE.replace("\treturn SIZE", "\treturn SIZE + 1"), [], [(9, 9)])
    check(BASE.replace("h = 108", "h = 110"), [], [(7, 7)])
    # a value that is not a literal (a call) is code
    check(BASE.replace("S.CHIP_H = 24", "S.CHIP_H = math.floor(24.5)"), [], [(6, 6)])
    # every file of ours reads (no token the lexer misses), and its own change is none
    for folder in ("WowCompanion", "WowCompanion_Agent"):
        for name in ("Style.lua", "Window.lua"):
            path = os.path.join(preview.ROOT, "addon", folder, name)
            if os.path.exists(path):
                text = open(path, encoding="utf-8").read()
                assert preview.changes(text, text) == ([], []), path
    print("preview: values patched, the rest said by line")


if __name__ == "__main__":
    main()
