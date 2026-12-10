"""The Places solver on a simulated world with ground truth, the small fast case
(tools/sim_places.py --test: 15 minutes of a city walk; the full table by hand with
python -I tools/guard.py tools/sim_places.py [seed] [minutes])."""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import sim_places  # noqa: E402

if __name__ == "__main__":
    sim_places.main(["--test"])
