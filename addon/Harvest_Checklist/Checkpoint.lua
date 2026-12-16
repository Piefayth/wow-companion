-- Each directory owns one fold field, keyed like its reducer (NPC, life,
-- map, character, ...). The manifest covers complete chunks, so absence is
-- meaningful. A block's cursor covers the last event folded into it.
local C = HarvestChecklist
local R, Src = C.Game, C.Sources
local K = C.Checkpoint or {}
C.Checkpoint = K
K.FORMAT = 20
K.BUDGET = 4 * 1024 * 1024
-- High-cardinality directories packed into deterministic integer-keyed shards so
-- SavedVariables never approaches Lua 5.1's 262,143 constant ceiling.
K.SHARDS = {
	["places.guids"] = 256,
	["places.lives"] = 512,
	["places.stretches"] = 128,
}
function K.ShardOf(name, key)
	local n = K.SHARDS[name]
	if not n then return key end
	return (Src.Digest(tostring(key)) % n) + 1
end
function K.UnpackDir(name, rows, cut)
	local out = {}
	local sharded = K.SHARDS[name] ~= nil
	for k, blob in pairs(rows or {}) do
		local value, bytes, seq, line = K.Decode(name, k, blob)
		assert((not cut or seq <= cut) and line >= 1 and bytes > 0)
		if sharded then
			assert(type(value) == "table", "sharded block must unpack to table")
			for ek, ev in pairs(value) do out[ek] = ev end
		else
			out[k] = value
		end
	end
	return out
end

local function validCheckpoint(cand, before, install, m, verified, pause, format)
	format = format or K.FORMAT
	if type(cand)=="table" and cand.format==format and cand.build==R.Build()
		and cand.install==install and (not verified or cand.generation==m.generation)
		and type(cand.cut)=="number" and cand.cut>0 and cand.cut<=before
		and cand.root and m.roots[cand.cut]==cand.root and type(cand.blocks)=="table" then
		local ok, head = pcall(K.Decode,"head",cand.cut,cand.head)
		if ok and type(head)=="table" and head.root==cand.root and head.install==install and type(head.bytes)=="number"
			and head.generation==cand.generation and type(head.fields)=="table" and type(head.scalars)=="table"
			and type(head.fields.book)=="table" and type(head.fields.book.flights)=="number"
			and (format < 20 or type(head.fields.book.items)=="number") then
			for scope,fields in pairs(head.fields) do
				for field,count in pairs(fields) do
					local rows = cand.blocks[scope.."."..field]
					if type(rows)~="table" then return end
					local n = 0
					for _ in pairs(rows) do
						n=n+1
						if n%256==0 then pause() end
					end
					if count~=n then return end
				end
			end
			return cand, head
		end
	end
end

function K.HasMissingChunks(chunks, upto)
	for n = 1, upto do
		if not chunks[n] then return true end
	end
	return false
end

local function pickCheckpoint(saved, before, install, m, verified, pause, allowArchive, format)
	local base, head = validCheckpoint(saved, before, install, m, verified, pause, format)
	local fromArchive = false
	if allowArchive ~= false and (not base or base.cut < before) and Src.Archive then
		local arch, archHead = validCheckpoint(Src.Archive(), before, install, m, verified, pause, format)
		if arch and (not base or arch.cut > base.cut) then
			base, head, fromArchive = arch, archHead, true
		end
	end
	return base, head, fromArchive
end

