"""Project each independent data addon with the Book's actual Lua predicates."""
from pathlib import Path
import sys
from lupa import lua51

ADDON = Path(__file__).resolve().parents[2] / "addon"
sys.path.insert(0, str(ADDON.parent / "tools"))
from pack_publish import literal

# Token rows are sorted by bytes for Find's prefix lookup. The first column
# of the original record remains the sole copy of the display name.
BUILD = """
local C,pack,reference=HarvestChecklist,...
local B,X,cl=C.Book,C.BookIndex,C.Claims
local out={byMap={},byQuest={},services={},professions={},tokens={},members={},items={}}
local function post(index,key,addr)
    local row=index[key] or {}
    index[key],row[addr]=row,true
end
local function words(text,addr)
    for _,word in ipairs(C.Find.Words(text)) do post(out.tokens,word,addr) end
end
for _,kind in ipairs({"npc","object","quest"}) do
    local rows=pack[kind] or kind=="npc" and pack.mob or {}
    for id,row in pairs(rows) do
        local addr=kind:sub(1,1)..id
        if not pack.mob then words(row:match("^[^\\t]+"),addr) end
        if kind~="quest" then
            local function maps(t)
                for m in pairs(t or {}) do post(out.byMap,m,addr) end
            end
            if reference then
                local b=(kind=="npc" and cl.BaselineNpc or cl.BaselineObject)(id)
                maps(b.points)
                if kind=="npc" then
                    words(b.title,addr)
                    for key,label in pairs(X.serviceHints(B.blank(id),b)) do
                        post(out.services,key,addr)
                        words(label,addr)
                    end
                end
            else
                local raw=(kind=="npc" and cl.Npc or cl.Object)(id)
                -- A skinning-only report can add map evidence to a member
                -- established by a different addon or the personal journal.
                if raw.drops then maps(raw.drops.cells); maps(raw.drops.maps) end
                if cl.Present(raw) then
                    local e=B.blank(kind=="npc" and id or nil,kind=="object" and id or nil)
                    e.unseen,e.claims=true,raw
                    post(out.members,kind,addr)
                    maps(raw.points); maps(raw.near); maps(raw.died)
                    for q in pairs(raw.offers) do post(out.byQuest,q,addr) end
                    for q in pairs(raw.takes) do post(out.byQuest,q,addr) end
                    words(raw.title,addr)
                    for _,label in ipairs(X.serviceWords(e)) do words(label,addr) end
                    if B.Holds(e,"trainer") then
                        post(out.services,"trainer",addr)
                        for line in pairs(X.professionsOf(e)) do post(out.professions,line,addr) end
                    end
                    for _,p in ipairs(X.PICKS) do
                        if not p.sells and X.answers(e,p)~="no" then
                            post(out.services,p.key,addr)
                        end
                    end
                end
            end
        end
    end
end
for id in pairs(pack.item or {}) do
    if reference or cl.ItemSeen(id) then post(out.items,1,"i"..id) end
end
return out
"""


def project(name, pack):
    lua = lua51.LuaRuntime()
    lua.execute("""
        WC={Style={QUEST={}},Kept=function() return {} end,Perf={Wrap=function(_,fn) return fn end}}
        Enum={UIMapType={Cosmic=0,World=1,Continent=2}}
        Constants={CurrencyConsts={HONOR_CURRENCY_ID=1792}}
        HarvestChecklist={Places={},NpcTitle=function(_,c) return c and c.title end,Sources={EGLink=function() return CompendiumEGLink end,
            Baseline=function() return CompendiumBaseline end,DropTables=function() return CompendiumDropTables end,Professions=function() return {} end}}
    """)
    for module in ("Book", "Claims", "Find", "BookFormat", "BookIndex"):
        lua.execute((ADDON / "Harvest_Checklist" / (module + ".lua")).read_bytes())
    data = lua.table_from(pack, recursive=True)
    lua.globals()[name] = data
    result = {}
    for field, index in lua.execute(BUILD, data, name == "CompendiumBaseline").items():
        rows = {k: "".join(sorted(ids.keys())) for k, ids in index.items()}
        if field == "tokens":
            rows = [k + "\t" + rows[k] for k in sorted(rows)]
        result[field] = rows
    return result


def chunk(name, records):
    data = project(name, {k: dict(rows) for k, rows in records.items()})
    return f"{name}.index={literal(data)}\n"


def indexed(chunks, name, records):
    yield from chunks
    yield "Index", chunk(name, records)


def regenerate(folder, name):
    """Rebuild the index alone from the same local, already reduced records."""
    toc = folder / (folder.name + ".toc")
    lines = toc.read_text(encoding="utf8").splitlines()
    lua = lua51.LuaRuntime()
    for file in lines:
        if file.endswith(".lua") and not file.startswith("Data_Index"):
            lua.execute((folder / file).read_bytes())
    pack = lua.globals()[name]
    records = {k: pack[k].items() for k in ("npc", "object", "quest", "mob", "item", "vendor", "trainer", "loot") if pack[k]}
    return chunk(name, records).encode()
