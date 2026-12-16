"""Round-trip catalogue seeds through the installed reducers and the Market reader."""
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
    api = (
        'WowCompanionMarketAPI = { houses = { Horde = { at = 1700000000, scan = { at = 1700000000, items = {\n'
        '  [2318] = "5,600,0",\n'
        '  [4234] = "12,4200,0",\n'
        '} } } } }\n'
    )
    history = {"Horde": {"times": [100, 200], "items": {2318: "100,234,,0,0,0;200,222,234:2,3,4,100"}}}
    with tempfile.TemporaryDirectory() as tmp:
        assert auction_catalogue.catalogue(api, history, tmp) == ""
        # A documentation edit in the installed addon cannot change the stock format.
        for name in ("WowCompanion_Market/Stats.lua", "WowCompanion_Market/Market.lua",
                     "WowCompanion_Counter/AuctionBuy.lua"):
            path = Path(tmp) / name
            path.parent.mkdir(exist_ok=True)
            path.write_bytes((addon / name).read_bytes() + b"\n-- documentation only\n")
        out = auction_catalogue.catalogue(api, history, tmp)

    # Verify the emitted Lua executes cleanly and decodes back to both items.
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    L.execute(api + out)
    cat = L.globals().WowCompanionMarketAPI.houses.Horde.catalogue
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
        local a = WowCompanionMarketAPI.houses.Horde
        assert(M.CatalogueSeed("Horde", a.scan) == a.catalogue)
        assert(not M.CatalogueSeed("Horde", {at=a.scan.at, items=a.scan.items}))
        local rows=M.CatalogueBlock("Horde", a.catalogue.blocks[1])
        assert(rows[1].normal==701 and M.Evidence("Horde",2318).normal==701)
    """)

    # A large catalogue spans blocks without losing any items.
    many = [f'[{10000 + i}] = "{i + 1},{(i + 1) * (100 + i)},0"' for i in range(4500)]
    big_api = 'WowCompanionMarketAPI = { houses = { Horde = { at = 1700000000, scan = { at = 1700000000, items = {' + ",".join(many) + '} } } } }\n'
    big_out = auction_catalogue.catalogue(big_api, None, addon)
    L2 = lua51.LuaRuntime(unpack_returned_tuples=True)
    L2.execute(big_api + big_out)
    big_blocks = list(L2.globals().WowCompanionMarketAPI.houses.Horde.catalogue.blocks.values())
    assert len(big_blocks) >= 2, f"expected multi-block flush, got {len(big_blocks)}"
    total_lines = sum(len(zlib.decompress(base64.b64decode(b)).decode("ascii").splitlines()) for b in big_blocks)
    assert total_lines == 4500, total_lines
    print("auction_catalogue: missing addon, comment-only edits, six orders, snapshot isolation, round-trip, and multi-block flush passed")


if __name__ == "__main__":
    main()
