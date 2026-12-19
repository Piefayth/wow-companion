local tool = TOOL
WC.Mouse = function() return true end
CLOCK = 100
GetTime = function() return CLOCK end
OPEN = "Horde"
local fire = MOUSE_EVENT
local out = {}
local function verb(label)
	for _, b in ipairs(REGIONS) do
		if b.kind == "Button" and type(b.action) == "table" and b.action.label == label and b:IsVisible() then return b end
	end
end
local function verbs()
	local t = {}
	for _, v in ipairs(tool.verbs or {}) do t[#t + 1] = v.label end
	return table.concat(t, "|")
end
local function act(b)
	assert(b and b.action and not b.action.disabled and b:IsVisible(), "no available verb")
	fire(b, "OnMouseDown")
	fire(b, "OnClick")
	tool:Draw()
end
local function click(key)
	local r = assert(tool.list:RowOf(key), "no row " .. key .. " painted")
	r.scripts.OnMouseDown(r, "LeftButton")
	r.scripts.OnClick(r, "LeftButton")
end
-- a new visit: nothing read in it yet (the house opened again)
WC.Errands.Visit()
tool:Home()
tool:Draw()
-- a buy: a click selects it, reads it and spends nothing; its named Buy buys once, as its errand's
PRESSING = nil
local b4 = #PRESSED
click("errand:2")
assert(#PRESSED == b4 and tool:Top().id == "plans", "selecting an errand navigated or spent")
LOOK = { id = 4234, commodity = true, full = true, rows = { { each = 179, units = 12 } } }
ANSWER_ITEM(4234)
tool:Draw()
act(assert(verb("Buy 3 for " .. WC.Style.Money(537)), "no errand Buy: " .. verbs()))
out.bought = ("%d|%s|%s|%s"):format(#PRESSED - b4, tostring(PRESSED[#PRESSED]), tostring(PRESSING), tostring(PRESSED_IN[#PRESSED_IN]))
-- a post: a cold one reads first; a deposit changed between press and release posts nothing; its named
-- Post posts once, as its errand's
LOOK, NOLOOKS, LOOKING = nil, true, nil
b4 = #PRESSED
local itemCount = C_Item.GetItemCount
C_Item.GetItemCount = function(id) return id == 2318 and 10 or 0 end
click("errand:4")
assert(LOOKING and #PRESSED == b4, "a cold post must read, not post")
NOLOOKS = nil
LOOK = {id=2318, full=true, rows={}}
LOOK_ANSWER()
tool:Draw()
local post = assert(verb("Post 3 for " .. WC.Style.Money(300)), "no errand Post: " .. verbs())
fire(post, "OnMouseDown"); POST_FEE = 24; fire(post, "OnClick")
assert(#PRESSED == b4, "a changed deposit posted")
tool:Draw()
act(verb("Post 3 for " .. WC.Style.Money(300)))
out.posted = ("%d|%s|%s|%s"):format(#PRESSED - b4, tostring(PRESSED[#PRESSED]), tostring(PRESSING), tostring(PRESSED_IN[#PRESSED_IN]))
POST_FEE = nil
C_Item.GetItemCount = itemCount
-- a cancel: its named Cancel cancels its next listing once, as its errand's; its cancel out glints; the
-- listing gone greys its verb, the errand still a stop
LISTINGS = { { auction = 78, id = 2318, units = 3, each = 100, total = 300, status = "active" } }
PRESSING, b4 = nil, #PRESSED
click("errand:6")
tool:Draw()
local st = WC.Errands.State(CANCEL)
assert(st.words == "3 × 100c" and st.count == "1/2" and st.tone == "gold", "a cancel's terms: " .. st.words)
assert(#st.facts == 1 and st.facts[1].text == "Fee" and st.facts[1].value == "12c", "a cancel's fee is its own fact")
act(assert(verb("Cancel 3 for 12c"), "no errand Cancel: " .. verbs()))
out.cancelled = ("%d|%s|%s|%s"):format(#PRESSED - b4, tostring(PRESSED[#PRESSED]), tostring(PRESSING), tostring(PRESSED_IN[#PRESSED_IN]))
CANCELLING = { auction = 78, id = 2318, by = 6 }
st = WC.Errands.State(CANCEL)
assert(st.words == "Cancelling" and st.wait and not st.press, "its cancel out: " .. st.words)
CANCELLING, LISTINGS = nil, {}
tool:Draw()
st = WC.Errands.State(CANCEL)
out.gone = ("%s|%s|%s"):format(tostring(st.cant), tostring(st.verb), tostring(tool.list:RowOf("errand:6") ~= nil))
LISTINGS = nil
WC.Mouse = function() return false end
mo = out
want("the standing errands, each its state and count, never dim; the first selected read", o.rows, "errand:1[Reading listings~1/2~false],errand:2[Not read~2/5~false],errand:4[Not in bags~1/4~false],errand:3[Talk to them~nil~false],errand:6[Gone~1/2~false]")
want("selecting a buy reads its listings, the glint on its row", o.reading, "true|Reading listings")
want("cross on a buy says its terms", o.buy_words, "Buy 3 for 310c")
want("a tap spends nothing", o.tap_spent, 0)
want("a held buy: once, as its errand's, inside a press", o.bought, "price 4234 3 311|2|true")
want("cross on a post says its terms", o.post_words, "Post 3 for 300c")
want("a held post: once, as its errand's, inside a press", o.posted, "L2318:3:100:2|4|true")
want("cross on a cancel says its terms", o.cancel_words, "Cancel 3 for 12c")
want("a held cancel: its next listing, as its errand's, inside a press", o.cancelled, "cancel 78|6|true")
want("a verb that cannot act: greyed with its word, the row a stop", o.cant, "")
want("the mouse's Buy: once, as its errand's", mo.bought, "1|price 4234 3 537|2|true")
want("the mouse's Post: once, as its errand's", mo.posted, "1|L2318:3:100:2|4|true")
want("the mouse's Cancel: once, as its errand's", mo.cancelled, "1|cancel 78|6|true")
want("a listing gone: its verb greyed, the errand still a stop", mo.gone, "Gone|Cancel|true")
