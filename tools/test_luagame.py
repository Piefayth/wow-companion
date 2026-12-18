"""UI runtime isolation, the opt-in VM instruction clock, and a measured VM that behaves the same
wherever its process put it."""
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from unittest.mock import patch

import luagame
import work_budget


def exact_clock():
    lua = luagame.runtime()
    work_budget.install_clock(lua)
    span = lua.eval("""function(prefix, n)
        local function sum(limit)
            local s = 0
            for i = 1, limit do s = s + i end
            return s
        end
        sum(prefix)
        local t = WORK_INSTRUCTIONS()
        sum(n)
        return WORK_INSTRUCTIONS() - t
    end""")
    base = span(0, 300)
    for prefix in range(1024):
        assert span(prefix, 300) == base
        assert span(prefix, 500) == base + 400  # ADD and FORLOOP per iteration
    first = lua.eval("math.random()")
    other = luagame.runtime()
    work_budget.install_clock(other)
    assert other.eval("math.random()") == first


# Reference keys and their tostring names: Lua 5.1 hashes both from the object's address, so the
# order pairs visits them, and the work a loop that stops early does, follow the VM's heap.
PLACED = """
    local keys, byRef, byName = {}, {}, {}
    for i = 1, 400 do keys[i] = {} end
    for i = 1, 400 do byRef[keys[i]] = i; byName[tostring(keys[i])] = i end
    local function until200(set)
        local n = 0
        for _, v in pairs(set) do n = n + 1 if v == 200 then return n end end
    end
    local t = WORK_INSTRUCTIONS()
    local a, b = until200(byRef), until200(byName)
    return a .. " " .. b .. " " .. (WORK_INSTRUCTIONS() - t) .. " " .. tostring(keys[1])
"""


def placed(padding):
    """The probe in a fresh VM after padding bytes of unrelated heap."""
    clutter = [bytearray(padding)]
    lua = luagame.runtime()
    work_budget.install_clock(lua)
    del clutter
    return lua.execute(PLACED)


def anywhere():
    """The same VM work in processes whose heaps, string hashes and paths differ gives the same
    answers and instruction counts, as does a second VM in one process."""
    import guard
    answers = set()
    for seed, padding, cwd in (("1", 17, work_budget.ROOT), ("2", 1 << 20, work_budget.CACHE)):
        cwd.mkdir(parents=True, exist_ok=True)
        env = dict(os.environ, PYTHONHASHSEED=seed)
        out = subprocess.run([*guard.child(), __file__, "--placed", str(padding)], cwd=cwd, env=env,
                             check=True, capture_output=True, text=True).stdout
        answers.add(out.strip())
    answers.add(placed(3))
    answers.add(placed(5 << 20))
    assert len(answers) == 1, answers


def committed_mb():
    import ctypes
    from ctypes import wintypes as w

    class Counters(ctypes.Structure):
        _fields_ = [("cb", w.DWORD), ("faults", w.DWORD)] + [(n, ctypes.c_size_t) for n in (
            "peak_set", "set", "peak_paged", "paged", "peak_nonpaged", "nonpaged", "committed", "peak_committed")]
    k32, psapi = ctypes.WinDLL("kernel32"), ctypes.WinDLL("psapi")
    k32.GetCurrentProcess.restype = w.HANDLE
    psapi.GetProcessMemoryInfo.argtypes = [w.HANDLE, ctypes.c_void_p, w.DWORD]
    c = Counters()
    c.cb = ctypes.sizeof(c)
    assert psapi.GetProcessMemoryInfo(k32.GetCurrentProcess(), ctypes.byref(c), c.cb)
    return c.committed / 1e6


