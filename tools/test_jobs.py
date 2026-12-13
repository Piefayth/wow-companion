"""Property tests for the window's model (addon/WowCompanion_Agent/JobsModel.lua).

    python tools/guard.py tools/test_jobs.py [runs] [seed]      (needs `pip install lupa`)

The model runs under Lua 5.1 (LuaJIT, as the game's). A simulated PC plays the
companion's rules (src/jobs.rs, docs/proposals/ledger.md): a clip let go is a
job at once, named to the game by `heard`; clips let go within 1.5 s join;
Whisper takes 0.3-12 s; a clip that held nothing fails its job with an error
line; one request runs per conversation and queued ones run together; Send now
interrupts the run (its jobs stay running and join the next run, with the
queued ones); cancels race replies; every conversation line is numbered. The
channel to the game delays (0.3-4 s), reorders and repeats every message; the
strip back to the PC delays and drops commands.

After each random schedule runs to quiet, these must hold:
  1. converged: every job the window knows has the PC's state
  2. nothing still shown as being heard
  3. a cancel hits only its own job: every job the PC cancelled was one you
     cancelled
  4. each numbered line is applied exactly once, also across a reload: a new
     model on the same saved tables, the mailbox replaying every line
  5. shown working exactly while the PC runs a job of the conversation, and a
     finished run's end word is the PC's: answered, failed or cancelled

And one schedule by hand, the heartbeat's (`heartbeat`): while the companion is not
heard a running job reads `away` with no progress or seconds and takes no press; heard
again its progress shows; a job that ends while it is not heard shows its end.
"""
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
MODEL = os.path.join(HERE, "..", "addon", "WowCompanion_Agent", "JobsModel.lua")
RANK = {"hearing": 0, "queued": 1, "running": 2, "answered": 3, "cancelled": 3, "failed": 3}


