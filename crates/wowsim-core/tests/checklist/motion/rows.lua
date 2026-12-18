-- ROWS_ONE(entries, where, lit) -> what is wrong with a list as drawn, or nil: every row a table of its
-- own and its own identity (Style.Ident: the same thing in two places of a list is two rows), and with
-- the controller no more than one of them lit (lit: how many rows are), the one cursor
function ROWS_ONE(entries, where, lit)
	local tables, idents = {}, {}
	for i, e in ipairs(entries) do
		if tables[e] then return ("%s: rows %d and %d are one table"):format(where, tables[e], i) end
		tables[e] = i
		local ident = WC.Style.Ident(entries, i)
		if e.key ~= nil and ident == nil then return ("%s: row %d (%s) has no identity"):format(where, i, tostring(e.key)) end
		if ident ~= nil then
			if idents[ident] then return ("%s: rows %d and %d are both %s"):format(where, idents[ident], i, tostring(ident)) end
			idents[ident] = i
		end
	end
	if lit and lit > 1 and not WC.Mouse() then return ("%s: %d rows lit"):format(where, lit) end
end
-- ROWS_LIST(list, where) -> the same of a Style.List as it stands: its entries and its painted rows
function ROWS_LIST(list, where)
	local lit = 0
	for _, row in pairs(list.painted) do if row:IsShown() and row.chosen then lit = lit + 1 end end
	return ROWS_ONE(list.entries or {}, where, lit)
end
