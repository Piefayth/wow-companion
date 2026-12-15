"""End-to-end full-stack tests: real Rust `wow-companion.exe` <-> real Lua addons in `WoWSim`.

Verifies with ZERO mocks across the Rust <-> Lua seam:
  1. Real JSON-RPC `initialize` + `panel_draft` (Panel v2 sections) -> real `wow-companion.exe mcp`
     -> real `PanelStore` JSON -> real `sim-stream` (`Queue` + `wire.rs` + `ttf.rs`)
     -> real `.ttf` font files measured via FreeType -> real Lua `Stream.lua` + `StreamDecode.lua`
     + `Inflate.lua` + `Panel.lua` + `PanelBuild.lua` -> real `wowsim-core` PNG.
  2. Real keyed Panel v2 `patch` ops (upsert/remove) flowing end-to-end Rust -> TTF -> Lua.
  3. Real `panel_draft` `clear: true` flowing end-to-end Rust -> TTF -> Lua.
  4. Real `stream::View` activity + streaming Markdown `preview` flowing end-to-end Rust -> TTF -> Lua.
  5. Full `/reload` persistence (`sim.reload()`) of Rust-delivered panel in `WowCompanionPanelsDB.panels`.
"""
from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

from PIL import Image

TOOLS = Path(__file__).resolve().parent
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from wowsim.rust_bridge import RustFullStackSim


