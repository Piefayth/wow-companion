"""Replay Rust publications and bell effects through WoWSim and real Link.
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
WC.Link.Handle("macro", keep)
WC.Link.Handle("log", function(m) keep({text="l"..m.text:sub(2)}) end)
WC.Link.Handle("status", function(inbox) REPLAY_APPLIED[#REPLAY_APPLIED + 1] = inbox.text or false end)
WC.Link.Handle("answer", function(inbox)
    REPLAY_APPLIED[#REPLAY_APPLIED + 1] = tostring(inbox.text) .. "<" .. tostring(inbox.after)
end)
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

    def _seed_startup_mail(self) -> None:
        self._run_mail()

    def _py_callbacks(self):
        callbacks = super()._py_callbacks()
        inherited = callbacks["is_sound_playing"]

        def is_sound_playing(handle=None):
            path = self._active_sounds.get(int(handle)) if handle is not None else None
            m = BELL.search(path.replace("/", "\\").lower()) if path else None
            if m:
                self.due = int(m.group(2))
                if self.false_ring:
                    self.false_ring = False
                    return True
                return (int(m.group(1)), int(m.group(2))) in self.rung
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
    bridge.connected = True
    sim = Client(addons=["WowCompanion", "WowCompanion_Link"], link=bridge)
    running = False
    process = loads = status = 0
    sent, outcomes = {}, {}
    applied, lines = set(), []
    live_lines = set()
    previous = None
    ended = {}
    order, last_order = {}, {}
    problems = []
    prefixes = {"notice": "m", "answer": "n", "action": "a", "line": "l"}

    def destination():
        return (int(sim.lua.globals().WowCompanionLinkDB.loads), process)

    def drain(startup=False):
        nonlocal status
        if not running:
            return
        got = sim.lua.globals().REPLAY_APPLIED
        sim.lua.execute("REPLAY_APPLIED = {}")
        for i in range(1, len(got)+1):
            if got[i] is False:  # versioned absence
                continue
            text = str(got[i])
            if text.startswith("l"):
                if startup:
                    lines.append("m" + text[1:])
                else:
                    live_lines.add((destination(), int(text[1:])))
                continue
            if text.startswith("s"):
                held = int(text[1:])
                if held < status:
                    problems.append(f"R3: {text} applied after s{status}")
                status = held
                continue
            if "<s" in text:
                text, after = text.split("<s")
                if int(after) > status:
                    problems.append(f"R4: {text} applied before s{after}")
            where = sent[text][0]
            if startup:
                problems.append(f"R1: {text} ran at startup")
            if text in applied:
                problems.append(f"R1: duplicate {text} at {destination()}")
            if where != destination():
                problems.append(f"F11: {text} sent at {where} applied at {destination()}")
            index = order[text]
            if index <= last_order.get(where, -1):
                problems.append(f"R1: {text} applied out of order at {where}")
            last_order[where] = index
            applied.add(text)

    def poll(step):
        bridge.false_ring = step["falseRing"]
        before = len(bridge.reads)
        # One slow poll period and one sound check, stopping at the first slot.
        for _ in range(12):
            sim.tick(0.05, frames=1)
            if len(bridge.reads) > before:
                break
        want = (step["slot"], step["due"], step["read"])
        if bridge.reads[before:] != [want]:
            problems.append(f"slot at {destination()}: expected {want}, saw {bridge.reads[before:]}")
        drain()

    for step in trace:
        if "game" in step:
            what = step["game"]
            previous = bridge.fact
            bridge.fact = None
            if what == "close":
                sim.fire_event("PLAYER_LOGOUT")
                sim.save_variables()
                running = False
                continue
            loads += 1
            sim.uptime = 2 if collision else loads
            if what == "reload":
                sim.reload(initial_frames=0)
            else:
                process += 1
                sim.lua = None
                sim.boot(initial_frames=0)
            running = True
            bridge.sample()
            lines.clear()
            drain(startup=True)
            if lines != step["startup"]:
                problems.append(f"R2: startup at {destination()} expected {step['startup']}, saw {lines}")
        elif "mail" in step:
            bridge.mail_text = step["mail"]
        elif "clear" in step:
            bridge.rung = {r for r in bridge.rung if r[0] != step["clear"] or r[1] <= step["after"]}
        elif "ring" in step:
            bridge.rung.add(tuple(step["ring"]))
        elif "slot" in step:
            poll(step)
        elif "observed" in step:
            actual = previous if step["delayed"] else bridge.fact
            if actual != step["observed"]:
                problems.append(f"cursor: expected {step['observed']}, saw {actual}")
        elif "sent" in step:
            key = step["sent"]
            name = prefixes[step["kind"]] + str(key)
            order[name] = len(order)
            sent[name] = ((step["session"], step["process"]), key)
        elif "outcome" in step:
            key = step["outcome"]
            if key in outcomes:
                problems.append(f"R0: second decision for {key}")
            outcomes[key] = step["write"]
        elif "end" in step:
            ended[destination()] = step["end"]
    for text, (where, key) in sent.items():
        if key not in outcomes:
            problems.append(f"R0: unaccounted {text} at {where}")
        elif not outcomes[key]:
            if text in applied:
                problems.append(f"R0: refused {text} ran")
        elif where not in ended:
            problems.append(f"R0: committed {text} without a destination at {where}")
        elif ended[where] == "ready" and text.startswith("l") and (where, key) not in live_lines:
            problems.append(f"R0: live line {text} missing at {where}")
        elif ended[where] == "ready" and text not in applied and not text.startswith("l"):
            problems.append(f"R0: {text} missing at {where}, write {outcomes[key]}")
    return problems, len(applied)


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
