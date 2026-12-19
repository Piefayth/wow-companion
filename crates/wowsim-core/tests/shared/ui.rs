concat!(
    "local function security(...)\n",
    include_str!("../../src/security.lua"),
    "\nend\nlocal function ui(...)\n",
    include_str!("../../../../tools/luagame_ui.lua"),
    "\nend\nui(security)"
)