def failed_builds():
    """A VM whose construction fails, before its state exists or after, leaves no heap behind."""
    import types
    from lupa import lua51

    class Fails(lua51.LuaRuntime):
        def __init__(self, *args, **kw):
            self.execute("t = {} for i = 1, 20000 do t[i] = {i} end")
            raise RuntimeError("made, then failed")
    fails = types.SimpleNamespace(LuaRuntime=Fails, __file__=lua51.__file__)
    for lupa, kw in ((lua51, {"encoding": "no-such-codec"}), (fails, {})):
        before = committed_mb()
        for _ in range(60):
            try:
                work_budget.runtime(lupa, **kw)
            except (LookupError, RuntimeError):
                pass
        grown = committed_mb() - before
        assert grown < 20, f"60 failed builds kept {grown:.0f} MB"
    assert placed(3) == placed(3)


def working_files():
    work_budget.CACHE.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=work_budget.CACHE) as tmp:
        repo = Path(tmp)
        folder = repo / "addon" / "Example"
        folder.mkdir(parents=True)
        subprocess.run(["git", "init", "-q"], cwd=repo, check=True)
        tracked = folder / "tracked.lua"
        deleted = folder / "deleted.lua"
        tracked.write_bytes(b"original")
        deleted.touch()
        subprocess.run(["git", "add", "addon"], cwd=repo, check=True)
        deleted.unlink()
        tracked.write_bytes(b"edited")
        (repo / ".gitignore").write_bytes(b"Modules.lua\ntracked.lua\n")
        (folder / "Modules.lua").write_bytes(b"private")
        (folder / "new [file].lua").write_bytes(b"new")
        index = repo / ".git/index"
        staged = index.read_bytes()
        with patch.object(work_budget, "ROOT", repo), patch.object(work_budget, "CACHE", repo / "cache"):
            tree = work_budget.working_tree()
            addon = work_budget.extract(tree)
            assert {p.name: p.read_bytes() for p in addon.rglob("*.lua")} == {
                "tracked.lua": b"edited", "new [file].lua": b"new"}
            snapshot = addon / "Example/tracked.lua"
            assert not snapshot.samefile(tracked)
            try:
                with snapshot.open("ab") as stream:
                    stream.write(b"leak")
            except PermissionError:
                pass
            assert tracked.read_bytes() == b"edited"
            with patch.object(work_budget, "git", side_effect=AssertionError("extracted twice")):
                assert work_budget.extract(tree) == addon
            tracked.write_bytes(b"newest")
            assert work_budget.working_tree() != tree
            assert snapshot.read_bytes() == b"edited"
            assert index.read_bytes() == staged
            newer = work_budget.working_tree()
            assert work_budget.extract(newer).is_dir() and addon.is_dir(), "a held copy was removed"
            work_budget.release(work_budget.CACHE)
            work_budget.CACHE.joinpath(f"{tree}.stage").mkdir()
            assert work_budget.extract(work_budget.git("write-tree")) and not addon.exists(), "an unheld copy outlived a new tree"
            assert not work_budget.CACHE.joinpath(f"{tree}.stage").exists(), "a killed run's stage outlived a new tree"
            work_budget.release(work_budget.CACHE)


def base_cache():
    work_budget.CACHE.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=work_budget.CACHE) as tmp:
        root = Path(tmp)
        fixture = root / "fixture"
        fixture.write_bytes(b"a")
        calls = []

        def measure(addon):
            calls.append(addon)
            return {"steps": 1}

        def compare():
            work_budget.compare_to_base("probe", measure, inputs=lambda: [fixture])

        head = work_budget.ROOT / "addon"
        with (patch.object(work_budget, "CACHE", root),
              patch.object(work_budget, "working_tree", return_value="working"),
              patch.object(work_budget, "extract", side_effect=lambda tree: head if tree == "working" else root),
              patch.object(sys, "argv", [sys.argv[0], "--base", "HEAD"])):
            os.environ.pop("WC_COVERAGE", None)
            with patch.dict(os.environ, WC_COVERAGE=str(root)):
                compare()
                assert not list(root.glob("*.json"))
            calls.clear()
            compare()
            compare()
            assert calls == [head, root, head]
            calls.clear()
            with patch.dict(os.environ, WC_COVERAGE=str(root)):
                compare()
            assert calls == [head, root]
            calls.clear()
            stamp = fixture.stat()
            fixture.write_bytes(b"b")
            os.utime(fixture, ns=(stamp.st_atime_ns, stamp.st_mtime_ns))
            compare()
            assert calls == [head, root]
            for entry in root.glob("*.json"):
                entry.write_bytes(entry.read_bytes().replace(b'"steps": 1', b'"steps": 2'))
            try:
                compare()
            except ValueError as error:
                assert "damaged work measurement" in str(error)
            else:
                raise AssertionError("accepted modified base metrics")


