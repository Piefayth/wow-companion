"""Precompute the read-only catalogue alongside each API snapshot, with the game's reducers.

Each block belongs to just that scan. The client checks the merged times and each item's
own history before using historical measures, and verifies order against the current names.
"""
import base64
import hashlib
import os
from pathlib import Path
import re
import sys
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402, F401  (puts game.PACKAGES in reach before lupa)
from lupa import lua51  # noqa: E402


def contract(addon):
    folder = Path(addon)
    h = hashlib.sha256()
    market, n = re.subn(r'(CATALOGUE_FORMAT = ")[0-9a-f]{64}(")', r'\1VERSION\2',
                        (folder / "WowCompanion_Market/Market.lua").read_text(encoding="utf-8-sig"))
    assert n == 1, "CATALOGUE_FORMAT digest missing in Market.lua"
    h.update(market.encode() + b"\0")
    for rel in ("WowCompanion_Market/Stats.lua", "WowCompanion_Bags/AuctionBuy.lua"):
        h.update((folder / rel).read_text(encoding="utf-8-sig").encode() + b"\0")
    h.update(Path(__file__).read_text(encoding="utf-8-sig").encode() + b"\0")
    return h.hexdigest()


def catalogue(api, saved, addon):
    folder = Path(addon)
    required = ("WowCompanion_Market/Stats.lua", "WowCompanion_Market/Market.lua", "WowCompanion_Bags/AuctionBuy.lua")
    if not all((folder / name).is_file() for name in required):
        return ""
    stamp = contract(folder)
    assert stamp in (folder / "WowCompanion_Market/Market.lua").read_text(encoding="utf-8-sig"), \
        "catalogue contract changed; update CATALOGUE_FORMAT in Market.lua"
    def load(name):
        L.execute((folder / name).read_text(encoding="utf-8-sig"))
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    L.execute("""local function noop() end;WC={House={},Saved=noop,KeptEvents=noop}
        function CreateFrame() return {RegisterEvent=noop,SetScript=noop} end
        WowCompanionMarketDB={}""")
    if saved:
        try:
            L.execute(saved)
        except Exception:
            L.execute("WowCompanionMarketDB={}")
    L.execute(api)
    for name in required:
        load(name)
    if (folder/"WowCompanion_Items/Data.lua").is_file():
        load("WowCompanion_Items/Items.lua")
        load("WowCompanion_Items/Data.lua")
    def pack(t):
        return '"'+base64.b64encode(zlib.compress(t.encode("ascii"), 4)).decode("ascii")+'"'
    g=L.globals()
    g.COMPRESS=pack
    g.STAMP=stamp
    return L.execute("""local out={}; local B,M=WC.AuctionBuy,WC.Market
        for h,a in pairs(WowCompanionMarketAPI.houses) do
            local hist=WowCompanionMarketDB.history and WowCompanionMarketDB.history[h]
            local own=hist and hist.items or {}
            local c,ids={},{};for id in pairs(a.scan.items) do ids[#ids+1]=id end;table.sort(ids)
            out[#out+1]="do local a=WowCompanionMarketAPI.houses."..h.." a.catalogue={format=\\""..STAMP.."\\",times={"..table.concat(M.Times(h),",").."},blocks={"
            local lines,n={},0
            local function flush() if #lines>0 then out[#out+1]=COMPRESS(table.concat(lines,"\\n"))..",";lines={};n=0 end end
            local function num(v) return v and ("%.17g"):format(v) or "" end
            for _,id in ipairs(ids) do
                local up,low=B.Stock(a.scan.items[id]);local e=M.Evidence(h,id);local name,level
                if WowCompanionItems then local z,_,l=WowCompanionItems.Get(id);name,level=z,l end
                local it={id=id,up=up,low=low,normal=e and e.normal,perDay=e and e.perDay,name=name,level=level}
                if up>0 then c[#c+1]=it end
                local line=table.concat({id,up,num(low),num(it.normal),num(it.perDay),num(e and e.days),num(e and e.sold),num(e and e.gone),own[id] or ""},"\\t")
                if n+#line+1>48000 then flush() end
                lines[#lines+1]=line;n=n+#line+1
            end
            flush();out[#out+1]="},orders={"
            for _,o in ipairs(B.Orders) do
                local v={};for _,r in ipairs(c) do if not o[3] or o[3](r) then v[#v+1]=r end end
                table.sort(v,o[2]);for i,r in ipairs(v) do v[i]=r.id end
                out[#out+1]=o[1].."={"..table.concat(v,",").."},"
            end
            out[#out+1]="}} end"
        end
        return table.concat(out,"\\n").."\\n" """)
