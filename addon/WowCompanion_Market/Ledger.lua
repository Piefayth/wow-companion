-- The fund's positions, worked out from the trade record (Trade.lua) alone: pure, no
-- game calls, so the same code answers live in the game and can be checked anywhere.
--
-- A position is one item, from the agent's plan to its close. The record holds:
--   plan    pos, id, units, limit (copper each at most), target (each), sellBy (time),
--           giveUp (each: under it, list at the floor or vendor), expect, why, tests (the
--           journal's belief or prediction it tests, optional)
--   revise  pos, any of units limit target sellBy giveUp expect tests, why
--   close   pos, why
-- One position per item is open at a time. A position owns every buy and post of its
-- item since that item's last close (so a plan made after a buy adopts it), every sale,
-- cancel and expiry of an auction it posted, and the seller's invoices of what it posted
-- (an invoice names the item only by name, as its posts record it), the last position to
-- post that item. The invoice is the sale (a commodity sold out may never show as sold):
-- its money is after the cut, with the deposit back. The plan only ever restricts
-- entering: a buy for the fund must fit an open plan (Fits); selling, cancelling and
-- vendoring are never refused.

local L = {}
WC.TradeLedger = L

local FIELDS = { "units", "limit", "target", "sellBy", "giveUp", "expect", "tests" }

-- Copper as coins, each named, as every text of ours for the agents says money: 31046 "3g10s46c",
-- 310 "3s10c", 50000 "5g", 0 "0c", -310 "-3s10c"; a fraction rounds to the copper. The tools'
-- twin is tools/game.py's money (tools/test_money_words.py holds them alike): the icons
-- GetMoneyString names coins with are stripped from a strip read, and "3 10" was read as 3g10s.
function L.Coins(copper)
	local c = math.floor((copper or 0) + 0.5)
	local sign = c < 0 and "-" or ""
	c = math.abs(c)
	local g, s, k = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
	local out = (g > 0 and (g .. "g") or "") .. (s > 0 and (s .. "s") or "")
	return sign .. out .. ((k > 0 or out == "") and (k .. "c") or "")
end
local money = L.Coins

-- every position in the record, oldest first
function L.Positions(list)
	local positions, byPos, open, segment, ofAuction, ofName = {}, {}, {}, {}, {}, {}
	-- events of an item since its last close, waiting for the plan they belong to
	local function claim(p, t) p.events[#p.events + 1] = t end
	for _, t in ipairs(list) do
		if t.ev == "plan" then
			local p = { pos = t.pos, id = t.id, at = t.at, plan = {}, first = {}, revisions = {}, events = {} }
			for _, k in ipairs(FIELDS) do p.plan[k], p.first[k] = t[k], t[k] end
			p.why = t.why
			positions[#positions + 1], byPos[t.pos] = p, p
			open[t.id] = p
			for _, e in ipairs(segment[t.id] or {}) do
				claim(p, e)
				if e.ev == "posted" then
					if e.auction then ofAuction[e.auction] = p end
					if e.name then ofName[e.name] = p end
				end
			end
			segment[t.id] = nil
		elseif t.ev == "revise" then
			local p = byPos[t.pos]
			if p then
				local change = { at = t.at, why = t.why, from = {}, to = {} }
				for _, k in ipairs(FIELDS) do
					if t[k] ~= nil then change.from[k], change.to[k], p.plan[k] = p.plan[k], t[k], t[k] end
				end
				p.revisions[#p.revisions + 1] = change
			end
		elseif t.ev == "close" then
			local p = byPos[t.pos]
			if p then
				p.closed, p.closeWhy = t.at, t.why
				if open[p.id] == p then open[p.id] = nil end
			end
		elseif t.ev == "sold" or t.ev == "cancelled" or t.ev == "expired" then
			local p = t.auction and ofAuction[t.auction]
			if p then claim(p, t) end
		elseif t.ev == "collected" and t.kind == "seller" and t.name then
			local p = ofName[t.name]
			if p then claim(p, t) end
		elseif (t.ev == "bought" or t.ev == "posted") and t.id then
			local p = open[t.id]
			if p then
				claim(p, t)
				if t.ev == "posted" then
					if t.auction then ofAuction[t.auction] = p end
					if t.name then ofName[t.name] = p end
				end
			else
				segment[t.id] = segment[t.id] or {}
				table.insert(segment[t.id], t)
			end
		end
	end
	for _, p in ipairs(positions) do
		local f = { bought = 0, cost = 0, posted = 0, sold = 0, proceeds = 0, back = 0, deposits = 0, paid = 0, paidMoney = 0 }
		for _, e in ipairs(p.events) do
			if e.ev == "bought" then
				f.bought, f.cost = f.bought + (e.units or 0), f.cost + (e.total or 0)
				f.firstBuy = math.min(f.firstBuy or e.at, e.at)
				f.lastBuy = math.max(f.lastBuy or e.at, e.at)
			elseif e.ev == "posted" then f.posted, f.deposits = f.posted + (e.units or 0), f.deposits + (e.deposit or 0)
			elseif e.ev == "sold" then f.sold, f.proceeds = f.sold + (e.units or 0), f.proceeds + (e.total or 0)
			elseif e.ev == "collected" then f.paid, f.paidMoney = f.paid + (e.count or 0), f.paidMoney + (e.money or 0)
			elseif e.ev == "cancelled" or e.ev == "expired" then f.back = f.back + (e.units or 0) end
		end
		-- sold: seen as sold on the house, or paid for by invoice, whichever is more
		f.seen, f.sold = f.sold, math.max(f.sold, f.paid)
		-- on the house now, and in the bags or the mail (bought, not listed, or back)
		f.listed = f.posted - f.sold - f.back
		f.held = f.bought - f.posted + f.back
		p.facts = f
	end
	return positions
end

-- the plan's `key` as it stood at time `at` (its revisions up to then applied)
local function planAt(p, key, at)
	local v = p.first[key]
	for _, r in ipairs(p.revisions) do
		if r.at <= at and r.to[key] ~= nil then v = r.to[key] end
	end
	return v
end

-- the open position of an item, if any
function L.Open(list, id)
	local found
	for _, p in ipairs(L.Positions(list)) do
		if p.id == id and not p.closed then found = p end
	end
	return found
end

-- the next position number
function L.Next(list)
	local n = 0
	for _, t in ipairs(list) do if t.pos and t.pos > n then n = t.pos end end
	return n + 1
end

-- whether a buy of `units` at most `limit` each fits the item's open plan: true, or
-- false and why
function L.Fits(list, id, units, limit)
	local p = L.Open(list, id)
	if not p then return false, "no open plan for it (WC.Trade.Plan first)" end
	local room = (p.plan.units or 0) - p.facts.bought
	if units > room then
		return false, ("position %d plans %d and has bought %d: room for %d"):format(p.pos, p.plan.units or 0, p.facts.bought, room)
	end
	if not limit then return false, ("position %d: give the buy its limit (the plan's is %s each)"):format(p.pos, money(p.plan.limit)) end
	if limit > (p.plan.limit or 0) then
		return false, ("position %d: limit %s each is over the plan's %s"):format(p.pos, money(limit), money(p.plan.limit))
	end
	return true
end

-- The positions as text, under a line of the fund as a whole: its gold, what its open
-- positions hold at cost, and the newest scan's age; then the open positions, then the
-- newest `closed` closed ones (default 5).
-- o = { name = fn(id), now = time, cut = 0.05, gold = copper or nil,
--       scanAt = the newest scan's time or nil, closed = n }
-- A position's gold in for what it sold (the invoices paid, and sales still in the mail
-- at their price after the cut), what those units cost, and its deposits.
local function earned(f, cut)
	local unpaid = math.max(0, f.sold - f.paid)
	local gotIn = f.paidMoney + (f.seen > 0 and f.proceeds * (1 - cut) * unpaid / f.seen or 0)
	return gotIn, f.cost * f.sold / math.max(1, f.bought), f.deposits
end

function L.Text(list, o)
	local name, now, cut = o.name, o.now, o.cut or 0.05
	local function when(t) return t and date("%m-%d %H:%M", t) or "?" end
	local all = L.Positions(list)
	local shown, closed, open, atCost, lastBuy = {}, {}, 0, 0, nil
	for _, p in ipairs(all) do
		if p.facts.lastBuy then lastBuy = math.max(lastBuy or 0, p.facts.lastBuy) end
		if p.closed then closed[#closed + 1] = p
		else
			shown[#shown + 1] = p
			local f = p.facts
			open, atCost = open + 1, atCost + f.cost * (f.listed + f.held) / math.max(1, f.bought)
		end
	end
	for i = math.max(1, #closed - (o.closed or 5) + 1), #closed do shown[#shown + 1] = closed[i] end
	local out = { ("Fund: %s; %d open position%s holding %s at cost; last buy %s; newest scan %s"):format(
		o.gold and money(o.gold) or "unknown", open, open == 1 and "" or "s", money(atCost),
		lastBuy and ("%s (%.0f h ago)"):format(when(lastBuy), (now - lastBuy) / 3600) or "none",
		o.scanAt and ("%s (%.0f min old)"):format(when(o.scanAt), (now - o.scanAt) / 60) or "none") }
	-- the most the positions ever held at once (each its cost from its first buy to its
	-- close, or now), against the fund at its value now (gold and open positions at cost):
	-- the rest has never been in a position
	if o.gold and list[1] then
		local steps = {}
		for _, p in ipairs(all) do
			if p.facts.firstBuy then
				steps[#steps + 1] = { at = p.facts.firstBuy, by = p.facts.cost }
				steps[#steps + 1] = { at = p.closed or now + 1, by = -p.facts.cost }
			end
		end
		table.sort(steps, function(x, y) return x.at < y.at or (x.at == y.at and x.by < y.by) end)
		local held, most = 0, 0
		for _, s in ipairs(steps) do held = held + s.by; most = math.max(most, held) end
		local fund = o.gold + atCost
		out[#out + 1] = ("Never in a position since the record began (%s): %s of the fund's %s (%.0f%%); the most held at once %s.")
			:format(when(list[1].at), money(math.max(0, fund - most)), money(fund), 100 * math.max(0, fund - most) / fund, money(most))
	end
	-- every position's gold summed: what sold, what it cost, the deposits, what is unsold
	local units, sold, gotIn, soldCost, deposits, unsold, unsoldCost = 0, 0, 0, 0, 0, 0, 0
	for _, p in ipairs(all) do
		local f = p.facts
		local g, c, d = earned(f, cut)
		units, sold, gotIn, soldCost, deposits = units + f.bought, sold + f.sold, gotIn + g, soldCost + c, deposits + d
		unsold, unsoldCost = unsold + f.listed + f.held, unsoldCost + f.cost * (f.listed + f.held) / math.max(1, f.bought)
	end
	if units > 0 then
		local net = gotIn - soldCost - deposits
		out[#out + 1] = ("Every position: %d units bought; %d sold for %s after the cut, against %s they cost; deposits %s; net of what sold %s%s; %d unsold, %s at cost.")
			:format(units, sold, money(gotIn), money(soldCost), money(deposits), net < 0 and "-" or "+", money(math.abs(net)),
				unsold, money(unsoldCost))
	end
	if #shown == 0 then
		out[#out + 1] = "No positions: none planned yet (WC.Trade.Plan)."
		return table.concat(out, "\n")
	end
	for _, p in ipairs(shown) do
		local q, f = p.plan, p.facts
		out[#out + 1] = ("#%d %s (%d), planned %s%s"):format(p.pos, name(p.id), p.id, when(p.at),
			p.closed and (", closed " .. when(p.closed) .. ": " .. (p.closeWhy or "")) or ", open")
		out[#out + 1] = ("  plan: %d at most %s each; sell at %s each by %s; give up under %s"):format(q.units or 0,
			money(q.limit), money(q.target), when(q.sellBy), money(q.giveUp))
		out[#out + 1] = ("  expected: %s"):format(q.expect or "?")
		if q.tests then out[#out + 1] = ("  tests: %s"):format(q.tests) end
		out[#out + 1] = ("  why: %s"):format(p.why or "?")
		for _, r in ipairs(p.revisions) do
			local parts = {}
			for _, k in ipairs(FIELDS) do
				if r.to[k] ~= nil then
					local show = (k == "sellBy") and when or ((k == "units" or k == "expect" or k == "tests") and tostring or money)
					parts[#parts + 1] = ("%s %s -> %s"):format(k, show(r.from[k]), show(r.to[k]))
				end
			end
			out[#out + 1] = ("  revised %s: %s; why: %s"):format(when(r.at), table.concat(parts, ", "), r.why or "?")
		end
		for _, e in ipairs(p.events) do
			if e.ev == "bought" then
				out[#out + 1] = ("  %s bought %d for %s (%s each)%s"):format(when(e.at), e.units or 0, money(e.total),
					money((e.total or 0) / math.max(1, e.units or 1)),
					(planAt(p, "limit", e.at) or math.huge) < (e.total or 0) / math.max(1, e.units or 1) and ", over the plan's limit then" or "")
			elseif e.ev == "posted" then
				local target = planAt(p, "target", e.at)
				local off = target and e.each and e.each ~= target
					and (", %s the plan's target of %s then"):format(e.each < target and "under" or "over", money(target)) or ""
				out[#out + 1] = ("  %s posted %d at %s each, length %s, deposit %s%s"):format(when(e.at), e.units or 0,
					money(e.each), tostring(e.length), money(e.deposit), off)
			elseif e.ev == "collected" then
				out[#out + 1] = ("  %s collected the sale of %d: %s (after the cut, with the deposit back)"):format(when(e.at),
					e.count or 0, money(e.money))
			elseif e.ev == "sold" then
				out[#out + 1] = ("  %s sold %d for %s (%s each before the cut)"):format(when(e.at), e.units or 0,
					money(e.total), money((e.total or 0) / math.max(1, e.units or 1)))
			else
				out[#out + 1] = ("  %s %s %d (back by mail)"):format(when(e.at), e.ev, e.units or 0)
			end
		end
		out[#out + 1] = ("  now: bought %d for %s; sold %d (%d paid by invoice, %s); deposits %s; on the house %d; in bags or mail %d")
			:format(f.bought, money(f.cost), f.sold, f.paid, money(f.paidMoney), money(f.deposits), f.listed, f.held)
		-- what the gold earned for the time it was tied up: sold units' net (after the cut,
		-- less what they cost and every deposit) over the cost held, per day held
		if f.firstBuy and f.cost > 0 then
			local gotIn, soldCost, deposits = earned(f, cut)
			local net = gotIn - soldCost - deposits
			local days = math.max(1 / 24, ((p.closed or now) - f.firstBuy) / 86400)
			out[#out + 1] = ("  so far: net %s%s over %.0f h held, %.1f%% of its cost a day"):format(net < 0 and "-" or "+",
				money(math.abs(net)), days * 24, 100 * net / f.cost / days)
		end
		if not p.closed and q.sellBy then
			local left = q.sellBy - now
			out[#out + 1] = left >= 0 and ("  sell-by in %.0f h"):format(left / 3600)
				or ("  sell-by passed %.0f h ago with %d unsold"):format(-left / 3600, f.listed + f.held)
		end
	end
	return table.concat(out, "\n")
end
