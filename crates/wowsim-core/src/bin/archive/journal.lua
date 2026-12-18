-- Closed chunks from two characters, including continuations and new sessions.
math.randomseed(71346)
local M, db = Harvest.Model, HarvestDB
function AppendChunk()
	local n, rows = db.seq+1, {}
	local function add(r) rows[#rows+1] = M.Line(r,#rows) end
	add{kind="session",start=n%2==1 and "reload" or "chunk",time=n*1000,install=db.install,
		character=n%4<2 and "c1" or "c2",schema=M.Schema.version,class=1,race=2,faction="Horde",
		nameplateMaxDistance="45",nameplateShowFriendlyNpcs="1",nameplateShowEnemies="1",
		nameplateShowEnemyMinus="1",nameplateShowAll="1"}
	local id = math.random(1,8)
	add{kind="life",life=n,npc=id,guid="Creature-0-1-1-1-"..id.."-000000000A"}
	add{kind="unit",via="soft",life=n,npc=id,level=10,class="normal",reaction=5,map=1454,x=520,y=441}
	add{kind="dialog",what="merchant",src="npc",id=id,map=1454,x=521,y=442}
	add{kind="vendor",npc=id,map=1454,x=521,y=442,repair=true,rows={{item=100+n,price=5,stack=1,stock=-1,usable=true}}}
	add{kind="trainer",npc=id,map=1454,x=521,y=442,reaction=5,rows={{spell=700+n,cost=10,level=5,state="available"}}}
	add{kind="handin",quest=n,src="npc",id=id}
	add{kind="offer",window="gossip",src="npc",id=id,rows={{quest=n,state="offer"}}}
	add{kind="loot",window="open",src="object",id=101,items={[100+n]=2},map=1454,x=500,y=500}
	add{kind="vignette",src="npc",id=id,vignette=n,type=0,map=1454,x=500,y=500}
	add{kind="done",add=tostring(n)}
	add{kind="log",rows={{quest=n,state="held"}}}
	add{kind="level",level=n+1}
	add{kind="skill",line=182,rank=n}
	for k=1,math.random(5,30) do
		local x,y = math.random(300,700),math.random(300,700)
		add{kind="at",map=1454,x=x,y=y}
		add{kind="kill",k=k,npc=math.random(1,8),group=0,map=1454,x=x,y=y}
		add{kind="corpse",k=k,result="lootable",by="read"}
	end
	add{kind="count"}
	local text = table.concat(rows,"\n")
	db.chunks[n],db.seq = text,n
	M.Commit(db.manifest,n,#text,M.Digest(text))
end

function CheckWriter()
	local d, m = HarvestDB, {roots={}, bytes=0}
	assert(d.seq == 2)
	for i=1,d.seq do
		local text = d.chunks[i]
		M.Commit(m,i,#text,M.Digest(text))
		assert(m.roots[i] == d.manifest.roots[i])
	end
	assert(m.bytes == d.manifest.bytes and m.root == d.manifest.root)
	Harvest.Covered(1,m.roots[2])
	assert(d.chunks[1])
	Harvest.Covered(1,m.roots[1])
	assert(not d.chunks[1] and d.chunks[2] and d.manifest.roots[1] and d.manifest.roots[2])
	-- Reload with the journal truncated behind its manifest.
	d.seq,d.chunks[2] = 1,nil
	d.manifest.generation = "truncated"
end

function CheckCopies()
	local db, m = HarvestDB, HarvestDB.manifest
	Harvest.Copied()
	Harvest.Covered(db.seq, m.root)
	Harvest.Copied("another", m.generation, db.seq, m.root)
	Harvest.Copied(db.install, "foreign", db.seq, m.root)
	Harvest.Copied(db.install, m.generation, db.seq, m.root+1)
	assert(db.chunks[1])
	Harvest.Copied(db.install, m.generation, 2, m.roots[2])
	assert(not db.chunks[2] and db.chunks[3] and not m.roots[1] and m.roots[2])
	Harvest.Copied(db.install, m.generation, db.seq, m.root)
	assert(not next(db.chunks) and next(m.roots) == db.seq)
end