def main():
    exact_clock()
    anywhere()
    failed_builds()
    from lupa import lua51
    runtime = set(work_budget.lupa_inputs())
    assert {Path(lua51.__file__), Path(tempfile.__file__)} <= runtime
    if os.name == "nt":
        import _winapi
        import sys
        assert Path(_winapi.GetModuleFileName(sys.dllhandle)) in runtime
    working_files()
    base_cache()
    lua = luagame.ui()
    lua.execute("""
        local active = ...
        local function check(hook, mask)
            if active then assert(hook and mask == "l") else assert(hook == nil) end
        end
        check(debug.gethook())
        check(debug.gethook(coroutine.create(function() end)))
    """, "WC_COVERAGE" in os.environ)
    lua.execute("""
        local a, log = CreateFrame("Frame"), {}
        local b = CreateFrame("EditBox", nil, a)
        assert(a:GetChildren() == b)
        for _, f in ipairs({a,b}) do
            f:RegisterEvent("TEST")
            f:SetScript("OnEvent", function(self, ev, n)
                assert(self == f and ev=="TEST")
                table.insert(log,n)
            end)
        end
        FIRE("TEST",1)
        a:UnregisterEvent("TEST")
        b:HookScript("OnEvent",function() table.insert(log,3) end)
        b:HookScript("OnEvent",function() table.insert(log,4) end)
        b:SetScript("OnEvent",function() table.insert(log,2) end)
        FIRE("TEST",5)
        b:UnregisterAllEvents()
        FIRE("TEST",6)
        assert(table.concat(log)=="11234")
        local updates = 0
        b:HookScript("OnUpdate", function() updates = updates + 1 end)
        TICK(0, true)
        assert(updates == 1)
        b:SetFocus()
        assert(GetCurrentKeyBoardFocus()==b and b:HasFocus())
        b:ClearFocus()
        a:Hide()
        assert(b:IsShown() and not b:IsVisible())
        TICK(0, true)
        assert(updates == 1)
        b:SetParent(nil)
        assert(not a:GetChildren() and b:IsVisible())
        a.forbidden=true
        assert(not pcall(CreateFrame,"Frame",nil,a) and not pcall(b.SetParent,b,a))
        assert(not b.MadeUp and not pcall(function() b:MadeUp() end))
        C_Timer.After(1,function()
            calls=1
            C_Timer.After(0,function() calls=2 end)
        end)
        TICK(.5)
        assert(not calls)
        TICK(.5)
        assert(calls==1)

        -- Disabled Button still receives OnMouseDown, never OnClick (Blizzard_CustomizationTemplates.lua:110-122).
        local btn, downs, clicks, sawDown = CreateFrame("Button"), 0, 0, nil
        btn:SetScript("OnMouseDown", function() downs = downs + 1 end)
        btn:SetScript("OnClick", function(_, _, down) clicks = clicks + 1; sawDown = down end)
        btn:Disable()
        MOUSE_EVENT(btn, "OnMouseDown")
        MOUSE_EVENT(btn, "OnClick")
        btn:Click("LeftButton", false)
        assert(downs == 1 and clicks == 0)
        btn:Enable()
        MOUSE_EVENT(btn, "OnClick")
        assert(clicks == 1 and sawDown == false)

        btn:RegisterForClicks("AnyDown", "RightButtonUp")
        BUTTON_EVENT(btn, "LeftButton", true, true)
        BUTTON_EVENT(btn, "LeftButton", false, true)
        assert(clicks == 2 and sawDown)
        MOUSE_EVENT(btn, "OnClick", "RightButton")
        assert(clicks == 3 and not sawDown)
        btn:RegisterForClicks()
        MOUSE_EVENT(btn, "OnClick", "RightButton")
        assert(clicks == 3)

        -- SecureTemplates.lua:450-464,792-826 selects a saved macro before inline text.
        local sec, ran = CreateFrame("Button", nil, nil, "SecureActionButtonTemplate"), 0
        _G._luagame_sec = function() ran = ran + 1 end
        sec:SetAttribute("useOnKeyDown", false)
        sec:SetAttribute("macrotext1", "/run _luagame_sec()")
        sec:Click("LeftButton", true)
        sec:Click("LeftButton", false)
        assert(ran == 0, "macro ran without type1 == 'macro'")
        sec:SetAttribute("type1", "macro")
        sec:Click("LeftButton", true)
        assert(ran == 0, "useOnKeyDown=false ran on down edge")
        sec:Click("LeftButton", false)
        assert(ran == 1)
        MOUSE_EVENT(sec, "OnClick")
        assert(ran == 2)
        GetMacroInfo = function(id)
            if id == 1 then return "Saved", nil, "/run savedRan = true" end
        end
        sec:SetAttribute("macro1", 1)
        MOUSE_EVENT(sec, "OnClick")
        assert(savedRan and ran == 2)
        sec:SetAttribute("macro1", "Missing")
        MOUSE_EVENT(sec, "OnClick")
        assert(ran == 2)
        LOCKDOWN = true
        assert(not pcall(sec.SetAttribute, sec, "macrotext1", "/run _luagame_sec()"))
        LOCKDOWN = false
        _G._luagame_sec = nil

        -- ScrollFrame:UpdateScrollChildRect recomputes scroll range and fires OnScrollRangeChanged.
        local sf, sc, rangeEvents, lastY = CreateFrame("ScrollFrame"), CreateFrame("Frame"), 0, 0
        sf:SetSize(200, 100)
        sc:SetSize(200, 350)
        sf:SetScript("OnScrollRangeChanged", function(_, _, y) rangeEvents = rangeEvents + 1; lastY = y end)
        sf:SetScrollChild(sc)
        assert(sf:GetVerticalScrollRange() == 250 and rangeEvents == 1 and lastY == 250)
        sc:SetHeight(500)
        sf:UpdateScrollChildRect()
        assert(sf:GetVerticalScrollRange() == 400 and rangeEvents == 2 and lastY == 400)
    """)
    luagame.ui().execute("TICK(2) assert(not calls and not GetCurrentKeyBoardFocus())")
    lua.execute("TICK(0) assert(calls==2)")
    # Cached chunks must run in the receiving VM, even across a same-size, same-mtime edit.
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp, "addon.lua")
        path.write_bytes(b"calls = (calls or 0) + 1")
        stamp = path.stat()
        luagame.execute_file(lua, path, path.name)
        fresh = luagame.runtime()
        luagame.execute_file(fresh, path, path.name)
        assert lua.globals().calls == 3 and fresh.globals().calls == 1
        path.write_bytes(b"calls = (calls or 0) + 2")
        os.utime(path, ns=(stamp.st_atime_ns, stamp.st_mtime_ns))
        luagame.execute_file(fresh, path, path.name)
        assert fresh.globals().calls == 3
    print("UI states, hooks, events, parents, focus, vocabulary and nested timers passed")


if __name__ == "__main__":
    if sys.argv[1:2] == ["--placed"]:
        print(placed(int(sys.argv[2])))
    else:
        main()
