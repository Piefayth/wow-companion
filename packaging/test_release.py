"""Exercise an extracted archive against disposable game and settings roots."""
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import zipfile


def check(root):
    home = root / "release"
    with zipfile.ZipFile(sys.argv[1]) as archive:
        archive.extractall(home)
    local = root / "local"
    data = local / "wow-companion"
    data.mkdir(parents=True)
    (data / "settings.toml").write_text('agent = "off"\n')
    (data / "ledger.json").write_text("unreadable private history")
    env = dict(os.environ, LOCALAPPDATA=str(local))
    for name in ["WOW_COMPANION_SOURCE_EXE", "WOW_COMPANION_WATCH_SOURCE"]:
        env.pop(name, None)

    check_tools = Path(__file__).with_name("check_tools.py").resolve()
    subprocess.run([sys.executable, "-I", "tools/guard.py", check_tools], cwd=home, env=env,
                   check=True, timeout=30)

    def run(*args):
        return subprocess.run([home / "wow-companion.exe", *args], cwd=home, env=env,
                              capture_output=True, timeout=30)

    def install(addons, success):
        result = run("install", addons)
        assert (result.returncode == 0) == success, result
        return result.stderr

    addons = root / "client/Interface/AddOns"
    collision = addons / "WowCompanion_S512"
    collision.mkdir(parents=True)
    (collision / "mine").write_bytes(b"keep")
    assert b"Unowned" in install(addons, False)
    assert list(addons.iterdir()) == [collision] and (collision / "mine").read_bytes() == b"keep"
    collision.rename(root / "mine")
    toc = home / "addon/Compendium_EGLink/Compendium_EGLink.toc"
    original = toc.read_bytes()
    toc.unlink()
    install(addons, False)
    assert not list(addons.iterdir())
    toc.write_bytes(original)
    retired = addons / "WowCompanion_Errands"
    retired.mkdir()
    (retired / ".wow-companion-owner").touch()
    save = root / "client/WTF/Account/A/SavedVariables/WowCompanion_Errands.lua.bak"
    save.parent.mkdir(parents=True)
    save.write_bytes(b"original")
    install(addons, True)
    assert save.read_bytes() == b"original"
    assert (addons / "Harvest_Checklist/Checklist.lua").is_file()
    assert (addons / "WowCompanion_Compendium/BookTab.lua").is_file()
    assert (addons / "Compendium_Professions/Data.lua").is_file()
    # agents off: the Agent and what requires it are left out
    assert not (addons / "WowCompanion_Agent").exists()
    assert not (addons / "WowCompanion_Errands").exists()
    mail = addons / "WowCompanion_Mailbox/Mail.lua"
    assert mail.read_bytes() == b"WowCompanion_Mail = {}\n"
    stamp = addons / "WowCompanion_Link/Build.lua"
    assert stamp.is_file()
    mail.unlink()
    mail.mkdir()
    install(addons, False)
    assert not stamp.exists()
    mail.rmdir()
    install(addons, True)
    assert stamp.is_file() and mail.read_bytes() == b"WowCompanion_Mail = {}\n"
    mail.write_bytes(b'WowCompanion_Mail = { owner = "Player-A" }\n')
    other = root / "other/Interface/AddOns"
    install(other, True)
    assert (other / "WowCompanion_Mailbox/Mail.lua").read_bytes() == b"WowCompanion_Mail = {}\n"
    assert b"Player-A" in mail.read_bytes()
    bad = root / "bad.bin"
    bad.write_bytes(b"not a model")
    worker = run("run", "speech-worker", "whisper", bad)
    assert worker.returncode or b'WC-SPEECH {"Err"' in worker.stdout, worker
    print("Archive install, ownership, inventory, mailbox, failure recovery and corrupt worker passed")


with TemporaryDirectory() as tmp:
    check(Path(tmp))
