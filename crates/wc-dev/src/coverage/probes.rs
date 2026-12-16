//! Tap declarations and dispatch in the coverage copy alone. Anchors are unique and
//! replacements preserve source lines. The compiler verifies identical prototype line sets.
use anyhow::{Result, ensure};

pub(super) fn instrument(file: &str, code: &str) -> Result<String> {
    let edits: &[(&str, &str)] = match file {
        "WowCompanion_Window/WindowKeys.lua" => &[
            ("local BIND_SNIPPET = \"\"", "__wc.keys(KEYS) local BIND_SNIPPET = \"\""),
            (
                "b:SetScript(\"OnClick\", fn)",
                "b:SetScript(\"OnClick\", __wc.button(name, fn, built, focusedRoot, page))",
            ),
            (
                "b, \"OnClick\", fn)",
                "b, \"OnClick\", __wc.button(name, fn, built, focusedRoot, page))",
            ),
            (
                "K.pendingPress = nil\n\t\tlocal w = built()",
                "K.pendingPress = nil __wc.key('WCWinCross', down, built, focusedRoot, page)\n\t\tlocal w = built()",
            ),
            (
                "K.focusedRoot = root",
                "K.focusedRoot = root if root then __wc.focus(page(w)) end",
            ),
        ],
        "WowCompanion_Window/Window.lua" => &[(
            "WC.WindowKeys.AimPage(frame)\n\tend",
            "WC.WindowKeys.AimPage(frame) __wc.tab(pages[id], id)\n\tend",
        )],
        "WowCompanion_ToolPage/ToolPage.lua" => &[
            (
                "list:View(scroll:GetVerticalScroll(), scroll:GetHeight())",
                "list:View(scroll:GetVerticalScroll(), scroll:GetHeight()) __wc.draw(p)",
            ),
            ("return tool\nend", "__wc.bind(p, name, tool) return tool\nend"),
        ],
        "WowCompanion_Compendium/BookTab.lua" => &[
            ("p.pad.circle = (UI.model", "p.pad.circle = __wc.back(p, (UI.model"),
            (
                "or (FX.asked() and Editor.clear) or nil end",
                "or (FX.asked() and Editor.clear) or nil) end",
            ),
            (
                "if hadPad then setCircle() end",
                "if hadPad then setCircle() end __wc.bind(p, 'Compendium', UI, nav)",
            ),
            (
                "updateWait(ent, true)\n\theader(ent)",
                "updateWait(ent, true) __wc.draw(UI.page)\n\theader(ent)",
            ),
            (
                "if not WC.Mouse() then return GD.label() end",
                "if not WC.Mouse() then return __wc.guide(p, GD.label()) end",
            ),
        ],
        "WowCompanion_Panels/Panel.lua" => &[
            (
                "local st = slotState(slot)\n\tlocal saved = copyData(spec)",
                "local st = slotState(slot) if slot == currentSlot() then __wc.incoming(P) end\n\tlocal saved = copyData(spec)",
            ),
            (
                "return \"panel closed\"\n\tend\n\tlocal saved",
                "return \"panel closed\"\n\tend\n\tif slot == currentSlot() then __wc.incoming(P) end local saved",
            ),
            ("return K.panel, pad", "__wc.panel(K.panel, pad, P) return K.panel, pad"),
            (
                "local keep = keepLive and prior",
                "__wc.panel(K.panel, pad, P) local keep = keepLive and prior",
            ),
        ],
        "WowCompanion/StyleList.lua" => &[(
            "if action then action(item, b) end",
            "if action then __wc.click(b, button, double) action(item, b) end",
        )],
        "WowCompanion_Compendium/BookList.lua" => &[
            (
                "if valid and host then host.onVerbMenu",
                "if valid and host then __wc.click(self, button) host.onVerbMenu",
            ),
            (
                "if WC.Mouse() and self.entry.kind == \"thing\" then return Rows.choose",
                "__wc.click(self, button) if WC.Mouse() and self.entry.kind == \"thing\" then return Rows.choose",
            ),
            (
                "and it.dest and host then host.onOpen(it)",
                "and it.dest and host then __wc.click(self, button, true) host.onOpen(it)",
            ),
        ],
        "WowCompanion/PageChrome.lua" => &[
            (
                "marker.page, marker.owner, marker.action = page, owner, action",
                "marker.page, marker.owner, marker.action = page, owner, action __wc.verb(tool, action)",
            ),
            (
                "self.down = valid() and marker.action",
                "__wc.press(tool, marker, button) self.down = valid() and marker.action",
            ),
            ("self.pressed = true", "__wc.press(owner, self, button) self.pressed = true"),
            (
                "if not self.pressed and self.action then self.down = self.action end",
                "if not self.pressed and self.action then __wc.press(owner, self, button) self.down = self.action end",
            ),
        ],
        _ => &[],
    };
    let mut text = code.to_owned();
    for &(at, replace) in edits {
        ensure!(text.matches(at).count() == 1, "stale coverage probe in {file}: {at}");
        text = text.replace(at, replace);
    }
    Ok(text)
}

#[test]
fn probes_match_current_addon_sources() -> Result<()> {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../addon");
    for file in [
        "WowCompanion_Window/WindowKeys.lua",
        "WowCompanion_Window/Window.lua",
        "WowCompanion_ToolPage/ToolPage.lua",
        "WowCompanion_Compendium/BookTab.lua",
        "WowCompanion_Panels/Panel.lua",
        "WowCompanion/StyleList.lua",
        "WowCompanion_Compendium/BookList.lua",
        "WowCompanion/PageChrome.lua",
    ] {
        let code = crate::source::read(root.join(file))?;
        let out = instrument(file, code.trim_start_matches('\u{feff}'))?;
        assert_ne!(out, code.trim_start_matches('\u{feff}'), "{file}");
    }
    Ok(())
}
