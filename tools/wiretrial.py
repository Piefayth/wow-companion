"""Trial (2026-11-22, removed after): the PC half of addon/WowCompanion_WireTrial.

Watches every character's AddOns.txt; when the game's WowCompanion_WireU01..16
lines (absent = on, the default) hold a valid value (12-bit counter, 4-bit check), writes the same value
into WowCompanion_WireD01..16 of that file (beside, renamed over), which the game
rereads with C_AddOns.ResetAddOns(). The file is backed up before the first
write. Logs each echo to %LOCALAPPDATA%\\wow-companion\\wiretrial.log.

python -I tools/wiretrial.py <WoW folder> <minutes>
"""
import os, sys, time, glob, shutil

BITS = 16


def valid(value):
    c, check = value // 16, value % 16
    return check == ((c % 16 + (c // 16) % 16 + c // 256) % 16) ^ 10


def bits(text, prefix):
    states = {}
    for line in text.splitlines():
        name, _, state = line.partition(":")
        if name.startswith(prefix):
            states[name] = state.strip()
    # the game writes only what differs from the default, and the bits are on by default
    names = [f"{prefix}{i:02d}" for i in range(1, BITS + 1)]
    return sum(1 << i for i, n in enumerate(names) if states.get(n, "enabled") == "enabled")


def echo(path, text, value, log):
    keep = [l for l in text.splitlines() if not l.startswith("WowCompanion_WireD")]
    down = [f"WowCompanion_WireD{i + 1:02d}: {'enabled' if value >> i & 1 else 'disabled'}" for i in range(BITS)]
    beside = path + ".wire"
    with open(beside, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(keep + down) + "\n")
    for attempt in range(20):
        try:
            with open(path, encoding="utf-8") as f:
                if f.read() != text:
                    log(f"changed under us; skipped echo {value}")
                    os.remove(beside)
                    return False
            os.replace(beside, path)
            return True
        except PermissionError:
            time.sleep(0.005)
    log(f"could not replace after 20 tries: echo {value}")
    return False


def main():
    wow, minutes = sys.argv[1], float(sys.argv[2])
    logpath = os.path.join(os.environ["LOCALAPPDATA"], "wow-companion", "wiretrial.log")
    out = open(logpath, "a", encoding="utf-8")

    def log(text):
        out.write(f"{time.strftime('%H:%M:%S')}.{int(time.time() * 1000) % 1000:03d} {text}\n")
        out.flush()

    files = glob.glob(os.path.join(wow, "WTF", "Account", "*", "*", "*", "AddOns.txt"))
    backups = os.path.join(os.environ["LOCALAPPDATA"], "wow-companion", "backups")
    os.makedirs(backups, exist_ok=True)
    for i, path in enumerate(files):
        shutil.copy2(path, os.path.join(backups, f"AddOns-{time.strftime('%Y%m%d-%H%M%S')}-{i}.txt"))
    log(f"watching {len(files)} file(s) for {minutes} min: {files}")
    seen = {p: None for p in files}
    last = {p: None for p in files}
    end = time.time() + minutes * 60
    while time.time() < end:
        for path in files:
            try:
                st = os.stat(path)
                stamp = (st.st_mtime_ns, st.st_size)
                if stamp == seen[path]:
                    continue
                seen[path] = stamp
                with open(path, encoding="utf-8") as f:
                    text = f.read()
            except (PermissionError, FileNotFoundError):
                continue
            value = bits(text, "WowCompanion_WireU")
            if value is None or value == last[path]:
                continue
            if not valid(value):
                log(f"invalid {value}")
                continue
            if echo(path, text, value, log):
                last[path] = value
                log(f"echo {value // 16}")
        time.sleep(0.005)
    log("done")


main()
