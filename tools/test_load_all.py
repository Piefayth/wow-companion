"""The reload and second-run checks use the walking addons' real TOCs and verify Walk.lua preserves maps and saved terrain.
The repo reload's figures are the same from another folder in another process."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from contextlib import redirect_stdout
from io import StringIO

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import load_all
import luagame
import work_budget


def dependencies(installed):
    header, tile = "WowCompanion_Walk1", "WowCompanion_Walk1_1"
    chain = ["WowCompanion", "WowCompanion_Travel", header, tile]
    for state in ("disabled", "enabled"):
        addons = {name: installed[name].copy() for name in chain}
        with tempfile.TemporaryDirectory(dir=work_budget.CACHE) as scratch:
            (Path(scratch) / "AddOns.txt").write_text(f"{header}: {state}\n", encoding="utf-8")
            load_all.enabled(addons, scratch)
        lua = luagame.runtime()
        api = lua.table(C_SpellBook=lua.table(), C_AddOns=lua.table())
        lua.execute(load_all.STAND_IN, api, lua.table(), lua.table())
        files, events = [], []
        load = load_all.addon_loader(lua, addons, files.append, lambda e, n: events.append((e, n)))
        lua.execute("""
            local header, tile, enabled = ...
            local A, player = C_AddOns, UnitGUID("player")
            assert(A.GetAddOnDependencies(tile) == header)
            assert(A.GetAddOnEnableState(tile) == 2)
            for i = 1, 2 do
                local ok, why = A.IsAddOnLoadable(tile, player, true)
                assert(ok == enabled)
                if not enabled then
                    assert(why == "DEP_DISABLED")
                    local loaded, reason = A.LoadAddOn(tile)
                    assert(not loaded and reason == why)
                end
            end
        """, header, tile, state == "enabled")
        assert not files and not events
        if state == "disabled":
            assert list(load([tile], demand=True)) == []
            assert not files and not events
        else:
            lua.execute("assert(C_AddOns.LoadAddOn(...))", tile)
            assert files == chain and events == [("ADDON_LOADED", n) for n in chain]
    print("Disabled header blocks the tile. Enabled header loads before it.")


def coroutine_watchdog():
    lua = luagame.runtime()
    load_all.install_driver(lua)
    lua.execute("""
        WATCHDOG, HEAPLIMIT = ...
        HUNG, FIRSTERR, FAULTS = {}, {}, function() return 0 end
        local job = coroutine.create(function()
            coroutine.yield()
            for i = 1, WATCHDOG * 2 do end
        end)
        assert(coroutine.resume(job))
        RUN("background", "test", function()
            resumed, why = coroutine.resume(job)
        end)
        assert(resumed == false and why:find("WATCHDOG: background", 1, true), why)
        assert(#HUNG == 1 and HUNG[1]:match("^background"))
    """, load_all.SAMPLE_INTERVAL, load_all.HEAP_LIMIT_MB * 1024)


def reload_regressions():
    with tempfile.TemporaryDirectory(dir=work_budget.CACHE) as tmp, redirect_stdout(StringIO()):
        name = "WowCompanion_Window"
        addon = {name: dict(path=tmp, files=["Window.lua"], meta={}, requires=[], optional=[])}

        def measure(file_loops=0, event_loops=0, frame_loops=0):
            Path(tmp, "Window.lua").write_text(f"""
                local function work(n)
                    local s = 0
                    for i = 1, n do s = s + i end
                end
                work({file_loops})
                local big, small = CreateFrame("Frame"), CreateFrame("Frame")
                for _, f in ipairs({{big, small}}) do f:RegisterEvent("PLAYER_ENTERING_WORLD") end
                big:SetScript("OnEvent", function() work(200000) end)
                small:SetScript("OnEvent", function() work({event_loops}) end)
                small:SetScript("OnUpdate", function() work(FRAMENO == 1 and 10 or {frame_loops}) end)
            """, encoding="utf-8")
            return load_all.reload(["--frames", "2"], addon, "Test-Realm")

        clean = measure()
        for head, required in [
            (measure(file_loops=1000000), ["load WowCompanion_Window/Window.lua"]),
            (measure(event_loops=100000), ["PLAYER_ENTERING_WORLD:", "PLAYER_ENTERING_WORLD on "]),
            (measure(frame_loops=1), ["frames:", "OnUpdate of "]),
        ]:
            for peak in ("peak_frame", "peak_event", "peak_handler"):
                assert head[peak] == clean[peak], peak
            try:
                work_budget.assert_no_regression("reload", head, clean, "clean", "planted")
            except AssertionError as error:
                assert all(key in str(error) for key in required), error
            else:
                raise AssertionError(required)


def main():
    coroutine_watchdog()
    work_budget.CACHE.mkdir(parents=True, exist_ok=True)
    reload_regressions()
    root = Path(luagame.ROOT) / "addon"
    installed = load_all.tocs(root)
    dependencies(installed)
    lua = luagame.runtime()
    lua.execute("""
        EVENTS, FRAMES, UPDATERS, HOOKS, BORN, HOOKED = {}, {}, {}, {}, 0, 0
        C_AddOns = {}
        function time() return 0 end
    """)
    snapshot = lua.execute(load_all.PUBLISHED)
    lua.execute("""
        WC = {Travel = {}, Module = function() return {On = function() end} end,
            List = function() return {} end, Send = function() end, Held = function() end,
            Capabilities = function() return {} end}
        WowCompanion_Strip = {Send = function() end}
        Registry = {nested = {value = 7, callback = function() end}}
        Registry.self = Registry
        local items = {}
        Registry.kept = {[items] = {items = items}}
    """, name="@Publisher.lua")
    compare = snapshot("Publisher.lua")
    lua.execute("Registry.nested = {value = 7, callback = function() end}", name="@Publisher.lua")
    assert compare()() is None
    lua.execute("Registry.nested.value = 8")
    assert compare()() == "Registry.nested.value"
    lua.execute("Registry.nested.value = 7; Registry.nested.callback = nil")
    assert compare()() == "Registry.nested.callback"
    lua.execute("Registry.nested.callback = function() end", name="@Contributor.lua")
    compare = snapshot("Publisher.lua")
    lua.execute("Registry.nested.callback = function() end", name="@Publisher.lua")
    assert compare()() == "Registry.nested.callback"

    lua.execute("function Wrap(label, fn) return function() return label, fn() end end", name="@Factory.lua")
    body = "Registry.run = function() end; Registry.wrapped = Wrap('reader', Registry.run)"
    lua.execute(body, name="@Reader.lua")
    lua.execute("Registry.alias = Registry.run")
    compare = snapshot("Reader.lua")
    lua.execute(body, name="@Reader.lua")
    assert compare()() is None
    compare = snapshot("Consumer.lua")
    lua.execute("Registry.alias = Registry.run", name="@Consumer.lua")
    assert compare()() is None
    compare = snapshot("Reader.lua")
    lua.execute(body.replace("'reader'", "'different'"), name="@Reader.lua")
    assert compare()() == "Registry.wrapped"

    lua.execute("Registry.module = {enabled = true}; Registry.handlers = {[Registry.module] = 7}")
    compare = snapshot("Publisher.lua")
    lua.execute("Registry.handlers[Registry.module] = nil; Registry.module = {}; Registry.handlers[Registry.module] = 7")
    deferred = compare()
    assert deferred() == "Registry.module.enabled"
    lua.execute("Registry.module.enabled = true; Registry.nested.value = 9")
    assert deferred() is None

    addon, file = "WowCompanion_Travel", "Walk.lua"
    source = (root / addon / file).read_text(encoding="utf-8")
    lua.execute(luagame.SAVED)
    pack = "WowCompanion_Walk0"
    check_ground = None

    def load_pack(name):
        nonlocal check_ground
        if name == addon:
            lua.execute(source, name="@" + addon + "/" + file)
            check_ground = lua.execute("""
                local ground, map = WowCompanionGroundDB, {}
                ground[0] = map
                return function() assert(WowCompanionGroundDB == ground and ground[0] == map) end
            """)
        elif name == pack:
            lua.execute((root / pack / "Map.lua").read_text(encoding="utf-8"))
        else:
            assert name == "WowCompanion", f"--again ran {name} with a disabled header"

    with tempfile.TemporaryDirectory(dir=work_budget.CACHE) as scratch:
        addons = {n: installed[n].copy() for n in ("WowCompanion", addon, pack, "WowCompanion_Walk1", "WowCompanion_Walk1_1")}
        addons["WowCompanion_Walk1"]["enabled"] = False
        addons[addon].update(path=scratch, files=[file])
        load = load_all.addon_loader(lua, addons, load_pack, lambda e, n: None)
        assert list(load(list(addons))) == ["WowCompanion"]
        bad = source.replace("T.Maps = T.Maps or {}", "T.Maps = {}")
        assert bad != source
        for text, expected in [(source, 0), (bad, 1)]:
            (Path(scratch) / file).write_text(text, encoding="utf-8")
            assert load_all.again(lua, addons, load, lambda dt: None, [addon + "/" + file], snapshot) == expected
            assert lua.eval('C_AddOns.IsAddOnLoaded("WowCompanion_Walk0")') == (True, True)
            check_ground()
    print("Walk.lua preserves the populated map and saved terrain. Its scratch regression was detected.")

    fixture = load_all.blizzard_globals(), sorted(luagame.known()), sorted(luagame.widget())
    metrics = work_budget.compare_to_base("load_all", load_all.repo_work, fixture=fixture)
    for key in ("peak_frame", "peak_handler", "peak_event", "frames", "saved fixtures/Harvest",
                "load WowCompanion_Window/Window.lua", "PLAYER_ENTERING_WORLD"):
        assert metrics[key] > 0, key
    print("Repo reload", len(metrics), "metrics")
    checkout_paths(metrics)


def checkout_paths(metrics):
    """The head's tree copied to another folder and reloaded in a process with other string hashes."""
    import guard
    addon = work_budget.extract(work_budget.working_tree())
    seed = "2" if os.environ.get("PYTHONHASHSEED") == "1" else "1"
    with tempfile.TemporaryDirectory(dir=work_budget.CACHE, prefix="another checkout ") as tmp:
        other = shutil.copytree(addon, Path(tmp) / "addon", copy_function=shutil.copyfile)
        out = Path(tmp) / "metrics.json"
        subprocess.run([*guard.child(), __file__, "--reload", str(other), str(out)],
                       env=dict(os.environ, PYTHONHASHSEED=seed), check=True, stdout=subprocess.DEVNULL)
        elsewhere = json.loads(out.read_text(encoding="utf-8"))
    here = json.loads(json.dumps(metrics))
    differ = sorted(k for k in here.keys() | elsewhere.keys() if here.get(k) != elsewhere.get(k))
    assert not differ, [(k, here.get(k), elsewhere.get(k)) for k in differ]
    print("The repo reload's", len(here), "figures are the same from another folder and process")


if __name__ == "__main__":
    if sys.argv[1:2] == ["--reload"]:
        Path(sys.argv[3]).write_text(json.dumps(load_all.repo_work(sys.argv[2])), encoding="utf-8")
    else:
        main()
