-- Price original step identities with Arrow. Merge only consecutive equal
-- contacts after reconstruction, when their prerequisites have been met.
local E = WC.Errands
local MAX = 4096
local state = WC.Kept("Errands/Route")
local function keyPart(v)
	if type(v) == "number" then return ("%.17g"):format(v) end
	return tostring(v)
end
local function contact(p)
	local w = p.window
	return table.concat({keyPart(p.c), keyPart(p.x), keyPart(p.y), keyPart(p.z), keyPart(p.ze),
		keyPart(p.dataset), keyPart(p.a), keyPart(p.p), keyPart(p.radius),
		keyPart(w and w.x), keyPart(w and w.y), keyPart(w and w.span),
		keyPart(w and w.entryX), keyPart(w and w.entryY), keyPart(w and w.node)}, "/")
end
local function destination(e,p,kind,id,name,surface,visit)
	local place, node = e.place, {}
	for k, v in pairs(p) do node[k] = v end
	node.npc, node.object = p.npc or place.npc, p.object or place.object
	if kind then node[kind], node.name = id, name end
	node.service = p.service or place.service or place.nearest or (place.sells and "vendor")
	if surface then node.surfaces={surface} end
	if visit then node.visits={visit} end
	node.stop = table.concat({keyPart(p.key), keyPart(p.entity), keyPart(node.npc), keyPart(node.object),
		keyPart(node.service), keyPart(p.locationKind), keyPart(p.source), keyPart(place.line), keyPart(p.map),
		contact(p),p.world and contact(p.world) or "",surface and contact(surface) or "",
		visit and contact(visit).."/"..keyPart(visit.span) or ""},":")
	return node
end

