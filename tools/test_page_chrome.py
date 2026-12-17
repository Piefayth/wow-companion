"""Offline row-contract and layout regressions shared by Counter, Errands and the Chat panel."""
import unittest

from wowsim import market as sim_market
from wowsim.client import load_addon_files
from wowsim.window import panel_runtime


class PageChromeTests(unittest.TestCase):
    def test_progress_reuse(self):
        sim_market.load_counter().execute("""
            local bar=WC.Style.Progress(UIParent)
            local gone=0
            local function done() gone=gone+1 end
            local function step(n) for _=1,n do WC.Motion.Step(.05) end end
            bar:Show(); bar:Set(1,2); bar:End(done)
            assert(not bar:GetScript("OnUpdate"))
            step(6); assert(bar.ending and bar:GetAlpha()==1)
            step(2); assert(math.abs(bar:GetAlpha()-.5)<1e-6)
            bar:Set(1,3); step(5)
            assert(not bar.ending and gone==0 and bar:IsShown() and bar:GetAlpha()==1)
            bar:End(done); step(10)
            assert(gone==1 and not bar.ending and not bar:IsShown())
            bar:Show(); bar:End(done); step(1); bar:Hide(); step(12)
            assert(gone==2 and not bar.ending and not bar:IsShown())
        """)

    def test_page_wait_onset_suppresses_short_unmeasured_flashes(self):
        sim_market.load_counter().execute("""
            local bar = WC.Style.Progress(UIParent)
            bar:Hide()
            local now, ended = 10.0, 0
            local oldGetTime = GetTime
            GetTime = function() return now end
            local w = WC.PageWait(bar, function() ended = ended + 1 end)
            local ownerA, ownerB = { id = "a" }, { id = "b" }

            -- Unmeasured wait finishing within 150ms never shows the bar or triggers fade-out.
            assert(w:Update(ownerA, 0, 0, "Reading records", 1, 1, true, false))
            assert(w:Active() and not w:Shown() and not bar:IsShown())
            now = 10.05
            assert(w:Update(ownerA, 0, 0, "Reading records", 1, 1, true, false))
            assert(not w:Shown() and not bar:IsShown())
            now = 10.08
            assert(not w:Update(ownerA, nil, 0, nil, nil, nil, true, false))
            assert(not w:Active() and not w:Shown() and not bar:IsShown() and not bar.ending and ended == 0)

            -- Unmeasured wait persisting >= 150ms shows the bar and fades out on completion.
            now = 20.0
            w:Update(ownerA, 0, 0, "Reading records", 1, 1, true, false)
            assert(not bar:IsShown())
            now = 20.16
            w:Update(ownerA, 0, 0, "Reading records", 1, 1, true, false)
            assert(w:Shown() and bar:IsShown())
            -- Switching to a new owner whose wait is sub-onset hides the old bar immediately.
            now = 20.20
            w:Update(ownerB, 0, 0, "Reading records", 1, 1, true, false)
            assert(not w:Shown() and not bar:IsShown())
            now = 20.24
            w:Update(ownerB, nil, 0, nil, nil, nil, true, false)
            assert(not bar:IsShown() and not bar.ending)

            -- Measured wait (total > 0) shows immediately on frame 0.
            now = 30.0
            w:Update(ownerA, 3, 10, "Reading", 1, 1, true, true)
            assert(w:Shown() and bar:IsShown())
            GetTime = oldGetTime
        """)

    def test_row_precedence_and_purity(self):
        sim_market.load_counter().execute("""
            local R, fight = WC.Row, false
            WC.InCombat = function() return fight end
            for _, kind in ipairs({"Door", "Thing", "Field", "Command", "Fact", "Block"}) do
                for _, terms in ipairs({{}, {wait=true}, {cant="Away"}, {cant="Away", wait=true},
                        {secure=true}, {macro="/wave"}, {noCombat=true}, {secure=true, cant="Gold", wait=true}}) do
                    terms.fn = function() error("evaluating a row executed its verb") end
                    local function immutable(t)
                        return setmetatable({}, {__index=t, __newindex=function() error("row read wrote a key") end})
                    end
                    local action = immutable(terms)
                    local source = {action=action, key="test"}
                    local row = immutable(R[kind](source))
                    assert(source.kind == nil and row.kind == kind:lower())
                    for _, combat in ipairs({false, true}) do
                        fight = combat
                        local cant = terms.cant or combat and (terms.noCombat or terms.secure or terms.macro) and "Fight" or nil
                        local available = not cant and not terms.wait
                        assert(R.Cant(row) == cant)
                        assert(R.Action(row) == (available and action or nil))
                        local dim = kind ~= "Thing" and (cant ~= nil or kind == "Command" and not available)
                        assert(R.IsDim(row) == dim)
                        assert(R.IsStop(row) == (kind ~= "Fact" and kind ~= "Block" and not dim))
                        assert(R.PointerLit(row) == (kind == "Door" or kind == "Command"))
                    end
                end
            end
            fight = true
            for _, kind in ipairs({"search", "field", "area"}) do
                assert(R.Cant(R.Field {widget={type=kind}}) == "Fight")
            end
            assert(not R.Cant(R.Field {widget={type="slots"}}))
            assert(not R.Action(R.Command {}) and R.IsDim(R.Command {}))
            assert(not R.IsStop(R.Door {disabled=true}) and R.IsStop(R.Door {tone="dim"}))
            assert(R.IsStop(R.Thing {disabled=true}))
            local action = {words="Go"}
            assert(R.Action(R.Command {disabled=true, action=action}) == action)
        """)

    def test_list_owns_layout(self):
        sim_market.load_counter().execute(r"""
            local S = WC.Style
            local function frozen(t)
                return setmetatable({}, {__index=t, __newindex=function(_, k) error("list wrote " .. k) end})
            end
            local data = {key="pair", name="Target creature", label={text="HERE", cols={"Count"}},
                detail="note", cells={"10"}, facts="10 kills"}
            local pair = frozen(data)
            local tick = {key="pair", name="B", right="…", rightSample=S.YARD_SAMPLE}
            local rows = {pair, frozen(tick), frozen({name="C", state={words="Done"}})}
            local function fill(row, e)
                row:SetLines(e.name, e.detail)
                row:SetRight(e.right)
                row:SetState(e.state)
            end
            local function draw(w)
                local f = CreateFrame("Frame")
                f:SetWidth(w)
                local l = S.List(f)
                l:View(0, 500)
                assert(l:Pick(rows, "pair#2") == 2)
                l:Lay(rows, 0, 0, 0, false, fill)
                l:Through()
                return l
            end
            local wide, narrow = draw(400), draw(120)
            local h = narrow.tops[2].h
            for _, value in ipairs({"85 yd", "1,020 yd"}) do
                tick.right = value
                wide:Paint()
                narrow:Paint()
                assert(wide.tops[1].cols and wide.painted[1].detail:GetText()=="note")
                assert(not narrow.tops[1].cols and narrow.painted[1].detail:GetText()=="10 kills\nnote")
                assert(narrow.tops[2].h == h and narrow:RowOf("pair#2").right.points[1][1]=="TOPLEFT")
                assert(wide:RowOf("pair#2").right.points[1][1]=="RIGHT")
            end
            assert(S.Ident({rows[2]}, 1)=="pair" and S.Ident(rows, 2)=="pair#2")
            for _, row in ipairs(rows) do assert(next(row)==nil) end
        """)

    def test_tool_chart_header_and_gutter(self):
        sim_market.load_counter().execute("""
            WC.Mouse = function() return true end
            local R, long, working, old = WC.Row, false, false, "now"
            local thing = R.Thing {key="x", name="Selected", menu={{"Open notes", function() end}}}
            local specs = {thing}
            local place = {title="Stability", items=function() return specs end,
                head=function() return "1g", old end,
                progress=function() if working then return 1, 2 end end,
                panel=function(t)
                    t:ShowChart(true)
                    if long then t:Form("x", "Details", {R.Field {key="amount", name="Amount"}}) end
                    t:Lines(long and {{text="New information"}, {text="Another line"}} or {})
                end}
            local t = WC.ToolPage(PAGE, place, "Stability")
            t.body:SetHeight(500)
            t.page.scroll:SetHeight(150)
            t:Draw()
            assert(t.page.content:GetHeight() <= t.page.scroll:GetHeight())
            local w, h, dock = t.page.content:GetWidth(), t.chart:GetHeight(), t.verbHeight
            assert(w == t.page.rows:GetWidth() - WC.ScrollBar.ROOM and h > 0 and dock > 0)
            local room, lay = nil, t.header.trail.Lay
            t.header.trail.Lay = function(self, names, x, width) room = width; return lay(self,names,x,width) end
            t:Draw()
            local firstRoom = room
            for i=2,100 do specs[i] = R.Fact {name="Overflow", key=i} end
            t.chosen, long, working, old = "x", true, true, "several hours ago"
            t:Draw()
            assert(t.page.content:GetHeight() > t.page.scroll:GetHeight())
            assert(#t.verbs == 1 and t.chart:GetHeight() == h and t.verbHeight == dock)
            assert(t.page.content:GetWidth() == w and room == firstRoom)
            specs[1], specs[2] = specs[2], R.Thing {key="replacement", name="Replacement"}
            for i=#specs,3,-1 do specs[i]=nil end
            t:Draw()
            assert(#t.items==2 and t.items[2].key=="replacement" and t.page.content:GetWidth()==w)
            assert(not thing.ident and not thing._mw and not thing.chevron)
            for k in pairs(thing) do assert(k=="key" or k=="kind" or k=="name" or k=="menu") end
        """)

    def test_release_compares_typed_terms(self):
        sim_market.load_counter().execute("""
            local S = WC.Style
            local function offer(expect, macro, revision)
                return S.Terms({ident="item", mouseToken=revision}, {words="Buy", expect=expect, macro=macro})
            end
            assert(S.Same(offer(1, "", 2), offer(1, "", 2)))
            assert(not S.Same(offer(false), offer(nil)))
            assert(not S.Same(offer("a|b", "c"), offer("a", "b|c")))
            assert(not S.Same(offer(1, "", 2), offer(1, "", 3)))
        """)

    def test_confirmation_revalidates_secure_release(self):
        sim_market.load_counter().execute("""
            WC.Mouse = function() return true end
            local page, term, count = {}, "A", 0
            local owner = {name="TestConfirm", Top=function() return page end, Later=function() end}
            WC.RowOwner(owner.name, owner)
            local dock = WC.VerbDock(PAGE, owner, {wrap=true})
            assert(dock:Reserve(0)==0 and dock:Reserve(1)<dock:Reserve(2))
            function owner:Draw()
                dock:Lay({{label="Spend", secure=true, confirm="Spend gold?", token=term,
                    run=function() count=count+1 end}}, "item", 240)
            end
            owner:Draw()
            local b = dock.buttons[1]
            local function click()
                MOUSE_EVENT(b, "OnMouseDown")
                MOUSE_EVENT(b, "OnClick")
            end
            click()
            assert(count==0 and owner.confirming and b.surface:IsVisible())
            MOUSE_EVENT(b, "OnMouseDown")
            term = "B"
            MOUSE_EVENT(b, "OnClick")
            assert(count==0 and not owner.confirming)
            click()
            assert(count==0 and owner.confirming)
            click()
            assert(count==1 and not owner.confirming)
        """)

    def test_panel_map_chart_and_flow(self):
        panel_runtime().execute("""
            local source = {key="x", kind="thing", name="Thing", dest=WC.Row.To("item:8170"),
                action={words="Act", fn=function() end}, secondary={words="Guide me", fn=function() end}}
            local door = {key="door", kind="door", name="Open", dest=WC.Row.To("item:8170")}
            local block = {{text="Facts"}}
            local page = {title="Panel", items={source, door}, flow={{items={1,2}}, {lines=block}}}
            WC.PanelBuild.Build = function() return page end
            MOUSE = true
            for _, kind in ipairs({"map", "chart"}) do
                page.map, page.chart = nil, nil
                page[kind] = kind=="map" and {map=1451} or {reads={}}
                PANEL_REV = (PANEL_REV or 0) + 1
                LINK_HANDLERS.panel({kind="panel", slot="", rev=PANEL_REV, page=PANEL_REV, job=0, writer=0, body={ title="Stable",to="item:8170"}})
                local k = WC.Kept("Panels/Panel")
                local ui = k.ui
                local visual = kind=="map" and ui.mapView.frame or ui.chart
                local h, dock = visual:GetHeight(), ui.dock:GetHeight()
                local function count()
                    local n=0
                    for _, b in ipairs(ui.dockButtons) do if b:IsShown() then n=n+1 end end
                    return n
                end
                local before = count()
                WC.Panel.OnChoose(k.built.items[1])
                assert(count() > before and ui.dock:GetHeight()==dock and visual:GetHeight()==h)
                assert(ui.content:GetWidth()==ui.width - 2*WC.Style.PANEL_PAD - WC.ScrollBar.ROOM)
                assert(not source.ident and not source._mw and not door.chevron and not door.ident)
                assert(not page.laid and not page.flow[2].room and not block.room)
            end
        """)

    def test_errands_map_without_a_position(self):
        sim_market.load_errands_route().execute("""
            TAB(PAGE)
            local t = TOOL
            t.chosen="errand:9"
            t:Draw()
            local function toggle(get, set)
                local saved = get()
                local y = t.linesTop
                assert(y and y < 0)
                set(nil)
                t:Draw()
                assert(t.linesTop==y)
                local note
                for _, r in ipairs(REGIONS) do
                    if r.text=="No map position" then note=r end
                end
                assert(note and note:IsVisible() and note:GetParent():GetHeight()==-y-12)
                set(saved)
                t:Draw()
                assert(not note:IsShown() and t.linesTop==y)
            end
            toggle(function() return STANDING.at end, function(v) STANDING.at=v end)
            t.chosen="plan:Town run"; t:Draw(); t:Press()
            t.chosen="step:3"; t:Draw()
            toggle(function() return STEPS[3].at end, function(v) STEPS[3].at=v end)
        """)

    def test_counter_reload_keeps_open_search(self):
        lua = sim_market.load_counter()
        lua.execute("""
            TAB(PAGE)
            for _, fn in ipairs(PAGE.hooks.OnShow or {}) do fn(PAGE) end
            local x = WC.AuctionBuying
            x.query = "cloth"
            x.Tool():Push(x.front)
            local tab, tool, cat, front, items = TAB, x.Tool(), x.cat, x.front, x.front.items
            function checkReload()
                assert(WC.AuctionBuying == x and TAB == tab and x.cat == cat and x.Tool() == tool)
                assert(tool:Top() == front and x.front == front and x.query == "cloth")
                assert(front.items ~= items)
                tool:Draw()
            end
        """)
        load_addon_files(lua, ("WowCompanion_Counter/AuctionBuying.lua", "WowCompanion_Counter/AuctionCounter.lua"))
        lua.execute("checkReload()")

    def test_sell_queries_only_during_selected_refresh(self):
        sim_market.load_counter().execute("""
            PLAN = {{key="a",id=4234,name="Stock",q=1,p=100,post=true,link="item:4234",deposit=2}}
            NOLOOKS = true
            TAB(PAGE)
            for _, fn in ipairs(PAGE.hooks.OnShow or {}) do fn(PAGE) end
            local t, R = WC.AuctionBuying.Tool(), WC.Row
            local selling = t.list:RowOf("selling").entry.dest.place
            local row = selling.items(t)[1]
            t.chosen = row.key
            for i=1,5 do
                R.Action(row); R.Cant(row); R.IsDim(row); R.IsStop(row); R.PointerLit(row)
            end
            assert(#ASKED_LOOKS==0 and not row.ident and not row._mw)
            POSTING = {link=row.e.link, made=9, total=11}
            local post = selling.items(t)[1]
            assert(post.right=="Posting 9 of 11" and post.rightSample==row.rightSample)
            assert(post.rightSample==STYLE_MONEY(2^53-1))
            POSTING = nil
            t:Push(selling)
            -- the selection's read is sent off the press, by the background runner
            assert(#ASKED_LOOKS==0)
            local runner = WC.Kept("Background").runner
            runner.scripts.OnUpdate(runner, 0.016)
            assert(#ASKED_LOOKS==1)
            for i=1,5 do
                row=t:Chosen()
                R.Action(row); R.Cant(row); R.IsDim(row); R.IsStop(row); t:Draw()
            end
            assert(#ASKED_LOOKS==1)
        """)


if __name__ == "__main__":
    cases = unittest.defaultTestLoader.loadTestsFromTestCase(PageChromeTests)
    raise SystemExit(not unittest.TextTestRunner().run(cases).wasSuccessful())
