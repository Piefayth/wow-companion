-- The tests behind the Prices tab's trends (pure Lua, no game calls; tested by
-- python tools/test_stats.py). Each gives a one-sided p: the chance of seeing
-- a change at least this big if nothing had changed.
--   Stats.Rate(now, nowTime, before, beforeTime): events counted over two
--     spans; p that the rate now is no higher (the count now is binomial over
--     all the events, by the spans' share of the time).
--   Stats.Shift(now, before): two samples, each { [value] = weight }; p that
--     values now are no higher (Mann-Whitney, ties averaged, normal
--     approximation with continuity correction). Shift(before, now) asks lower.
--   Stats.Discoveries(list, tested, q): the entries of list ({ p = }) kept by
--     Benjamini-Hochberg at false discovery rate q over `tested` tests, most
--     certain first.
-- And Stats.Middle(at, total): the lower middle of { [value] = weight } whose
-- weights sum to total, nil with none.
local Stats = {}
WC.Stats = Stats

-- the normal distribution's upper tail (Abramowitz and Stegun 7.1.26, within 1.5e-7)
local function upper(z)
	if z < 0 then return 1 - upper(-z) end
	local x = z / math.sqrt(2)
	local t = 1 / (1 + 0.3275911 * x)
	local poly = t * (0.254829592 + t * (-0.284496736 + t * (1.421413741 + t * (-1.453152027 + t * 1.061405429))))
	return 0.5 * poly * math.exp(-x * x)
end
Stats.Upper = upper

-- P(X >= k), X binomial(n, p), summed in logs so no term underflows
local function binomialTail(k, n, p)
	if k <= 0 then return 1 end
	if k > n then return 0 end
	local lq, ratio = math.log(1 - p), math.log(p / (1 - p))
	local logTerm = n * lq -- log P(X = 0)
	for i = 0, k - 1 do logTerm = logTerm + math.log((n - i) / (i + 1)) + ratio end
	local most, terms = logTerm, { logTerm }
	for i = k, n - 1 do
		logTerm = logTerm + math.log((n - i) / (i + 1)) + ratio
		terms[#terms + 1] = logTerm
		if logTerm > most then most = logTerm end
	end
	local sum = 0
	for _, l in ipairs(terms) do sum = sum + math.exp(l - most) end
	return math.min(1, math.exp(most) * sum)
end
Stats.BinomialTail = binomialTail

function Stats.Rate(now, nowTime, before, beforeTime)
	local n = now + before
	if n == 0 or nowTime <= 0 or beforeTime <= 0 then return 1 end
	return binomialTail(now, n, nowTime / (nowTime + beforeTime))
end

function Stats.Shift(now, before)
	local values, n1, n2 = {}, 0, 0
	local seen = {}
	for v, w in pairs(now) do n1 = n1 + w if not seen[v] then seen[v] = true values[#values + 1] = v end end
	for v, w in pairs(before) do n2 = n2 + w if not seen[v] then seen[v] = true values[#values + 1] = v end end
	local total = n1 + n2
	if n1 == 0 or n2 == 0 or total < 2 then return 1 end
	table.sort(values)
	local rank, r1, ties = 0, 0, 0
	for _, v in ipairs(values) do
		local a, b = now[v] or 0, before[v] or 0
		local t = a + b
		r1 = r1 + a * (rank + (t + 1) / 2)
		ties = ties + t * t * t - t
		rank = rank + t
	end
	local u = r1 - n1 * (n1 + 1) / 2
	local var = n1 * n2 / 12 * ((total + 1) - ties / (total * (total - 1)))
	if var <= 0 then return 1 end
	return upper((u - n1 * n2 / 2 - 0.5) / math.sqrt(var))
end

-- Kept: every entry at or under the largest p of rank i (in p's order) with
-- p <= i / tested * q; ties at it are all kept, as the bound only grows. Only
-- the p values at or under q are sorted, as plain numbers, and only the entries
-- kept with a comparison of ours: sorting thousands of entries took most of the
-- 19 ms the last frame of the Prices tab's work took (2026-12-02).
function Stats.Discoveries(list, tested, q)
	local ps = {}
	for _, e in ipairs(list) do
		if e.p <= q then ps[#ps + 1] = e.p end
	end
	table.sort(ps)
	local cut
	for i, p in ipairs(ps) do
		if p <= i / tested * q then cut = p end
	end
	local out = {}
	if not cut then return out end
	for _, e in ipairs(list) do
		if e.p <= cut then out[#out + 1] = e end
	end
	table.sort(out, function(a, b) return a.p < b.p end)
	return out
end

function Stats.Middle(at, total)
	local values, run = {}, 0
	for v in pairs(at) do values[#values + 1] = v end
	table.sort(values)
	for _, v in ipairs(values) do
		run = run + at[v]
		if run * 2 >= total then return v end
	end
end