class Sim:
    def __init__(self, rng):
        self.rng = rng
        self.t = 0.0
        self.events = []
        self.seq = 0
        self.jobs = {}
        self.next_id = 1_000_000
        self.numbers = {}  # slot -> last line number
        self.applied = {}  # (slot, n) -> times applied
        self.asked = set()  # jobs you cancelled
        self.problems = []
        self.lua = luagame.runtime()
        self.lua.execute("WC = {}")
        self.model = self.lua.execute(open(MODEL, encoding="utf-8").read())
        self.sent = []  # every numbered line, as the mailbox would replay it
        sim = self

        def command(verb, slot, ident):
            sim.later(sim.rng.uniform(500, 2000), lambda: sim.pc_command(verb, slot, int(ident)), drop=0.25)

        self.deps = self.lua.table_from({"now": lambda: sim.t, "wall": lambda: 1.79e12 + sim.t,
                                         "heard": lambda: True, "command": command,
                                         "store": self.lua.table(), "lines": self.lua.table(),
                                         "changed": lambda: None})
        self.m = self.model.new(self.deps)

    def reload(self):
        self.m = self.model.new(self.deps)
        for msg in self.sent:
            self.game_receive(msg)

    def later(self, delay, fn, drop=0.0):
        if self.rng.random() < drop:
            return
        self.seq += 1
        self.events.append((self.t + delay, self.seq, fn))

    def run(self, until):
        while True:
            self.events.sort()
            if not self.events or self.events[0][0] > until:
                break
            t, _, fn = self.events.pop(0)
            self.t = max(self.t, t)
            fn()
        self.t = until

    # PC -> game: delayed, reordered, sometimes repeated, never lost
    def send(self, msg):
        for _ in range(2 if self.rng.random() < 0.15 else 1):
            self.later(self.rng.uniform(300, 4000), lambda msg=msg: self.game_receive(msg))

    def line(self, slot, **fields):
        self.numbers[slot] = self.numbers.get(slot, 0) + 1
        msg = dict(kind="log", slot=slot, n=self.numbers[slot], **fields)
        self.sent.append(msg)
        self.send(msg)

    def game_receive(self, msg):
        t = self.lua.table_from({k: (self.lua.table_from([self.lua.table_from(e) for e in v]) if k == "list" else v)
                                 for k, v in msg.items()})
        if msg["kind"] == "log" and not self.m.Hold(self.m, msg["slot"], msg["n"]):
            return
        if msg["kind"] == "log":
            key = (msg["slot"], msg["n"])
            self.applied[key] = self.applied.get(key, 0) + 1
        self.m.Apply(self.m, t)

    def new_id(self):
        # ids are wall-clock ms, as the PC's are: a reload keeps a day of them
        self.next_id = max(self.next_id + 1, int(1.79e12 + self.t))
        return self.next_id

    def speak(self, slot):
        join = [j for j in self.jobs.values() if j["slot"] == slot and j["state"] == "hearing"
                and self.t - j["last"] <= 1500]
        if join:
            job = join[0]
        else:
            jid = self.new_id()
            job = {"id": jid, "slot": slot, "state": "hearing", "clips": 0, "last": self.t}
            self.jobs[jid] = job
            self.send({"kind": "heard", "job": jid, "slot": slot, "state": "hearing"})
        job["clips"] += 1
        job["last"] = self.t
        self.later(self.rng.uniform(300, 12000), lambda: self.words(job))

    def words(self, job):
        job["clips"] -= 1
        if job["state"] != "hearing" or job["clips"] > 0:
            return
        self.later(500, lambda: self.gathered(job))

    def gathered(self, job):
        if job["state"] != "hearing" or job["clips"] > 0:
            return
        if self.rng.random() < 0.15:
            # the clip held nothing: its job fails, with why (src/main.rs)
            job["state"] = "failed"
            self.line(job["slot"], who="error", text="nothing heard", job=job["id"], state="failed")
            return
        running = any(j["state"] == "running" and j["slot"] == job["slot"] for j in self.jobs.values())
        job["state"] = "queued" if running else "running"
        self.line(job["slot"], who="you", job=job["id"], state=job["state"])
        if not running:
            self.start([job])

    def start(self, batch):
        self.runs = getattr(self, "runs", 0) + 1
        run = self.runs
        for j in batch:
            j["state"] = "running"
            j["run"] = run
            j.pop("interrupted", None)
            self.send({"kind": "progress", "slot": j["slot"], "job": j["id"], "state": "running",
                       "started": True, "text": "thinking"})
        self.later(self.rng.uniform(2000, 15000), lambda: self.answer(batch[0]["slot"], [j["id"] for j in batch], run))

    def answer(self, slot, ids, run):
        # an interrupted run ends without a word: the next run took its jobs
        live = [i for i in ids if self.jobs[i]["state"] == "running" and self.jobs[i].get("run") == run]
        for i in live:
            self.jobs[i]["state"] = "answered"
        if live:
            self.line(slot, who="claude", job=live[0], state="answered",
                      list=[{"job": i, "slot": slot, "state": "answered"} for i in live])
        self.next_run(slot)

    def next_run(self, slot):
        queued = [j for j in self.jobs.values() if j["slot"] == slot and j["state"] == "queued"]
        held = [j for j in self.jobs.values() if j["slot"] == slot and j["state"] == "running"]
        if queued and all(j.get("interrupted") for j in held):
            self.start(sorted(held + queued, key=lambda j: j["id"]))

    def pc_command(self, verb, slot, ident):
        job = self.jobs.get(ident)
        if not job:
            return
        if verb == "now":
            # src/requests.rs cancel_request: only a queued job's press counts
            if job["state"] == "queued":
                for j in self.jobs.values():
                    if j["slot"] == slot and j["state"] == "running":
                        j["interrupted"] = True
                self.send({"kind": "ack", "verb": "now", "slot": slot, "job": ident})
                self.later(self.rng.uniform(100, 800), lambda: self.next_run(slot))
            else:
                self.send({"kind": "stopped", "slot": slot, "list": [{"job": ident, "slot": slot, "state": job["state"]}]})
            return
        if RANK[job["state"]] < 3:
            job["state"] = "cancelled"
            job["cancelled"] = True
        self.send({"kind": "stopped", "slot": slot, "list": [{"job": ident, "slot": slot, "state": job["state"]}]})
        self.next_run(slot)

    # the player presses X on something the window shows as live
    def press_cancel(self):
        live = [j for j in self.m.Ordered(self.m).values() if j.state in ("hearing", "queued", "running") and not j.cancel]
        if not live:
            return
        j = self.rng.choice(live)
        self.asked.add(int(j.id))
        self.m.CancelJob(self.m, j.id)

    # the player presses Send now on a queued message the window offers it for
    def press_now(self):
        offered = [j for j in self.m.Ordered(self.m).values() if j.state == "queued" and not j.cancel
                   and not j.sending and self.m.Running(self.m, j.slot)]
        if offered:
            self.m.SendNow(self.m, self.rng.choice(offered).id)

    # what the window shows working, sampled while it runs, against the PC
    def watch(self):
        for slot in ("", "l1"):
            _, work = self.m.Work(self.m, slot)
            if work:
                key = frozenset(int(i) for i in work.ids.values())
                self.shown.setdefault(slot, set()).add(key)

    def check(self):
        p = self.problems
        for jid, job in self.jobs.items():
            g = self.m.Job(self.m, jid)
            if g is not None and g.state != job["state"]:
                p.append(f"1 job {jid}: window {g.state}, PC {job['state']}")
        for slot in ("", "l1"):
            n = len(list(self.m.Hearing(self.m, slot).values()))
            if n:
                p.append(f"2 {n} job(s) still shown as heard in {slot or 'main'}")
        for jid, job in self.jobs.items():
            if job.get("cancelled") and jid not in self.asked:
                p.append(f"3 job {jid} cancelled but never pressed")
        for key, n in self.applied.items():
            if n != 1:
                p.append(f"4 line {key} applied {n} times")
        for slot, top in self.numbers.items():
            for n in range(1, top + 1):
                if (slot, n) not in self.applied:
                    p.append(f"4 line {(slot, n)} never applied")
        for slot in ("", "l1"):
            _, work = self.m.Work(self.m, slot)
            pc = any(j["slot"] == slot and j["state"] == "running" for j in self.jobs.values())
            if (work is not None) != pc:
                p.append(f"5 {slot or 'main'}: window working={work is not None}, PC running={pc}")
            for ids in getattr(self, "shown", {}).get(slot, ()):
                word = self.m.EndOf(self.m, self.lua.table_from(list(ids)))
                states = {self.jobs[i]["state"] for i in ids if i in self.jobs}
                want = {"answered": {"answered", "too late"}, "failed": {"failed"}, "cancelled": {"cancelled"}}
                if word is None or not any(word in want[s] for s in states if s in want):
                    p.append(f"5 {slot or 'main'}: a run of {sorted(ids)} ended {word}, PC {sorted(states)}")
        return p


