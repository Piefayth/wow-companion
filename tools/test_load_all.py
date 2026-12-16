"""Check that rerunning Walk.lua preserves both contributed maps and saved terrain."""
import os
from pathlib import Path
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import load_all
import luagame


def main():
    lua = luagame.runtime()
    lua.execute("""
        EVENTS, FRAMES, UPDATERS, HOOKS, BORN, HOOKED = {}, {}, {}, {}, 0, 0
        LOADED = {WowCompanion_Travel = true}
        C_AddOns = {IsAddOnLoaded = function(name) return LOADED[name] end}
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
    root = Path(luagame.ROOT) / "addon"
    source = (root / addon / file).read_text(encoding="utf-8")
    lua.execute(luagame.SAVED)
    lua.execute(source, name="@" + addon + "/" + file)
    check_ground = lua.execute("""
        local ground, map = WowCompanionGroundDB, {}
        ground[0] = map
        return function() assert(WowCompanionGroundDB == ground and ground[0] == map) end
    """)
    pack = "WowCompanion_Walk0"
    def load_pack(name):
        assert name == pack and not lua.globals().LOADED[name]
        lua.execute((root / pack / "Map.lua").read_text(encoding="utf-8"))
        lua.globals().LOADED[name] = True
    lua.globals().LOADADDON = load_pack
    with tempfile.TemporaryDirectory() as scratch:
        installed = load_all.tocs(root)
        addons = {addon: dict(installed[addon], path=scratch, files=[file]), pack: installed[pack]}
        bad = source.replace("T.Maps = T.Maps or {}", "T.Maps = {}")
        assert bad != source
        for text, expected in [(source, 0), (bad, 1)]:
            (Path(scratch) / file).write_text(text, encoding="utf-8")
            assert load_all.again(lua, addons, lambda dt: None, [addon + "/" + file], snapshot) == expected
            check_ground()
    print("Walk.lua preserved the populated map and saved terrain. The planted map reset was detected.")


if __name__ == "__main__":
    main()
