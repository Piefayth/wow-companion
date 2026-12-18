-- Each directory owns one fold field, keyed like its reducer (NPC, life,
-- map, character, ...). The manifest covers complete chunks, so absence is
-- meaningful. A block's cursor covers the last event folded into it.
-- Once covered chunks leave Harvest, the checkpoint owns their history across client builds.
local C = HarvestChecklist
local R, Src = C.Game, C.Sources
local K = C.Checkpoint or {}
C.Checkpoint = K
K.FORMAT = 22
K.BUDGET = 4 * 1024 * 1024
-- High-cardinality directories packed into deterministic integer-keyed shards so
-- SavedVariables never approaches Lua 5.1's 262,143 constant ceiling.
K.SHARDS = {
	["places.guids"] = 256,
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

local function validCheckpoint(cand, before, install, m, verified, pause)
	if type(cand)=="table" and cand.format==K.FORMAT
		and cand.install==install and (not verified or cand.generation==m.generation)
		and type(cand.cut)=="number" and cand.cut>0 and cand.cut<=before
		and cand.root and m.roots[cand.cut]==cand.root and type(cand.blocks)=="table" then
		local ok, head = pcall(K.Decode,"head",cand.cut,cand.head)
		if ok and type(head)=="table" and head.root==cand.root and head.install==install and type(head.bytes)=="number"
			and head.generation==cand.generation and type(head.fields)=="table" and type(head.scalars)=="table"
			and type(head.fields.ground)=="table" and type(head.fields.ground.grids)=="number"
			and type(head.fields.book)=="table" and type(head.fields.book.flights)=="number"
			and type(head.fields.book.items)=="number" then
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
	local base, head = validCheckpoint(saved, before, install, m, verified, pause)
	local fromArchive = false
	if allowArchive ~= false and (not base or base.cut < before) and Src.Archive then
		local arch, archHead = validCheckpoint(Src.Archive(), before, install, m, verified, pause)
		if arch and (not base or arch.cut > base.cut) then
			base, head, fromArchive = arch, archHead, true
		end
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
-- Verify the address and cursor with the payload. A reader can reuse a digest
-- checked by the writer or the pre-drop scan without copying the whole body.
local function payload(name,key,blob,pause,intact)
	if type(blob)~="string" then return end
	local digest,seq,line,data = blob:match("^(%d+):(%d+):(%d+):(.+)$")
	if data and (intact or tonumber(digest)==Src.Digest(data,Src.Digest(seq..":"..line..":",Src.Digest(name..":"..key..":")),pause)) then
		return data,tonumber(seq),tonumber(line)
	end
end
function K.Decode(name,key,blob,pause,intact)
	local data,seq,line = payload(name,key,blob,pause,intact)
	assert(data,"damaged "..name.." block")
	local value,bytes = R.Unpack(data)
	assert(value~=nil,"missing "..name.." block")
	return value,bytes,seq,line
end

local function copy(v)
	if type(v)~="table" then return v end
	local out = {}
	for k,x in pairs(v) do out[k] = copy(x) end
	return out
end
-- A value as the journal left it, for the writer to compare and write while play goes on: the copy
-- a live edit froze (access), else one made now over the writer's frames. A live edit during that copy
-- freezes its own copy first, which wins: the copy stops before it reads the edited table again.
local function copied(v,pause,change)
	if type(v)~="table" then return v,true end
	pause()
	if change.frozen~=nil then return nil,false end
	local out = {}
	for k,x in pairs(v) do
		local c,ok = copied(x,pause,change)
		if not ok then return nil,false end
		out[k] = c
	end
	return out,true
end
local function settled(change,current,pause)
	if change.frozen~=nil then return change.frozen end
	local out,ok = copied(current,pause,change)
	if not ok then return change.frozen end
	change.frozen = out
	return out
end
-- (the writer's pause at every table: a page of a creature's lives is thousands of them; both sides
-- are settled, so nothing changes them meanwhile)
local function equal(a,b,pause)
	if a==b then return true end
	if type(a)~="table" or type(b)~="table" then return false end
	pause()
	for k,v in pairs(a) do if not equal(v,b[k],pause) then return false end end
	for k in pairs(b) do if a[k]==nil then return false end end
	return true
end

-- The byte budget counts uncompressed CBOR. Entries retained by an active
-- consumer keep their identity via weak references after leaving the LRU.
-- Kept on K: a second run of this file (dev-load) meets buckets the first marked.
K.popped = K.popped or {}
local POPPED = K.popped
-- Each of a bucket's count entries is charged an equal part of its bytes.
local function entryBytes(bytes,count)
	return math.max(1,math.floor(bytes/math.max(1,count)))
end
-- By directory and key, the exact bytes hashed or written there this session:
-- a block is hashed at most once, however often the cache drops and decodes it
-- again. Owned here, not by the directory, so directories an earlier run of
-- this file built (dev-load) are verified by the same rule.
local intact = setmetatable({},{__mode="k"})
local function verified(d)
	local v = intact[d]
	if not v then
		v = {}
		intact[d] = v
	end
	return v
end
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
local function retainShard(d,b,bucket,bytes,per)
	local c = d.tx
	local n = d.shardCache[b]
	if n then unlink(c,n) else n={dir=d,key=b,value=bucket,bytes=bytes,per=per,shard=true} end
	n.prev = c.last
	if c.last then c.last.next=n else c.first=n end
	c.last,d.shardCache[b],c.bytes = n,n,c.bytes+n.bytes
	trim(c)
end
-- A damaged or misplaced block rejects the whole transaction.
-- When pause is supplied (the yielding checkpoint writer), decode inside a coroutine
-- so Digest can yield across frames without crossing a Lua 5.1 pcall C-call boundary.
local function decodeBlock(d,key,pause,limit)
	local tx,blob,known = d.tx,d.blocks[key],verified(d)
	local ok,value,bytes,seq,line
	if pause then
		local co = coroutine.create(K.Decode)
		ok,value,bytes,seq,line = coroutine.resume(co,d.name,key,blob,pause,known[key]==blob)
		while ok and coroutine.status(co)~="dead" do
			coroutine.yield()
			ok,value,bytes,seq,line = coroutine.resume(co)
		end
	else
		ok,value,bytes,seq,line = pcall(K.Decode,d.name,key,blob,nil,known[key]==blob)
	end
	if not ok or d.shards and type(value)~="table" or not seq or seq>(limit or tx.cut) or not line or line<1 then
		tx.rejected = true
		tx.reject(d.name)
		return
	end
	known[key] = blob
	return value,bytes
end
local function decodeShard(d,b,force)
	if not force then
		local n = d.shardCache[b]
		if n then
			if n~=d.tx.last then retainShard(d,b,n.value) end
			return n.value,n.per
		end
	else
		local old = d.shardCache[b]
		if old then unlink(d.tx,old) end
	end
	if not d.blocks[b] or d.tx.rejected then return end
	local bucket,bytes = decodeBlock(d,b)
	if not bucket then return end
	local count = 0
	for k in pairs(bucket) do
		count = count+1
		if d.values[k]~=nil or d.cache[k]~=nil or d.weak[k]~=nil then bucket[k] = POPPED end
	end
	local per = entryBytes(bytes,count)
	retainShard(d,b,bucket,bytes,per)
	return bucket,per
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
K.readers = K.readers or setmetatable({},{__mode="k"})
local readers = K.readers
function K.Slice(pause) readers[coroutine.running()]=pause end
function K.Pace()
	local pause=readers[coroutine.running()]
	if pause then pause() end
end
-- t[key] is named by another block (an index) and lacks: the checkpoint is damaged, rejected whole
function K.Missing(t,key)
	local d = getmetatable(t)
	if d and d.tx and not d.tx.rejected then
		d.tx.rejected = true
		d.tx.reject(d.name)
	end
end
-- t[key], a block not yet read decoded with pause, else the running reader's (K.Slice): a large block's
-- hash spreads over frames, which a read through __index cannot (a metamethod cannot yield). Call it
-- only where the caller may pause: never in an iterator, a metamethod or under pcall
function K.Fetch(t,key,pause)
	local d = getmetatable(t)
	pause = pause or readers[coroutine.running()]
	if pause and d and d.blocks and not d.shards and d.values[key]==nil and not d.cache[key]
		and d.weak[key]==nil and d.blocks[key] and not d.tx.rejected then
		local v,bytes = decodeBlock(d,key,pause)
		if v==nil then return end
		if type(v)=="table" then d.weak[key],d.tx.sizes[v] = v,bytes end
		retain(d,key,v,bytes)
	end
	return t[key]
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

-- Unread blocks inherited from an earlier session must also pass before
-- Harvest can discard the source. A freshly written block is already known.
function K.Verify(tx,pause)
	for name,d in pairs(tx.dirs) do
		local known = verified(d)
		for key,blob in pairs(d.blocks) do
			if known[key]~=blob then
				local data,seq,line = payload(name,key,blob,pause)
				if not data or seq>tx.cut or line<1 then
					tx.rejected = true
					tx.reject(name)
					return false
				end
				known[key] = blob
			end
			pause()
		end
	end
	return true
end

-- Empty directory t inside the fold: reducer state that has ended (Places.lua's UI sessions).
-- Every key goes, and its blocks with the next checkpoint. A live edit never changes what this
-- session's checkpoint keeps, so a live directory waits for the next read's fold. A plain table (facts
-- folded outside a checkpoint) is emptied.
function K.Retire(t)
	local d = getmetatable(t)
	if not d then
		for k in pairs(t) do t[k] = nil end
		return
	end
	if not d.tx.line then return end
	for _,n in pairs(d.cache) do unlink(d.tx,n) end
	for _,n in pairs(d.shardCache) do unlink(d.tx,n) end
	d.blocks,d.count,d.values,d.dirty,d.changes,d.added,d.live,d.pins = {},0,{},{},0,{},{},{}
	intact[d],d.weak = nil,setmetatable({},{__mode="v"})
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
			d.changes = d.changes+1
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
	local d = {tx=tx,name=name,shards=shards,blocks=blocks or {},count=count or 0,dirty={},changes=0,values={},pins={},
		cache={},shardCache={},added={},live={},weak=setmetatable({},{__mode="v"})}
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
					local bucket,per = decodeShard(d,b,false)
					if bucket then
						v = bucket[key]
						if v==POPPED then
							bucket,per = decodeShard(d,b,true)
							v = bucket and bucket[key]
						end
						if v~=nil and v~=POPPED then
							bucket[key] = POPPED
							if type(v)=="table" then d.weak[key],tx.sizes[v] = v,per end
							retain(d,key,v,per)
						else
							v = nil
						end
					end
				end
			elseif d.blocks[key] then
				if tx.rejected then return end
				local bytes
				v,bytes = decodeBlock(d,key)
				if v==nil then return end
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

function K.Open(roots,saved,head,reject)
	local tx = {restored=saved~=nil,dirs={},bytes=0,roots=roots,reject=reject,cut=saved and saved.cut or 0,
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
	local dirs, total = {}, 1 -- one write for the head
	for name,d in pairs(tx.dirs) do
		dirs[name] = d
		total = total + d.changes
	end
	return function(pause,stats)
		local out = {format=K.FORMAT,install=install,generation=head.generation,
			cut=cut,root=head.root,blocks={}}
		local priorCut = tx.cut
		tx.cut = cut
		stats.done = 0
		for name,d in pairs(dirs) do
			if tx.rejected then return end
			local old,new = d.blocks,d.blocks
			local count,known = d.count,verified(d)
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
					if tx.rejected then return end
					local prior,pbytes = {},0
					if old[b] then
						prior,pbytes = decodeBlock(d,b,pause,priorCut)
						if not prior then return end
					end
					local changed,maxSeq,maxLine = false,0,1
					local list = byShard[b]
					for _,entry in ipairs(list) do
						local key,change = entry.key,entry.change
						local val = settled(change,d.values[key],pause)
						if not equal(val,prior[key],pause) then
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
							known[b] = new[b]
							if not old[b] then count=count+1 end
						else
							if old[b] then count=count-1 end
							new[b],bytes = nil,0
						end
						stats.blocks = stats.blocks+1
						local cached = d.shardCache[b]
						if cached then unlink(tx,cached) end
					end
					local entries = 0
					for _ in pairs(prior) do entries = entries+1 end
					local per = entryBytes(bytes,entries)
					for _,entry in ipairs(list) do entry.change.bytes = per end
				end
			else
				for key,change in pairs(d.dirty) do
					pause()
					if tx.rejected then return end
					local prior,bytes
					if old[key] then
						prior,bytes = decodeBlock(d,key,pause,priorCut)
						if prior==nil then return end
					end
					local val = settled(change,d.values[key],pause)
					if not equal(val,prior,pause) then
						if new==old then
							new = {}
							local n = 0
							for k,blob in pairs(old) do
								n,new[k] = n+1,blob
								if n%256==0 then pause() end
							end
						end
						new[key],bytes = K.Encode(name,key,val,change.seq,change.line,pause)
						known[key] = new[key]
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
			d.blocks,d.added,d.dirty,d.changes = new,added,{},0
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
	end,total
end
