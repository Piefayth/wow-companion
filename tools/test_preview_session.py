"""Run the real preview lifecycle against an in-memory Lua game, including hard process death."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from contextlib import contextmanager, redirect_stderr, redirect_stdout
from io import StringIO
from unittest.mock import patch
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard
import preview
import luagame
from wowsim.link import (
    DEV_LOAD_GAME as GAME,
    DEV_LOAD_NEW_STYLE as NEW_STYLE,
    DEV_LOAD_STYLE as STYLE,
    LINK_LUA as LINK,
)


WIDGETS = """
function issecretvalue() return false end
local methods = {}
function methods:GetAttribute(key) return self.attrs[key] end
function methods:SetAttribute(key, value) self.attrs[key] = value end
function methods:GetLeft() return nil end
function methods:GetName() return self.name end
function methods:SetFrameStrata(strata) self.strata = strata end
function methods:SetAllPoints(frame) self.anchor = frame end
function methods:ClearAllPoints() self.anchor = nil end
function methods:GetParent() return self.parent end
function methods:SetParent(parent)
    assert(not HELD, "changed a protected parent during combat")
    assert(not self.locked, "client refused this parent change")
    self.parent = parent
end
function methods:IsForbidden() return false end
function methods:Show() self.shown = true end
function methods:Hide() assert(not HELD); self.shown = false end
function methods:IsShown() return self.shown end
function methods:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
local widgets = {}
local function widget(kind, parent)
    local w = setmetatable({kind=kind, parent=parent, shown=true, attrs={}}, {__index=methods})
    widgets[#widgets+1] = w
    return w
end
local function owned(parent, frames)
    local found = {}
    for _, w in ipairs(widgets) do
        if w.parent == parent and (w.kind == "Frame") == frames then found[#found+1] = w end
    end
    return unpack(found)
end
function methods:GetChildren() return owned(self, true) end
function methods:GetRegions() return owned(self, false) end
function methods:CreateFontString() return widget("FontString", self) end
function methods:CreateTexture() return widget("Texture", self) end
function CreateFrame(kind, name, parent)
    local w = widget(kind, parent)
    w.name = name
    return w
end
function EnumerateFrames(previous)
    local found = previous == nil
    for _, w in ipairs(widgets) do
        if found and w.kind == "Frame" then return w end
        if w == previous then found = true end
    end
end
UIParent = CreateFrame("Frame")
"""


class Game:
    def __init__(self):
        self.lua = luagame.runtime()
        self.lua.execute(GAME + STYLE + WIDGETS + """
            now, timers, undos = 0, {}, 0
            WowCompanion_Build = "stamp"
            function GetTime() return now end
            C_Timer = { After = function(s, fn) table.insert(timers, {at=now+s, fn=fn}) end }
            function advance(s)
                local until_ = now + s
                while #timers > 0 do
                    table.sort(timers, function(a,b) return a.at < b.at end)
                    if timers[1].at > until_ then break end
                    local t = table.remove(timers, 1)
                    now = t.at
                    t.fn()
                end
                now = until_
            end
            WC.AfterCombat = function(fn) deferred = fn end
            win = CreateFrame("Frame", nil, UIParent)
            win.shown, win.opening = false, 0
            win:SetAttribute("tab", "Settings")
            win.pages = {Chat=CreateFrame("Frame", nil, win), Settings=CreateFrame("Frame", nil, win)}
            win.Tabs = {{Text={GetText=function() return "Chat" end}}, {Text={GetText=function() return "Settings" end}}}
            function win:GetLeft() return 1 end
            function win:GetRight() return 10 end
            function win:GetTop() return 20 end
            function win:GetBottom() return 5 end
            function win:GetEffectiveScale() return 1 end
            function GetPhysicalScreenSize() return 1024,768 end
            function logFrame() return win end
            WC.Companion = { built=logFrame,
                ShowTab=function(tab)
                    win:SetAttribute("tab", tab)
                    if tab=="Chat" and drawPage then drawPage() end
                end }
            WC.Tap = { Fire=function() win.shown=not win.shown if win.shown then win.opening=win.opening+1 end end }
            WC.HidePanel = function(w) w.shown=false end
            WC.Link = WC.Link or {}
            WC.PanelShown = win.IsShown
            WC.WindowStore = { Built = logFrame }
            store = { Built = logFrame }
        """)
        agent = (Path(LINK).parents[1] / "WowCompanion_Agent/Agent.lua").read_text(encoding="utf-8")
        self.lua.execute(re.search(r"(?s)local function windowOpen\(\).*?function WC.Link.PreviewWindow\(\).*?\nend", agent)[0])
        block = re.search(r"(?s)-- dev_load >>>.*?\n(.*?)-- <<< dev_load", Path(LINK).read_text(encoding="utf-8"))
        self.lua.execute("local handlers={}\n" + block[1] + "\nreceive = handlers.ask; WC.Link.PreviewOwner = previewOwner")
        self.g = self.lua.globals()

    def load(self, owner, previous, lease=120, build="stamp", text=NEW_STYLE, installed=STYLE):
        files = [dict(path="WowCompanion/Style.lua", text='branchOnly=function() end\nWC.Companion.extra=branchOnly\n' + text, installed=installed)]
        msg = self.lua.table_from(dict(kind="ask", key="k", due=2000, dev_load=dict(
            preview=owner, previous=previous, lease=lease, build=build, changes=files)), recursive=True)
        return self.g.receive(msg)

    def command(self, command, *args):
        assert command == "dev-load"
        if args[0] in ("--renew", "--release"):
            op, owner = args
            msg = self.lua.table_from(dict(kind="ask", key="k", due=2000, dev_load=dict(
                owner=owner, release=op == "--release")), recursive=True)
            return 0, self.g.receive(msg)
        tree, flag, owner, previous, seconds = args
        assert tree == preview.ROOT and flag == "--preview"
        return 0, self.load(owner, previous, int(seconds))

    def send(self, lua):
        self.g.SENT = self.lua.table()
        self.lua.execute(lua)
        if not len(self.g.SENT):
            self.g.advance(preview.OPEN_S)
        return self.g.SENT[1]

    def open(self, owner):
        body = preview.OPEN % dict(tab='"Chat"', setup="P.Undo(function() undos=undos+1 end)", open_s=preview.OPEN_S)
        assert self.send(preview.action(owner, body)) == "OPENED"

    def restored(self):
        assert self.lua.eval('WC.Style.Name()') == "old 1"
        assert self.lua.eval("WC.Style.NEW") is None
        assert self.g.branchOnly is None and self.g.WC.Companion.extra is None
        assert not self.g.win.shown and self.lua.eval('win:GetAttribute("tab")') == "Settings"


def lifecycle():
    game = Game()
    g = game.g
    owner = g.WC.Link.PreviewOwner
    g.WC.Link.PreviewOwner = None
    assert "lacks preview UI rollback" in game.send(preview.OWNER)
    g.WC.Link.PreviewOwner = owner
    available = g.WC.Link.PreviewWindow
    g.WC.Link.PreviewWindow = None
    assert "window addon is not loaded" in game.load("bad", "none")
    g.WC.Link.PreviewWindow = available
    assert "installed build" in game.load("bad", "none", build="different")
    g.WC.Tap.Fire()
    assert "player has the Companion window open" in game.load("bad", "none")
    g.WC.Tap.Fire()
    assert game.load("first", "none").startswith("PREVIEW")
    game.open("first")
    for _ in range(10):
        g.advance(75)
        assert g.WCPreview.renew()
    assert g.win.shown and game.lua.eval('WC.Style.Name()') == "new 0.5"
    # A new lock holder can reclaim the tool's opening before the lease expires.
    assert game.load("second", "first").startswith("PREVIEW")
    assert g.undos == 1 and not g.win.shown
    game.open("second")
    assert game.load("late", "first") == "OWNER second"
    assert game.command("dev-load", "--release", "first")[1] == "no matching preview"
    # The player closes and reopens the very same frame.
    g.WC.Tap.Fire()
    g.WC.Tap.Fire()
    assert "player has the Companion window open" in game.load("third", "second")
    assert g.win.shown and game.lua.eval('win:GetAttribute("tab")') == "Chat" and g.undos == 2
    assert game.lua.eval("WC.Style.Name()") == "old 1"
    g.WC.Tap.Fire()
    assert game.load("third", "second").startswith("PREVIEW")
    game.open("third")
    g.HELD = "combat"
    for _ in range(4):
        g.advance(75)
        assert game.command("dev-load", "--renew", "third")[1] == "RENEWED"
    assert g.win.shown and not g.deferred
    g.advance(240)
    assert not g.WCPreview.renew() and g.deferred
    g.HELD = None
    g.deferred()
    assert not g.win.shown and game.lua.eval("WC.Style.Name()") == "old 1"
    assert "preview files failed" in game.load("failed", "third", text=NEW_STYLE + '\nerror("partial")')
    assert game.lua.eval("WC.Style.Name()") == "old 1"
    assert game.load("released", "failed").startswith("PREVIEW")
    game.open("released")
    g.HELD = "combat"
    assert game.command("dev-load", "--release", "released")[1] == "restore pending until the game is free"
    assert game.command("dev-load", "--renew", "released")[1] == "preview inactive"
    g.HELD = None
    g.deferred()
    assert not g.win.shown and game.lua.eval("WC.Style.Name()") == "old 1"


def lazy_widgets(stop):
    game = Game()
    installed = """
        function drawPage()
            local page = win.pages.Chat
            page.title = page.title or page:CreateFontString()
            page.title.text = "Installed"
            page.title:Show()
        end
    """
    game.lua.execute(installed + """
        drawPage()
        original = win.pages.Chat.title
        Addon = {state={UI={}}}
        kept = {}
        function WC.Kept() return kept end
    """)
    branch = """
        local UI = Addon.state.UI
        function drawPage()
            local page = win.pages.Chat
            page.title.text = "Branch"
            UI.label = page:CreateFontString()
            UI.icon = page:CreateTexture()
            local row = CreateFrame("Frame", nil, page)
            WC.Kept().row = row
            row.text = row:CreateFontString()
            UI.label.text, row.text.text = "stale", "stale"
        end
    """
    if stop == "partial":
        branch += 'drawPage(); error("next part of the load failed")'
    reply = game.load("widgets", "none", text=branch, installed=installed)
    if stop == "partial":
        assert "preview files failed" in reply and "RESTORE UNVERIFIED" in reply
    else:
        assert reply.startswith("PREVIEW") and game.g.kept.row is None
        game.open("widgets")
        assert game.lua.eval("Addon.state.UI.label:IsVisible() and kept.row.text:IsVisible()")
        if stop == "expiry":
            game.g.advance(preview.LEASE_S + 1)
        else:
            if stop == "combat":
                game.g.HELD = "combat"
            if stop == "refused":
                game.g.Addon.state.UI.label.locked = True
            reply = game.command("dev-load", "--release", "widgets")[1]
            if stop == "combat":
                assert reply == "restore pending until the game is free"
                assert game.lua.eval("Addon.state.UI.label:IsVisible() and kept.row.text:IsVisible()")
                game.g.HELD = None
                game.g.deferred()
    result = game.g.WCPreview.result
    assert result.startswith("RELOAD REQUIRED" if stop == "refused" else "RESTORE UNVERIFIED") and "/reload" in result
    assert game.command("dev-load", "--release", "widgets")[1] == result
    assert result in game.load("next", "widgets")
    assert not game.g.win.shown
    game.lua.execute("""
        WC.Tap.Fire()
        WC.Companion.ShowTab("Chat")
        assert(original == win.pages.Chat.title and original.text == "Installed" and original:IsVisible())
        Addon.state.UI.icon:Show()
        kept.row:Show()
        assert(not Addon.state.UI.icon:IsVisible() and not kept.row.text:IsVisible())
    """)
    if stop == "refused":
        assert "client refused this parent change" in result and not game.g.Addon.state.UI.label.shown
    else:
        game.lua.execute("""
            Addon.state.UI.label:Show()
            assert(not Addon.state.UI.label:IsVisible())
            assert(select("#", win.pages.Chat:GetRegions()) == 1 and not win.pages.Chat:GetChildren())
        """)


def ownership():
    game = Game()
    assert game.load("overlay", "none").startswith("PREVIEW")
    game.open("overlay")
    game.lua.execute("tip = WCPreview.Root():CreateFontString(); assert(tip:IsVisible())")
    assert game.command("dev-load", "--release", "overlay")[1].startswith("RESTORED: ")
    game.lua.execute("tip:GetParent():Show(); tip:Show(); assert(not tip:IsVisible())")
    game.lua.execute("other = CreateFrame('Frame', nil, UIParent); art = other:CreateTexture(); title = win:CreateFontString()")
    assert game.load("moved", "overlay").startswith("PREVIEW")
    game.lua.execute("art:SetParent(win.pages.Chat); other:SetParent(win); title:SetParent(nil)")
    reply = game.command("dev-load", "--release", "moved")[1]
    assert "changed parents" in reply and "/reload" in reply
    game.lua.execute("assert(other:GetParent() == UIParent and art:GetParent() == other and art:IsVisible() and title:GetParent() == win)")

    game = Game()
    assert game.load("shared", "none").startswith("PREVIEW")
    game.lua.execute("other = CreateFrame('Frame', nil, UIParent); art = other:CreateTexture()")
    game.g.advance(preview.LEASE_S + 1)
    assert "outside the preview window" in game.g.WCPreview.result
    game.lua.execute("assert(other:GetParent() == UIParent and art:IsVisible())")
    reply = game.load("next", "shared")
    assert reply.startswith("PREVIEW") and "Previous preview: RESTORE UNVERIFIED" in reply

    game = Game()
    assert game.load("reused", "none", installed="saved:SetParent(win); saved:Show()").startswith("PREVIEW")
    game.open("reused")
    game.lua.execute("saved = WCPreview.Root():CreateTexture()")
    result = game.command("dev-load", "--release", "reused")[1]
    assert result.startswith("RELOAD REQUIRED") and "after restoring the installed files" in result
    game.lua.execute("win:Show(); saved:Show(); assert(not saved:IsVisible())")


def setup_error():
    game = Game()
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "setup.lua"
        path.write_text('label = P.page:CreateFontString(); error("setup stopped after drawing")', encoding="utf-8")
        errors = StringIO()
        with patch.object(preview, "LOCK", str(path.with_suffix(".lock"))), \
             patch.object(preview, "run", game.command), patch.object(preview, "send", lambda body, _: game.send(body)), \
             redirect_stderr(errors):
            try:
                preview.main(["Chat", "--setup", str(path)])
            except SystemExit as err:
                assert "setup stopped after drawing" in str(err)
            else:
                raise AssertionError("preview lost the setup error")
        assert "RESTORE UNVERIFIED" in errors.getvalue() and "/reload" in errors.getvalue()
        game.lua.execute("win:Show(); label:Show(); assert(not label:IsVisible())")


def release_output():
    pending = "restore pending until the game is free"
    for status in ("RELOAD REQUIRED", "RESTORE UNVERIFIED"):
        detail = status + ": Use /reload to rebuild the UI."
        output = StringIO()
        with patch.object(preview, "run", side_effect=[(0, pending), (0, detail)]), \
             patch.object(preview.time, "sleep"), redirect_stdout(output):
            try:
                preview.release("held")
            except SystemExit as err:
                assert str(err) == detail
            else:
                raise AssertionError("preview reported success")
        assert pending in output.getvalue()


def settling_and_crop(folder):
    game = Game()
    seconds = 4 * preview.LEASE_S
    raw = []

    def screenshot(command, **_):
        raw.append(Path(command[-1]))
        Image.new("RGB", (512, 384), "red").save(raw[-1])
        return subprocess.CompletedProcess(command, 0)

    @contextmanager
    def renew(owner):
        def wait(delay):
            assert delay == seconds and game.g.win.shown
            for _ in range(8):
                game.g.advance(preview.LEASE_S / 2)
                assert game.g.WCPreview.renew()
        yield lambda body: game.send(preview.action(owner, body)), wait

    def load(*args):
        if args[1] == preview.ROOT and args[4] == "none":
            assert game.load("late-arrival", "none").startswith("PREVIEW")
        return game.command(*args)

    out = folder / "shot.png"
    with patch.object(preview, "LOCK", str(folder / "lock")), patch.object(preview, "run", load), \
         patch.object(preview, "send", lambda body, _: game.send(body)), patch.object(preview, "renewing", renew), \
         patch.object(subprocess, "run", screenshot):
        preview.main(["Chat", "--out", str(out), "--wait", str(seconds)])
    with Image.open(out) as image:
        assert image.size == (6, 8) and image.getpixel((0, 0)) == (255, 0, 0)
    assert len(raw) == 1 and not raw[0].exists()
    game.restored()


def worker(folder, mode):
    def exchange(*message):
        print(json.dumps(message), file=sys.__stdout__, flush=True)
        return json.loads(sys.stdin.readline())

    preview.LOCK = str(folder / "lock")
    if mode == "renew":
        preview.LEASE_S = 1
    setup = folder / "setup.lua"
    setup.write_text("P.Undo(function() undos=undos+1 end)", encoding="utf-8")
    with patch.object(preview, "send", lambda lua, seconds: exchange("ask", lua, seconds)), \
         patch.object(preview, "run", lambda *args: exchange("load", *args)), \
         patch.object(preview, "shot", lambda rect, out: exchange("capture", rect, out, os.getpid())):
        def observe(rect, out, ask):
            assert ask('WowCompanion_Strip.Send(P.owns() and "observing")') == "observing"
        preview.main(["Chat", "--setup", str(setup), "--wait", "0", "--hold", str(folder / "release")], after_shot=observe)


def process(folder, stop):
    game = Game()
    prefix = [sys.executable, "-I", guard.__file__] if stop == "launcher" else guard.child()
    captured = holding = False
    worker_handle = None
    with subprocess.Popen(prefix + [__file__, str(folder), stop], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          text=True, encoding="utf-8") as holder:
        try:
            while True:
                line = holder.stdout.readline()
                assert line, "preview ended before holding"
                if line.startswith("holding;"):
                    assert captured and game.g.win.shown
                    holding = True
                    if stop in ("held", "launcher"):
                        break
                    if stop != "renew":
                        (folder / "release").touch()
                    continue
                if line.startswith("shot:"):
                    continue
                kind, *args = json.loads(line)
                if kind == "load":
                    reply = game.command(*args)
                    if stop == "loaded":
                        break
                    if reply[1] == "RENEWED" and holding and stop == "renew":
                        (folder / "release").touch()
                elif kind == "capture":
                    assert args[0] == [1, 748, 10, 763, 1024, 768] and game.g.win.shown
                    if stop == "launcher":
                        import _winapi
                        worker_handle = _winapi.OpenProcess(_winapi.SYNCHRONIZE, False, args[2])
                    captured = True
                    reply = args[1]
                else:
                    assert kind == "ask" and args[1] == preview.ASK_S
                    reply = game.send(args[0])
                holder.stdin.write(json.dumps(reply) + "\n")
                holder.stdin.flush()
                if kind == "load" and reply[1].startswith("RESTORED: "):
                    assert holder.wait(timeout=5) == 0 and stop in ("release", "renew")
                    break
        finally:
            holder.kill()
            if worker_handle is not None:
                try:
                    assert _winapi.WaitForSingleObject(worker_handle, 5000) == _winapi.WAIT_OBJECT_0
                finally:
                    _winapi.CloseHandle(worker_handle)
    game.g.advance(preview.LEASE_S + 1)
    game.restored()
    assert game.g.undos == (0 if stop == "loaded" else 1)


if __name__ == "__main__":
    if len(sys.argv) > 1:
        worker(Path(sys.argv[1]), sys.argv[2])
    else:
        lifecycle()
        for stop in ("release", "expiry", "partial", "combat", "refused"):
            lazy_widgets(stop)
        ownership()
        setup_error()
        release_output()
        with tempfile.TemporaryDirectory() as folder:
            settling_and_crop(Path(folder))
        for stop in ["loaded", "held", "release", "renew"] + (["launcher"] if os.name == "nt" else []):
            with tempfile.TemporaryDirectory() as folder:
                process(Path(folder), stop)
        print("Preview lease, lazy widget rollback, overlay ownership, reload reporting and process death passed.")