class TestRustFullStackSim(unittest.TestCase):
    def test_mcp_panel_v2_to_ttf_to_lua_and_render(self) -> None:
        with RustFullStackSim(enable_ui=True) as fs:
            # 1. Send a real Panel v2 payload through real `wow-companion.exe mcp`
            resp = fs.mcp_call("panel_draft", {
                "conversation": "main",
                "title": "Full-Stack Live Panel",
                "lead": "Real Rust MCP -> TTF -> Lua -> PNG",
                "replace": True,
                "sections": [
                    {
                        "id": "sec_status",
                        "kind": "summary",
                        "label": "Build Status",
                        "items": [
                            {"id": "kpi_uptime", "label": "Uptime", "value": "100%", "sub": "23 terrains", "role": "lead", "tone": "good"},
                            {"id": "kpi_trans", "label": "Transports", "value": "13/13", "sub": "all wired"},
                        ],
                    },
                    {
                        "id": "sec_facts",
                        "kind": "facts",
                        "label": "Metrics",
                        "rows": [
                            {"id": "r_trans", "label": "Transports", "value": "13/13", "kind": "text"},
                            {"id": "r_up", "label": "Uptime", "n": 100, "kind": "percent"},
                        ],
                    },
                    {
                        "id": "sec_plan",
                        "kind": "plan",
                        "label": "Pipeline",
                        "steps": [
                            {"id": "s1", "label": "Rust MCP validation", "state": "done"},
                            {"id": "s2", "label": "FSB2 TTF encoding", "state": "done"},
                            {"id": "s3", "label": "Lua PanelBuild render", "state": "running"},
                        ],
                    },
                ],
            })
            self.assertNotIn("error", resp, f"MCP panel_draft error: {resp}")
            result = resp["result"]
            self.assertFalse(result.get("isError", False), f"MCP returned isError: {result}")

            # Verify real PanelStore file was written in isolated LOCALAPPDATA
            panel_file = fs.localappdata / "wow-companion" / "panels" / "main.json"
            self.assertTrue(panel_file.is_file(), f"Missing PanelStore file: {panel_file}")

            # 2. Pump real Rust `sim-stream` -> writes real Bank/00001.ttf -> WoWSim FreeType -> Lua
            emitted = fs.poll_panels()
            self.assertGreater(len(emitted), 0, "Expected at least one real FSB2 TTF emission")
            first_ttf = Path(emitted[0]["frames"][0]["file"])
            self.assertTrue(first_ttf.is_file(), f"Expected real TTF on disk: {first_ttf}")
            self.assertGreater(first_ttf.stat().st_size, 1000)

            # Confirm Lua decoded the real Rust TTF and populated WowCompanionPanelsDB.panels[""]
            active_spec = """(function()
                local st = WowCompanionPanelsDB and WowCompanionPanelsDB.panels and WowCompanionPanelsDB.panels[""]
                if not st or not st.open or not st.active then return nil end
                local entry = st.history and st.history[st.active]
                return entry and entry.spec or nil
            end)()"""
            title = fs.sim.lua.eval(f"({active_spec}) and ({active_spec}).title")
            self.assertEqual(title, "Full-Stack Live Panel")
            sec_count = fs.sim.lua.eval(f"({active_spec}) and #({active_spec}).sections")
            self.assertEqual(sec_count, 3)

            # Open the Companion window + render an actual pixel PNG of the live Rust-streamed panel
            fs.sim.open_companion("Chat")
            fs.sim.tick(0.05, frames=3)
            with tempfile.TemporaryDirectory(prefix="wc-fs-png-") as out_dir:
                png_path = Path(out_dir) / "live_panel.png"
                fs.sim.screenshot(png_path)
                self.assertTrue(png_path.is_file())
                with Image.open(png_path) as img:
                    self.assertEqual(img.size, (1280, 800))
                    # Ensure rendered frame is non-blank
                    extrema = img.convert("RGB").getextrema()
                    self.assertTrue(any(hi > lo for lo, hi in extrema), "Rendered panel PNG is blank")

            # 3. Real keyed Panel v2 `patch` op through real Rust MCP -> real TTF -> Lua
            patch_resp = fs.mcp_call("panel_draft", {
                "conversation": "main",
                "patch": [
                    {
                        "op": "upsert_section",
                        "section": {
                            "id": "sec_status",
                            "kind": "summary",
                            "label": "Build Status (Patched)",
                            "items": [
                                {"id": "kpi_uptime", "label": "Uptime", "value": "100%", "sub": "patched live", "role": "lead", "tone": "gold"},
                            ],
                        },
                    },
                    {"op": "remove_section", "id": "sec_plan"},
                ],
            })
            self.assertNotIn("error", patch_resp, f"MCP patch error: {patch_resp}")
            self.assertFalse(patch_resp["result"].get("isError", False), f"Patch isError: {patch_resp}")
            emitted_patch = fs.poll_panels()
            self.assertGreater(len(emitted_patch), 0)
            patched_label = fs.sim.lua.eval(f"({active_spec}) and ({active_spec}).sections[1].label")
            self.assertEqual(patched_label, "Build Status (Patched)")
            self.assertEqual(fs.sim.lua.eval(f"({active_spec}) and #({active_spec}).sections"), 2)

            # 4. Full `/reload` persistence of the Rust-delivered panel
            warm = fs.sim.reload()
            self.assertEqual(warm.lua_errors, [], f"Reload errors: {warm.lua_errors}")
            reloaded_label = fs.sim.lua.eval(f"({active_spec}) and ({active_spec}).sections[1].label")
            self.assertEqual(reloaded_label, "Build Status (Patched)")

            # 5. Real `clear: true` flowing Rust MCP -> TTF -> Lua
            fs.bridge.connect()
            fs.bridge.ensure_stream_armed()
            clear_resp = fs.mcp_call("panel_draft", {"conversation": "main", "clear": True})
            self.assertFalse(clear_resp["result"].get("isError", False))
            emitted_clear = fs.poll_panels()
            self.assertGreater(len(emitted_clear), 0)
            is_open = fs.sim.lua.eval('WowCompanionPanelsDB.panels[""] and WowCompanionPanelsDB.panels[""].open')
            self.assertFalse(bool(is_open))

    def test_rust_stream_view_activity_and_markdown_preview(self) -> None:
        with RustFullStackSim(enable_ui=False) as fs:
            # Capture STREAM_VIEW events arriving in real Lua from real Rust TTFs
            fs.sim.lua.execute("""
                _FS_VIEWS = {}
                WC.Module("FSProbe"):On("STREAM_VIEW", function(v)
                    if v then _FS_VIEWS[#_FS_VIEWS + 1] = v end
                end)
            """)
            emitted = fs.send_view(
                slot="main",
                lead=555,
                attempt=1,
                round_=0,
                revision=1,
                phase=1,
                detail="Checking bags",
                caption="Inspecting",
                preview="Hello **from real Rust** over FreeType TTF!",
            )
            self.assertGreater(len(emitted), 0)
            count = fs.sim.lua.eval("#_FS_VIEWS")
            self.assertGreater(count, 0, "Expected STREAM_VIEW events decoded by StreamDecode.lua")
            preview = fs.sim.lua.eval("""
                (function()
                    local out = {}
                    for i = 1, #_FS_VIEWS do
                        local v = _FS_VIEWS[i]
                        if v.kind == 1 and v.text then out[#out + 1] = v.text end
                        if v.detail then out[#out + 1] = v.detail end
                    end
                    return table.concat(out, "\\n")
                end)()
            """)
            self.assertIn("Hello **from real Rust**", preview)
            self.assertIn("Checking bags", preview)
            self.assertEqual(list(fs.sim.lua.globals().SIM_LUA_ERRORS.values()), [])


if __name__ == "__main__":
    unittest.main()
