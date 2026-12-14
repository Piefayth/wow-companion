"""Focused tests for tools/triage.py (SV Doctor, daemon inspection, and mocked live probe)."""
import json
import os
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import triage  # noqa: E402


def main():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        sv = root / "SavedVariables"
        sv.mkdir()
        (sv / "Harvest_Checklist.lua").write_text(
            'HarvestChecklistDB = {\n'
            '["checkpoint"] = {\n'
            '["format"] = 17,\n'
            '["cut"] = 42,\n'
            '["blocks"] = {\n'
            '["places.seenAt"] = {\n'
            '["a"] = "1",\n["b"] = "2",\n'
            '},\n},\n},\n'
            '["checkpointError"] = "none",\n}\n',
            encoding="utf-8",
        )
        (sv / "WowCompanion_Nav.lua").write_text(
            'WowCompanionNavDrops = { ["rows"] = { { ["reason"] = "Off mapped ground" } } }\n',
            encoding="utf-8",
        )
        (sv / "OtherAddon.lua").write_text("OtherDB = { 1, 2, 3 }\n", encoding="utf-8")

        scan = triage.scan_saved_variables(sv)
        names = [f["file"] for f in scan["files"]]
        assert "Harvest_Checklist.lua" in names and "WowCompanion_Nav.lua" in names, names
        assert "OtherAddon.lua" not in names, names
        hc = [f for f in scan["files"] if f["file"] == "Harvest_Checklist.lua"][0]
        assert hc["constants"] > 5 and hc["status"] == "ok", hc

        diag = triage.inspect_saved_diagnostics(sv)
        assert diag["harvest_checklist"]["checkpointCut"] == 42, diag
        assert diag["harvest_checklist"]["checkpointFormat"] == 17, diag
        assert diag["nav_drops"]["count"] == 1 and diag["nav_drops"]["recent"] == ["Off mapped ground"], diag

        cdir = root / "companion"
        cdir.mkdir()
        (cdir / "ledger.json").write_text(json.dumps({"leaders": {}}), encoding="utf-8")
        (cdir / "audit.log").write_text("ok line\nERROR boom\n", encoding="utf-8")
        d = triage.inspect_daemon(cdir)
        assert d["ledger_leaders"] == [], d
        assert d["audit_errors"] == ["ERROR boom"], d

        text = triage.format_human({"daemon": d, "saved_diagnostics": diag, "sv": scan})
        assert "SV DOCTOR" in text and "Harvest_Checklist.lua" in text and "ERROR boom" in text, text

    print("test_triage: ok")


if __name__ == "__main__":
    main()
