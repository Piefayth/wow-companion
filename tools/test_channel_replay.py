"""Replay Rust publications and bell effects through WoWSim and real Link, and
the held panels and job ranks through Panel.lua and JobsModel.lua.
WC_REPLAY_TRACES selects the directory written by WC_HARNESS_TRACE.
"""
from __future__ import annotations

import json
import os
import re
import sys
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
sys.path.insert(0, str(TOOLS))

from wowsim.client import WoWSim  # noqa: E402
from wowsim.link import LinkBridge  # noqa: E402

ROOT = TOOLS.parent
TRACES = Path(os.environ.get("WC_REPLAY_TRACES", TOOLS / "channel_traces"))
BELL = re.compile(r"\\g(\d+)-(\d{3})\.wav$")
RECORD = """
REPLAY_APPLIED = REPLAY_APPLIED or {}
local function keep(inbox)
    REPLAY_APPLIED[#REPLAY_APPLIED + 1] = tostring(inbox.text)
end
WC.Link.Handle("notice", keep)
WC.Chat.Line = function(text) keep({text=text}) end
WC.Link.Handle("line", function(m)
    if m.job then
        local model = WC.Jobs.Model()
        assert(model:Job(m.job) and (m.who == "you" or model:Ended(m.job)), "line preceded its job")
    end
    keep({text="l"..m.text:sub(2)})
end)
WC.Link.Handle("status", keep, function() REPLAY_APPLIED[#REPLAY_APPLIED + 1] = false end)
WC.Link.Handle("answer", function(inbox)
    REPLAY_APPLIED[#REPLAY_APPLIED + 1] = tostring(inbox.text) .. "<" .. tostring(inbox.after)
end)
"""
# The main conversation's panel as Panel.lua saved it: its revision, its page's title
# while open (the harness's pages are titled p<id>), and a page its history holds twice
# (false: none; the game keeps one entry a page, its revisions updating it in place).
PANEL = """
local st = WowCompanionPanelsDB and WowCompanionPanelsDB.panels and WowCompanionPanelsDB.panels[""]
if type(st) ~= "table" or not st.rev then return nil end
local top = st.open and st.history[st.active or #st.history]
local pages, twice = {}, false
for _, entry in ipairs(st.history) do
    if pages[entry.page] then twice = entry.page end
    if entry.page then pages[entry.page] = true end
end
return st.rev, top and top.spec and top.spec.title or false, twice
"""


class ReplayBridge(LinkBridge):
    """LinkBridge whose slots read the PC's real Mail.lua bytes and whose bells
    are the ones the PC really rang."""

    def __init__(self) -> None:
        super().__init__()
        self.mail_text = ""
        self.rung: set[tuple[int, int]] = set()
        self.reads = []
        self.false_ring = False
        self.due = None

    def observe(self, text):
        kind, owner, session, count = text.split(" ")
        assert kind == "read"
        self.fact = [owner, int(session), None if count == "?" else int(count)]

    def _run_mail(self) -> None:
        g = self.sim.lua.globals()
        g.WowCompanion_Mail = None
        if self.mail_text:
            self.sim.lua.execute(self.mail_text)

    def load_slot(self) -> None:
        self._run_mail()
        mail = self.sim.lua.globals().WowCompanion_Mail
        current = self._current_loads()
        self.reads.append((self.sim.lua.eval("WC.Link.Slots()")[0], self.due,
                           mail.bell if mail and mail.session == current else None))

    def startup_mail(self) -> None:
        self._run_mail()

    def _py_callbacks(self):
        callbacks = super()._py_callbacks()
        inherited = callbacks["is_sound_playing"]

        def is_sound_playing(handle=None):
            path = self._active_sounds.get(int(handle)) if handle is not None else None
            m = BELL.search(path.replace("/", "\\").lower()) if path else None
            if m:
                self.due = tuple(map(int, m.groups()))
                if self.false_ring:
                    self.false_ring = False
                    return True
                return self.due in self.rung
            return inherited(handle)

        callbacks["is_sound_playing"] = is_sound_playing
        return callbacks


class Client(WoWSim):
    def fire_event(self, event, *args):
        if event == "PLAYER_ENTERING_WORLD":
            self.lua.execute(RECORD)
            self.lua.execute(f"local clock=GetTime local at=clock() GetTime=function() return {self.uptime}+clock()-at end")
        super().fire_event(event, *args)


