-- Only wc-dev coverage run loads this observer. No normal test or addon installs it.
local library, chunk, emit, nondet = ...
assert(_VERSION == "Lua 5.1")
local install = assert(package.loadlib(library, "install"))
install()
local sethook = debug.sethook
function debug.sethook(thread, ...)
    sethook(thread, ...)
    install(thread)
end
if debug.counter then
    local counter = debug.counter
    function debug.counter(...)
        local a, b = counter(...)
        install()
        return a, b
    end
end
if nondet and os and os.clock then
    local clock = os.clock
    function os.clock()
        nondet("os.clock")
        return clock()
    end
end
if chunk then
    local compile = loadstring
    function loadstring(text, name)
        if type(text) == "string" and text:byte() ~= 27 then
            text = chunk(text, name) or text
        end
        return compile(text, name)
    end
    local file = loadfile
    function loadfile(path)
        if not path then return file() end
        local input = io.open(path, "rb")
        if not input then return file(path) end
        local text = input:read("*a")
        input:close()
        return loadstring(text, "@" .. path)
    end
end
if not emit then return end

-- Snapshot before dispatch. A binding is a possible attempt, including while a
-- page has to refuse it. Never execute a command or build a menu to find out.
local C, pages, owners, seen, keys = {}, {}, {}, {}, {}
local getinfo, addon = debug.getinfo, {}
__wc = C
local function record(screen, state, input, hit)
    local row = table.concat({hit and "hit" or "bound", screen, state, input}, "\t") .. "\n"
    if not seen[row] then
        seen[row] = true
        emit(row)
    end
end

local function snapshot(d)
    local t, screen, state = d.owner, d.name, "ready"
    local item
    if d.nav then
        local place = d.nav:Top().place
        local kind = place.kind
        if kind == "thing" then kind = place.key:match("^([^:]+):") or kind
        elseif kind == "list" then kind = place.set or kind end
        screen = screen .. "/" .. kind
        local m = t.model
        if m and m.failed then state = "error"
        elseif t.waiting or m and m.waiting then state = "loading"
        elseif m and m.items then state = #m.items == 0 and "empty" or "populated" end
    elseif t then
        local place = t:Top()
        -- A fixture can push an invented page onto a real tab. Only a page
        -- whose row builder has tagged addon instructions belongs in the map.
        local build = place.items
        if not build then return end
        if addon[build] == nil then
            addon[build] = (next(getinfo(build, "L").activelines) or 0) < 0
        end
        if not addon[build] then return end
        local id = place.id and tostring(place.id):match("^[^:]+") or place.kind
        screen = screen .. "/" .. (id or "front")
        item = t:InputRow()
        local entry = item and item.e
        local sending = id == "send" and WC.Mail and WC.Mail.Sending and WC.Mail.Sending()
        if sending then
            state = "send " .. sending.state
            if not WC.Mail.Open() then state = state .. " / mailbox closed" end
        elseif t.wait then state = "loading"
        elseif entry and entry.checking then state = "price checking"
        elseif entry and entry.failed then state = "failed"
        elseif entry and entry.unpriced then state = "no price"
        elseif item and item.posting then state = "posting"
        elseif item and item.action and item.action.wait then state = "waiting"
        elseif item and item.action and item.action.cant then state = "unavailable"
        elseif t.editing then state = "editing"
        elseif t.formFocus then state = "form"
        elseif t.items then state = #t.items == 0 and "empty" or "populated" end
    elseif d.panel then
        state = not d.panel.IsOpen() and "closed" or d.panel.IsLive() and "live" or "saved"
    end
    if t and (t.armedTap or t.hold and not t.hold.upAt) then state = "press pending"
    elseif t and t.confirming then state = "confirming" end
    if d.panel or d.name == "Chat" then
        if WC.Stream and WC.Stream.State then
            local watch = WC.Stream.State()
            state = state .. (watch.armed and " / stream armed" or " / stream down")
        end
    end
    if InCombatLockdown and InCombatLockdown() then state = state .. " / combat" end
    return screen, state, item
end

-- Use page identifiers and action terms, never prices, item names or chat text.
local function action(screen, press)
    if not press then return end
    if press.words == "Guide me" or press.label == "Guide me" then return "guide" end
    if press.words == "Stop guiding" or press.label == "Stop guiding" then return "stop guiding" end
    if screen == "Errands/plan" and press.secure then return press.hold and "auction" or "mail" end
    if not (press.secure or press.hold or press.words == "Post") then return end
    return ({["Counter/selling"]="post", ["Counter/yours"]="cancel", ["Counter/buy"]="buy or bid",
        ["Counter/send"]="send", ["Counter/inbox"]="mail", ["Counter/bids"]="bid"})[screen]
end

