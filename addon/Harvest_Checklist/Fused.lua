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

local lastSrc, lastMine, lastShipped, cachedMine, cachedShipped
local function packs()
	local src = C.Sources.Places()
	if not src then return end
	local rm, rs = src.mine, src.shipped
	if src == lastSrc and rm == lastMine and rs == lastShipped then
		return cachedMine, cachedShipped
	end
	local mine = validPack(rm)
	if mine and type(mine.journal) ~= "table" then mine = nil end
	local shipped = validPack(rs)
	lastSrc, lastMine, lastShipped, cachedMine, cachedShipped = src, rm, rs, mine, shipped
	return mine, shipped
end

-- Keep both pack identities with the map index. Build from keys alone.
F.Packs = packs
function F.Index(mine,shipped,pace)
	local byNpc = {}
	for _,pack in ipairs({mine or false,shipped or false}) do
		for key in pairs(pack and pack.entries or {}) do
			local id,map = key:match("^(%d+):(%d+)$")
			id,map = tonumber(id),tonumber(map)
			if id and pack.maps[map] then
				local maps = byNpc[id] or {}
				byNpc[id],maps[map] = maps,true
			end
			pace()
		end
	end
	return byNpc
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
local function copy(t)
	local out = {}
	for k,v in pairs(t) do out[k] = v end
	return out
end

local headers = setmetatable({}, {__mode="k"})
function F.Header(npc, ui)
	local pack, key, source = F.Lookup(npc, ui)
	if not pack then return end
	local map, data = pack.maps[ui], pack.entries[key]
	if not map or type(data) ~= "string" then return end
	local cache = headers[pack] or {}
	headers[pack] = cache
	local hit = cache[key]
	if hit and hit.data==data and hit.map==map then return hit end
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
	cache[key], e.start, e.data = e,start,data
	return e
end

-- A header identifies the pack, map and bytes. Ground and heat can
-- share the source outline while either still holds it.
local outlines = setmetatable({}, {__mode="kv"})
local function geometry(header,pace,rows)
	local y,winner,outline,fill = header.data:match("([^\t]*)\t([^\t]*)\t([^\t]*)\t(.*)",header.start)
	if not fill then return end
	local area = outlines[header]
	if not area then
		area = parse(outline,nil,pace)
		outlines[header] = area
	end
	local heat
	if rows or not area then heat = parse(fill,rows,pace) end
	return area,heat,y,winner
