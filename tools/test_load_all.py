"""The reload and second-run checks use the walking addons' real TOCs."""
import os
from pathlib import Path
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import load_all
import luagame


def dependencies(installed):
    header, tile = "WowCompanion_Walk1", "WowCompanion_Walk1_1"
    chain = ["WowCompanion", "WowCompanion_Travel", header, tile]
    for state in ("disabled", "enabled"):
        addons = {name: installed[name].copy() for name in chain}
        with tempfile.TemporaryDirectory() as scratch:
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


def main():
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
    pack = "WowCompanion_Walk0"

    def load_pack(name):
        if name == addon:
            lua.execute(source, name="@" + addon + "/" + file)
        elif name == pack:
            lua.execute((root / pack / "Map.lua").read_text(encoding="utf-8"))
        else:
            assert name == "WowCompanion", f"--again ran {name} with a disabled header"

    with tempfile.TemporaryDirectory() as scratch:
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
    print("Walk.lua preserves the populated map. Its scratch regression was detected.")

    # Verify load_all.DRIVE attributes deterministic handler instruction work below the watchdog.
    import work_budget

    drive = luagame.runtime()
    drive.execute("""
        FIRSTERR, HUNG = {}, {}
        HEAPLIMIT, WATCHDOG, COUNTING, FRAMENO = 1e9, 1e9, true, 1
        FAULTS = function() return 0 end
    """)
    drive.execute(load_all.DRIVE)
    run = drive.globals().RUN
    _, ok_base, base_ticks = run("handler", "test", drive.eval("function() local s=0 for i=1,20000 do s=s+i end return s end"))
    _, ok_slow, slow_ticks = run("handler", "test", drive.eval("function() local s=0 for i=1,60000 do s=s+i end return s end"))
    assert ok_base and ok_slow and slow_ticks > base_ticks, (base_ticks, slow_ticks)
    assert int(drive.globals().PEAK_HANDLER) == int(slow_ticks)
    try:
        work_budget.assert_no_regression("load_all_handler", {"peak_handler": int(slow_ticks)}, {"peak_handler": int(base_ticks)})
    except AssertionError:
        pass
    else:
        raise AssertionError("excess handler work below watchdog was not rejected")
    print("load_all.DRIVE deterministic handler instruction attribution passed.")


if __name__ == "__main__":
    main()
