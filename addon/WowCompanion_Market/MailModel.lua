-- What the mail holds of the auction house's, pure (tools/test_mail.py): from the mailbox itself
-- while it is open, else from the mailbox as last read plus what the record says came since.
-- The record never knows what was taken: mail taken in Blizzard's mailbox, or by its own take-all,
-- leaves no note (18 purchases taken that way were listed as waiting for days, 2026-12-04), so the
-- mailbox's own reading is the only truth of what is left in it.
--
-- WC.MailModel.Read(inbox) -> { rows = { { kind, name, id, units, money } }, money }: the house's
--   mail in a mailbox as read: { { invoice ("seller", "buyer" or nil), returned (an auction's
--   return by its subject), name (the invoice's item), count, money, items = { { id, n } } } }.
--   kind is "sold" (a seller's invoice: its money), "outbid" (a bid's gold back), "bought" (a buyer's: its items) or "back" (a
--   cancelled or expired post's return).
-- WC.MailModel.Waiting(inbox, record, seen, mailAt, pays) -> { live, asOf, unknown, rows, money }:
--   pays(total, house): what a recorded sale pays (WC.House.Pays), a mail's invoice saying its own.
--   inbox: nil when the mailbox is closed, else as Read takes it: then it is the answer, live.
--   seen: the mailbox's last reading, { at, rows, more } (more: mails past the ones the server
--     showed); record: this character's trades (WowCompanionMarketDB.trades); mailAt: when its
--     mailbox was last opened. Away, what waits is the reading's rows and every purchase, cancel,
--     expiry and sale recorded after it (no mailbox opened since: nothing taken). With no reading
--     since the mailbox was last opened, or one that could not see every mail, what was left before
--     is not known: unknown is true, asOf from when it is.
local M = {}
WC.MailModel = M

function M.Read(inbox)
	local out = { rows = {}, money = 0 }
	for _, m in ipairs(inbox or {}) do
		if m.invoice == "seller" and (m.money or 0) > 0 then
			out.rows[#out.rows + 1] = { kind = "sold", name = m.name, units = m.count, money = m.money }
			out.money = out.money + m.money
		elseif m.houseKind == "outbid" and (m.money or 0) > 0 then
			-- a bid's gold back (no invoice in it: the house's by its subject)
			out.rows[#out.rows + 1] = { kind = "outbid", name = m.subject, money = m.money }
			out.money = out.money + m.money
		elseif m.invoice == "buyer" or m.returned then
			for _, it in ipairs(m.items or {}) do
				out.rows[#out.rows + 1] = { kind = m.invoice == "buyer" and "bought" or "back", id = it.id, name = m.name, units = it.n }
			end
		end
	end
	return out
end

function M.Waiting(inbox, record, seen, mailAt, pays)
	if inbox then
		local out = M.Read(inbox)
		out.live = true
		return out
	end
	local out = { rows = {}, money = 0, live = false }
	local since
	if seen and seen.at and seen.at >= (mailAt or 0) then
		since, out.unknown = seen.at, (seen.more or 0) > 0
		for _, r in ipairs(seen.rows or {}) do
			out.rows[#out.rows + 1] = { kind = r.kind, name = r.name, id = r.id, units = r.units, money = r.money }
			out.money = out.money + (r.money or 0)
		end
	else
		-- never read since the mailbox was last opened: what it kept then is not known; never opened
		-- at all, nothing was taken
		since, out.unknown = mailAt or 0, mailAt ~= nil
	end
	out.asOf = since > 0 and since or nil
	local byId = {}
	for _, t in ipairs(record or {}) do
		if (t.at or 0) > since then
			local kind = t.ev == "bought" and "bought" or (t.ev == "cancelled" or t.ev == "expired") and "back" or nil
			if kind and t.id then
				local key = kind .. ":" .. t.id
				local r = byId[key]
				if r then r.units = r.units + (t.units or 0)
				else
					r = { kind = kind, id = t.id, units = t.units or 0 }
					byId[key] = r
					out.rows[#out.rows + 1] = r
				end
			elseif t.ev == "sold" then
				local paid = pays(t.total or 0, t.house)
				out.rows[#out.rows + 1] = { kind = "sold", id = t.id, units = t.units, money = paid }
				out.money = out.money + paid
			end
		end
	end
	return out
end

