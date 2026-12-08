"""Verify bake_startup.contract() stays in sync with Seed.lua and startup_graph.lua edge cases."""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import guard  # noqa: E402, F401
import bake_startup  # noqa: E402
from lupa import lua51  # noqa: E402


def main():
    # 1. Seed.lua embeds the exact current bake_startup.contract() digest.
    stamp = bake_startup.contract()
    seed_src = (ROOT / "addon/Harvest_Checklist/Seed.lua").read_text(encoding="utf-8-sig")
    assert stamp in seed_src, f"Seed.lua digest is stale; bake_startup.contract() is {stamp}"

    # 2. startup_graph.lua does not emit a redundant trailing empty {} when a node hits n == 512.
    L = lua51.LuaRuntime(unpack_returned_tuples=True)
    emitted = []
    def on_node(idx, fields):
        emitted.append((idx, dict(fields.items())))
    def on_link(*args):
        pass
    graph = L.execute((ROOT / "tools/startup_graph.lua").read_text(encoding="utf-8"))
    exact_512 = L.table_from({f"k{i}": i for i in range(512)})
    empty_tbl = L.table_from({})
    root = L.table_from({"a": exact_512, "b": empty_tbl, "c": empty_tbl})
    graph(root, on_node, on_link)
    by_id = {}
    for idx, fields in emitted:
        by_id.setdefault(idx, []).append(fields)
    # exact_512 should emit exactly 1 chunk of 512 entries (no trailing empty {});
    # empty_tbl should emit 1 empty {}.
    chunks_512 = [chunks for chunks in by_id.values() if any(len(c) == 512 for c in chunks)]
    assert len(chunks_512) == 1 and len(chunks_512[0]) == 1, chunks_512
    chunks_empty = [chunks for chunks in by_id.values() if chunks == [{}]]
    assert len(chunks_empty) == 2, chunks_empty
    print("startup contract: Seed.lua digest in sync and startup_graph 512-field boundary passed")


if __name__ == "__main__":
    main()
