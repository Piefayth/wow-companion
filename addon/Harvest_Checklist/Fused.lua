-- Four-yard matched passes. E is shared by map, Y belongs to one species.
-- Only the last disk can still change its winning sample.
local C = HarvestChecklist
local F = {}
C.Fused = F
F.SCHEMA, F.STEP, F.MAX_Q = 4, 4, 15
local UNIT, BETA, FLOOR = 2^32, 10, 0.008
local function noop() end

local function validPack(p)
	return type(p) == "table" and p.schema == F.SCHEMA and p.step == F.STEP
		and type(p.entries) == "table" and type(p.maps) == "table" and p or nil
end

local function packs()
	local src = C.Sources.Places()
	if not src then return end
	local mine = validPack(src.mine)
	if mine and type(mine.journal) ~= "table" then mine = nil end
	return mine, validPack(src.shipped)
end

-- Catalogue membership needs only entry keys. Decode geometry on demand.
function F.Each(visit)
	local mine, shipped = packs()
	for _, pack in ipairs({mine or false, shipped or false}) do
		for key in pairs(pack and pack.entries or {}) do
			local id, map = key:match("^(%d+):(%d+)$")
			if id then visit(tonumber(id), tonumber(map)) end
		end
	end
end

function F.HasAny()
	local mine, shipped = packs()
	return (mine and next(mine.entries) or shipped and next(shipped.entries)) ~= nil
end

function F.Lookup(npc, map)
	if not (npc and map) then return end
	local mine, shipped = packs()
	local key = npc .. ":" .. map
	if mine and mine.entries[key] then return mine, key, "mine" end
	if shipped and shipped.entries[key] then return shipped, key, "shipped" end
end

