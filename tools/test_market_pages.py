"""Cross-language market page fidelity and Lua source/constant counts."""
from pathlib import Path
import struct
import sys

sys.path.insert(0, str(Path(__file__).parent))
import auction_catalogue as cat
import luagame
from test_market_scan import STANDIN, codec

ADDON = Path(__file__).resolve().parents[1] / "addon"


def constants(lua, source):
    # Lua 5.1 binary chunk. Count the constants of this literal's only prototype.
    blob = bytes(lua.eval("function(src) return {string.byte(string.dump(assert(loadstring(src,'@fixture'))),1,128)} end")(source).values())
    assert blob[:5] == b"\x1bLuaQ"
    _, integer, size, instruction = blob[6:10]
    assert integer == instruction == 4 and blob[6] == 1
    offset = 12 + size + int.from_bytes(blob[12:12+size], "little") + 12
    count = struct.unpack_from("<I", blob, offset)[0]
    # Read this word directly from the binary string in Lua, without UTF conversion.
    return lua.eval("""function(src,at)
        local a,b,c,d=string.byte(string.dump(assert(loadstring(src,'@fixture'))),at,at+3)
        return a+256*(b+256*(c+256*d))
    end""")(source, offset + 5 + 4 * count)


def main():
    lua = luagame.runtime()
    lua.execute(STANDIN)
    codec(lua)
    lua.execute((ADDON / "WowCompanion_Market/Market.lua").read_text())
    rows = [(i, f"1,{i*913},3,15:2;10,{i*513},4") for i in range(10001, 14001)]
    rows.append((20000, ";".join(["3,300,2"] * 7000)))
    raw = "items={" + ",".join(f'[{k}]="{v}"' for k, v in rows) + "}"
    packed = "items={" + cat.pages(rows) + "}"
    old, new = constants(lua, raw), constants(lua, packed)
    assert len(packed) < len(raw) and new < old
    lua.execute(raw)
    lua.execute("""
        original = items
        db = WowCompanionMarketDB
        db.quick,db.chart,db.prices={},{},{}
        db.scans={{house="Horde",taken=200,items=original}}
        db.history={Horde={times={100,200},items={[10001]="100,20,,0,0,0;200,30,20:2,2,3,100"}}}
        EVENT(nil,"PLAYER_LOGIN")
        while #TIMERS>0 do table.remove(TIMERS,1)() end
        assert(not (db.quick or db.chart or db.prices))
        assert(#WC.Market.Series("Horde",10001)==2)
        function verify()
            local scan = WC.Market.Latest("Horde")
            local count = 0
            for _,id in ipairs(WC.Market.ItemIDs(scan.items)) do
                assert(scan.items[id]==original[id])
                count=count+1
            end
            assert(count==4001 and #scan.items.pages>2)
        end
        verify()
    """)
    store = lua.globals().db.scans[1]["items"]
    assert "".join(cat.decode(v) for v in store.pages.values()) == "".join(f"{k}\t{v}\n" for k, v in rows)
    lua.execute(packed)
    lua.execute("""
        db.scans[1].items=items
        verify()
        db.scans[1].items=original
        C_EncodingUtil.CompressString=function() return "invalid" end
        EVENT(nil,"PLAYER_LOGIN")
        while #TIMERS>0 do table.remove(TIMERS,1)() end
        assert(db.scans[1].items==original)
    """)
    print(f"market pages round-trip, oversized row and failed conversion retained. {len(raw)} -> {len(packed)} bytes, {old} -> {new} constants")


if __name__ == "__main__":
    main()