def replay(trace: list, collision=False):
    bridge = ReplayBridge()
    sim = Client(addons=["WowCompanion", "WowCompanion_Link", "WowCompanion_Window", "WowCompanion_Panels", "WowCompanion_Settings", "WowCompanion_Agent"], link=bridge)
    process = loads = through = delivered = highest = 0
    sent, outcomes, writes = {}, {}, {}
    actions = set()
    status = None
    previous = stale = None
    ended = {}
    published = expected_jobs = []
    problems = []
    prefixes = {"notice": "m", "answer": "n", "action": "a", "line": "l"}

    def destination():
        return (int(sim.lua.globals().WowCompanionLinkDB.loads), process)

    def drain(step, expected):
        nonlocal status, highest, delivered
        got = sim.lua.globals().REPLAY_APPLIED
        sim.lua.execute("REPLAY_APPLIED = {}")
        actual = []
        for i in range(1, len(got)+1):
            if got[i] is False:
                status = None
                continue
            text = str(got[i])
            if text.startswith("s"):
                status = int(text[1:])
                if status < highest:
                    problems.append(f"R3: {text} applied after s{highest}")
                highest = max(status, highest)
                continue
            if "<s" in text:
                text, after = text.split("<s")
                if int(after) > highest:
                    problems.append(f"R4: {text} applied before s{after}")
            if text.startswith("a"):
                if text in actions:
                    problems.append(f"P2: action {text} repeated at {destination()}")
                actions.add(text)
            actual.append(text)
            if not text.startswith("l"):
                delivered += 1
        if actual != expected:
            problems.append(f"R1: {destination()} expected {expected}, applied {actual}")
        if status != step["status"]:
            problems.append(f"R3: {destination()} expected status {step['status']}, saw {status}")
        # R5: the panel the game keeps is the one the mail it read holds, numbered as the
        # panel file numbered it: a page open under its title, a close closed, and each
        # page one history entry
        if step.get("panel") is not None:
            rev, page = step["panel"]
            want = (rev, f"p{page}" if page is not None else False, False)
            saw = tuple(sim.lua.execute(PANEL) or ())
            if saw != want:
                problems.append(f"R5: {destination()} expected panel {want}, Panel.lua has {saw}")

    def poll(step):
        nonlocal through, stale
        bridge.false_ring = step.get("falseRing", False)
        before = len(bridge.reads)
        # Link.lua SLOW starts the sound. ASK checks it on a separate frame.
        sim.tick(0.5, frames=1)
        sim.tick(0.02, frames=1)
        if "quiet" in step:
            if len(bridge.reads) != before:
                problems.append(f"unexpected slot at {destination()}: {bridge.reads[before:]}")
            return
        for _, due, read in bridge.reads[before:]:
            if step["falseRing"]:
                continue
            if stale == due:
                problems.append(f"polled stale ring again at {destination()}")
            if read is None or read == 0:
                if stale or due[1] != 1:
                    problems.append(f"extra stale read at {destination()}")
                stale = due
        want = (step["slot"], (step["set"], step["due"]), step["read"])
        if bridge.reads[before:] != [want]:
            problems.append(f"slot at {destination()}: expected {want}, saw {bridge.reads[before:]}")
        expected = []
        if step["admitted"] and step["read"] is not None:
            while through < step["read"]:
                through += 1
                expected.extend(writes.get((destination(), through), ()))
        drain(step, expected)

    for step in trace:
        if "game" in step:
            what = step["game"]
            previous = bridge.fact
            bridge.fact = None
            if what == "close":
                sim.fire_event("PLAYER_LOGOUT")
                sim.save_variables()
                continue
            loads += 1
            sim.uptime = 2 if collision else loads
            if what == "reload":
                sim.reload(initial_frames=0)
            else:
                process += 1
                sim.lua = None
                sim.boot(initial_frames=0)
            bridge.sample()
            status, through, stale = None, 0, None
            expected_jobs = published
            drain(step, ["l" + text[1:] for text in step["startup"]])
        elif "mail" in step:
            bridge.mail_text = step["mail"]
            published = step.get("ranks", [])
        elif "clear" in step:
            bridge.rung = {r for r in bridge.rung if r[0] != step["clear"] or r[1] <= step["after"]}
        elif "ring" in step:
            bridge.rung.add(tuple(step["ring"]))
        elif "slot" in step or "quiet" in step:
            poll(step)
            if "slot" in step:
                expected_jobs = published
        elif "observed" in step:
            actual = previous if step["delayed"] else bridge.fact
            if actual != step["observed"]:
                problems.append(f"cursor: expected {step['observed']}, saw {actual}")
        elif "sent" in step:
            key = step["sent"]
            name = prefixes[step["kind"]] + str(key)
            if key in sent:
                problems.append(f"R0: duplicate admission {key}")
            sent[key] = ((step["session"], step["process"]), name)
        elif "outcome" in step:
            key, n = step["outcome"], step["write"]
            if key in outcomes:
                problems.append(f"R0: second decision for {key}")
            outcomes[key] = n
            if n is not None:
                where, name = sent[key]
                if where != destination():
                    problems.append(f"F11: {name} admitted at {where} committed at {destination()}")
                events = writes.setdefault((where, n), [])
                if name.startswith("a"):
                    events.append("l" + str(key))
                events.append(name)
        elif "end" in step:
            ended[destination()] = step["end"], through
        # R6 follows the last projection this game actually read, even during
        # session establishment, failed publications and silent refreshes.
        if expected_jobs:
            model = sim.lua.eval("WC.Jobs.Model()")
            for ident, rank in expected_jobs:
                job = model.Job(model, ident)
                saw = model.RANK[job.state] if job else None
                if saw != rank:
                    problems.append(f"R6: {destination()} job {ident} expected rank {rank}, saw {saw}")
    for key, (where, name) in sent.items():
        if key not in outcomes:
            problems.append(f"R0: unaccounted {name} at {where}")
        elif outcomes[key] is not None:
            if where not in ended:
                problems.append(f"R0: committed {name} without a destination at {where}")
            else:
                reason, taken = ended[where]
                if reason == "ready" and taken < outcomes[key]:
                    problems.append(f"R0: {name} missing at {where}, write {outcomes[key]}")
    return problems, delivered


def main() -> int:
    files = sorted(TRACES.glob("seed-*.json"), key=lambda p: int(p.stem.split("-")[1]))
    if not files:
        print(f"no traces in {TRACES}: run the Rust harness with WC_HARNESS_TRACE first")
        return 1
    count = int(os.environ.get("WC_REPLAY_SEEDS", str(len(files))))
    failed, delivered = 0, 0
    for path in files[:count]:
        trace = json.loads(path.read_text(encoding="utf-8"))
        problems, count_applied = replay(trace)
        if path.stem == "seed-204":
            problems.extend(replay(trace, collision=True)[0])
        delivered += count_applied
        if problems:
            failed += 1
            print(f"{path.name}: {problems[0]}" + (f" (+{len(problems) - 1})" if len(problems) > 1 else ""))
    print(f"channel replay: {min(count, len(files))} traces, {delivered} messages applied, {failed} with problems")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
