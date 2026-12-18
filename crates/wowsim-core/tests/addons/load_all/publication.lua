local function execute(path, text) assert(loadstring(text, "@"..path))() end
execute("Publisher.lua", [[
WC = {Travel = {}, Module = function() return {On = function() end} end,
    List = function() return {} end, Send = function() end, Held = function() end,
    Capabilities = function() return {} end}
WowCompanion_Strip = {Send = function() end}
Registry = {nested = {value = 7, callback = function() end}}
Registry.self = Registry
local items = {}
Registry.kept = {[items] = {items = items}}
]])
local compare = snapshot("Publisher.lua")
execute("Publisher.lua", "Registry.nested = {value = 7, callback = function() end}")
assert(compare()() == nil)
Registry.nested.value = 8
assert(compare()() == "Registry.nested.value")
Registry.nested.value, Registry.nested.callback = 7, nil
assert(compare()() == "Registry.nested.callback")
execute("Contributor.lua", "Registry.nested.callback = function() end")
compare = snapshot("Publisher.lua")
execute("Publisher.lua", "Registry.nested.callback = function() end")
assert(compare()() == "Registry.nested.callback")

execute("Factory.lua", "function Wrap(label, fn) return function() return label, fn() end end")
local body = "Registry.run = function() end; Registry.wrapped = Wrap('reader', Registry.run)"
execute("Reader.lua", body)
Registry.alias = Registry.run
compare = snapshot("Reader.lua")
execute("Reader.lua", body)
assert(compare()() == nil)
compare = snapshot("Consumer.lua")
execute("Consumer.lua", "Registry.alias = Registry.run")
assert(compare()() == nil)
compare = snapshot("Reader.lua")
execute("Reader.lua", body:gsub("'reader'", "'different'"))
assert(compare()() == "Registry.wrapped")

Registry.module = {enabled = true}
Registry.handlers = {[Registry.module] = 7}
compare = snapshot("Publisher.lua")
Registry.handlers[Registry.module] = nil
Registry.module = {}
Registry.handlers[Registry.module] = 7
local deferred = compare()
assert(deferred() == "Registry.module.enabled")
Registry.module.enabled, Registry.nested.value = true, 9
assert(deferred() == nil)
