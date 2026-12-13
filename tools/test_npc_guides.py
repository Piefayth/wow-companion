"""Check saved NPC guides against every shipped observation, without a player journal.

    python -I tools/guard.py tools/test_npc_guides.py

These are guide round trips and local flight contacts, not a promise that
every floor is known or that every character can walk to every NPC.
"""
from pathlib import Path
import csv
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).parent))
from audit_npc_guides import audit, HEADER, review
from audit_service_approach import runtime


if __name__ == "__main__":
    lua = runtime(False)
    flights = list(lua.globals().flights().values())
    assert flights, "no flight controls loaded"
    for r in flights:
        assert r[4] == "walk", (r[1], r[2], r[4])
    rows = audit(lua, transport_only=True)
    tested = {(r[0], r[2]) for r in rows if r[3] == "flight" and r[6] == "3D"}
    missing = {(r[1], r[2]) for r in flights} - tested
    assert not missing, f"missing flight guide evidence: {sorted(missing)}"
    print(len(flights), "flight contacts;", sum(bool(r[6]) for r in rows), "spot/role reloads")
    with tempfile.TemporaryDirectory() as folder:
        prior = Path(folder) / "controls.csv"
        good = (1, "A", 1, "bank", "personal", "reachable", "3D", 1.0, 2.0)
        edge = (1, "A", 1, "bank", "personal", "boundary", "XY", 1.0, 2.0)
        with prior.open("w", newline="") as f:
            csv.writer(f).writerows([HEADER, good, edge])
        assert not review(prior, [edge, good])
        assert not review(prior, [good, good])
        assert len(review(prior, [edge, edge])) == 3
        assert len(review(prior, [edge])) == 2
