-- Persistent sandbox module. See market-search.md for the player checks.
local M = WC.Module("MarketSearchTrial")
local pilot = { 2589 } -- Linen Cloth
local status, redraw, busy = "Ready for the Linen Cloth trial"

local function run(ids)
	if busy then return end
	busy = true
	status = "Searching…"
	if redraw then redraw() end
	local started = GetTime()
	WC.Market.Search(ids, function(results, why)
		busy = false
		local lines, complete = {}, true
		for _, id in ipairs(ids) do
			local r = results and results[id]
			if r and r.ok then
				local price = r.lowest and WC.Trade.Coins(r.lowest) or r.bidOnly and "bid only" or "no buyout seen"
				lines[#lines+1] = ("%d  %s, %d listed%s"):format(id, price, r.listed, r.full and "" or " (partial)")
				if not r.full or not r.commodity then complete = false end
			else
				complete = false
				lines[#lines+1] = ("%d  %s  %s"):format(id, r and r.reason or "missing", r and r.why or why or "")
			end
		end
		local summary = ("%s in %.2f s"):format(complete and "Answered" or "Incomplete", GetTime() - started)
		table.insert(lines, 1, summary)
		status = table.concat(lines, "\n")
		for _, line in ipairs(lines) do WC.Say(line) end
		if redraw then redraw() end
	end)
end

function M:Enable()
	WC.Panel.RegisterWidget("market_search_trial", {
		create = function(host, ctx)
			local body = host:CreateFontString(nil, "OVERLAY", ctx.style.FONT.row)
			body:SetPoint("TOPLEFT", host, "TOPLEFT")
			body:SetJustifyH("LEFT")
			body:SetWordWrap(true)
			local btn = CreateFrame("Button", nil, nil, "UIPanelButtonTemplate")
			btn:SetParent(host)
			btn:SetPoint("TOPLEFT", body, "BOTTOMLEFT")
			btn:SetHeight(ctx.style.HEAD_H)
			btn:SetText("Search Linen Cloth")
			btn:SetScript("OnClick", function() run(pilot) end)
			redraw = ctx.requestLayout
			return { body = body, btn = btn }
		end,
		layout = function(state, _, width)
			state.body:SetWidth(width)
			state.body:SetText(status)
			state.btn:SetWidth(width)
			return state.body:GetStringHeight() + state.btn:GetHeight()
		end,
		release = function() redraw = nil end,
	})
end

function M:Disable()
	WC.Panel.UnregisterWidget("market_search_trial")
end

function WCMarketSearchTrialOpen()
	WC.Panel.Open({
		title = "Market Search Trial",
		sections = { { id = "trial", kind = "widget", name = "market_search_trial",
			fallback = "This trial module is no longer loaded." } },
	})
end

function WCMarketSearchTrialFollowup()
	if busy then return end
	WCMarketSearchTrialOpen()
	run({ 2318, 4306 }) -- Light Leather, Silk Cloth
end
