"""Exercise tools/auction_catalogue.py: round-trip with real AuctionBuy/Market reducers,
missing Bags addon resilience, snapshot isolation, and multi-block flushing.
"""
import base64
from pathlib import Path
import sys
import tempfile
import zlib

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import auction_catalogue  # noqa: E402
from lupa import lua51  # noqa: E402


def main():
    addon = ROOT / "addon"
    # 1. Missing Bags addon returns "" cleanly instead of crashing.
    with tempfile.TemporaryDirectory() as tmp:
        assert auction_catalogue.catalogue("WowCompanionMarketAPI={houses={}}", None, tmp) == ""

    # 2. Local history may influence proposed sort orders, never the stock payload.
    api = (
        'WowCompanionMarketAPI = { houses = { Horde = { at = 1700000000, scan = { at = 1700000000, items = {\n'
        '  [2318] = "5,600,0",\n'
        '  [4234] = "12,4200,0",\n'
        '} } } } }\n'
    )
    history = {"Horde": {"times": [100, 200], "items": {2318: "100,234,,0,0,0;200,222,234:2,3,4,100"}}}
    out = auction_catalogue.catalogue(api, history, addon)
    assert "a.catalogue=" in out and "orders={" in out

    # Verify the emitted Lua executes cleanly and decodes back to both items.
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    L.execute(api + out)
    cat = L.globals().WowCompanionMarketAPI.houses.Horde.catalogue
    assert cat.format == auction_catalogue.contract(addon)
    blocks = list(cat.blocks.values())
    assert len(blocks) == 1
    decoded = zlib.decompress(base64.b64decode(blocks[0])).decode("ascii")
    lines = decoded.splitlines()
    assert len(list(cat.orders)) == 6
    assert lines == ["2318\t5\t120", "4234\t12\t350"]

    # An edit with the same timestamps must be reflected in warmed evidence.
    L.globals().DECODE = auction_catalogue.decode
    L.execute("""local function noop() end
        WC={House={},Saved=noop,KeptEvents=noop,Kept=function() return {} end}
        Enum={CompressionMethod={Zlib=1}}
        C_EncodingUtil={DecodeBase64=function(v) return v end,DecompressString=DECODE}
        WowCompanionMarketDB={history={Horde={times={100,200},items={
            [2318]="100,701,,0,0,0;200,702,701:2,3,4,100"}}}}
    """)
    for module in ("Stats", "Market"):
        L.execute((addon / f"WowCompanion_Market/{module}.lua").read_text())
    L.execute("""
        local M=WC.Market
        local rows=M.CatalogueBlock("Horde", WowCompanionMarketAPI.houses.Horde.catalogue.blocks[1])
        assert(rows[1].normal==701 and M.Evidence("Horde",2318).normal==701)
    """)

    # 3. Multi-block flush (> 48000 bytes of lines) produces >1 compressed blocks with all items preserved.
    many = [f'[{10000 + i}] = "{i + 1},{(i + 1) * (100 + i)},0"' for i in range(4500)]
    big_api = 'WowCompanionMarketAPI = { houses = { Horde = { at = 1700000000, scan = { at = 1700000000, items = {' + ",".join(many) + '} } } } }\n'
    big_out = auction_catalogue.catalogue(big_api, None, addon)
    L2 = lua51.LuaRuntime(unpack_returned_tuples=True)
    L2.execute(big_api + big_out)
    big_blocks = list(L2.globals().WowCompanionMarketAPI.houses.Horde.catalogue.blocks.values())
    assert len(big_blocks) >= 2, f"expected multi-block flush, got {len(big_blocks)}"
    total_lines = sum(len(zlib.decompress(base64.b64decode(b)).decode("ascii").splitlines()) for b in big_blocks)
    assert total_lines == 4500, total_lines
    print("auction_catalogue: missing addon, six orders, snapshot isolation, round-trip, and multi-block flush passed")


if __name__ == "__main__":
    main()