local function inflate(s, pace)
	local parts = {}
	for block in s:gmatch("[^.]+") do
		pace()
		parts[#parts+1] = C.Game.InflatePlaces(block)
	end
	pace()
	return table.concat(parts)
end

-- Delta-coded row-major indices and unsigned counts. Small row tables keep
-- a resize of a whole map out of any one frame.
local function counts(text, map, pace)
	local data, rows, at, key, n = inflate(text,pace), {}, 1, 0, 0
	local function read()
		local value, scale, b = 0, 1
		repeat
			b = data:byte(at)
			at = at + 1
			value = value + b%128 * scale
			scale = scale*128
		until b < 128
		return value
	end
	while at <= #data do
		key = key + read()
		local j, i = math.floor(key/map.nx), key%map.nx
		local row = rows[j]
		if not row then row = {}; rows[j] = row end
		row[i],n = read(),n+1
		if n%128 == 0 then pace() end
	end
	return rows
end

local function shape()
	return { step=F.STEP, rows={}, n=0 }
end

local function span(s, j, a, b)
	local r = s.rows[j]
	if not r then
		r = {}
		s.rows[j] = r
		s.j0, s.j1 = math.min(s.j0 or j, j), math.max(s.j1 or j, j)
	end
	if r[#r] == a-1 then r[#r] = b else r[#r+1], r[#r+2] = a,b end
	s.n = s.n + b-a+1
end

local function parse(text, rows, pace)
	local s = shape()
	local data = inflate(text,pace)
	for j, encoded in data:gmatch("(%d+):([^;]+)") do
		j = tonumber(j)
		local row = {}
		for a,b,v in encoded:gmatch("(%d+)%-?(%d*)=(%x+)") do
			a, b, v = tonumber(a), tonumber(b) or tonumber(a), tonumber(v,16)
			span(s,j,a,b)
			if rows then
				local n = #row
				row[n+1],row[n+2],row[n+3],row[n+4] = a,b,v%16,math.floor(v/16)
			end
		end
		if rows then rows[j] = row end
		pace()
	end
	return s.n > 0 and s or nil
end

local exposure = setmetatable({}, {__mode="kv"})
function F.Exposure(map, pace)
	local rows = exposure[map] or counts(map.exposure, map, pace or noop)
	exposure[map] = rows
	return rows
end

-- Original schema 4 entries end at peak. Extra fields qualify the
-- standing estimate without touching the compressed pass grids.
function F.Header(npc, ui)
	local pack, key, source = F.Lookup(npc, ui)
	if not pack then return end
	local map, data = pack.maps[ui], pack.entries[key]
	if not map or type(data) ~= "string" then return end
	local meta, pins, start = data:match("^([^\t]+)\t([^\t]*)\t()")
	if not start then return end
	local lives, logs, harvest, kind, stationary, peak, extra = meta:match("^(%d+),(%d+),(%d+),(%a+),([01]),([^,]+)(.*)$")
	if not tonumber(peak) then return end
	local origin, support, radius, motion, conflict = extra:match("^,(%a+),(%d+),([%d.]+),(%a+),([01])$")
	local e = {
		npc=npc, map=map, source=source, journal=pack.journal, protocol=map.protocol,
		meta={lives=tonumber(lives), log=tonumber(logs), harvest=tonumber(harvest), kind=kind,
			origin=origin or "packed", support=tonumber(support), radius=tonumber(radius) or F.STEP,
			motion=motion, conflict=conflict=="1"},
		step=F.STEP, maxQ=F.MAX_Q, peak=tonumber(peak), stationary=stationary=="1", pins={}, rows={},
	}
	for x,y in pins:gmatch("([%d.]+),([%d.]+)") do
		e.pins[#e.pins+1] = {x=tonumber(x),y=tonumber(y)}
	end
	return e, data, start
end

function F.Get(npc, ui, pace)
	local e, data, start = F.Header(npc, ui)
	if not e then return end
	pace = pace or noop
	local map = e.map
	local y, winner, outline, fill = data:match("([^\t]*)\t([^\t]*)\t([^\t]*)\t(.*)", start)
	if not fill then return end
	e.outline, e.shape = parse(outline,nil,pace), parse(fill,e.rows,pace)
	if not (e.outline or e.shape) then return end
	e.E, e.Y = F.Exposure(map,pace), counts(y,map,pace)
	if map.open and e.journal then
		local weights = counts(winner,map,pace)
		e.open = {}
		for k,d in map.open:gmatch("(%d+)=([^;]+)") do
			local key = tonumber(k)
			local row = weights[math.floor(key/map.nx)]
			e.open[#e.open+1] = {key=key, d=tonumber(d), w=row and row[key%map.nx] or 0}
		end
		e.open.n = #e.open
	end
	return e
end

function F.PackedThrough(entry, facts)
	return entry and entry.journal and facts and entry.journal[facts.install]
end

function F.PinsInYards(points, m)
	local out = {}
	for i, p in ipairs(points) do out[i] = {x=p.x*m.w/1000, y=p.y*m.h/1000} end
	return out
end

local function get(grid, i, j)
	local row = grid[j]
	return row and row[i] or 0
end

local function put(grid, i, j, value)
	local row = grid[j]
	if not row then row = {}; grid[j] = row end
	row[i] = value
end

-- The 13 centres in an eight-yard disk. Outside the map both sums are zero.
local disk = {}
for j=-2,2 do
	for i=-2,2 do
		if i*i+j*j <= 4 then disk[#disk+1] = {i,j} end
	end
end

function F.Rate(e,i,j)
	local visits = get(e.E,i,j)
	if visits == 0 then return nil, 0 end
	local y, n = 0, #disk*BETA
	for _,d in ipairs(disk) do
		local x,z = i+d[1],j+d[2]
		y, n = y + get(e.Y,x,z), n + get(e.E,x,z)
	end
	return y/(UNIT*n), visits, math.ceil(4*visits/(visits+5))
end

function F.Coverage(e,x,y)
	local i,j = math.floor(x/F.STEP),math.floor(y/F.STEP)
	local rate,n = F.Rate(e,i,j)
	if n == 0 then return "Unexplored" end
	local visits = n == 1 and "1 pass" or n.." passes"
	local detail = rate == 0 and "No calm pass sightings"
		or (get(e.Y,i,j) == 0 and "Nearby only" or "Local rate") .. (" %.6f"):format(rate)
	return visits.." ("..e.protocol..")", detail
end

local function before(a,b)
	return a.rate > b.rate or a.rate == b.rate and (a.j < b.j or a.j == b.j and a.i < b.i)
end

-- Only rows within two cells of a changed observation need fresh disk sums.
local function rankRow(e,j,pace)
	local cells, list = {}, {}
	for y=j-2,j+2 do
		local row = e.Y[y]
		if row then
			local radius = math.floor(math.sqrt(4-(j-y)^2))
			for i in pairs(row) do
				for x=i-radius,i+radius do cells[x] = true end
			end
			pace()
		end
	end
	for i in pairs(cells) do
		local rate,_,cov = F.Rate(e,i,j)
		if rate then
			list[#list+1] = {i=i,j=j,rate=rate,cov=cov}
			if #list%32 == 0 then pace() end
		end
	end
	table.sort(list,before)
	local sum = 0
	for _,p in ipairs(list) do sum = sum+p.rate end
	list.total = sum
	return list
end

-- Merge sorted rows with a heap of row heads. Equal rates use row-major
-- order, including the last cell admitted to the 85% region.
function F.Rebuild(e, pace, dirty)
	pace = pace or noop
	local ranks, heap, total = {}, {}, 0
	for j=0,e.map.ny-1 do
		if e.E[j] then
			local list = dirty and not dirty[j] and e.ranks and e.ranks[j] or rankRow(e,j,pace)
			ranks[j] = list
			total = total+list.total
			if list[1] then heap[#heap+1] = {row=list,head=list[1],pos=1} end
			pace()
		end
	end
	e.ranks = ranks
	local function sink(k)
		local h = heap[k]
		while 2*k <= #heap do
			local c = 2*k
			if heap[c+1] and before(heap[c+1].head,heap[c].head) then c = c+1 end
			if before(h.head,heap[c].head) then break end
			heap[k], k = heap[c], c
		end
		heap[k] = h
	end
	for k=math.floor(#heap/2),1,-1 do sink(k) end
	e.peak = heap[1] and heap[1].head.rate or 0
	local scale = math.max(e.peak,FLOOR)
	local kept, acc, count = {}, 0, 0
	while acc < 0.85*total and #heap > 0 do
		local list = heap[1]
		local p = list.head
		local row = kept[p.j] or {}
		kept[p.j] = row
		row[#row+1] = p
		acc,count = acc+p.rate,count+1
		list.pos = list.pos+1
		list.head = list.row[list.pos]
		if not list.head then
			heap[1] = heap[#heap]
			heap[#heap] = nil
		end
		if heap[1] then sink(1) end
		if count%32 == 0 then pace() end
	end
	local s = shape()
	e.rows = {}
	for j,list in pairs(kept) do
		table.sort(list,function(a,b) return a.i < b.i end)
		local row = {}
		e.rows[j] = row
		for _,p in ipairs(list) do
			local n = #row
			local q = math.max(1,math.floor(15*p.rate/scale+0.5))
			if row[n-2] == p.i-1 and row[n-1] == q and row[n] == p.cov then
				row[n-2] = p.i
			else
				row[n+1],row[n+2],row[n+3],row[n+4] = p.i,p.i,q,p.cov
			end
			span(s,j,p.i,p.i)
		end
		pace()
	end
	e.shape = s.n > 0 and s or nil
end

-- Normal CDF by its positive-term series. Beyond nine standard deviations
-- the remaining tail is below double precision in every mixture below.
local function phi(z)
	if math.abs(z) >= 9 then return z > 0 and 1 or 0 end
	local sum, term, k = z,z,3
	repeat
		term = term*z*z/k
		k = k+2
		sum = sum+term
	until sum+term == sum
	return 0.5 + sum*math.exp(-z*z/2)/math.sqrt(2*math.pi)
end

-- Forever steady-state calibration (places_pack.posterior), including
-- variance of the four-yard grid. Only the two independent near bits count.
local function sigma(s) return math.sqrt(s*s+16/6) end
local A,B,HI,LO = sigma(0.64),sigma(0.97),sigma(0.79),sigma(0.90)
local function likelihood(r,d)
	local w = 1
	if r.near then
		local a,b = phi((29.54-d)/A),phi((9.82-d)/B)
		w = (0.005+0.995*(r.near%2 == 1 and a or 1-a))
			* (0.01+0.99*(r.near%4 >= 2 and b or 1-b))
	end
	for _,spell in ipairs(r) do
		local p = phi((spell[2]+2.38-d)/HI)
		if spell[1]>0 then p = p*phi((d-spell[1]+2.76)/LO) end
		w = w*(0.05+0.95*(spell[3]==1 and p or 1-p))
	end
	return w
end

local function copy(t)
	local out = {}
	for k,v in pairs(t) do out[k] = v end
	return out
end

-- Published views stay immutable while the next view is built. Only rows
-- touched by a new winner need copying.
local function change(grid, base, i, j, delta)
	if delta == 0 then return end
	if grid[j] and grid[j] == base[j] then grid[j] = copy(grid[j]) end
	local value = get(grid,i,j)+delta
	put(grid,i,j,value>0 and value or nil)
end

local function apply(e, base, s, m, through, pace, dirty, cells)
	local x,y = s.x*m.w/1000,s.y*m.h/1000
	local nx,ny = e.map.nx,e.map.ny
	local n, pos = 0, 1
	local continues = e.open and e.art == s.art and (s.epoch == e.epoch
		or not e.epoch and through and s.split and s.split <= through)
	for j=math.max(0,math.floor(y/4)-11),math.min(ny-1,math.floor(y/4)+11) do
		for i=math.max(0,math.floor(x/4)-11),math.min(nx-1,math.floor(x/4)+11) do
			local dx,dy = 4*i+2-x,4*j+2-y
			local d = dx*dx + dy*dy
			if d <= 45*45 then
				n = n+1
				local c = cells[n] or {}
				c.i,c.j,c.d,c.w = i,j,d,0
				cells[n] = c
			end
		end
	end
	for _,r in ipairs(s) do
		if r.npc == e.npc then
			local total = 0
			for k=1,n do
				local c = cells[k]
				c.p = likelihood(r,math.sqrt(c.d))
				total = total+c.p
				if k%32==0 then pace() end
			end
			local scale = UNIT/total
			for k=1,n do
				local c = cells[k]
				c.w = c.w+math.floor(c.p*scale+0.5)
			end
		end
	end
	-- The two disks are in row-major order. Merge them in place so replay
	-- never allocates a fresh pair of hash tables for each sample.
	local prev = continues and e.open
	for k=1,n do
		local c = cells[k]
		local i,j = c.i,c.j
		c.key = j*nx+i
		while prev and pos <= prev.n and prev[pos].key < c.key do pos = pos+1 end
		local prior = prev and pos <= prev.n and prev[pos].key == c.key and prev[pos]
		local old = prior and prior.w or 0
		if not prior then change(e.E,base.E,i,j,1) end
		if prior and prior.d <= c.d then
			c.d,c.w = prior.d,old
		else
			change(e.Y,base.Y,i,j,c.w-old)
			if not prior or c.w ~= old then
				for y=j-2,j+2 do dirty[y] = true end
			end
		end
		if k%64==0 then pace() end
	end
	cells.n = n
	local spare = e.open ~= base.open and e.open
	e.open,e.epoch,e.art = cells,s.epoch,s.art
	return spare or {}
end

local function locations(e, base, lives, m, pace)
	local shapes = {base.outline or false}
	local pins = F.PinsInYards(base.pins,m)
	local eps = math.sqrt(m.w*m.w+m.h*m.h)/20000
	local function covered(cons)
		for _,pin in ipairs(pins) do
			local fits = true
			for _,c in ipairs(cons) do
				local d = math.sqrt((pin.x-c.x)^2+(pin.y-c.y)^2)
				if d < c.lo-eps or d > c.hi+eps then fits = false; break end
			end
			if fits then return true end
		end
	end
	for _,life in ipairs(lives) do
		if life.moving then e.moving = true end
		if life.conflict then e.conflict = true end
		for _,v in ipairs(life.visits) do
			if life.moving or not v.p then
				for _,c in ipairs(v.cons) do
					if c.hi < math.huge then shapes[#shapes+1] = C.Grid.Shape({c},c.x,c.y,c.hi,pace) end
				end
			elseif not covered(v.cons) then
				local p = v.p
				shapes[#shapes+1] = C.Grid.Shape(v.cons,p.x,p.y,p.r,pace)
			end
			pace()
		end
	end
	e.outline = #shapes>1 and C.Grid.Union(shapes,pace) or shapes[1]
end

-- Distance and routing need occupied squares only. Leave pass counts,
-- heat and paint geometry compressed until a map is actually shown.
function F.Ground(npc, ui, facts, m, pace)
	local base, data, start = F.Header(npc, ui)
	if not base then return end
	local outline, fill = data:match("[^\t]*\t[^\t]*\t([^\t]*)\t(.*)", start)
	if not outline then return end
	base.outline = parse(outline,nil,pace) or parse(fill,{},pace)
	local through = F.PackedThrough(base, facts)
	if C.Places.HasLiveEvidence(facts,ui,npc,through) then
		local live = C.Places.LiveEvidence(facts,ui,m,npc,through,pace)
		locations(base,base,live.lives,m,pace)
	end
	return base.outline
end

function F.MergeLive(base, facts, ui, m, pace, previous)
	if not facts then return base end
	pace = pace or noop
	local through = F.PackedThrough(base,facts)
	local list = facts.passes[ui] or {}
	local prior = previous or base
	local e = copy(prior)
	local rev = C.Places.EvidenceRev(facts,base.npc,ui)
	if rev ~= prior.rev and C.Places.HasLiveEvidence(facts,ui,base.npc,through) then
		local ev = C.Places.LiveEvidence(facts,ui,m,base.npc,through,pace)
		locations(e,base,ev.lives,m,pace)
		e.merged = true
	end
	e.rev = rev
	local dirty, cells = {}, {}
	local last = #list
	for k=(prior.cursor or 0)+1,last do
		local s = list[k]
		if not through or not s.seq or s.seq>through then
			if e.E == prior.E then
				e.E,e.Y = copy(prior.E),copy(prior.Y)
				e.art = e.art or e.map.art
			end
			cells = apply(e,prior,s,m,through,pace,dirty,cells)
			if e.protocol ~= "mixed" then
				e.protocol = e.protocol == "historical" and "mixed" or "synchronous"
			end
			e.merged = true
		end
		if k%128==0 then pace() end
	end
	e.cursor = last
	if next(dirty) then F.Rebuild(e,pace,dirty) end
	return e
end

return F
