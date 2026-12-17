# Sending a change back

For an agent (or a person) running WoW Companion from a release who has made
something better and wants it in the next release. Read it all before you start.

## What is worth sending

- A fix: something that broke, measured in the game (what you did, what happened, the
  date), and the change that fixed it.
- A feature or an improvement that helps every player, not only this one.
- What you learned about another addon: a note in `integrations/<AddOn folder>.md`
  (its API, its terms, what to avoid), or a correction to one.
- A correction to the agents' rules (`agent/*.md`) that holds for every player.

What stays here and is never sent:

- This player's own files: `player/` (profile, findings, notes, journals, their
  agents' modules in `player/modules/`; a git repository of its own), their settings and data in `%LOCALAPPDATA%\wow-companion`.
  Their characters, guild, realm and preferences belong there, never in a change.
- A lesson from this player's play is sent only once it is made general: state the
  fact and its evidence (`agent/` files hold findings, not anecdotes), without the
  character's name or the story.

## How

The release folder is a copy, not a git checkout. Every file in it sits at the same
path as in the repository (`addon/...`, `agent/...`, `tools/...`, `src/...`), apart
from `player/profile.template.md` (`packaging/profile.template.md` in the repository).

1. Clone the repository beside the release folder, at the version this release was
   built from (`wow-companion doctor` and the setup window show it). `main` is the
   latest development; each release is a tag on it, `v<version>`:

       git clone https://github.com/Piefayth/wow-companion
       cd wow-companion
       git checkout -b <short-name-for-the-change> v<version>

2. Find what changed: `git diff --no-index --stat <release folder>\addon addon` (and
   the same for `agent`, `tools`, `integrations`, `src`). Copy only the files of this
   change into the clone, at the same paths. One change per branch.
3. Check it (clean-checkout prerequisites on Windows: Rust ≥ 1.85 via `rust-toolchain.toml`,
   MSVC C++ Build Tools, `cmake`, LLVM with `clang-cl` and `llvm-lib` on `PATH` for WoWSim
   and `LIBCLANG_PATH=C:\Program Files\LLVM\bin` for
   `whisper-rs-sys`, Python ≥ 3.10 with `python -m pip install -r tools/requirements-dev.txt`,
   and Vulkan SDK `1.3.296.0` only for `--features vulkan`; the first build also fetches
   prebuilt `sherpa-onnx` DLLs):
   - Build with `./crates/wc-dev/bootstrap.ps1`. Here `wc-dev` means
     `./crates/wc-dev/target/release/wc-dev.exe`. Use `wc-dev cargo test` for Rust and
     `wc-dev run -- program args` for other commands.
   - Run `wc-dev verify common --strict` for the common gate including
     all Lua and dependency checks. To check a single file,
     run `wc-dev luacheck <file>`.
     The checkers use Blizzard's UI source at the revision pinned by CI.
     ```powershell
     git init docs/wow-ui-source
     git -C docs/wow-ui-source fetch --depth 1 https://github.com/Gethe/wow-ui-source 733304ddcbc8d5253be566457fd2e95f59985d76
     git -C docs/wow-ui-source checkout --detach FETCH_HEAD
     ```
   - Run `wc-dev verify all --strict` for the CI gate, including CPU
     workspace tests and setup. Use `wc-dev verify --changed --plan`
     to inspect the checks for local changes. Remove `--plan` to run them.
   - Before publishing terrain, certify every crossing with
     `python -I tools/guard.py tools/test_passages.py --local-geometry` and check
     `python -I tools/guard.py tools/nav/terrain.py` against the installed client.
   - Every rule in `docs/game-code-rules.md` holds for game code; a change that breaks
     one is not taken, however well it works.
   - Remove what the change replaces, in the same change: the old path, its settings,
     its notes. No old version kept beside the new one.
4. Commit with a message that says what changed and why, and how it was tested in the
   game (what was pressed, what was seen, the date).
5. Send it: with a GitHub account, push the branch to a fork and open a pull request
   (`gh pr create`); without one, `git format-patch v<version>` and give the player the
   `.patch` files to pass on.

Tell the player what you are sending before you send it: it goes outside their PC.
