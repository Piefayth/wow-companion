-- Session only. Keep a hundred distinct spell/source pairs (one full Home
-- search result), moving a repeat to the front without consuming another slot.
local C = HarvestChecklist
local H = WC.Kept("HarvestChecklist/SpellRecent")
C.SpellRecent = H
H.limit = 100
H.byKey, H.size, H.plates = H.byKey or {}, H.size or 0, H.plates or {}

-- A circular list with a sentinel. Its previous node is always the oldest.
local ring = H.ring or {}
H.ring = ring
ring.next, ring.prev = ring.next or ring, ring.prev or ring
local function unlink(node)
	node.prev.next, node.next.prev = node.next, node.prev
end
-- Session relationships outlive the bounded chronological view.
H.evidence, H.byNpc = H.evidence or {}, H.byNpc or {}
C.Spells.SetRecent(H.evidence)
local function see(spell, npc, name, kind)
	local obs = H.evidence[spell] or { id=spell, kinds=0, casters={} }
	H.evidence[spell] = obs
	local flag = kind == "cast" and C.Spells.Kinds.spell or C.Spells.Kinds.aura
	if bit.band(obs.kinds, flag) == 0 or npc and not obs.casters[npc] then
		obs.kinds = bit.bor(obs.kinds, flag)
		if npc then
			H.byNpc[npc] = H.byNpc[npc] or {}
			H.byNpc[npc][spell], obs.casters[npc], obs.seen = true, true, true
		end
		H.revision = (H.revision or 0) + 1
	end
	local source = npc and "npc:" .. npc or name and "name:" .. name or "unknown"
	local key = spell .. "/" .. source
	local node = H.byKey[key]
	if node then
		if node == ring.next and node.value.kind == kind and node.value.name == name then
			node.value.time = GetTime()
			return
		end
		unlink(node)
	elseif H.size == H.limit then
		node = ring.prev
		unlink(node)
		H.byKey[node.key] = nil
	else
		node = {}
		H.size = H.size + 1
	end
	node.key, H.byKey[key] = key, node
	node.value = { spell = spell, npc = npc, name = name, sourceKey = source, kind = kind, time = GetTime() }
	node.prev, node.next = ring, ring.next
	ring.next.prev, ring.next = node, node
	if H.observer then H.observer(spell, npc) end
end

local function recent(field, id)
	local out, node = {}, ring.next
	while node ~= ring do
		local v = node.value
		if not field or v[field] == id then
			out[#out + 1] = { spell = v.spell, npc = v.npc, name = v.name, sourceKey = v.sourceKey, kind = v.kind, time = v.time }
		end
		node = node.next
	end
	return out
end
function H.Recent() return recent() end
function H.RecentOfCreature(npc) return recent("npc", npc) end
function H.RecentCastersOf(spell) return recent("spell", spell) end
function H.Count() return H.size end
function H.Revision() return H.revision end
function H.Evidence() return H.evidence end
function H.EvidenceOf(spell) return H.evidence[spell] end
function H.OfNpc(npc) return H.byNpc[npc] end
function H.OnDirty(fn) H.observer = fn end

WC.KeptEvents("HarvestChecklist/SpellRecent", {
	"UNIT_SPELLCAST_START", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_AURA",
	"PLAYER_REGEN_ENABLED", "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED",
	"NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "PLAYER_ENTERING_WORLD",
}, function(_, ...) C.Game.SpellEvent(see, H.plates, ...) end)