-- Legacy journals have no proof of identity. Publish nothing from them
-- until the numbered bytes through the candidate cut have been verified.
function K.Source(before, chunks, install, manifest, saved, pause, progress, allowArchive)
	local m = manifest or {roots={},bytes=0,cut=0}
	local verified = m.cut >= before
	if not verified then
		progress.total,progress.done,progress.hashing = before,m.cut,true
		for n=m.cut+1,before do
			local s = chunks[n]
			if s then
				local function hashed(bytes)
					progress.done = n-1+bytes/#s
					pause()
				end
				Src.CommitChunk(m,n,#s,Src.Digest(s,nil,hashed))
			end
			progress.done = n
			pause()
		end
		progress.hashing = nil
	end
	local base, head, fromArchive = pickCheckpoint(saved, before, install, m, verified, pause, allowArchive, K.FORMAT)
	-- When pruned chunks are absent from HarvestDB.chunks, upgrade a verified prior-format
	-- checkpoint rather than dropping the pruned prefix.
	if not base and (saved ~= nil or (allowArchive ~= false and Src.Archive ~= nil)) and K.HasMissingChunks(chunks, before) then
		base, head, fromArchive = pickCheckpoint(saved, before, install, m, verified, pause, allowArchive, K.FORMAT - 1)
	end
	if base then return m, base, head, fromArchive end
	return m
end

-- Bind payloads to their address as well as the sequence and line number.
function K.Encode(name,key,value,seq,line,pause)
	local data,bytes = R.Pack(value)
	assert(data,"a block would not pack")
	local body = seq..":"..line..":"..data
	return Src.Digest(body,Src.Digest(name..":"..key..":"),pause)..":"..body,bytes
end
function K.Decode(name,key,blob,pause)
	local digest,body = blob:match("^(%d+):(.+)$")
	assert(tonumber(digest)==Src.Digest(body,Src.Digest(name..":"..key..":"),pause),"damaged "..name.." block")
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
local POPPED = {}
local function unlink(c,n)
	if n.prev then n.prev.next=n.next else c.first=n.next end
	if n.next then n.next.prev=n.prev else c.last=n.prev end
	n.prev,n.next = nil,nil
	c.bytes = c.bytes-n.bytes
	if n.shard then n.dir.shardCache[n.key] = nil else n.dir.cache[n.key] = nil end
end
local function trim(c)
	local oldest = c.first
	while c.bytes>K.BUDGET and oldest do
		local following = oldest.next
		if oldest.shard or not oldest.dir.pins[oldest.key] then unlink(c,oldest) end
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
local function retainShard(d,b,bucket,bytes)
	local c = d.tx
	local n = d.shardCache[b]
	if n then unlink(c,n) else n={dir=d,key=b,value=bucket,bytes=bytes,shard=true} end
	n.prev = c.last
	if c.last then c.last.next=n else c.first=n end
	c.last,d.shardCache[b],c.bytes = n,n,c.bytes+n.bytes
	trim(c)
end
local function decodeShard(d,b,force)
	if not force then
		local n = d.shardCache[b]
		if n then
			if n~=d.tx.last then retainShard(d,b,n.value) end
			return n.value
		end
	else
		local old = d.shardCache[b]
		if old then unlink(d.tx,old) end
	end
	local blob = d.blocks[b]
	if not blob or d.tx.rejected then return end
	local ok,bucket,bytes,seq,line = pcall(K.Decode,d.name,b,blob)
	if not ok or type(bucket)~="table" or not seq or seq>d.tx.cut or not line or line<1 then
		d.tx.rejected = true
		d.tx.reject(d.name)
		return
	end
	local count = 0
	for k in pairs(bucket) do
		count = count+1
		if d.values[k]~=nil or d.cache[k]~=nil or d.weak[k]~=nil then bucket[k] = POPPED end
	end
	d.shardBytes[b],d.shardCount[b] = bytes,count
	retainShard(d,b,bucket,bytes)
	return bucket
end

-- A traversal owns an immutable directory and a fixed prefix of the
-- append-only additions, even across publication and live inserts.
function K.Keys(t)
	local d = getmetatable(t)
	if d and d.shards then
		local blocks,added = d.blocks,d.added
		local limit = #added
		local seen = {}
		local b,bucket,ek,i = nil,nil,nil,0
		return function()
			while i==0 do
				if bucket then
					ek = next(bucket,ek)
					if ek~=nil then
						seen[ek] = true
						return ek
					end
					bucket = nil
				end
				b = next(blocks,b)
				if b==nil then break end
				bucket = decodeShard(d,b,false)
				ek = nil
			end
			while i<limit do
				i = i+1
				local k = added[i]
				if k~=nil and not seen[k] then
					seen[k] = true
					return k
				end
			end
		end
	end
	local blocks,added = d and d.blocks or t,d and d.added
	local limit,i,k = added and #added or 0,0
	return function()
		if i==0 then
			k = next(blocks,k)
			if k~=nil then return k end
		end
		i = i+1
		if i<=limit then return added[i] end
	end
end
function K.Has(t,key)
	local d = getmetatable(t)
	if d and d.shards then
		if d.values[key]~=nil then return true end
		local b = K.ShardOf(d.name,key)
		if not d.blocks[b] then return false end
		local bucket = decodeShard(d,b,false)
		return bucket~=nil and bucket[key]~=nil
	end
	return rawget(t,key)~=nil or d and d.blocks and (d.blocks[key]~=nil or d.values[key]~=nil)
end
-- Yield between reads in scheduled models. Lua 5.1 cannot yield inside __index or a for-loop iterator.
local readers = setmetatable({},{__mode="k"})
function K.Slice(pause) readers[coroutine.running()]=pause end
function K.Pace()
	local pause=readers[coroutine.running()]
	if pause then pause() end
end
function K.Each(t)
	local keys = K.Keys(t)
	return function()
		local k = keys()
		if k~=nil then return k,t[k] end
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
		local change = d.dirty[key]
		if not change then
			change = {}
			tx.changes = tx.changes+1
			d.dirty[key] = change
		end
		change.seq,change.line = tx.seq,tx.line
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
	local shards = K.SHARDS[name]
	local d = {tx=tx,name=name,shards=shards,blocks=blocks or {},count=count or 0,dirty={},values={},pins={},
		cache={},shardCache={},shardBytes={},shardCount={},added={},live={},
		weak=setmetatable({},{__mode="v"})}
	tx.dirs[name] = d
	function d.__index(_,key)
		local v = d.values[key]
		if v==nil then
			local n = d.cache[key]
			if n then v=n.value else v=d.weak[key] end
			if v~=nil then
				if n and n~=tx.last then retain(d,key,v) end
			elseif shards then
				local b = K.ShardOf(name,key)
				if d.blocks[b] then
					local bucket = decodeShard(d,b,false)
					if bucket then
						v = bucket[key]
						if v==POPPED then
							bucket = decodeShard(d,b,true)
							v = bucket and bucket[key]
						end
						if v~=nil and v~=POPPED then
							bucket[key] = POPPED
							local ebytes = math.max(1,math.floor((d.shardBytes[b] or 64)/math.max(1,d.shardCount[b] or 1)))
							if type(v)=="table" then d.weak[key],tx.sizes[v] = v,ebytes end
							retain(d,key,v,ebytes)
						else
							v = nil
						end
					end
				end
			elseif d.blocks[key] then
				if tx.rejected then return end
				local ok,bytes,seq,line
				ok,v,bytes,seq,line = pcall(K.Decode,name,key,d.blocks[key])
				if not ok or not seq or seq>tx.cut or not line or line<1 then
					tx.rejected = true
					tx.reject(name)
					return
				end
				if type(v)=="table" then d.weak[key],tx.sizes[v] = v,bytes end
				retain(d,key,v,bytes)
			end
		end
		if v~=nil then return access(d,key,v) end
	end
	function d.__newindex(_,key,v)
		if (shards or not d.blocks[key]) and d.values[key]==nil then d.added[#d.added+1]=key end
		access(d,key,v)
		d.values[key] = v
	end
	return setmetatable({},d)
end

function K.DropDir(tx, scope, field)
	local name = scope .. "." .. field
	local d = tx.dirs[name]
	if d then
		for _, n in pairs(d.cache) do unlink(tx, n) end
		for _, n in pairs(d.shardCache) do unlink(tx, n) end
		tx.dirs[name] = nil
	end
	local root = tx.roots[scope]
	if root then rawset(root, field, nil) end
end

function K.Open(roots,saved,head,reject)
	local tx = {restored=saved~=nil,dirs={},changes=0,bytes=0,roots=roots,reject=reject,cut=saved and saved.cut or 0,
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

function K.Freeze(tx,source,cut,install,scope)
	local head = {root=source.roots[cut],bytes=source.bytes,install=install,generation=source.generation,
		scope=scope,fields={},scalars={}}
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
		stats.done = 0
		for name,d in pairs(dirs) do
			local old,new = d.blocks,d.blocks
			local count = d.count
			if d.shards then
				local byShard,order = {},{}
				for key,change in pairs(d.dirty) do
					local b = K.ShardOf(name,key)
					local list = byShard[b]
					if not list then
						list = {}
						byShard[b] = list
						order[#order+1] = b
					end
					list[#list+1] = {key=key,change=change}
				end
				table.sort(order)
				for _,b in ipairs(order) do
					pause()
					local prior,pbytes = {},0
					if old[b] then prior,pbytes=K.Decode(name,b,old[b],pause) end
					local changed,maxSeq,maxLine = false,0,1
					local list = byShard[b]
					for _,entry in ipairs(list) do
						local key,change = entry.key,entry.change
						local val = change.frozen~=nil and change.frozen or d.values[key]
						if not equal(val,prior[key]) then
							prior[key] = val
							changed = true
						end
						if change.seq>maxSeq or (change.seq==maxSeq and change.line>maxLine) then
							maxSeq,maxLine = change.seq,change.line
						end
						stats.done = stats.done+1
					end
					local bytes = pbytes
					if changed then
						if new==old then
							new = {}
							local n = 0
							for k,blob in pairs(old) do
								n,new[k] = n+1,blob
								if n%256==0 then pause() end
							end
						end
						if next(prior)~=nil then
							new[b],bytes = K.Encode(name,b,prior,maxSeq,maxLine,pause)
							if not old[b] then count=count+1 end
						else
							if old[b] then count=count-1 end
							new[b],bytes = nil,0
						end
						stats.blocks = stats.blocks+1
						local cached = d.shardCache[b]
						if cached then unlink(tx,cached) end
					end
					local per = math.max(1,math.floor((bytes or 64)/math.max(1,#list)))
					for _,entry in ipairs(list) do entry.change.bytes = per end
				end
			else
				for key,change in pairs(d.dirty) do
					pause()
					local function value()
						if change.frozen~=nil then return change.frozen end
						return d.values[key]
					end
					local prior,bytes
					if old[key] then prior,bytes=K.Decode(name,key,old[key],pause) end
					if not equal(value(),prior) then
						if new==old then
							new = {}
							local n = 0
							for k,blob in pairs(old) do
								n,new[k] = n+1,blob
								if n%256==0 then pause() end
							end
						end
						new[key],bytes = K.Encode(name,key,value(),change.seq,change.line,pause)
						if not old[key] then count=count+1 end
						stats.blocks = stats.blocks+1
					end
					change.bytes = bytes
					stats.done = stats.done+1
				end
			end
			local added,dirty = {},d.dirty
			for key in pairs(d.live) do
				if d.shards or not new[key] then added[#added+1]=key end
			end
			d.blocks,d.added,d.dirty = new,added,{}
			for key,change in pairs(dirty) do
				if not d.live[key] then
					if d.cache[key] then unlink(tx,d.cache[key]) end
					local v = d.values[key]
					if type(v)=="table" then d.weak[key],tx.sizes[v] = v,change.bytes end
					retain(d,key,v,change.bytes)
					d.values[key] = nil
				end
				pause()
			end
			out.blocks[name] = new
			local part,field = name:match("^([^.]+)%.(.+)$")
			head.fields[part][field] = count
		end
		out.head = K.Encode("head",cut,head,cut,0,pause)
		return out
	end
end
