"""Paged market data and snapshot-bound stock. The client reduces its actual history."""
import base64
import os
from pathlib import Path
import sys
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402, F401  (puts game.PACKAGES in reach before lupa)
from lupa import lua51  # noqa: E402


def encode(raw):
    return base64.b64encode(zlib.compress(raw.encode("ascii"), 4)).decode("ascii")


def decode(value, method=None):
    return zlib.decompress(base64.b64decode(value, validate=True)).decode("ascii")


def pages(rows):
    """One whole item per line, with a separately compressed directory per page."""
    data, directory, ids, lines, size = [], [], [], [], 0

    def flush():
        if lines:
            data.append(encode("".join(lines)))
            directory.append(encode(",".join(ids)))
            lines.clear()
            ids.clear()

    for item, text in rows:
        line = f"{item}\t{text}\n"
        if size + len(line) > 48000:
            flush()
            size = 0
        ids.append(str(item))
        lines.append(line)
        size += len(line)
    flush()
    return "pages={" + ",".join(f'"{p}"' for p in data) + "},directory={" + ",".join(f'"{p}"' for p in directory) + "}"


def catalogue(api, history, addon):
    folder = Path(addon)
    required = ("WowCompanion_Market/Stats.lua", "WowCompanion_Market/Market.lua", "WowCompanion_Counter/AuctionBuy.lua")
    if not all((folder / name).is_file() for name in required):
        return ""

    def load(name):
        L.execute((folder / name).read_text(encoding="utf-8-sig"))
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    L.execute("""local function noop() end;WC={House={},Saved=noop,KeptEvents=noop,Kept=function() return {} end}
        function CreateFrame() return {RegisterEvent=noop,SetScript=noop} end
        WowCompanionMarketDB={}""")
    # Only the validated data contributes to candidate orders. The game
    # rechecks them against its current view and never imports our evidence.
    L.globals().WowCompanionMarketDB.history = L.table_from(history or {}, recursive=True)
    L.globals().DECODE = decode
    L.execute("""Enum={CompressionMethod={Zlib=1}}
        C_EncodingUtil={DecodeBase64=function(s) return s end,DecompressString=DECODE}""")
    L.execute(api)
    for name in required:
        load(name)
    if not L.globals().WC.Market.CatalogueWriter:
        return ""
    if (folder / "WowCompanion_Items/Data.lua").is_file():
        load("WowCompanion_Items/Items.lua")
        load("WowCompanion_Items/Data.lua")
    L.globals().COMPRESS = lambda text: '"' + encode(text) + '"'
    return L.execute("""local out={}; local B,M=WC.AuctionBuy,WC.Market
        local format, write = M.CatalogueWriter()
        for h,a in pairs(WowCompanionMarketAPI.houses) do
            local scan = M.Latest(h)
            local c,ids={},M.ItemIDs(scan.items)
            out[#out+1]=("do local a=WowCompanionMarketAPI.houses.%s a.catalogue={format=%q,blocks={"):format(h,format)
            local lines,n={},0
            local function flush() if #lines>0 then out[#out+1]=COMPRESS(table.concat(lines,"\\n"))..",";lines={};n=0 end end
            for _,id in ipairs(ids) do
                local up,low=B.Stock(a.scan.items[id]);local e=M.Evidence(h,id);local name,level
                if WowCompanionItems then local z,_,l=WowCompanionItems.Get(id);name,level=z,l end
                local it={id=id,up=up,low=low,normal=e and e.normal,perDay=e and e.perDay,name=name,level=level}
                if up>0 then c[#c+1]=it end
                local line=write(it)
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