local function observe(d, actual)
    if not d or not d.page or not d.page.pad and not d.pad then return end
    local pad = d.pad or d.page.pad
    local screen, state, item = snapshot(d)
    if not screen then return end
    local function bound(input, verb)
        record(screen, state, input .. (verb and " / " .. verb or ""), input == actual)
    end
    if d.panel then
        bound("New panel")
        if not d.panel.IsOpen() then return end
    end
    if not (WC.Mouse and WC.Mouse()) then
        if pad.crossDown then bound("Cross", action(screen, item and item.action)) end
        if pad.crossUp and d.owner and (d.owner.armedTap or d.owner.hold and not d.owner.hold.upAt) then
            bound("Release", action(screen, item and item.action))
        end
        if d.window or rawget(pad, "circle") or actual == "Back" then bound("Back") end
        if pad.move or pad.scroll then bound("Up") bound("Down") end
        if pad.move or pad.step then bound("Left") bound("Right") end
        if pad.square or pad.squarePress then
            local press = item and item.secondary
            if d.nav and actual == "Square" then press = {words=pad.squareLabel()} end
            bound("Square", action(screen, press))
        end
        if pad.openMenu or pad.menu then bound("Triangle") end
        if d.window then
            for _, button in pairs(keys) do
                if button == "TabPrev" or button == "TabNext" then bound(button) end
            end
        end
    elseif d.owner then
        local list = d.owner.list
        if list then
            for _, row in pairs(list.painted or {}) do
                if row.entry and not row.inert and not row.dim and row:IsVisible() then
                    bound("Left click")
                    bound("Right click")
                    if row.entry.kind == "thing" and row.entry.dest then bound("Double click") end
                end
            end
        elseif d.nav and d.owner.model and d.owner.model.items then
            for _, entry in ipairs(d.owner.model.items) do
                if entry.kind == "thing" or entry.kind == "door" or entry.kind == "command" then
                    bound("Left click")
                    bound("Right click")
                    if entry.kind == "thing" and entry.dest then bound("Double click") end
                end
            end
        end
    end
end

function C.keys(bindings)
    for _, pair in ipairs(bindings) do keys[pair[2]] = pair[2]:sub(6) end
end
function C.draw(page) observe(pages[page]) end
function C.focus(page)
    local d = pages[page]
    if d then d.window = true observe(d) end
end
function C.tab(page, name)
    if not page then return end
    if not pages[page] then C.bind(page, name) end
    C.focus(page)
end
function C.guide(page, ...)
    local d = pages[page]
    local verb = d and action(d.name, {words=(...)})
    if verb then
        local screen, state = snapshot(d)
        record(screen, state, "Square / " .. verb, false)
    end
    return ...
end
function C.back(page, fn)
    if fn then return function(...)
        observe(pages[page], "Back")
        return fn(...)
    end end
end
function C.key(name, down, built, focused, page)
    local w = built()
    if not w or not focused(w) or WC.Drawer and WC.Drawer.Open() then return end
    local p = page(w)
    if down then observe(pages[p], keys[name]) end
end
function C.button(name, fn, built, focused, page)
    return function(b, button, down, ...)
        C.key(name, down, built, focused, page)
        return fn(b, button, down, ...)
    end
end

-- The small fixtures dispatch straight to the same page pad without a window.
function C.bind(page, name, owner, nav)
    local d = {page=page, name=name, owner=owner, nav=nav}
    pages[page] = d
    if owner then owners[owner] = d end
    local pad = page.pad
    if not pad or not owner then return end
    local function wrap(key, input)
        local fn = rawget(pad, key)
        if fn then pad[key] = function(x,y,...)
            local what = input
            if key == "move" then
                what = y < 0 and "Up" or y > 0 and "Down" or x < 0 and "Left" or "Right"
            end
            observe(d, what)
            return fn(x,y,...)
        end end
    end
    wrap("move")
    wrap("crossDown", "Cross")
    wrap("crossUp", "Release")
    wrap("square", "Square")
    local mt = getmetatable(pad)
    if mt and type(mt.__index) == "function" then
        local index = mt.__index
        mt.__index = function(self, k)
            local fn = index(self, k)
            if k == "circle" then return C.back(page, fn) end
            return fn
        end
    end
end
function C.panel(page, pad, panel)
    if not page then return end
    pages[page] = {name="Panel", page=page, pad=pad, panel=panel, window=true}
    observe(pages[page])
end
function C.incoming(panel)
    local screen, state = snapshot({name="Panel", panel=panel})
    record(screen, state, "New panel", true)
end
function C.click(b, button, double)
    while b and not pages[b] do b = b:GetParent() end
    if b then observe(pages[b], double and "Double click" or button == "RightButton" and "Right click" or "Left click") end
end
function C.verb(owner, a, hit)
    local d = owners[owner]
    if not d or not a or not WC.Mouse() then return end
    local screen, state = snapshot(d)
    if not screen then return end
    local verb = action(screen, a.press or a)
    record(screen, state, "Click verb" .. (verb and " / " .. verb or ""), hit)
end
-- Sample the visible terms before a redraw or refusal can replace them.
function C.press(owner, marker, button)
    if (not button or button == "LeftButton") and marker:IsVisible() and marker.page == owner:Top() then
        C.verb(owner, marker.action, true)
    end
end
-- A capture only witnesses bindings in the same live state used at dispatch.
function C.story(screen)
    local w = WC.WindowStore.Built()
    if not w then return end
    local p = screen == "agent:panel" and WC.WindowStore.PanelProvider().page() or w.pages[w.currentTab]
    observe(pages[p])
end
