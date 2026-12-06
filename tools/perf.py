"""How fast our Lua is, read live through the strip (addon/WowCompanion/Perf.lua).

    python -I tools/perf.py [report] [--spikes n]   per-addon times, spans, spikes
    python -I tools/perf.py reset                   clear the spans and spikes
    python -I tools/perf.py bench '<lua function>' [n]   time one function, n runs

Needs the companion running."""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from taint_audit import send  # noqa: E402
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)

PAGE = 6000


def report(spikes):
    total = int(send("WC.Perf.last = WC.Perf.Text(%d) WowCompanion_Strip.Send(tostring(#WC.Perf.last))" % spikes))
    text = ""
    for at in range(1, total + 1, PAGE):
        text += send("WowCompanion_Strip.Send(WC.Perf.last:sub(%d, %d))" % (at, at + PAGE - 1))
    print(text)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("what", nargs="?", default="report", choices=["report", "reset", "bench"])
    p.add_argument("fn", nargs="?")
    p.add_argument("n", nargs="?", type=int, default=20)
    p.add_argument("--spikes", type=int, default=30)
    a = p.parse_args()
    if a.what == "reset":
        print(send("WC.Perf.Reset() WowCompanion_Strip.Send('reset')"))
    elif a.what == "bench":
        if not a.fn:
            sys.exit("bench needs a Lua function, e.g. 'function() WC.AuctionPlan() end'")
        print(send("WowCompanion_Strip.Send(WC.Perf.Bench(%s, %d))" % (a.fn, a.n), 60))
    else:
        report(a.spikes)


if __name__ == "__main__":
    main()
