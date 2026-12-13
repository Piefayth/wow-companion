-- Each directory owns one fold field, keyed like its reducer (NPC, life,
-- map, character, ...). The manifest covers complete chunks, so absence is
-- meaningful. A block's cursor covers the last event folded into it.
local C = HarvestChecklist
local R, Src = C.Game, C.Sources
local K = C.Checkpoint or {}
C.Checkpoint = K
K.FORMAT = 16
K.BUDGET = 4 * 1024 * 1024

-- Legacy journals have no proof of identity. Publish nothing from them
-- until the numbered bytes through the candidate cut have been verified.
function K.Source(before, chunks, install, manifest, saved, pause)
	local m = manifest or {roots={},bytes=0,cut=0}
	local verified = m.cut >= before
	if m.cut < before then
		for n=m.cut+1,before do
			local s = chunks[n]
			if s then Src.CommitChunk(m,n,#s,Src.Digest(s,nil,pause)) end
			pause()
		end
	end
	if type(saved)=="table" and saved.format==K.FORMAT and saved.build==R.Build()
		and saved.install==install and (not verified or saved.generation==m.generation)
		and type(saved.cut)=="number" and saved.cut>0 and saved.cut<=before
		and saved.root and m.roots[saved.cut]==saved.root and type(saved.blocks)=="table" then
		local ok, head = pcall(K.Decode,"head",saved.cut,saved.head)
		if ok and type(head)=="table" and head.root==saved.root and head.install==install and type(head.bytes)=="number"
			and head.generation==saved.generation and type(head.fields)=="table" and type(head.scalars)=="table" then
			for scope,fields in pairs(head.fields) do
				for field,count in pairs(fields) do
					local rows = saved.blocks[scope.."."..field]
					if type(rows)~="table" then return m end
					local n = 0
					for _ in pairs(rows) do
						n=n+1
						if n%256==0 then pause() end
					end
					if count~=n then return m end
				end
			end
			return m,saved,head
		end
	end
	return m
end

-- Bind payloads to their address as well as the sequence and line number.
function K.Encode(name,key,value,seq,line)
	local data,bytes = R.Pack(value)
	assert(data,"a block would not pack")
	local body = seq..":"..line..":"..data
	return Src.Digest(body,Src.Digest(name..":"..key..":"))..":"..body,bytes
end
function K.Decode(name,key,blob)
	local digest,body = blob:match("^(%d+):(.+)$")
	assert(tonumber(digest)==Src.Digest(body,Src.Digest(name..":"..key..":")),"damaged "..name.." block")
	local seq,line,data = body:match("^(%d+):(%d+):(.+)$")
	local value,bytes = R.Unpack(data)
	assert(value~=nil,"missing "..name.." block")
	return value,bytes,tonumber(seq),tonumber(line)
end

local function copy(v)
	if type(v)~="table" then return v end
	local out = {}
	for k,x in pairs(v) do out[k] = copy(x) end
	return out
end
local function equal(a,b)
	if a==b then return true end
	if type(a)~="table" or type(b)~="table" then return false end
	for k,v in pairs(a) do if not equal(v,b[k]) then return false end end
	for k in pairs(b) do if a[k]==nil then return false end end
	return true
end

-- The byte budget counts uncompressed CBOR. Entries retained by an active
-- consumer keep their identity via weak references after leaving the LRU.
local function unlink(c,n)
	if n.prev then n.prev.next=n.next else c.first=n.next end
	if n.next then n.next.prev=n.prev else c.last=n.prev end
	n.prev,n.next = nil,nil
	c.bytes = c.bytes-n.bytes
	n.dir.cache[n.key] = nil
end
local function trim(c)
	local oldest = c.first
	while c.bytes>K.BUDGET and oldest do
		local following = oldest.next
		if not oldest.dir.pins[oldest.key] then unlink(c,oldest) end
		oldest = following
	end
end
local function retain(d,key,value,bytes)
	local c = d.tx
	local n = d.cache[key]
	if n then unlink(c,n) else n={dir=d,key=key,value=value,bytes=bytes} end
	n.prev = c.last
	if c.last then c.last.next=n else c.first=n end
	c.last,d.cache[key],c.bytes = n,n,c.bytes+n.bytes
	trim(c)
end

-- Lua 5.1 pairs bypasses __index. Iterate the directory and the new keys
-- exactly once without materializing the other values in the field.
function K.Each(t)
	local d = getmetatable(t)
	if not (d and d.blocks) then return pairs(t) end
	local blocks,added,k,extra = d.blocks,d.added
	return function()
		if not extra then
			k = next(blocks,k)
			if k then return k,t[k] end
			extra = true
		end
		repeat k=next(added,k) until not k or not blocks[k]
		if k then return k,t[k] end
	end
end
function K.Pin(t,key,delta)
	local d = getmetatable(t)
	if not (d and d.pins) then return end
	local n = (d.pins[key] or 0)+delta
	d.pins[key] = n>0 and n or nil
	if n==1 and d.weak[key] and not d.cache[key] then
		local v = d.weak[key]
		retain(d,key,v,d.tx.sizes[v])
	end
	if n==0 then trim(d.tx) end
end

-- Only reducer accesses join the transaction. At publication the writer
-- inherits the dirty values. A live edit detaches just its own pending
-- value, leaving all runtime references (including catalogue rows) valid.
local function access(d,key,v)
	local tx = d.tx
	if tx.line then
		local change = d.dirty[key] or {}
		change.seq,change.line = tx.seq,tx.line
		d.dirty[key] = change
	elseif tx.live then
		d.live[key] = true
		local change = d.dirty[key]
		if change and change.frozen==nil then change.frozen=copy(d.values[key]) end
	else
		return v
	end
	d.values[key] = v
	return v
end
local function directory(tx,name,blocks,count)
	local d = {tx=tx,blocks=blocks or {},count=count or 0,dirty={},values={},pins={},cache={},added={},live={},
		weak=setmetatable({},{__mode="v"})}
	tx.dirs[name] = d
	function d.__index(_,key)
		local v = d.values[key]
		if v==nil and d.blocks[key] then
			local n = d.cache[key]
			if n then v=n.value else v=d.weak[key] end
			if v==nil then
				local ok,bytes,seq,line
				ok,v,bytes,seq,line = pcall(K.Decode,name,key,d.blocks[key])
				if not ok or not seq or seq>tx.cut or not line or line<1 then
					tx.reject(name)
					return
				end
				if type(v)=="table" then d.weak[key],tx.sizes[v] = v,bytes end
				retain(d,key,v,bytes)
			elseif n and n~=tx.last then retain(d,key,v) end
		end
		if v~=nil then return access(d,key,v) end
	end
	function d.__newindex(_,key,v)
		if not d.blocks[key] then d.added[key]=true end
		access(d,key,v)
		d.values[key] = v
	end
	return setmetatable({},d)
end

function K.Open(roots,saved,head,reject)
	local tx = {dirs={},bytes=0,roots=roots,reject=reject,cut=saved and saved.cut or 0,
		sizes=setmetatable({},{__mode="k"})}
	local blocks = saved and saved.blocks or {}
	for scope,root in pairs(roots) do
		local fields = head and head.fields[scope] or {}
		for field in pairs(fields) do root[field]={} end
		for field,v in pairs(root) do
			local name = scope.."."..field
			if type(v)=="table" then root[field]=directory(tx,name,blocks[name],fields[field]) end
		end
		for field,v in pairs(head and head.scalars[scope] or {}) do root[field]=v end
		setmetatable(root,{__newindex=function(t,k,v)
			if type(v)=="table" then v=directory(tx,scope.."."..k) end
			rawset(t,k,v)
		end})
	end
	return tx
end

function K.Freeze(tx,source,cut,install,scope,held)
	local head = {root=source.roots[cut],bytes=source.bytes,install=install,generation=source.generation,
		scope=scope,held=held,fields={},scalars={}}
	for part,t in pairs(tx.roots) do
		local fields,scalars = {},{}
		head.fields[part],head.scalars[part] = fields,scalars
		for k,v in pairs(t) do
			if type(v)=="table" then fields[k]=0 else scalars[k]=v end
		end
	end
	local dirs = {}
	for name,d in pairs(tx.dirs) do dirs[name]=d end
	return function(pause,stats)
		local out = {format=K.FORMAT,build=R.Build(),install=install,generation=head.generation,
			cut=cut,root=head.root,blocks={}}
		tx.cut = cut
		for name,d in pairs(dirs) do
			local old,new = d.blocks,d.blocks
			local count = d.count
			for key,change in pairs(d.dirty) do
				pause()
				local function value()
					if change.frozen~=nil then return change.frozen end
					return d.values[key]
				end
				local prior,bytes
				if old[key] then prior,bytes=K.Decode(name,key,old[key]) end
				if not equal(value(),prior) then
					if new==old then
						new = {}
						local n = 0
						for k,blob in pairs(old) do
							n,new[k] = n+1,blob
							if n%256==0 then pause() end
						end
					end
					new[key],bytes = K.Encode(name,key,value(),change.seq,change.line)
					if not old[key] then count=count+1 end
					stats.blocks = stats.blocks+1
				end
				d.blocks = new
				if not d.live[key] then
					if d.cache[key] then unlink(tx,d.cache[key]) end
					if type(value())=="table" then d.weak[key],tx.sizes[value()] = value(),bytes end
					retain(d,key,value(),bytes)
					d.values[key] = nil
				end
				d.dirty[key] = nil
			end
			d.added = {}
			for key in pairs(d.live) do if not new[key] then d.added[key]=true end end
			out.blocks[name] = new
			local part,field = name:match("^([^.]+)%.(.+)$")
			head.fields[part][field] = count
		end
		out.head = K.Encode("head",cut,head,cut,0)
		return out
	end
end
