TAB(PAGE)
local pad = PAGE.pad
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
local tool
for _, r in ipairs(REGIONS) do if r.entry then tool = tool end end
local out = {}
local function items(t)
	local k, labels = {}, {}
	for _, it in ipairs(t.items) do
		k[#k + 1] = it.key
		local l = it.label
		if type(l) == "table" then l = (l.big and "big:" or "") .. l.text end
		if l then labels[#labels + 1] = l end
	end
	return table.concat(k, ","), table.concat(labels, "|")
end
-- the tool behind the page: the one ToolPage made for "Errands"
local function prompt(key)
	for _, p in ipairs(pad.prompts()) do if p[1] == key then return p[2] end end
end
return function(t)
	out.front, out.front_labels = items(t)
	out.front_back = prompt("PAD2")
	out.plan_right = t.items[1].right
	out.plan_detail = t.items[1].slab.next .. "|" .. t.items[1].slab.away
	out.plan_route = table.concat((function() local o = {} for i, st in ipairs(t.items[1].slab.stops) do o[i] = tostring(st) end return o end)(), ",")
	out.plan_square = t.items[1].secondary and t.items[1].secondary.words
	t.chosen = "errand:9"
	t:Draw()
	local removed
	WC.Errands.Remove = function(id) removed = id end
	local entries = pad.menu()
	assert(#entries == 2 and entries[2][1] == "Hide tracker")
	local action = entries[1]
	assert(action[1] == "Remove errand")
	assert(action.hold == WC.HOLD and not removed and t:Top().id == "plans")
	action[2]()
	assert(removed == STANDING.id and t:Top().id == "plans")
	out.standing_square = prompt("PAD3") or (t:Chosen().secondary and t:Chosen().secondary.words)
	t.chosen = "plan:Town run"
	t:Draw()
	pad.crossDown()
	out.trail = t:TrailWords()
	out.back = prompt("PAD2")
	out.steps, out.stops = items(t)
	-- entering a plan lands on the step headed to (step:3), done steps before it
	out.plan_first_chosen = t.chosen
	-- every errand is a stop and never dim (the player, 2026-12-09: "the ERRAND ITSELF should basically
	-- never" grey): the cursor walks every step, done ones too
	do
		local visited, bad = {}, {}
		t:Move(-10)
		local function rec()
			local it = t:Chosen()
			local row = t.chosen and t.list:RowOf(t.chosen)
			if it and (not WC.Row.IsStop(it) or (row and (row.dim or row.inert))) then bad[#bad + 1] = t.chosen end
			if t.chosen then visited[t.chosen] = true end
		end
		rec()
		for _ = 1, 10 do pad.move(0, 1) rec() end
		for _ = 1, 10 do pad.move(0, -1) rec() end
		out.plan_walk_bad = table.concat(bad, ",")
		local all = true
		for i = 1, 6 do all = all and visited["step:" .. i] == true end
		out.plan_walk_all = all
		-- a done step: ticked, its words "Done" in grey, the row itself live and lit like any
		local r1 = t.list:RowOf("step:1")
		local gr, gg, gb = GRAY_FONT_COLOR.r, GRAY_FONT_COLOR.g, GRAY_FONT_COLOR.b
		local wc = r1.stateWords.textColor
		out.done_look = not r1.dim and not r1.inert and r1.icon.atlas == "common-icon-checkmark"
			and r1.stateWords:GetText() == "Done" and wc ~= nil and math.abs(wc[1] - gr) < 0.01 and math.abs(wc[3] - gb) < 0.01
	end
	-- away from the mailbox and the house: each errand still a live stop saying where it is done; its
	-- verb greyed with its one word (cross's in the legend, the mouse's button), square Guide me live
	do
		local wasOpen, wasMail = WC.Market.Open, WC.Mail
		WC.Market.Open = function() return nil end
		WC.Mail = { Open = function() return false end }
		STEPS[4].place.nearest = "mailbox"
		local extra = { id = 99, step = 7, plan = "Town run", text = "Nowhere buy", place = {}, done = { bought = { item=3730,count=1 } },
			added = 0 }
		STEPS[7] = extra
		t:Draw()
		local r4, r99 = t.list:RowOf("step:4"), t.list:RowOf("step:99")
		out.away_mail_step = ("%s|%s|%s|%s"):format(tostring(r4.dim), r4.stateWords:GetText(), tostring(WC.Row.Cant(r4.entry)),
			tostring(r4.entry.secondary and r4.entry.secondary.words))
		out.away_buy_step = ("%s|%s|%s"):format(tostring(r99.dim), tostring(r99.stateWords:GetText() == "Auction house"), tostring(WC.Row.Cant(r99.entry)))
		t.chosen = "step:99"
		t:Draw()
		out.away_buy_chosen = t.chosen == "step:99" and WC.Row.Action(t:Chosen()) == nil and prompt("PAD1")
		STEPS[7] = nil
		STEPS[4].place.nearest = nil
		WC.Market.Open, WC.Mail = wasOpen, wasMail
		t:Draw()
	end
	-- the cursor on the Mailbox's first step
	t.chosen = "step:3"
	t:Draw()
	out.square = t:Chosen().secondary and t:Chosen().secondary.words
	pad.square()
	out.aimed = AIMED
	t.chosen = "step:4"
	t:Draw()
	out.cross_words = prompt("PAD1")
	-- cross releases the errand's auction collection inside the secure press
	out.cross_armed = pad.crossDown()
	local function release()
		local up = pad.crossUp()
		if up and up.press then WC.Press(up.label, up.press) end
	end
	release()
	out.collected = COLLECTED
	-- the step whose last press failed: why, on its row
	t.chosen = "step:5"
	t:Draw()
	ANSWER_ITEM(3730)
	WC.Errands.Failed(STEPS[5], STEPS[5].failed.why)
	t:Draw()
	local row = t.list:RowOf("step:5")
	out.failed_words = row and row.stateWords:GetText()
	t.chosen = "step:3"
	t:Draw()
	-- Selecting the actual route step is the read; no preliminary key edge.
	do
		local e = STEPS[3]
		e.done.posted = {item=2318,count=3,got=1,each=100,length=2}
		local warm, reads, sent = false, 0, 0
		local trade = WC.Trade
		local quote, post, postLook, itemCount = trade.PostQuote, trade.Post, trade.PostLook, C_Item.GetItemCount
		C_Item.GetItemCount = function(id) return id == 2318 and 5 or 0 end
		trade.PostQuote = function()
			if warm then return "Ready", 23, "L2318" end
			return "Reading"
		end
		trade.Post = function(link,n,each,len)
			assert(PRESSING==3 and link=="L2318" and n==2 and each==100 and len==2)
			sent=sent+1
		end
		-- the house asked once a selection: draws never ask it again, answered or not (an unanswered
		-- look was asked again at every draw, spending the house's throttle, 2026-12-09)
		local answer, fresh
		trade.PostLook = function(id, done)
			assert(id == 2318)
			if fresh then return false end
			reads = reads + 1
			answer = done
			return true
		end
		t:Draw()
		assert(reads==1 and not WC.Row.Action(t:InputRow()) and sent==0)
		t:Draw() t:Draw()
		assert(reads==1, "a draw asked the house again while its look was out: " .. reads)
		answer(true)
		t:Draw() t:Draw()
		assert(reads==1, "a draw asked the house again after a look with no answer: " .. reads)
		t.chosen = "step:4" t:Draw()
		t.chosen = "step:3" t:Draw() t:Draw()
		assert(reads==2, "a selection anew did not ask again after no answer: " .. reads)
		answer(false)
		fresh = true
		t.chosen = "step:4" t:Draw()
		t.chosen = "step:3" t:Draw() t:Draw()
		assert(reads==2, "a fresh read was asked again: " .. reads)
		warm=true
		t:Draw()
		assert(WC.Row.Action(t:InputRow()).hold == WC.HOLD)
		local function gesture(seconds)
			assert(pad.crossDown() == "armed")
			BASE=BASE+seconds
			local res = pad.crossUp()
			if res and res.press then WC.Press(res.label, res.press) end
		end
		gesture(.1); assert(sent==0)
		gesture(1); assert(sent==1)
		trade.PostQuote,trade.Post,trade.PostLook,C_Item.GetItemCount=quote,post,postLook,itemCount
		e.done.posted, e.done.sent = nil, {to="Bank",money=100,got={}}
		t:Draw()
		assert(WC.Row.Action(t:InputRow()).words=="Prepare mail to Bank")
		e.done.sent=nil
		-- a cancel step: its own press, held, cancels its next listing for the house's fee, its errand named
		e.done.cancelled = { item = 2318, auctions = { 77 }, got = {} }
		local listings, cancel, cancelled = LISTINGS, trade.Cancel, nil
		LISTINGS = { { auction = 77, id = 2318, units = 3, each = 100, total = 300, status = "active" } }
		trade.Cancel = function(a) cancelled = PRESSING == 3 and a end
		PRESSING = nil
		t:Draw()
		assert(WC.Row.Action(t:InputRow()).hold == WC.HOLD and WC.Errands.State(e).press.words=="Cancel 3 for " .. WC.Style.Money(12))
		gesture(.1); assert(not cancelled)
		gesture(1); assert(cancelled == 77, "the held cancel step cancelled nothing, or not as its errand's")
		e.done.cancelled, LISTINGS, trade.Cancel = nil, listings, cancel
		t:Draw()
	end
	-- the rows' indent
	local xs = {}
	for i = 1, #t.items do
		local row = t.list.painted[i]
		for _, p in ipairs(row.points) do if p[1] == "TOPLEFT" then xs[p[4]] = true end end
	end
	local xl = {}
	for x in pairs(xs) do xl[#xl + 1] = tostring(x) end
	out.indent = table.concat(xl, ",")
	-- every text fits at each window size: the plans, a plan
	local misfits = {}
	for _, w in ipairs(PAGE_WIDTHS) do
		t:Home()
		for _, b in ipairs(FIT(t, w)) do misfits[#misfits + 1] = b end
		t:Push(t.items[1].dest.place)
		for _, b in ipairs(FIT(t, w)) do misfits[#misfits + 1] = b end
	end
	out.misfits = table.concat(misfits, "\n")
	return out
end
