"""Read the game's byte strings from a save through the offline trade reader."""
import sys
import tempfile
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import saves

with tempfile.TemporaryDirectory() as client:
    folder = Path(client, "WTF", "Account", "Test", "SavedVariables")
    folder.mkdir(parents=True)
    cut = "→".encode()[:2]
    (folder / "Market.lua").write_bytes(
        b'DB = { ["trades"] = { ["Tester"] = { { ["at"] = 10, ["note"] = "' + cut
        + br'\124\226\134\146\0007\12\255\a\b\f\n\r\t\v\\\"\'\q' + b'\\\r\nend" } } } }'
    )
    with patch.object(saves.game, "client", return_value=client):
        assert saves.records(saves.saved("Market")) == [
            {"at": 10, "note": "�|→\x007\f�\a\b\f\n\r\t\v\\\"'q\nend"}
        ]

try:
    saves.lua_table(r'{"\256"}', 0)
except ValueError:
    pass
else:
    raise AssertionError("Lua refuses a decimal escape above 255")

for broken in ('{["gold"]=123,', '{["gold" = 123}', '{1 2}', '{1, junk}'):
    try:
        saves.lua_table(broken, 0)
    except ValueError:
        continue
    raise AssertionError("accepted incomplete or malformed save: " + broken)
