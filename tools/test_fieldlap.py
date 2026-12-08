"""Exercise fieldlap reporting, terrain gradient boundaries, and WC.Arrow.Display in Lua 5.1."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import guard  # noqa: E402, F401
import luagame  # noqa: E402
import test_arrow as ar  # noqa: E402
from nav.fieldlap import report, slope_report, terrain_gradient  # noqa: E402


def main():
    # 1. Schema-1 paired HUD field-lap report
    rows_in = []
    events_in = []
    for leg in range(1, 5):
        t0 = leg * 10.0
        events_in.append(f"{t0:.2f}|{leg}|aim target {leg}")
        rows_in.append(f"{t0 + 0.13:.2f}|{leg}|1|5010|6865|0|0|7|route|0.0|travel|0.2|0.02")
        rows_in.append(f"{t0 + 0.24:.2f}|{leg}|1|5020|6870|0|0|7|arrived|-|arrived|-|0.03")
        events_in.append(f"{t0 + 0.24:.2f}|{leg}|confirmed beside target {leg}")
    rows, out = report(dict(schema=1, result="complete", rows=rows_in, events=events_in))
    assert len(rows) == 8 and len(out) == 17 and sum("no visible needle 1/2" in s for s in out) == 8, out

    # 2. Schema-2 slope report (18 input columns before terrain_degrees and grade_along_motion_degrees)
    slope_rows = [
        "10.0|1|1|100|200|10|0|7|route|0|travel|0|0.02|0|0|0|0|-",
        "10.1|1|1|101|200|10|0|7|route|0|travel|0|0.02|1|0|0|0|-",
        "11.0|3|1|101|200|10|0|7|route|0|travel|0|0.02|0|0|0|0|-",
        "12.0|5|1|101|200|10|0|7|route|0|travel|0|0.02|0|0|0|0|-",
        "13.0|7|1|101|200|10|0|7|route|0|travel|0|0.02|0|0|0|0|-",
    ]
    slope_events = [
        "10.1|1|player ended short",
        "11.0|3|at endpoint",
        "12.0|5|at endpoint",
        "13.0|7|at endpoint",
    ]
    srows, sout = slope_report(dict(schema=2, result="complete", rows=slope_rows, events=slope_events), lambda n, w: (0, 1.22))
    assert sum("at endpoint" in v for v in sout) == 3 and "ended short" in sout[1]
    assert any(r[13] == "1" for r in srows) and all(r[17] == "-" for r in srows)

    # 3. terrain_gradient handles tiny negative floats where n % size rounds to size
    class Grid:
        def __init__(self, val):
            self.val = val
        def __getitem__(self, ij):
            i, j = ij
            assert 0 <= i <= 128 and 0 <= j <= 128, ij
            return self.val

    quads = (Grid(0.0), Grid(0.0), Grid(True), None)
    assert terrain_gradient(-1e-16, -1e-16, quads) == (0.0, 0.0)

    # 4. Run the actual Compass paint and timing code too; At() would do extra work and report an unpainted bearing.
    A = luagame.runtime()
    ar.game(A)
    A.execute((ROOT / "addon/WowCompanion_Nav/Arrow.lua").read_bytes())
    A.execute("""
    function LOAD_TRAVEL() end
    ARROW_FRAME.IsVisible=function(self) return self:IsShown() end
    ARROW_FRAME.GetEffectiveAlpha=function(self) return self.alpha end
    Maps[3010]={name="lab",cont=1,north0=20,west0=40}
    local id,m,a=WC.Arrow.Display();assert(id==nil and a==nil)
    PROVIDED.aim(3010,0,0,"test")
    id,m,a=WC.Arrow.Display();assert(id and a==nil)
    ARROW_FRAME:OnUpdate()
    local live,mode,angle=WC.Arrow.Display();assert(live==id and angle and math.abs(angle-math.atan2(40,20))<0.00001)
    Player.taxi=true; ARROW_FRAME:OnUpdate();assert(select(3,WC.Arrow.Display())==nil)
    PROVIDED.aim(3010,0,0,"test");assert(WC.Arrow.Display()~=id and select(3,WC.Arrow.Display())==nil)
    PROVIDED.release();assert(WC.Arrow.Display()==nil)
    """)
    print("PASS fieldlap reports, gradient boundary, and Companion HUD display.")


if __name__ == "__main__":
    main()
