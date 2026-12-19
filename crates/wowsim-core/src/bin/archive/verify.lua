-- Replay only a contiguous, independently recoverable prefix. Still verify
-- every link through the save's end, including the suffix left in the game.
local db, copies, cut = ...
local M, m = Harvest.Model, db.manifest
assert(m.install == db.install and type(m.generation) == "string" and m.generation ~= "" and m.cut == db.seq)
local function numbered(t)
	for n in pairs(t) do assert(type(n) == "number" and n % 1 == 0 and n >= 1 and n <= db.seq) end
end
numbered(db.chunks)
numbered(m.roots)
-- the roots from the first one still needed on (Journal.lua's H.Covered drops the rest)
local base = db.seq > 0 and db.seq or 1
for n in pairs(m.roots) do base = math.min(base, n) end
for n = base, db.seq do assert(m.roots[n], "manifest root missing at "..n) end
local prefix = {install=db.install, generation=m.generation, roots={}, bytes=0, cut=0}
local out = {install=db.install, seq=cut, chunks={}, manifest=prefix}
local function header(line, carried)
	local start, install, schema = line:match(" start=(%S+)"), line:match(" install=(%S+)"), line:match(" schema=(%S+)")
	if carried then
		assert(start == "carried" and (not install or install == db.install), "invalid carried session")
	else
		assert(line:match("^0 session ") and tonumber(line:match(" time=(%S+)")) and install == db.install, "invalid session")
	end
	if schema then assert(tonumber(schema) >= 1 and tonumber(schema) <= M.Schema.version, "unsupported schema") end
end
if copies[0] then
	assert(copies[0]:match("^%d+ session "), "invalid carried archive")
	for line in copies[0]:gmatch("[^\n]+") do
		if line:match("^%d+ session ") then header(line,true) end
	end
	out.chunks[0] = copies[0]
end
local chain = {roots={},bytes=0}
for n=1,db.seq do
	local text = assert(copies[n] or db.chunks[n], "missing chunk "..n)
	header(text:match("^[^\n]+"))
	assert(text:match("\n%d+ count[^\n]*$") and not text:find("\n%d+ session ") and not text:find("\n%d+ count[^\n]*\n"), "invalid closed chunk "..n)
	M.Commit(chain,n,#text,M.Digest(text))
	assert(n < base or chain.root == m.roots[n], "journal digest mismatch at chunk "..n)
	if n <= cut then
		out.chunks[n] = text
		prefix.roots[n],prefix.root,prefix.bytes,prefix.cut = chain.root,chain.root,chain.bytes,n
	end
end
assert(chain.bytes == m.bytes and (db.seq == 0 or chain.root == m.root), "invalid journal manifest")
return out
