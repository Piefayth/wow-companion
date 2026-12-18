local out = {}
local function add(k, v)
	if v ~= nil and v ~= "" then out[#out + 1] = k .. ": " .. tostring(v) end
end
add("combat", tostring(InCombatLockdown and InCombatLockdown() or false))
add("input", WC and WC.Mouse and (WC.Mouse() and "mouse" or "pad") or "unknown")
if WowCompanion_ErrorsText then
	add("errors", WowCompanion_ErrorsText(5))
end
if WC and WC.ProviderProblems then
	local ps = WC.ProviderProblems()
	if ps and #ps > 0 then
		local parts = {}
		for _, p in ipairs(ps) do parts[#parts + 1] = p.cap .. "/" .. p.provider .. "=" .. tostring(p.why) end
		add("provider_problems", table.concat(parts, "; "))
	else
		add("provider_problems", "0")
	end
end
if WC and WC.StartupText then
	add("startup", WC.StartupText())
end
if HarvestChecklist and HarvestChecklist.LoadLog then
	local ll = HarvestChecklist.LoadLog
	add("checklist_ready", tostring(HarvestChecklist.Ready and HarvestChecklist.Ready()))
	add("checklist_err", ll.checkpointError or "none")
	if ll.read then
		add("checklist_read", string.format("chunks=%s restored=%s frames=%s work=%s wall=%s",
			tostring(ll.read.chunks), tostring(ll.read.restored), tostring(ll.read.frames),
			tostring(ll.read.work), tostring(ll.read.wallMS)))
	end
end
if WC and WC.Arrow and WC.Arrow.Observation then
	local id, name, why, blank, r = WC.Arrow.Observation()
	if id then
		add("arrow", string.format("dest=%s mode=%s why=%s blank=%s",
			tostring(name), tostring(r and r[2]), tostring(why), tostring(blank)))
	else
		add("arrow", "idle")
	end
end
if WowCompanionNavDrops and WowCompanionNavDrops.rows then
	local rows = WowCompanionNavDrops.rows
	local tail = {}
	for i = math.max(1, #rows - 2), #rows do
		local d = rows[i]
		if d then tail[#tail + 1] = tostring(d.reason or d[1]) .. "@" .. tostring(d.c or d[2]) end
	end
	add("nav_drops", string.format("n=%d recent=[%s]", #rows, table.concat(tail, ", ")))
end
if WC and WC.Trade and WC.Trade.PostTrace then
	local tr = WC.Trade.PostTrace()
	if type(tr) == "table" and #tr > 0 then
		local last = tr[#tr]
		add("post_trace", string.format("n=%d last=%s", #tr, tostring(last and (last.step or last.why or last))))
	end
end
WCAnswer(true, table.concat(out, "\n"), 6)