def one(seed):
    rng = random.Random(seed)
    s = Sim(rng)
    t = 0.0
    for _ in range(rng.randint(2, 7)):
        t += rng.choice([rng.uniform(300, 1400), rng.uniform(1600, 4000), rng.uniform(4000, 20000)])
        slot = rng.choice(["", "", "l1"])
        s.later(t - s.t, lambda slot=slot: s.speak(slot))
        if rng.random() < 0.5:
            s.later(t - s.t + rng.uniform(100, 6000), s.press_cancel)
        for _ in range(3):
            s.later(t - s.t + rng.uniform(100, 15000), s.press_now)
    s.shown = {}
    step = 0.0
    while step < t + 90000:
        step += 200
        s.run(step)
        s.m.Tick(s.m)
        s.watch()
    s.reload()
    return s.check()


def heartbeat():
    """The companion's heartbeat decides what a live job shows (JobsModel's Heard)."""
    lua = luagame.runtime()
    lua.execute("WC = {}")
    model = lua.execute(open(MODEL, encoding="utf-8").read())
    state = {"heard": False, "t": 0.0, "drawn": []}
    deps = lua.table_from({"now": lambda: state["t"], "wall": lambda: 1.79e12 + state["t"],
                           "heard": lambda: state["heard"],
                           "command": lambda verb, slot, ident: state["drawn"].append(verb),
                           "store": lua.table(), "lines": lua.table(), "changed": lambda: None})
    m = model.new(deps)
    p = []
    job = 1_790_000_000_000
    m.Apply(m, lua.table_from({"kind": "progress", "slot": "", "job": job, "state": "running",
                               "text": "reading the bags", "since": 30}))
    hearing, work = m.Work(m, "")
    if hearing is not None or work is None or not work.away or work.text is not None or work.since is not None:
        p.append("unheard: a running job should read away, with no words or seconds")
    elif list(work.ids.values()) != [job]:
        p.append(f"unheard: away holds {list(work.ids.values())}, wanted [{job}]")
    m.CancelJob(m, job)
    state["t"] += 20000
    m.Tick(m)
    if state["drawn"] or m.Job(m, job).cancel:
        p.append(f"unheard: a cancel was taken ({state['drawn']})")
    state["heard"] = True
    _, work = m.Work(m, "")
    if work is None or work.away or work.text != "reading the bags":
        p.append("heard again: the run's progress should show")
    state["heard"] = False
    m.Apply(m, lua.table_from({"kind": "log", "slot": "", "job": job, "state": "answered"}))
    _, work = m.Work(m, "")
    if work is not None or m.EndOf(m, lua.table_from([job])) != "answered":
        p.append("unheard: a job that ended should show its end")
    return p