-- Keep the provider's spawn intact. In particular, a vendor's contact
-- belongs to that vendor, even at the same pin as another vendor.
function E.Spots(e)
	local p, out, pending, reason = e.place, {}, false, nil
	if not p then return out end
	local function take(point,kind,id,name)
		if not (point.map and point.x and point.y) then reason = "unresolved destination"
		elseif point.surfaces and not next(point.surfaces) then reason = "Destination floor unknown"
		elseif point.locationKind=="reference" then reason="Reference only"
		elseif point.surfaces then
			for _,s in ipairs(point.surfaces) do out[#out+1]=destination(e,point,kind,id,name,s) end
		elseif point.visits and #point.visits>0 then
			for _,v in ipairs(point.visits) do out[#out+1]=destination(e,point,kind,id,name,nil,v) end
		else out[#out+1]=destination(e,point,kind,id,name) end
	end
	if p.map then
		take(p)
		return out,false,reason
	end
	if p.nearest then
		local nav = WC.Use("nav")
		if nav and nav.nearest then
			local point, choices, waiting = nav.nearest(p.nearest,p.line)
			for _,s in ipairs(choices or {point}) do take(s) end
			pending = waiting
		else pending=true end
		return pending and {} or out,pending,reason
	end
	local src = WC.Use("itemSource")
	local function add(kind, id, side)
		if not (src and src[kind]) then pending=true return end
		local rec = src[kind](id,p.service or (p.sells and "vendor"))
		if not rec or side and rec.faction and not rec.faction:find(side,1,true) then return end
		pending = pending or rec.pending or rec.incomplete
		for _,spawn in ipairs(rec.spawns or {}) do take(spawn,kind,id,rec.name) end
	end
	if p.sells then
		local faction = UnitFactionGroup("player")
		if issecretvalue and issecretvalue(faction) then return out,true end
		local side = faction == "Horde" and "H" or faction == "Alliance" and "A"
		if not side then return out,true end
		local seen = {}
		if not (src and src.sources) then return out,true end
		local sources,ready = src.sources(p.sells)
		if ready==false then return out,true end
		for _, row in ipairs(sources or {}) do
			if row.type == "vendor" and row.npc and not seen[row.npc] then
				seen[row.npc] = true
				add("npc", row.npc, side)
			end
		end
	elseif p.npc then add("npc", p.npc)
	elseif p.object then add("object", p.object) end
	return pending and {} or out,pending,reason
end

-- Keep provider records in the session. Only stop keys enter the saved itinerary.
local found = WC.Kept("Errands/Found")
function E.Forget(id) found[id]=nil end
local function nearestOf(list)
	local best, bestYards
	for _, s in ipairs(list) do
		local y = WC.YardsTo(s.map,s.x,s.y)
		if not best or (y and (not bestYards or y < bestYards)) then best, bestYards = s, y end
	end
	return best
end
function E.Resolve(e)
	local spots,pending,why = E.Spots(e)
	local fallback = e.place and e.place.sells and nearestOf(spots) or spots[1]
	table.sort(spots,function(a,b) return a.stop<b.stop end)
	local keys={}
	for i,p in ipairs(spots) do keys[i]=p.stop end
	local key = not pending and table.concat(keys,";")
	local previous=found[e.id]
	local result={spots=spots, fallback=fallback, key=key, why=why}
	found[e.id]=result
	return result,previous and previous.key~=key
end
function E.Where(e)
	if not e.place or e.doneAt then return end
	local f=found[e.id]
	if not f then return end
	if not f.key then return nil,true end
	local route=e.plan and E.RouteRecord(e.plan)
	local stop=route and route.stops and route.stops[e.id]
	if stop then
		for _,p in ipairs(f.spots) do if p.stop==stop then return p end end
	end
	return f.fallback
end

-- A prerequisite without a location still blocks the next destination.
local function applicable(e)
	if not e or e.doneAt or E.Get(e.id) ~= e then return false end
	for _, id in ipairs(e.needs or {}) do
		local need = E.Get(id)
		if not (need and need.doneAt) then return false end
	end
	return true
end

function E.CurrentStep(plan, withWhere)
	for _, e in ipairs(E.Plan(plan)) do
		if applicable(e) and (not withWhere or E.Where(e)) then return e end
	end
end

local function pin(step,point)
	local copy={}
	for k,v in pairs(point) do copy[k]=v end
	copy.label=point.locationKind=="area" and ("Search area · "..step.text) or step.text
	return copy
end

function E.Aim(e, quiet)
	if not applicable(e) then
		local why = "This step is not ready."
		if not quiet then WC.Problem(why) end
		return nil, why
	end
	local p,pending = E.Where(e)
	if pending then return nil,"Finding location" end
	local unknown = p and p.surfaces and not next(p.surfaces)
	if unknown or not (p and p.map and p.x and p.y and WC.Aim.Can()) then
		if WC.Aim.Holds("errands", e.id) then WC.Aim.Release("errands") end
		local why = e.text .. (unknown and ": Destination floor unknown" or ": Navigation unavailable")
		if not quiet then WC.Problem(why) end
		return nil, why
	end
	local pins={pin(e,p)}
	for _,other in ipairs(e.plan and E.Plan(e.plan) or {}) do
		local point=other~=e and not other.doneAt and E.Where(other)
		if point and (not point.stop or point.stop~=pins[#pins].stop) then pins[#pins+1]=pin(other,point) end
	end
	local outcome = WC.Aim.Set("errands", e.id, pins, e.text)
	if outcome=="rejected" then
		local why=e.text..": Navigation unavailable"
		if not quiet then WC.Problem(why) end
		return nil,why
	end
	if not quiet then
		if outcome=="accepted" then WC.Say("Arrow: "..e.text)
		elseif outcome=="pins-only" then WC.Say("Pinned: "..e.text) end
	end
	return true,outcome
end

local function graph(plan)
	local ordered,byId,placed = {},{},{}
	for _,e in ipairs(E.Plan(plan)) do
		if not e.doneAt and E.Get(e.id)==e then ordered[#ordered+1]=e end
	end
	table.sort(ordered,function(a,b) return a.id<b.id end)
	for _,e in ipairs(ordered) do
		local row = {e=e,text=e.text,step=e.step,needs=table.concat(e.needs or {},",")}
		byId[e.id]=row
		if e.place then
			if #placed==31 then return nil,"More than 31 placed steps" end
			row.bit=2^#placed
			placed[#placed+1]=row
		end
	end
	local loose = {}
	local function visit(row)
		if row.pre then return end
		if row.active then return "the steps' needs go round in a circle" end
		row.active=true
		local mask=0
		for _,id in ipairs(row.e.needs or {}) do
			local parent = byId[id]
			if parent then
				local why=visit(parent)
				if why then return why end
				mask=bit.bor(mask,parent.pre+(parent.bit or 0))
			elseif not (E.Get(id) or {}).doneAt then
				return ("%s needs errand %d, which is not in %s"):format(row.text,id,plan)
			end
		end
		row.active,row.pre=nil,mask
		if not row.bit then loose[#loose+1]=row end
	end
	for _,e in ipairs(ordered) do
		local why=visit(byId[e.id])
		if why then return nil,why end
	end
	if #placed==0 then return nil,"no open step with a place" end
	return {placed=placed,loose=loose,ordered=ordered,rows=byId}
end

local function resolve(row)
	local f=E.Resolve(row.e)
	if not f.key then return false end
	if #f.spots==0 then return nil,row.text..": "..(f.why or "no place found for it yet") end
	row.points,row.key=f.spots,f.key
	return true
end

local function current(plan,g)
	local live=graph(plan)
	if not live or #live.ordered~=#g.ordered then return false end
	for _,e in ipairs(live.ordered) do
		local old,row=g.rows[e.id],live.rows[e.id]
		if not old or old.e~=e or row.text~=old.text or row.step~=old.step or row.needs~=old.needs
			or row.bit~=old.bit or row.bit and (not resolve(row) or row.key~=old.key) then return false end
	end
	return true
end

-- One layer per placed step. A mask includes every placed predecessor,
-- including those reached through placeless prerequisites.
local function layers(placed,pace)
	local root={mask=0}
	local levels,seen,count={{root}},{[0]=root},1
	for i=1,#placed do
		local nextLevel={}
		for _,state in ipairs(levels[i]) do
			local m=state.mask
			for k,row in ipairs(placed) do
				pace()
				if bit.band(m,row.bit)==0 and bit.band(m,row.pre)==row.pre then
					local n=m+row.bit
					if not seen[n] then
						count=count+1
						if count>MAX then return nil,("More than %d reachable step sets"):format(MAX) end
						seen[n]={mask=n}
						nextLevel[#nextLevel+1]=seen[n]
					end
					state[#state+1]={row=row,index=k,next=seen[n]}
				end
			end
		end
		levels[i+1]=nextLevel
	end
	return levels
end

-- FIFO travel permits pruning only at the same concrete contact with
-- no later arrival or cooldown, and no worse comfort or timing status.
local function dominates(a,b)
	if a.time>b.time or a.drop and not b.drop or a.untimed and not b.untimed then return false end
	for i,t in ipairs(a.ready) do if t>b.ready[i] then return false end end
	return a.time<b.time or a.order<=b.order
end

local function retain(set,v)
	local key=v.point.stop.."@"..v.key
	local list=set[key]
	if not list then
		list={}
		set[key]=list
		set[#set+1]=list
	end
	for i=#list,1,-1 do
		if dominates(list[i],v) then return end
		if dominates(v,list[i]) then table.remove(list,i) end
	end
	list[#list+1]=v
end

local function better(a,b)
	if not b then return true end
	if a.drop~=b.drop then return not a.drop end
	if a.untimed~=b.untimed then return not a.untimed end
	if a.time~=b.time then return a.time<b.time end
	return a.order<b.order
end

local function solve(g,levels,trip,pace)
	local cache,ready,keys={},{},{}
	local function keyOf(at)
		if not keys[at] then keys[at]=contact(at) end
		return keys[at]
	end
	for i,j in ipairs(trip.jumps) do ready[i]=j.ready or 0 end
	local first={at=trip.start,time=0,ready=ready,order="",drop=false,untimed=false}
	levels[1][1].labels={{first}}
	local function price(from,p,depart)
		local key=keyOf(from)..">"..p.stop
		local prices=cache[key]
		if not prices then prices={} cache[key]=prices end
		local result=prices.fixed or prices[depart]
		if not result then
			local edge,why,scheduled=trip.quote(from,p,depart)
			result={edge,why}
			prices[scheduled and depart or "fixed"]=result
		end
		return result[1],result[2]
	end
	local function advance(s,move,p,choice,j)
		pace()
		local jump,depart,ready=trip.jumps[j],s.time,s.ready
		local edge,why
		if jump then
			if ready[j]==math.huge then return end
			depart=math.max(depart,ready[j])+jump.cast
			ready={unpack(ready)}
			ready[j]=depart+(jump.cooldown or math.huge)
			edge,why=price(jump,p,depart)
		elseif s.point and s.point.stop==p.stop then
			edge={seconds=0,endpoint=s.at}
		elseif not s.at.castOnly then
			edge,why=price(s.at,p,depart)
		end
		if not edge then return nil,why end
		local t=depart+edge.seconds
		local v={prev=s,row=move.row,point=p,at=edge.endpoint,key=keyOf(edge.endpoint),ready=ready,time=t,
			seconds=t-s.time,jump=jump and jump.name,drop=s.drop or (edge.drops or 0)>0,
			untimed=s.untimed or edge.untimed or false,order=s.order..("%02d/%08d/%d/"):format(move.index,choice,j)}
		move.next.labels=move.next.labels or {}
		retain(move.next.labels,v)
		return v
	end
	local best
	for i=1,#g.placed do
		local blocked,advanced
		local function expand(s,move)
			for choice,p in ipairs(move.row.points) do
				for j=0,#trip.jumps do
					local v,why=advance(s,move,p,choice,j)
					if v then
						advanced=true
						if i==#g.placed and better(v,best) then best=v end
					elseif why and not blocked then
						blocked=(s.row and s.row.text or "Start").." > "..move.row.text..": "..why
					end
				end
			end
		end
		for _,state in ipairs(levels[i]) do
			for _,list in ipairs(state.labels or {}) do
				for _,s in ipairs(list) do
					for _,move in ipairs(state) do expand(s,move) end
				end
			end
			state.labels=nil
		end
		if not advanced then return nil,blocked or "No route to the remaining steps" end
	end
	return best
end

local function commit(plan,g,best,quiet)
	local steps,legs,seq,pins={}, {}, {}, {}
	local v=best
	while v.row do table.insert(steps,1,v) v=v.prev end
	local mask,first=0,nil
	local function loose()
		for _,row in ipairs(g.loose) do
			if not row.added and bit.band(row.pre,mask)==row.pre then
				seq[#seq+1],row.added=row,true
			end
		end
	end
	loose()
	for _,step in ipairs(steps) do
		local row,p=step.row,step.point
		row.stop=p.stop
		seq[#seq+1]=row
		local prev=legs[#legs]
		if prev and p.stop==prev.stop then
			prev.text=prev.text..", "..row.text
		else
			local leg={text=row.text,where=p.name,stop=p.stop,jump=step.jump}
			if not step.untimed then leg.seconds=step.seconds end
			legs[#legs+1]=leg
			pins[#pins+1]=pin(row.e,p)
			first=first or row.e
		end
		mask=mask+row.bit
		loose()
	end
	if applicable(first) then
		local outcome=WC.Aim.Set("errands",first.id,pins,first.text)
		if outcome~="accepted" and outcome~="deferred" and outcome~="pins-only" then return "Navigation unavailable" end
	elseif E.Following()==plan then WC.Aim.Release("errands") end
	local result={at=time(),legs=legs,sequence={},stops={}}
	if not best.untimed then result.total=best.time end
	for i,row in ipairs(seq) do
		result.sequence[i]=row.e.id
		result.stops[row.e.id]=row.stop
	end
	E.MarkRouted(plan)
	E.SaveRoute(plan,result)
	E.Changed()
	if not quiet then WC.Say(("%s: %d stops%s."):format(plan,#legs,result.total and ", about "..E.MinutesText(result.total) or "")) end
end

local function finish(job,why)
	if state.job~=job then return end
	state.job=nil
	if job.request then job.request.finish(why)
	elseif why and why~="Route cancelled" and why~="Route replaced" then WC.Problem(job.plan..": "..why) end
end

function E.Route(plan,quiet,request)
	if state.job then finish(state.job,"Route replaced") end
	local g,why=graph(plan)
	if E.Following()==plan and not applicable(E.Get(WC.Aim.Key("errands"))) then WC.Aim.Release("errands") end
	if not g then
		if not E.CurrentStep(plan,true) then E.SaveRoute(plan,nil) end
		return nil,why
	end
	local job={plan=plan,request=request,owns=WC.Aim.Watch()}
	state.job=job
	local deadline
	local function more() return debugprofilestop()<deadline end
	local function pace() if not more() then coroutine.yield() end end
	local function owns() return state.job==job and job.owns() end
	local function run()
		if not g then return why end
		local levels,problem=layers(g.placed,pace)
		if not levels then return problem end
		for _,row in ipairs(g.placed) do
			pace()
			while true do
				local ok,err=resolve(row)
				if ok then break end
				if err then return err end
				coroutine.yield()
			end
		end
		if not WC.Arrow or not WC.Arrow.Trip then return "Travel unavailable" end
		local trip,err=WC.Arrow.Trip(more,owns)
		if err then return err end
		job.trip=trip
		if trip then
			local best,reason=solve(g,levels,trip,pace)
			if owns() and not job.restart and trip.valid() and current(plan,g) then
				if not best then E.SaveRoute(plan,nil) return reason end
				return commit(plan,g,best,quiet)
			end
		end
		job.restart=true
		coroutine.yield()
	end
	local work=coroutine.create(run)
	WC.Background(function(stop)
		if not owns() then finish(job,"Route cancelled") return true end
		local refusal=request and request.refusal()
		if refusal then finish(job,refusal) return true end
		if job.restart or job.trip and not job.trip.valid() then
			g,why=graph(plan)
			job.restart,job.trip,work=nil,nil,coroutine.create(run)
		end
		deadline=stop
		local ok,reason=coroutine.resume(work)
		if not ok then reason="Routing failed: "..tostring(reason) end
		if coroutine.status(work)=="dead" then finish(job,reason) return true end
	end)
	return true
end

function E.ResumeRoute(plan)
	local ok, why = E.Route(plan, true)
	if ok then return end
	if E.CurrentStep(plan,true) then WC.Problem(plan .. ": " .. why) end
end

function E.RouteChanged(plan)
	if not plan then return end
	if state.job then
		if state.job.plan==plan then state.job.restart=true return true end
	elseif E.Following()==plan and E.Routed(plan) then
		E.ResumeRoute(plan)
		return true
	end
end

local routing = WC.Module("ErrandsRouting")
function routing:Enable()
	local function refresh()
		local plan=E.Following()
		if plan and E.Routed(plan) and (not state.job or state.job.plan==plan and state.job.owns()) then E.ResumeRoute(plan) end
	end
	self:Event("PLAYER_LOGIN",refresh)
	self:Event("TAXIMAP_OPENED",refresh)
end

function E.RouteText(plan)
	local r = E.RouteRecord(plan)
	if not r then return plan .. ": not routed" end
	local out = { ("%s, solved %s ago%s"):format(plan,E.MinutesText(time()-r.at),r.total and ": about "..E.MinutesText(r.total) or "") }
	for i, l in ipairs(r.legs or {}) do
		out[#out + 1] = ("%d. %s%s%s  %s"):format(i, l.jump and (l.jump .. ", then ") or "",
			l.text,l.where and (" ("..l.where..")") or "",l.seconds and E.MinutesText(l.seconds) or "time unknown")
	end
	return table.concat(out, "\n")
end
