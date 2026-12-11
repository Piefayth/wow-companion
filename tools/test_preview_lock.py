"""Same-name contention and abrupt holder death against a temporary kernel lock."""
import os
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard
import preview


if __name__ == "__main__":
    if len(sys.argv) > 1:
        preview.LOCK = sys.argv[1]
        with preview.game_lock("round"):
            print("locked", flush=True)
            sys.stdin.read()
    else:
        with tempfile.TemporaryDirectory() as directory:
            preview.LOCK = os.path.join(directory, "game-preview.lock")
            with subprocess.Popen(guard.child() + [__file__, preview.LOCK], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, text=True) as holder:
                try:
                    assert holder.stdout.readline().strip() == "locked"
                    for name in ("round", "challenger"):
                        try:
                            with preview.game_lock(name):
                                raise AssertionError("two live holders")
                        except SystemExit as why:
                            assert f"round (PID {holder.pid}) since " in str(why), str(why)
                finally:
                    holder.kill()
            with preview.game_lock("successor"):
                pass
        print("One live holder across processes. A killed holder releases its lock.")
