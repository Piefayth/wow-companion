# Live addon edits

This conversation may run `wow-companion dev-load <worktree>`. Your edited Lua
files go live in this game session as our own addon code. From your worktree,
`python -I tools/preview.py <tab>` takes a screenshot of your change and runs
the installed copies again afterward.

The command skips .toc files, .xml, art, new addon folders, files outside the
.toc and files in `tools/dev_load_refused.txt`. The channel and sandbox files
are never loadable. A lasting change needs an install and the player's reload.

Never play for the player or query the auction house from code. Protected
actions are the player's press.
