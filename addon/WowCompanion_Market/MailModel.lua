-- What the mail holds of the auction house's, pure (tools/test_mail.py): from the mailbox itself
-- while it is open, else from the trade record and said to be so. The Auction critique (2026-12-04):
-- Collect listed a guess as fact (any "collected" note emptied it, a sale's gold still there;
-- purchases never listed).
--
-- WC.MailModel.Waiting(inbox, record, mailAt) -> { live, asOf, rows = { { kind, name, id, units,
-- money } }, money }:
--   inbox: nil when the mailbox is closed, else its mails as read: { { invoice ("seller", "buyer"
--     or nil), returned (an auction's return by its subject), name (the invoice's item), count, money,
--     items = { { id, n } } } }. kind is "sold" (a seller's invoice: its money), "bought" (a buyer's:
--     its items) or "back" (a cancelled or expired post's return).
--   away: the record's (WowCompanionMarketDB.trades, this character's): each item's units still
--     owed (bought, or a post cancelled or ran out, less what was collected of that item), "bought"
--     or "back" by which owes more; the sales after the last seller's invoice collected. asOf is the
--     mailbox's last opening (mailAt): what the record knew then.
local M = {}
WC.MailModel = M

function M.Waiting(inbox, record, mailAt)
	local out = { rows = {}, money = 0 }
	if inbox then
		out.live = true
		for _, m in ipairs(inbox) do
			if m.invoice == "seller" and (m.money or 0) > 0 then
				out.rows[#out.rows + 1] = { kind = "sold", name = m.name, units = m.count, money = m.money }
				out.money = out.money + m.money
			elseif m.invoice == "buyer" or m.returned then
				for _, it in ipairs(m.items or {}) do
					out.rows[#out.rows + 1] = { kind = m.invoice == "buyer" and "bought" or "back", id = it.id, name = m.name, units = it.n }
				end
			end
		end
		return out
	end
	out.live, out.asOf = false, mailAt
	local bought, back, taken, lastSeller = {}, {}, {}, 0
	for _, t in ipairs(record or {}) do
		if t.ev == "bought" then bought[t.id] = (bought[t.id] or 0) + (t.units or 0)
		elseif t.ev == "cancelled" or t.ev == "expired" then back[t.id] = (back[t.id] or 0) + (t.units or 0)
		elseif t.ev == "collected" then
			if t.id then taken[t.id] = (taken[t.id] or 0) + (t.count or 0) end
			if t.kind == "seller" then lastSeller = math.max(lastSeller, t.at or 0) end
		end
	end
	local ids = {}
	for id in pairs(bought) do ids[#ids + 1] = id end
	for id in pairs(back) do if not bought[id] then ids[#ids + 1] = id end end
	table.sort(ids)
	for _, id in ipairs(ids) do
		local owed = (bought[id] or 0) + (back[id] or 0) - (taken[id] or 0)
		if owed > 0 then
			out.rows[#out.rows + 1] = { kind = (bought[id] or 0) >= (back[id] or 0) and "bought" or "back", id = id, units = owed }
		end
	end
	for _, t in ipairs(record or {}) do
		if t.ev == "sold" and (t.at or 0) > lastSeller then
			out.rows[#out.rows + 1] = { kind = "sold", id = t.id, units = t.units, money = t.total or 0 }
			out.money = out.money + (t.total or 0)
		end
	end
	return out
end
