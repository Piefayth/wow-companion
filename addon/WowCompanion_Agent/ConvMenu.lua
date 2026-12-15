-- Chat and conversation menus (WC.ConvMenu): delegates drawer rendering, motion,
-- hold-to-charge, and input handling to WowCompanion_Window's WC.Drawer.

local function models(slot, parent)
	local frame = WC.WindowStore.Window()
	if not frame then return end
	local function openEfforts(choices, backFn)
		local list, chosen = {}, nil
		for i, c in ipairs(choices) do
			local mark = c.marked and "|A:common-icon-checkmark:14:14|a " or ""
			list[i] = { mark .. c.label, function()
				if not c.marked then c.apply() end
			end, off = WC.Link.Unheard }
			if c.marked then chosen = i end
		end
		if not chosen then
			for i, c in ipairs(choices) do
				if c.preferred then chosen = i break end
			end
		end
		WC.Drawer.Show(list, frame.chatWell, frame, backFn, chosen)
	end
	local function draw(selected)
		local active = WC.Conversations.Agent(slot)
		if not active then return WC.Drawer.Close() end
		local list, chosen = {}, nil
		local function addRow(label, marked, fn, isSub)
			local mark = marked and "|A:common-icon-checkmark:14:14|a " or ""
			list[#list + 1] = { mark .. label, fn, off = WC.Link.Unheard, sub = isSub }
			if marked then chosen = #list end
		end
		local function add(e, model)
			local choices, marked = {}, false
			local function choice(id, effort, label, preferred)
				local selected = e.cli == active.cli and id == active.model
				marked = marked or selected
				choices[#choices+1] = {
					label = label, preferred = preferred,
					marked = selected and (not effort or effort == (active.effort or "")),
					apply = function() WC.Conversations.SetAgent(slot, e.cli, id, effort) end,
				}
			end
			if model.variants then
				for _, variant in ipairs(model.variants) do
					choice(variant.id, nil, variant.label, variant.id == model.preferred)
				end
			else
				for _, effort in ipairs(e.efforts) do
					choice(model.id, effort, WC.Conversations.Effort(effort), effort == e.preferred)
				end
			end
			local idx = #list + 1
			addRow(e.label .. " · " .. model.short:gsub("|", "||"), marked or
				(#choices == 0 and e.cli == active.cli and model.id == active.model), function()
				if #choices > 0 then
					openEfforts(choices, function() draw(idx) end)
				elseif e.cli ~= active.cli or model.id ~= active.model then
					WC.Conversations.SetAgent(slot, e.cli, model.id)
				end
			end, #choices > 0)
		end
		for _, e in ipairs(WC.Link.Settings().catalog) do
			for _, model in ipairs(e.models) do add(e, model) end
			if e.cli == active.cli and not chosen then
				add(e, { id = active.model, short = active.short or active.model })
			end
		end
		WC.Drawer.Show(list, frame.chatWell, frame, parent, selected and list[selected] and selected or chosen, draw)
	end
	draw()
end

if WC.SettingsPage and not WC.AgentsOff then
	WC.Conversations.SettingsRows("Models", "agent_model_", 0, function(slot, key, order)
		WC.SettingsPage.Add({
			kind = "button", section = "Models", order = order, key = key,
			label = function() return WC.Conversations.Label(slot) end,
			button = function() return WC.Conversations.ModelName(WC.Conversations.Agent(slot)) end,
			text = function()
				local agent = WC.Conversations.Agent(slot)
				if not agent then return "Waiting for model settings." end
				return WC.Conversations.ModelTitle(agent) .. "\nApplies to the next request. Each engine resumes its own thread."
			end,
			off = function() return WC.Link.Unheard() or not WC.Conversations.Agent(slot) and "Not reported" or nil end,
			onClick = function() models(slot) end,
		})
	end)
end

local function shortcuts(frame, slot, parent)
	local list = {}
	local c = WC.Conversations
	for _, key in ipairs({ "l1", "l2", "r1", "r2", "quick" }) do
		local glyphs = {}
		for i, button in ipairs(WC.Pad.Chord(key)) do glyphs[i] = WowCompanion_Glyph(button) end
		local target = c.pins[key]
		local label = glyphs[1] and table.concat(glyphs, " + ") or key:upper()
		local current = target and c.Label(target) or "Free"
		list[#list + 1] = { label .. " · " .. current, function()
			c.Edit("pin", slot, key)
		end, off = WC.Link.Unheard }
	end
	list[#list + 1] = { "Unpin", function() c.Edit("pin", slot, "off") end, off = WC.Link.Unheard }
	WC.Drawer.Show(list, frame.chatWell, frame, parent)
end

local function restore(frame, parent, start)
	local list, archived = {}, WC.Conversations.archived
	local function page(at)
		return { at < start and "Previous" or "Next", function() restore(frame, parent, at) end }
	end
	if start > 1 then list[1] = page(start - 10) end
	for i = start, math.min(start + 9, #archived) do
		local a = archived[i]
		list[#list + 1] = { a.name, function() WC.Conversations.Edit("restore", a.slot) end, off = WC.Link.Unheard }
	end
	if start + 10 <= #archived then list[#list + 1] = page(start + 10) end
	WC.Drawer.Show(list, frame.chatWell, frame, parent)
end

local function tabActions(frame, slot, parent, selected)
	local list, c = {}, WC.Conversations
	list[#list + 1] = { "New conversation", c.New, off = WC.Link.Unheard }
	for i, key in ipairs(c.list) do
		if key == slot then
			if i > 1 then list[#list + 1] = { "Move left", function() c.Edit("left", slot) end, off = WC.Link.Unheard } end
			if i < #c.list then list[#list + 1] = { "Move right", function() c.Edit("right", slot) end, off = WC.Link.Unheard } end
		end
	end
	if #c.archived > 0 then
		local at = #list + 1
		list[at] = { "Restore archived", function() restore(frame, function() tabActions(frame, slot, parent, at) end, 1) end,
			off = WC.Link.Unheard, sub = true }
	end
	WC.Drawer.Show(list, frame.chatWell, frame, parent, selected and list[selected] and selected)
end

local function conversationActions(frame, slot, name, parent, selected)
	local list, c = {}, WC.Conversations
	local active = c.Agent(slot)
	if active then
		local at = #list + 1
		list[at] = { "Model · " .. c.ModelName(active),
			function() models(slot, function() conversationActions(frame, slot, name, parent, at) end) end,
			off = WC.Link.Unheard, sub = true }
	end
	list[#list + 1] = { "Compact", function()
		WowCompanion_Strip.Command("compact " .. c.Wire(slot))
		WC.Say(("%s compacts: its answer says the new size"):format(name))
	end, off = WC.Link.Unheard }
	if WC.Rename and WC.Rename.CanRename() then
		list[#list + 1] = { "Rename", function() WC.Rename.Open(slot) end, noCombat = true, off = WC.Link.Unheard }
	end
	if slot ~= "" then
		local at = #list + 1
		list[at] = { "Voice shortcut", function() shortcuts(frame, slot, function() conversationActions(frame, slot, name, parent, at) end) end,
			off = WC.Link.Unheard, sub = true }
		list[#list + 1] = { "Hold to archive", function() c.Edit("archive", slot) end, hold = WC.HOLD, off = WC.Link.Unheard }
	end
	WC.Drawer.Show(list, frame.chatWell, frame, parent, selected and list[selected] and selected,
		function(sel) conversationActions(frame, slot, name, parent, sel) end)
end

local function personalize(list, slot, parent)
	local active = WC.Conversations.Agent(slot)
	if active then
		local at = #list + 1
		list[at] = { "Model · " .. WC.Conversations.ModelName(active),
			function() models(slot, function() parent(at) end) end, off = WC.Link.Unheard, sub = true }
	end
	if WC.Rename and WC.Rename.CanRename() then
		list[#list + 1] = { "Rename", function() WC.Rename.Open(slot) end, noCombat = true, off = WC.Link.Unheard }
	end
	return active
end

local function setup(selected)
	local frame = WC.WindowStore.Built()
	if not frame or not (frame.chatWell and frame.chatWell:IsVisible()) or (not WC.Mouse() and not WC.IsFocused(frame)) then return end
	local slot = WowCompanion_ViewSlot()
	local list = { { "Use " .. WC.Conversations.Label(slot), function() end } }
	personalize(list, slot, setup)
	WC.Drawer.Show(list, frame.chatWell, frame, nil, selected)
end

local function openMore(selected)
	local frame = WC.WindowStore.Window()
	if not frame then return end
	local slot = WowCompanion_ViewSlot()
	local name = WC.Conversations.Label(slot)
	local list = {}
	-- 1. Live / visible context actions (only when applicable)
	if WC.Jobs.Sendable() then list[#list + 1] = { "Send queued now", WC.Jobs.SendNow } end
	local messages = WC.Transcript and WC.Transcript.Current and WC.Transcript.Current()
	local live = messages and messages.live
	if live and live.slot == slot and live.toggle then
		list[#list + 1] = { live.expanded and "Hide activity details" or "Show activity details",
			function() messages:ToggleDetails(live) end, noCombat = true }
	end
	local shots, shotAt = messages and WC.Transcript.Shots and WC.Transcript.Shots(messages)
	if shots and #shots > 0 and WC.ShotView and WC.ShotView.Show then
		local label = #shots == 1 and "View image" or ("View images (%d)"):format(#shots)
		list[#list + 1] = { label, function() WC.ShotView.Show(shots, shotAt) end, noCombat = true }
	end
	-- 2. Panels (single flat entry whenever this conversation has panel history)
	if WC.Panel and WC.Panel.HistoryCount(slot) > 0 then
		list[#list + 1] = { "Panels", WC.Panel.OpenHistory, noCombat = not WC.Panel.IsOpen(slot) }
	end
	-- 3. Conversation & tab submenus
	do
		local at = #list + 1
		list[at] = { "Conversation", function() conversationActions(frame, slot, name, function() openMore(at) end) end, off = WC.Link.Unheard, sub = true }
	end
	do
		local at = #list + 1
		list[at] = { "Tabs", function() tabActions(frame, slot, function() openMore(at) end) end, off = WC.Link.Unheard, sub = true }
	end
	-- 4. Start over (hold-protected)
	list[#list + 1] = { "Hold to start over", function()
		WowCompanion_Strip.Command("fresh " .. WC.Conversations.Wire(slot))
		WC.Say(("%s starts over: chat cleared, the conversation forgotten"):format(name))
	end, off = WC.Link.Unheard, hold = WC.HOLD }
	WC.Drawer.Show(list, frame.chatWell, frame, nil, selected and list[selected] and selected, openMore)
end

WC.ConvMenu = {
	Frame = WC.Drawer.Frame,
	Open = WC.Drawer.Open,
	Owner = WC.Drawer.Owner,
	Close = WC.Drawer.Close,
	Back = WC.Drawer.Back,
	Models = models,
	Setup = setup,
	Show = WC.Drawer.Show,
	More = openMore,
	Step = WC.Drawer.Step,
	CrossDown = WC.Drawer.CrossDown,
	CrossUp = WC.Drawer.CrossUp,
	CancelHold = WC.Drawer.CancelHold,
}