def previews():
    lua = luagame.runtime()
    lua.execute("WC = {}")
    lua.execute(open(MODEL, encoding="utf-8").read())
    lua.execute(r"""
        local store, lines, demand, changed = {}, {}, {}, 0
        local panel, resync = nil, 0
        local deps = {store=store, lines=lines, now=function() return 0 end, wall=function() return 0 end,
            heard=function() return true end, changed=function() changed=changed+1 end,
            demand=function(running) demand[#demand+1]=running end,
            panel=function(_, spec) panel=spec end, resync=function() resync=resync+1 end}
        local m = WC.JobsModel.new(deps)
        local function view(round, revision, attempt, slot, lead)
            return m:Preview({slot=slot or "",lead=lead or 10,attempt=attempt or 1,round=round,revision=revision,
                kind=0,caption="editing"})
        end
        local function start(id, attempt)
            return {kind="progress",started=true,text="thinking",state="running",slot="",lead=10,attempt=attempt,job=id}
        end
        m:Apply({kind="you",job=12,state="queued",slot=""})
        assert(m:StatusOf(m:Job(12))=="queued")
        assert(not view(0,1))
        m:Apply(start(10,1))
        m:Apply(start(12,1))
        assert(not m:StatusOf(m:Job(12)) and not m:StatusOf(m:Job(10)))
        assert(#demand==3 and not demand[1] and demand[2] and demand[3])
        local before = changed
        assert(not view(0,1,1,"l2") and not view(0,1,1,"",12))
        assert(view(0,5) and not view(0,4) and not view(0,5) and view(1,1) and not view(0,99))
        local _, work=m:Work("")
        assert(work.text=="editing" and #work.ids==2 and work.view.revision==1)
        local function chat(revision, offset, text, total)
            return m:Preview({kind=1,slot="",lead=10,attempt=1,round=1,revision=revision,offset=offset,total=total or offset+#text,text=text})
        end
        assert(not chat(1,3,"gap") and resync==1)
        assert(chat(1,0,"abc") and chat(1,3,"def") and not chat(1,3,"def"))
        assert(not chat(2,8,"gap") and not chat(2,6,"orphan") and resync==2)
        assert(chat(2,0,"new") and not chat(1,0,"old") and chat(3,3,"er"))
        assert(m:Job(10).reply.text=="newer" and m.views[""].caption=="editing")
        local function page(rev, spec)
            return m:Preview({kind=2,slot="",lead=10,attempt=1,revision=rev,spec=spec})
        end
        assert(page(1,{title="First"}) and panel.title=="First")
        assert(page(2,nil) and not panel and not page(1,{}))
        assert(page(3,{title="Second"}) and m:Job(10).reply.text=="newer")
        assert(store.jobs[10].reply.text=="newer" and not store.jobs[10].prefix and not store.jobs[10].panelDraft)
        assert(changed==before and not next(lines) and store.jobs[10].text=="thinking")
        assert(not store.jobs[10].preview and not store.jobs[10].revision and m:Job(10).text=="thinking")
        assert(m:Preview(nil) and not m:Preview(nil) and not panel and not next(m.drafts) and view(1,1) and view(1,2))
        assert(m:Job(10).reply.text=="newer" and not chat(2,0,"old"))
        local fallback={kind="progress",slot="",job=10,lead=10,attempt=1,round=1,revision=3,text="reading"}
        m:Apply(fallback)
        assert(not next(m.views) and view(1,3) and view(1,4))
        m:Apply(fallback)
        assert(m.views[""] and store.jobs[10].text=="reading")
        m=WC.JobsModel.new(deps)
        assert(not next(m.views) and view(1,3) and view(1,5))
        assert(m:Job(10).reply.text=="newer" and not next(m.drafts))
        assert(not chat(2,0,"old") and not chat(4,5," orphan") and resync==3)
        assert(not chat(4,0,"new",9) and m:Job(10).reply.text=="newer")
        assert(chat(4,3,"er t",9) and m:Job(10).reply.text=="newer t")
        assert(not chat(5,0,"replaced",9) and m:Job(10).reply.text=="newer t")
        m=WC.JobsModel.new(deps)
        assert(m:Job(10).reply.text=="newer t" and not next(m.drafts))
        assert(not chat(5,0,"rep",9) and chat(5,3,"lacing") and m:Job(10).reply.text=="replacing")
        assert(chat(6,0,"") and m:Job(10).reply.text=="")
        assert(chat(7,0,"one") and view(2,1) and not store.jobs[10].reply)
        assert(m:Preview({kind=1,slot="",lead=10,attempt=1,round=2,revision=2,offset=0,total=3,text="two"}))
        m:Apply({kind="progress",slot="",job=10,lead=10,attempt=1,round=3,revision=1,text="next"})
        assert(not store.jobs[10].reply and not chat(8,0,"old"))
        assert(m:Preview({kind=1,slot="",lead=10,attempt=1,round=3,revision=2,offset=0,total=4,text="last"}))
        m:Mail({start(10,2),start(12,2)})
        assert(not store.jobs[10].reply and not m:Job(10).reply)
        m:Apply(start(10,1))
        assert(not next(m.views) and not view(2,1) and view(0,1,2))
        local ending={slot="",list={{job=10,state="answered"},{job=12,state="answered"}}}
        assert(m:Closing(ending)==10 and not view(0,2,2))
        local _, closing=m:Work("")
        assert(not closing and not next(m.views))
        m:Apply(ending)
        assert(not demand[#demand] and not view(0,3,2))
        m:Apply(start(10,3))
        assert(not m:Running(""))
    """)


def main():
    previews()
    sim = Sim(random.Random(0))
    m = sim.m
    receipt = sim.lua.table_from(dict(kind="read", key="1", job=123, slot="l1"))
    m.Apply(m, receipt)
    assert m.Job(m, 123) is None
    receipt.accepted = True
    m.Apply(m, receipt)
    assert m.Job(m, 123).state == "queued" and not m.Running(m, "l1")
    m.Apply(m, sim.lua.table_from(dict(kind="progress", job=123, slot="l1", state="running")))
    m.Apply(m, receipt)
    assert m.Running(m, "l1")

    problems = heartbeat()
    for line in problems:
        print("heartbeat:", line)
    runs = int(sys.argv[1]) if len(sys.argv) > 1 else 500
    base = int(sys.argv[2]) if len(sys.argv) > 2 else 1
    failed = 0
    for seed in range(base, base + runs):
        failures = one(seed)
        if failures:
            failed += 1
            if failed <= 8:
                print(f"seed {seed}:")
                for line in failures:
                    print("   ", line)
    print(f"{runs - failed}/{runs} schedules held every invariant; the heartbeat's "
          + ("failed" if problems else "held"))
    sys.exit(1 if failed or problems else 0)


if __name__ == "__main__":
    main()
