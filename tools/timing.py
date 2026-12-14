"""A check's time limit, measured against the player's PC, where it fails the check. A machine that is
not that PC (CI and the release's build, which set WC_TIMING=report) says the time and goes on: GitHub's
machines run about half as fast and vary run to run, so a limit there tells nothing (the player,
2026-12-09: timing checks "shouldn't block on these as long as we are fixing them")."""
import os


def over(message):
    """True when a time over its limit fails the check here; else it is said and False."""
    if os.environ.get("WC_TIMING") == "report":
        print("timing, reported only on this machine: " + message)
        return False
    return True


def ceiling(label, actual, limit, *, exclusive=False):
    message = f"{label}: {actual:.3f} ms (limit {limit} ms)"
    if (actual >= limit if exclusive else actual > limit) and over(message):
        raise AssertionError(message)
