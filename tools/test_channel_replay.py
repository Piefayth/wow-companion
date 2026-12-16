"""The channel harness, game side: each trace the Rust harness wrote
(src/channel_harness.rs, WC_HARNESS_TRACE) replayed through the real Link.lua
in WoWSim: the exact Mail.lua bytes the PC published, the exact bells it rang,
the game's reloads, crashes, closes and opens. Checks what the game applies:

  R1. an event about now (`notice`) is applied at most once, and a line's
      action (`andThen`) runs at most once ever (P1, P2);
  R2. each is applied only in the UI session and game process it was sent in
      (P1, C5: a dead process's writes never run again);
  R3. held statuses are applied newest-wins: never an older one after a newer
      (P4);
  R4. a settings answer is applied only after the status it was sent with (P5).

F11 (a dead process's message applied again after a crash and relaunch) is a
failure like any other: each load of the game names itself (Link.lua's name in
the corner, src/inbox.rs `stamp`) and runs writes only from an inbox stamped for it. The
trace's load tokens are mapped onto the real Link's own (`WC.Link.Token()`).

A conversation line itself (`log`) is carried in the mailbox's `lines` until
the game saves it and in its write too, so Link dispatches it more than once
by design and the Agent keeps it once by its number: that is the ledger's and
the Agent's to test, not this.

By default it replays tools/channel_traces/, the gate's few traces, which the
Rust harness writes and checks current (`the_replayed_traces_are_the_harness_s_own`).
WC_REPLAY_TRACES=<dir> replays a folder the harness wrote with
WC_HARNESS_TRACE=<dir>; WC_REPLAY_SEEDS=N caps how many.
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
WC.Link.Handle("log", function() end)
WC.Link.Handle("status", function(inbox) REPLAY_APPLIED[#REPLAY_APPLIED + 1] = tostring(inbox.text) end)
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
        self.tokens: dict[str, str] = {}

    def _run_mail(self) -> None:
        g = self.sim.lua.globals()
        g.WowCompanion_Mail = None
        if self.mail_text:
            # the trace's load tokens are the real Link's (`tokens`, filled at each load)
            text = re.sub(r'load = "(t\d+)"', lambda m: f'load = "{self.tokens.get(m.group(1), m.group(1))}"', self.mail_text)
            self.sim.lua.execute(text)

    def load_slot(self) -> None:
        self._run_mail()


    def _seed_startup_mail(self) -> None:
        self._run_mail()

    def _py_callbacks(self):
        callbacks = super()._py_callbacks()
        inherited = callbacks["is_sound_playing"]

        def is_sound_playing(handle=None):
            path = self._active_sounds.get(int(handle)) if handle is not None else None
            m = BELL.search(path.replace("/", "\\").lower()) if path else None
            if m:
                return (int(m.group(1)), int(m.group(2))) in self.rung
            return inherited(handle)

        callbacks["is_sound_playing"] = is_sound_playing
        return callbacks


def replay(trace: list) -> list[str]:
    bridge = ReplayBridge()
    bridge.connected = True
    sim = WoWSim(addons=["WowCompanion", "WowCompanion_Link"], link=bridge)
    running = False
    process = 0
    sent: dict[str, tuple[int, int]] = {}
    applied: dict[str, int] = {}
    problems: list[str] = []
    status = 0  # the newest status id applied
    bound = False  # the game ran while the PC's mail had an owner

    def session() -> int:
        db = sim.lua.globals().WowCompanionLinkDB
        return int(db.loads) if db is not None and db.loads is not None else 0

    def drain() -> None:
        if not running:
            return
        got = sim.lua.globals().REPLAY_APPLIED
        if got is None:
            return
        texts = [str(got[i]) for i in range(1, len(got) + 1)]
        sim.lua.execute("REPLAY_APPLIED = {}")
        nonlocal status
        for text in texts:
            if text.startswith("s"):
                held = int(text[1:])
                if held < status:
                    problems.append(f"R3: status {text} applied after s{status}")
                status = max(status, held)
                continue
            if "<s" in text:
                text, after = text.split("<s")
                if int(after) > status:
                    problems.append(f"R4: answer {text} applied before its status s{after} (newest applied s{status})")
            applied[text] = applied.get(text, 0) + 1
            where = sent.get(text)
            dead = where is not None and where[1] < process
            if applied[text] > 1:
                problems.append(("F11" if dead else "R1") + f": {text} applied {applied[text]} times")
            if where and where != (session(), process):
                problems.append(("F11" if dead else "R2") + f": {text} sent in session {where} applied in {(session(), process)}")

    def boot(reload: bool, token) -> None:
        nonlocal running
        if reload:
            sim.reload()
        else:
            sim.lua = None
            sim.boot(is_reload=sim.reload_count > 0)
        sim.lua.execute(RECORD)
        if token:
            bridge.tokens[token] = str(sim.lua.eval("WC.Link.Token and WC.Link.Token()"))
        running = True
        sim.tick(0.05, frames=6)

    for step in trace:
        if "game" in step:
            drain()
            what, token = step["game"], step.get("token")
            if what == "open":
                process += 1
                boot(reload=False, token=token)
            elif what == "reload":
                boot(reload=True, token=token)
            elif what == "crash":
                process += 1
                running = False
                boot(reload=False, token=token)  # nothing saved
            elif what == "close":
                sim.fire_event("PLAYER_LOGOUT")
                sim.save_variables()
                running = False
        elif "mail" in step:
            bridge.mail_text = step["mail"]
            bound = bound or (running and 'owner = "' in step["mail"])
        elif "ring" in step:
            bridge.rung.add(tuple(step["ring"]))
            if running:
                sim.tick(0.05, frames=14)
                drain()
        elif "sent" in step:
            for prefix in "man":
                sent[f"{prefix}{step['sent']}"] = (step["session"], process)
    drain()
    # R0: a game that ran while its mail had an owner was delivered something
    if bound and not applied:
        problems.append(f"R0: the game ran bound to its owner, yet none of {len(sent) // 3} messages applied")
    return problems, sum(applied.values())


def main() -> int:
    files = sorted(TRACES.glob("seed-*.json"), key=lambda p: int(p.stem.split("-")[1]))
    if not files:
        print(f"no traces in {TRACES}: run the Rust harness with WC_HARNESS_TRACE first")
        return 1
    count = int(os.environ.get("WC_REPLAY_SEEDS", str(len(files))))
    failed, delivered = 0, 0
    for path in files[:count]:
        problems, count_applied = replay(json.loads(path.read_text(encoding="utf-8")))
        delivered += count_applied
        if problems:
            failed += 1
            print(f"{path.name}: {problems[0]}" + (f" (+{len(problems) - 1})" if len(problems) > 1 else ""))
    print(f"channel replay: {min(count, len(files))} traces, {delivered} messages applied, {failed} with problems")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
