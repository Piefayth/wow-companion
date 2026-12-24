//! Session runs the on-disk build's `game-exit` once per played session,
//! after the selected client and the companion have both stopped.

use std::{io, path::Path, process::{Child, Command, Stdio}};
use wow_companion_settings::{SOURCE_EXE, platform};

pub(crate) const GAME_EXIT: &str = "game-exit";

pub(super) struct Session<'a> {
    source: &'a Path,
    played: bool,
}

impl<'a> Session<'a> {
    /// A game may have closed while no watcher looked (one handing over to the
    /// next), so the first look without a game counts as the end of a session.
    pub(super) fn new(source: &'a Path) -> Self {
        Self { source, played: true }
    }

    /// Start the build on disk, from a copy, as `configure` says.
    pub(super) fn start(&self, configure: impl FnOnce(&mut Command) -> &mut Command) -> io::Result<Child> {
        crate::restart::start_copy(self.source, &format!("companion-{}", std::process::id()), |copy| {
            let mut command = Command::new(copy);
            platform::hide_window(&mut command).env(SOURCE_EXE, self.source);
            configure(&mut command).spawn()
        })
    }

    pub(super) fn playing(&mut self) {
        self.played = true;
    }

    pub(super) fn stopped(&mut self) -> io::Result<()> {
        if std::mem::take(&mut self.played) {
            let output = self.start(|command| command.arg(GAME_EXIT).stdout(Stdio::piped()).stderr(Stdio::piped()))?.wait_with_output()?;
            if !output.status.success() {
                return Err(io::Error::other(format!("{}: {}", output.status, String::from_utf8_lossy(&output.stderr).trim())));
            }
        }
        Ok(())
    }
}
