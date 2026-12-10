"""How fast our Lua is, read live through the strip (addon/WowCompanion/Perf.lua).

    python -I tools/guard.py tools/perf.py [report] [--spikes n]   per-addon times, spans, spikes
    python -I tools/guard.py tools/perf.py startup                 first observed milestones and journal phase costs
    python -I tools/guard.py tools/perf.py plans [n]               the arrow's last n plans (WC.Perf.TraceText)
    python -I tools/guard.py tools/perf.py reset                   clear the spans, spikes and traces
    python -I tools/guard.py tools/perf.py bench '<lua function>' [n]   time one function, n runs

Needs the companion running."""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from taint_audit import send  # noqa: E402

PAGE = 6000


def report(spikes, text="WC.Perf.Text(%d)"):
    total = int(send(("WC.Perf.last = " + text + " WowCompanion_Strip.Send(tostring(#WC.Perf.last))") % spikes))
    text = ""
    for at in range(1, total + 1, PAGE):
        text += send("WowCompanion_Strip.Send(WC.Perf.last:sub(%d, %d))" % (at, at + PAGE - 1))
    print(text)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("what", nargs="?", default="report", choices=["report", "reset", "bench", "startup", "plans"])
    p.add_argument("fn", nargs="?")
    p.add_argument("n", nargs="?", type=int, default=20)
    p.add_argument("--spikes", type=int, default=30)
    a = p.parse_args()
    if a.what == "startup":
        print(send(r"""local a={WC.StartupText and WC.StartupText() or "Startup timing not loaded"}
local log=HarvestChecklist and HarvestChecklist.LoadLog
local r=log and log.read
if r and r.phases then
    a[#a+1]=string.format("Journal %s: %.1f ms elapsed to last slice; %.1f active, %.1f waiting; %d slices, %d yields, peak %.2f ms",
        r.error and "failed" or r.ended and "ready" or "pending",r.wallMS or r.work,r.work,r.waitMS,r.frames,r.yields,r.maxMS)
    local keys={};for phase in pairs(r.phases) do keys[#keys+1]=phase end;table.sort(keys)
    for _,name in ipairs(keys) do local p=r.phases[name]
        a[#a+1]=string.format("  %s: %.2f ms active, %.1f wait, %d yields, peak %.2f ms/slice",
            name,p.ms,p.waitMS,p.yields,p.maxSliceMS)
    end
    if r.error or log.seedError then a[#a+1]=tostring(r.error or log.seedError) end
end
WowCompanion_Strip.Send(table.concat(a,string.char(10)))"""))
    elif a.what == "plans":
        report(int(a.fn or 5), 'WC.Perf.TraceText("plan", %d)')
    elif a.what == "reset":
        print(send("WC.Perf.Reset() WowCompanion_Strip.Send('reset')"))
    elif a.what == "bench":
        if not a.fn:
            sys.exit("bench needs a Lua function, e.g. 'function() WC.AuctionPlan() end'")
        print(send("WowCompanion_Strip.Send(WC.Perf.Bench(%s, %d))" % (a.fn, a.n), 60))
    else:
        report(a.spikes)


if __name__ == "__main__":
    main()
