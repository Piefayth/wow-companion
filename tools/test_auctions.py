"""Auction catalogue Lua/Market.lua integration check and Rust `wow-companion auctions` CLI smoke test.
Core auction derive/demand/clearing/prune rules are tested in Rust (`src/auctions.rs`).

    python -I tools/guard.py tools/test_auctions.py"""
import os
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import auction_catalogue  # noqa: E402
import game  # noqa: E402
import luagame  # noqa: E402


def check_catalogue_seed():
    """Market accepts its own stock format and warms the evidence cache from local history."""
    addon = Path(__file__).resolve().parents[1] / "addon"
    api = """WowCompanionMarketAPI = { houses = { Horde = {
        scan = { house = 'Horde', taken = 100000, items = { [4234] = '5,1000,3;2,1200,3' } },
        history = { times = { 10000, 100000 }, items = { [4234] = '10000,200,0,5,5,;100000,200,2,5,5,200:2' } }
    } } }"""
    out = auction_catalogue.catalogue(api, None, addon)

    L = luagame.runtime()
    L.execute("""
    local function noop() end
    WC = { House = { Cut = function() return 0.05 end, Pays = function(t) return math.floor(t * 0.95) end },
        Saved = noop, Press = function(_,f,...) return f(...) end, Pressing = function() return true end }
    function CreateFrame() return { RegisterEvent = noop, SetScript = noop } end
    WowCompanionMarketDB = {}
    Enum = { CompressionMethod = { Zlib = 1 } }
    """)
    L.globals().DECODE = auction_catalogue.decode
    L.execute("C_EncodingUtil = { DecodeBase64 = function(s) return s end, DecompressString = DECODE }")
    L.execute(api)
    L.execute(out)
    L.execute((addon / "WowCompanion_Market/Stats.lua").read_text(encoding="utf-8-sig"))
    L.execute((addon / "WowCompanion_Market/Market.lua").read_text(encoding="utf-8-sig"))
    L.execute("""
    local scan = WowCompanionMarketAPI.houses.Horde.scan
    local seed = assert(WC.Market.CatalogueSeed('Horde', scan), 'valid seed rejected')
    local rows = WC.Market.CatalogueBlock('Horde', seed.blocks[1])
    assert(#rows == 1 and rows[1].id == 4234 and rows[1].verified == true)
    local view = WC.Market.CatalogueView('Horde')
    local warmed = view.evidence[4234]
    assert(type(warmed) == 'table', 'evidence cache stayed cold')
    assert(WC.Market.Evidence('Horde', 4234) == warmed, 'Market.Evidence did not reuse warmed cache')
    view.evidence[4234] = nil
    local fresh = WC.Market.Evidence('Horde', 4234)
    for _, k in ipairs({'days', 'normal', 'sold', 'gone', 'perDay'}) do
        assert(warmed[k] == fresh[k], k .. ': ' .. tostring(warmed[k]) .. ' ~= ' .. tostring(fresh[k]))
    end
    seed.format = 'stale'
    assert(WC.Market.CatalogueSeed('Horde', scan) == nil, 'stale format accepted')
    """)


def check_cli():
    with tempfile.TemporaryDirectory(prefix="wc-auctions-cli-") as home:
        env = {**os.environ, "LOCALAPPDATA": home}
        env.pop("WOW_COMPANION_TOOL", None)
        p = subprocess.run([game.companion(), "auctions", "status"], env=env, capture_output=True, text=True, encoding="utf-8")
        assert p.returncode == 0 and "client: none" in p.stdout, (p.returncode, p.stdout, p.stderr)
        p = subprocess.run([game.companion(), "auctions", "last"], env=env, capture_output=True, text=True, encoding="utf-8")
        assert p.returncode == 0 and "no client set" in p.stdout, (p.returncode, p.stdout, p.stderr)


if __name__ == "__main__":
    check_catalogue_seed()
    check_cli()
    print("auctions: all checks pass")
