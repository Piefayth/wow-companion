"""The channel harness, game side: each trace the Rust harness wrote
(src/channel_harness.rs, WC_HARNESS_TRACE) replayed through the real Link.lua
in WoWSim: the exact Mail.lua bytes the PC published, the exact bells it rang,
the game's reloads, crashes, closes and opens. Checks what the game applies:

  R1. an event about now (`notice`) is applied at most once, and a line's
      action (`andThen`) runs at most once ever (P1, P2);
  R2. each is applied only in the UI session and game process it was sent in
      (P1, C5: a dead process's writes never run again).

A conversation line itself (`log`) is carried in the mailbox's `lines` until
the game saves it and in its write too, so Link dispatches it more than once
by design and the Agent keeps it once by its number: that is the ledger's and
the Agent's to test, not this.

Run the Rust harness with WC_HARNESS_TRACE=<dir> first; this reads that
folder (default target/channel-traces). WC_REPLAY_SEEDS=N replays N traces
(default 20).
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
TRACES = Path(os.environ.get("WC_REPLAY_TRACES", ROOT / "target" / "channel-traces"))
BELL = re.compile(r"\\g(\d+)-(\d{3})\.wav$")
RECORD = """
REPLAY_APPLIED = REPLAY_APPLIED or {}
local function keep(inbox)
    REPLAY_APPLIED[#REPLAY_APPLIED + 1] = tostring(inbox.text)
end
WC.Link.Handle("notice", keep)
WC.Link.Handle("macro", keep)
WC.Link.Handle("log", function() end)
"""


class ReplayBridge(LinkBridge):
    """LinkBridge whose slots read the PC's real Mail.lua bytes and whose bells
    are the ones the PC really rang."""

    def __init__(self) -> None:
        super().__init__()
        self.mail_text = ""
        self.rung: set[tuple[int, int]] = set()

    def _run_mail(self) -> None:
        g = self.sim.lua.globals()
        g.WowCompanion_Mail = None
        if self.mail_text:
            self.sim.lua.execute(self.mail_text)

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
        for text in texts:
            applied[text] = applied.get(text, 0) + 1
            if applied[text] > 1:
                problems.append(f"R1: {text} applied {applied[text]} times")
            where = sent.get(text)
            if where and where != (session(), process):
                problems.append(f"R2: {text} sent in session {where} applied in {(session(), process)}")

    def boot(reload: bool) -> None:
        nonlocal running
        if reload:
            sim.reload()
        else:
            sim.lua = None
            sim.boot(is_reload=sim.reload_count > 0)
        sim.lua.execute(RECORD)
        running = True
        sim.tick(0.05, frames=6)

    for step in trace:
        if "game" in step:
            drain()
            what = step["game"]
            if what == "open":
                process += 1
                boot(reload=False)
            elif what == "reload":
                boot(reload=True)
            elif what == "crash":
                process += 1
                running = False
                boot(reload=False)  # nothing saved
            elif what == "close":
                sim.fire_event("PLAYER_LOGOUT")
                sim.save_variables()
                running = False
        elif "mail" in step:
            bridge.mail_text = step["mail"]
        elif "ring" in step:
            bridge.rung.add(tuple(step["ring"]))
            if running:
                sim.tick(0.05, frames=14)
                drain()
        elif "sent" in step:
            sent[f"m{step['sent']}"] = (step["session"], process)
            sent[f"a{step['sent']}"] = (step["session"], process)
    drain()
    return problems


def main() -> int:
    files = sorted(TRACES.glob("seed-*.json"), key=lambda p: int(p.stem.split("-")[1]))
    if not files:
        print(f"no traces in {TRACES}: run the Rust harness with WC_HARNESS_TRACE first")
        return 1
    count = int(os.environ.get("WC_REPLAY_SEEDS", "20"))
    failed = 0
    for path in files[:count]:
        problems = replay(json.loads(path.read_text(encoding="utf-8")))
        if problems:
            failed += 1
            print(f"{path.name}: {problems[0]}" + (f" (+{len(problems) - 1})" if len(problems) > 1 else ""))
    print(f"channel replay: {min(count, len(files))} traces, {failed} with problems")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
