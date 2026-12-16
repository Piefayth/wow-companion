-- dev-load: never (Trade and all its request handlers retain this queue for the session)
-- A hold reserves the next turn. Hardware actions run only on release.
-- A caller's deadline cannot settle a send.
local _, market = ...
local rank = {}
for i, kind in ipairs({ "release", "confirm", "scan", "search", "owned", "bids", "more", "look", "browse" }) do
	rank[kind] = i
end

local q, waiting = {}, {}
market.queue = q
local ah, active, deferred
function q.Connect(api, enabled, defer)
	ah, active, deferred = api, enabled, defer
end
local out, held, idle
function q.Out(kind)
	if out and out.kind == kind then return out.key end
end
function q.Waiting(kind)
	for _, job in ipairs(waiting) do
		if job.kind == kind then return job.key end
	end
end
function q.Ready()
	return not out and active() and ah.IsThrottledMessageSystemReady()
end
function q.Busy()
	return q.Out("press") ~= nil or q.Out("confirm") ~= nil or waiting[1] ~= nil and rank[waiting[1].kind] <= rank.confirm
end
function q.Remove(key)
	for i, job in ipairs(waiting) do
		if job.key == key then table.remove(waiting, i) return true end
	end
end
function q.Done(key, result, detail)
	if not out or out.key ~= key then return end
	out = nil
	if result and market.Answer then market.Answer(result, detail) end
	return true
end
local function send(job)
	out = job
	local ok, err = pcall(job.send, ah)
	if not ok then
		if out ~= job then error(err) end
		q.Done(job.key, "send failed")
		job.fail("Auction request failed: " .. tostring(err), "failed")
	end
end
function q.Pump()
	while not out and (waiting[1] or idle) do
		if held and (not waiting[1] or rank[waiting[1].kind] > rank.confirm) then return end
		if deferred and deferred(q.Pump) or not q.Ready() then return end
		if not waiting[1] then
			local grant = idle
			idle = nil
			return grant()
		end
		send(table.remove(waiting, 1))
	end
end
-- Market has one background reader. It may construct a request only
-- after the last player request and any reservation have cleared.
function q.WhenIdle(grant)
	idle = grant
	if grant then q.Pump() end
end
function q.Add(kind, key, run, fail)
	local i = #waiting + 1
	while i > 1 and rank[waiting[i - 1].kind] > rank[kind] do i = i - 1 end
	table.insert(waiting, i, { kind = kind, key = key, send = run, fail = fail })
	q.Pump()
end
function q.Press(key, run, fail)
	if not q.Ready() then return fail("House busy", "unsent") end
	send({ kind = "press", key = key, send = run, fail = fail })
	q.Pump()
end
function q.Hold()
	local ticket = {}
	held = ticket
	return function()
		if held == ticket then held = nil q.Pump() end
	end
end
function q.Event(event, a)
	if event == "AUCTION_HOUSE_CLOSED" or event == "AUCTION_HOUSE_SHOW" then
		held, idle, waiting = nil, nil, {}
		if event == "AUCTION_HOUSE_SHOW" or not (q.Out("press") or q.Out("confirm")) then out = nil end
	elseif event == "PLAYER_REGEN_DISABLED" then
		held = nil
	elseif event == "AUCTION_HOUSE_SHOW_ERROR" or event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
		local job = out
		if job then
			q.Done(job.key, event, a)
			local dropped = event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED"
			job.fail(dropped and "Message dropped" or ("Auction house error " .. tostring(a)), dropped and "dropped" or "failed")
		end
	end
	q.Pump()
end