end
function F.Get(npc, ui, pace)
	local header = F.Header(npc,ui)
	if not header then return end
	pace = pace or noop
	local e = copy(header)
	e.rows = {}
	local map,y,winner = e.map
	e.outline,e.shape,y,winner = geometry(header,pace,e.rows)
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
local function rankRow(e,j,pace,range,prior)
	local cells, list = {}, {mass={}}
	if range and prior then
		for _,p in ipairs(prior) do
			if p.i<range[1] or p.i>range[2] then
				list[#list+1] = p
			end
		end
	else range=nil end
	for y=j-2,j+2 do
		local row = e.Y[y]
		if row then
			local radius = math.floor(math.sqrt(4-(j-y)^2))
			if range then
				for i=range[1]-radius,range[2]+radius do
					if row[i] then
						for x=math.max(range[1],i-radius),math.min(range[2],i+radius) do cells[x] = true end
					end
				end
			else
				for i in pairs(row) do
					for x=i-radius,i+radius do cells[x] = true end
				end
			end
			pace()
		end
	end
	local visited = 0
	for i in pairs(cells) do
		visited = visited+1
		if visited%8==0 then pace() end
		local rate,_,cov = F.Rate(e,i,j)
		if rate then
			list[#list+1] = {i=i,j=j,rate=rate,cov=cov}
		end
	end
	table.sort(list,before)
	local sum = 0
	for k,p in ipairs(list) do sum = sum+p.rate; list.mass[k] = sum end
	list.total = sum
	return list
end

-- The highest-density region is a prefix of the cells in descending
-- rate, then row-major order. Start each row at the previous boundary
-- and merge only cells crossing it. A row's prefix sums give its mass.
local function prefix(list,cut)
	local lo,hi = 0,#list
	while lo<hi do
		local mid = math.ceil((lo+hi)/2)
		if before(cut,list[mid]) then hi=mid-1 else lo=mid end
	end
	return lo
end
local function selectCells(ranks,cut,acc,target,pace)
	local add = acc<target
	local heap = {}
	local function ahead(a,b)
		if add then return before(a,b) end
		return before(b,a)
	end
	for j,list in pairs(ranks) do
		local p = list[cut[j]+(add and 1 or 0)]
		if p then heap[#heap+1] = p end
	end
	local function sink(k)
		local h = heap[k]
		while k*2<=#heap do
			local c = k*2
			if heap[c+1] and ahead(heap[c+1],heap[c]) then c=c+1 end
			if ahead(h,heap[c]) then break end
			heap[k],k = heap[c],c
		end
		heap[k] = h
	end
	for i=math.floor(#heap/2),1,-1 do sink(i) end
	local n = 0
	while heap[1] do
		local p = heap[1]
		if add and acc>=target or not add and acc-p.rate<target then break end
		local j = p.j
		cut[j] = cut[j]+(add and 1 or -1)
		acc = acc+(add and p.rate or -p.rate)
		local nextCell = ranks[j][cut[j]+(add and 1 or 0)]
		if nextCell then heap[1]=nextCell
		else heap[1]=heap[#heap]; heap[#heap]=nil end
		if heap[1] then sink(1) end
		n=n+1
		if n%16==0 then pace() end
	end
end
function F.Rebuild(e, pace, dirty)
	pace = pace or noop
	local ranks,cut,total,acc,peak = {},{},0,0,0
	for j=0,e.map.ny-1 do
		if e.E[j] then
			local list = dirty and not dirty[j] and e.ranks and e.ranks[j] or rankRow(e,j,pace,dirty and dirty[j],e.ranks and e.ranks[j])
			ranks[j] = list
			local n = e.cut and prefix(list,e.cut) or 0
			cut[j] = n
			acc = acc+(list.mass[n] or 0)
			total = total+list.total
			if list[1] then peak=math.max(peak,list[1].rate) end
		end
		pace()
	end
	selectCells(ranks,cut,acc,0.85*total,pace)
	local scale = math.max(peak,FLOOR)
	local s,rows,boundary = shape(),{}
	for j,n in pairs(cut) do
		local list = ranks[j]
		local last = list[n]
		if last then
			if not boundary or before(boundary,last) then boundary=last end
			if e.counts and e.counts[j]==n and e.ranks[j]==list and math.max(e.peak,FLOOR)==scale then
				rows[j] = e.rows[j]
			else
				local ordered,row = {},{}
				for i=1,n do ordered[i] = list[i] end
				table.sort(ordered,function(a,b) return a.i<b.i end)
				for _,p in ipairs(ordered) do
					local k = #row
					local q = math.max(1,math.floor(15*p.rate/scale+0.5))
					if row[k-2]==p.i-1 and row[k-1]==q and row[k]==p.cov then row[k-2]=p.i
					else row[k+1],row[k+2],row[k+3],row[k+4] = p.i,p.i,q,p.cov end
				end
				rows[j] = row
			end
			for k=1,#rows[j],4 do span(s,j,rows[j][k],rows[j][k+1]) end
		end
		pace()
	end
	e.rows,e.ranks,e.counts,e.cut,e.peak = rows,ranks,cut,boundary,peak
	e.shape = s.n>0 and s or nil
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

-- Published views stay immutable while the next view is built. Only rows
-- touched by a new winner need copying.
local function change(grid, base, i, j, delta)
	if delta == 0 then return end
	if grid[j] and grid[j] == base[j] then grid[j] = copy(grid[j]) end
	local value = get(grid,i,j)+delta
	put(grid,i,j,value>0 and value or nil)
end

local function apply(e, base, s, m, through, pace, dirty, cells, counts)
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
		pace()
	end
	for _,r in ipairs(s) do
		if r.npc == e.npc then
			local total = 0
			for k=1,n do
				local c = cells[k]
				c.p = likelihood(r,math.sqrt(c.d))
				total = total+c.p
				if k%8==0 then pace() end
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
		if counts and not prior then change(counts,base.E,i,j,1) end
		if prior and prior.d <= c.d then
			c.d,c.w = prior.d,old
		else
			change(e.Y,base.Y,i,j,c.w-old)
			if not prior or c.w ~= old then
				for y=j-2,j+2 do
					local r = dirty[y]
					if not r then dirty[y] = {i-2,i+2}
					else r[1],r[2] = math.min(r[1],i-2),math.max(r[2],i+2) end
				end
			end
		end
		if k%16==0 then pace() end
	end
	cells.n = n
	local spare = e.open ~= base.open and e.open
	e.open,e.epoch,e.art = cells,s.epoch,s.art
	return spare or {}
end

local function equal(a,b)
	if a==b then return true end
	if not a or not b or #a~=#b then return false end
	for i,v in ipairs(a) do if v~=b[i] then return false end end
	return true
end
local function sameRows(a,b,pace)
	if a==b then return true end
	for j,r in pairs(a) do
		if not equal(r,b[j]) then return false end
		pace()
	end
	for j in pairs(b) do if not a[j] then return false end end
	return true
end

-- Signed span endpoints retain multiplicity across overlaps. Only changed
-- scanlines are swept. A removal can split a component or reopen a hole.
local function replace(previous,changes,pace)
	local ends = copy(previous.ends or {})
	local dirty = {}
	local function change(s,sign)
		for j,row in pairs(s.rows) do
			local points = ends[j]
			if not dirty[j] then
				points = copy(points or {})
				dirty[j],ends[j] = true,points
			end
			for i=1,#row,2 do
				local a,b = row[i],row[i+1]+1
				points[a],points[b] = (points[a] or 0)+sign,(points[b] or 0)-sign
			end
			pace()
		end
	end
	for s,sign in pairs(changes) do if sign~=0 then change(s,sign) end end
	local prev = previous.outline
	local rows = prev and prev.rows or {}
	local result
	for j in pairs(dirty) do
		local points,xs = ends[j],{}
		for x,n in pairs(points) do
			if n==0 then points[x]=nil else xs[#xs+1]=x end
		end
		table.sort(xs)
		local count,row = 0,{}
		for _,x in ipairs(xs) do
			if count==0 then row[#row+1]=x end
			count = count+points[x]
			if count==0 then row[#row+1]=x-1 end
		end
		if #row==0 then row,ends[j]=nil,nil end
		if not equal(row,rows[j]) then
			result = result or copy(rows)
			result[j] = row
		end
		pace()
	end
	if not result then return ends,prev end
	local s = shape()
	for j,row in pairs(result) do
		for i=1,#row,2 do span(s,j,row[i],row[i+1]) end
		pace()
	end
	return ends,s.n>0 and s or nil
end

-- Routing and rendering share the last committed prefix. No suspended
-- reader mutates the previously published coverage or geometry.
local ground = setmetatable({}, {__mode="k"})
function F.Admits(pin,c,eps)
	local d = math.sqrt((pin.x-c.x)^2+(pin.y-c.y)^2)
	return d>=c.lo-eps and d<=c.hi+eps
end
local function locations(base,facts,ui,m,pace)
	local id = base.npc
	local through = F.PackedThrough(base,facts)
	if not C.Places.HasLiveEvidence(facts,ui,id,through) then return {outline=base.outline} end
	local cache = ground[facts] or {}
	ground[facts] = cache
	local key = id..":"..ui
	local prev = cache[key]
	if not prev or prev.data~=base.data or prev.map~=base.map or prev.through~=through or prev.w~=m.w or prev.h~=m.h then prev={} end
	local rev = C.Places.EvidenceRev(facts,id,ui)
	if prev.rev==rev then return prev end
	local ev,updates = C.Places.LiveEvidence(facts,ui,m,id,through,pace,prev.ev)
	local pins = F.PinsInYards(base.pins,m)
	local eps = math.sqrt(m.w*m.w+m.h*m.h)/20000
	local function covered(cons)
		for _,pin in ipairs(pins) do
			local fits = true
			for _,c in ipairs(cons) do
				if not F.Admits(pin,c,eps) then fits=false break end
			end
			if fits then return true end
		end
	end
	local nextState = {rev=rev,data=base.data,map=base.map,w=m.w,h=m.h,through=through,ev=ev}
	for _,life in ipairs(ev.lives) do
		if life.moving then nextState.moving=true end
		if life.conflict then nextState.conflict=true end
	end
	-- Only changed lives contribute deltas. Visits shared by consecutive
	-- prefixes retain their raster, including across a motion transition.
	local delta = {}
	if not prev.ev and base.outline then delta[base.outline] = 1 end
	local function contribute(life,sign)
		local function add(s)
			if s then delta[s] = (delta[s] or 0)+sign end
		end
		for _,v in ipairs(life.visits) do
			if life.moving or not v.p then
				for _,c in ipairs(v.cons) do
					if c.hi<math.huge then
						if c.raster==nil then c.raster = C.Grid.Shape({c},c.x,c.y,c.hi,pace) or false end
						add(c.raster)
						pace()
					end
				end
			else
				if v.raster==nil then
					local p = v.p
					v.raster = not covered(v.cons) and C.Grid.Shape(v.cons,p.x,p.y,p.r,pace) or false
				end
				add(v.raster)
			end
			pace()
		end
	end
	if prev.ev then
		for _,change in ipairs(updates) do
			if change.old then contribute(change.old,-1) end
			contribute(change.new,1)
		end
	else
		for _,life in ipairs(ev.lives) do contribute(life,1) end
	end
	nextState.ends,nextState.outline = replace(prev,delta,pace)
	if not prev.ev and base.outline and nextState.outline and sameRows(base.outline.rows,nextState.outline.rows,pace) then
		nextState.outline=base.outline
	end
	if not cache[key] or cache[key]==prev or cache[key].data~=base.data or cache[key].rev<=rev then cache[key]=nextState end
	return nextState
end

function F.Ground(npc,ui,facts,m,pace)
	local header = F.Header(npc,ui)
	if not header then return end
	pace = pace or noop
	local base = copy(header)
	local area,heat = geometry(header,pace)
	base.outline = area or heat
	if not base.outline then return end
	return locations(base,facts,ui,m,pace).outline
end

-- Exposure and the open disk's distances depend only on the map and pass
-- prefix. Only sightings and the winners' weights depend on the species.
local function passVersion(base,facts,pace)
	local map = base.map
	local hash = C.Sources.Digest
	local sum = hash(map.exposure,nil,pace)
	sum = hash(map.open or "",sum,pace)
	return table.concat({sum,map.nx,map.ny,map.art or "-",map.protocol or "-",F.PackedThrough(base,facts) or "-"},":"),
		hash(base.data,nil,pace)
end
local function difference(base,view,pace)
	local rows = {}
	for j,row in pairs(view) do
		local before = base[j]
		if row~=before then
			local cells = {}
			for i,v in pairs(row) do if not before or before[i]~=v then cells[i]=v end end
			for i in pairs(before or {}) do if not row[i] then cells[i]=0 end end
			if next(cells) then rows[j]=cells end
		end
		pace()
	end
	return rows
end
function F.PassDelta(base,view,facts,pace)
	local pack,entry = passVersion(base,facts,pace)
	local grid = {pack=pack,cursor=view.cursor,epoch=view.epoch,art=view.art,protocol=view.protocol,
		E=difference(base.E,view.E,pace)}
	local species = {pack=pack,entry=entry,cursor=view.cursor,ranked=view.ranks~=nil,Y=difference(base.Y,view.Y,pace)}
	if view.open and view.open~=base.open then
		grid.open,species.weights = {},{}
		for k=1,view.open.n do
			local c=view.open[k]
			grid.open[k]={key=c.key,d=c.d}
			if c.w~=0 then species.weights[k]=c.w end
		end
	end
	return grid,species
end
-- A map's pass prefix has one exposure grid. Keep only the last replay or
-- resumed prefix per journal, so switching species on that map reuses the same rows.
local replays = setmetatable({}, {__mode="k"})
function F.Resume(base,grid,species,facts,pace)
	local pack,entry = passVersion(base,facts,pace)
	if grid.pack~=pack or species.pack~=pack or species.entry~=entry or grid.cursor~=species.cursor then return end
	local e = copy(base)
	e.cursor,e.epoch,e.art,e.protocol = grid.cursor,grid.epoch,grid.art,grid.protocol
	if grid.open then
		e.open={n=#grid.open}
		for k,c in ipairs(grid.open) do e.open[k]={key=c.key,d=c.d,w=species.weights[k] or 0} end
	end
	local function restore(field,delta)
		e[field] = copy(base[field])
		for j,cells in pairs(delta) do
			local row=copy(base[field][j] or {})
			for i,v in pairs(cells) do row[i]=v>0 and v or nil end
			e[field][j]=row
			pace()
		end
	end
	local through = F.PackedThrough(base,facts)
	local hit = facts and replays[facts]
	if hit and hit.map==base.map and hit.base==base.E and hit.through==through and hit.last==grid.cursor then
		e.E = hit.E
	else
		restore("E",grid.E)
		if facts and not (hit and hit.map==base.map and hit.base==base.E and hit.through==through and hit.last>grid.cursor) then
			replays[facts] = {map=base.map,base=base.E,through=through,last=grid.cursor,E=e.E}
		end
	end
	restore("Y",species.Y)
	if species.ranked then F.Rebuild(e,pace) end
	return e
end

local function sighted(s,npc)
	for _,r in ipairs(s) do if r.npc==npc then return true end end
end
local function unpacked(s,through)
	return not through or not s.seq or s.seq>through
end
function F.MergeLive(base, facts, ui, m, pace, previous)
	if not facts then return base end
	pace = pace or noop
	local through = F.PackedThrough(base,facts)
	local last = facts.passCount[ui] or 0
	local prior = previous or base
	local e = copy(prior)
	local rev = C.Places.EvidenceRev(facts,base.npc,ui)
	if rev ~= prior.rev and C.Places.HasLiveEvidence(facts,ui,base.npc,through) then
		local state = locations(base,facts,ui,m,pace)
		e.outline,e.moving,e.conflict = state.outline,state.moving,state.conflict
		e.merged = true
	end
	e.rev = rev
	local first = (prior.cursor or 0)+1
	local shared = replays[facts]
	if shared and (shared.map~=base.map or shared.base~=base.E or shared.ui~=ui or shared.w~=m.w or shared.h~=m.h
		or shared.through~=through or shared.last~=last) then
		shared = nil
	end
	local dirty, cells, counts = {}, {}
	local epoch, pending, active, final
	for k=first,last do
		local s = C.Places.Pass(facts,ui,k)
		if unpacked(s,through) then
			if not final then
				if not shared then counts = copy(prior.E) end
				e.E,e.Y = counts or shared.E,copy(prior.Y)
				e.art = e.art or e.map.art
				if e.protocol ~= "mixed" then
					e.protocol = e.protocol == "historical" and "mixed" or "synchronous"
				end
				e.merged = true
			end
			-- A break closes every disk. Within an epoch even an empty
			-- sample can displace a sighting, so replay the whole epoch if
			-- it touches this species, the incoming disk or the final disk.
			if not final or epoch~=s.epoch then
				epoch,pending,active = s.epoch,k,not final and prior.open
			end
			final = k
			if not shared or active or k==shared.final or sighted(s,e.npc) then
				for i=pending,k do
					local sample = i==k and s or C.Places.Pass(facts,ui,i)
					if unpacked(sample,through) then
						cells = apply(e,prior,sample,m,through,pace,dirty,cells,counts)
					end
				end
				pending,active = k+1,true
			end
		end
		if k%128==0 then pace() end
	end
	e.cursor = last
	if counts then
		replays[facts] = {map=base.map,base=base.E,ui=ui,w=m.w,h=m.h,through=through,
			last=last,final=final,E=counts}
	end
	if next(dirty) then
		F.Rebuild(e,pace,not shared and dirty)
		if sameRows(e.rows,prior.rows,pace) then e.rows = prior.rows end
	end
	-- The paint key excludes the cursor, open disk and exact counters.
	e.paint = e.rows==prior.rows and prior.paint or {rows=e.rows,step=e.step,map=e.map,maxQ=e.maxQ}
	return e
end

return F
