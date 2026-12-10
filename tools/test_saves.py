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
        b'WowCompanionMarketDB = { ["trades"] = { ["Tester"] = { { ["at"] = 10, ["note"] = "' + cut
        + br'\124\226\134\146\0007\12\255\a\b\f\n\r\t\v\\\"\'\q' + b'\\\r\nend" } } } }'
    )
    with patch.object(saves.game, "client", return_value=client):
        snapshot = saves.saved("Market")
        assert snapshot.path == folder / "Market.lua"
        assert saves.records(snapshot) == [
            {"at": 10, "note": "�|→\x007\f�\a\b\f\n\r\t\v\\\"'q\nend"}
        ]

    broken_saves = (
        r'DB = {"\256"}', 'DB = {["gold"]=123,', 'DB = {["gold" = 123}',
        'DB = {1 2}', 'DB = {1, junk}', 'DB = {[nil]=2}', 'DB = {1e999}',
        'GoldDB = {["gold"]=123} OtherDB = {',
    )
    for broken in broken_saves:
        path = folder / "Incomplete.lua"
        path.write_text(broken, encoding="utf-8")
        try:
            saves.read(path)
        except ValueError:
            continue
        raise AssertionError("accepted incomplete or malformed save: " + broken)
