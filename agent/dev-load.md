# Live addon edits

This conversation may run `& $env:WOW_COMPANION_EXE dev-load <worktree>` in
PowerShell. Your edited Lua files go live in this session as our own addon code.
From your worktree, `python -I tools/guard.py tools/preview.py <tab>` takes a screenshot of
your change. Add `--hold <fresh-release-file>` to leave it visible after capture until that
file is created. The game puts the installed copies back on release or when the holder's lease expires.
Build preview-only widgets under `P.Root()`. A page that attaches new widgets to the shared
window can keep them in its Lua cache after cleanup. The tool parks those widgets and reports
`RESTORE UNVERIFIED`. A failed cleanup reports `RELOAD REQUIRED`. Follow the reported reason
before treating the installed UI as fresh.

The command skips .toc files, .xml, art, new addon folders, files outside the
.toc and files in `tools/dev_load_refused.txt`. The channel files (Link.lua,
Status.lua and Strip.lua) and Sandbox.lua are never loadable. A lasting change
needs an install and the player's reload. A new addon folder needs a game restart.

Never play for the player or query the auction house from code. Protected
actions are the player's press.
