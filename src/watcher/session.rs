//! Session runs the on-disk build's `game-exit` once per played session,
//! after the selected client and the companion have both stopped.

use std::{io, path::Path, process::Command};
use wow_companion_settings::{SOURCE_EXE, WATCH_SOURCE, platform};

pub(crate) const GAME_EXIT: &str = "game-exit";

pub(super) struct Session<'a> {
    source: &'a Path,
    played: bool,
}

impl<'a> Session<'a> {
    pub(super) fn new(source: &'a Path) -> Self {
        Self { source, played: false }
    }

    pub(super) fn command(&self) -> io::Result<Command> {
        let copy = crate::restart::copy_aside(self.source, &format!("companion-{}", std::process::id()))?;
        let mut command = Command::new(copy);
        platform::hide_window(&mut command)
            .env(SOURCE_EXE, self.source)
            .env_remove(WATCH_SOURCE)
            .env_remove("WOW_COMPANION_READY_FILE");
        Ok(command)
    }

    pub(super) fn playing(&mut self) {
        self.played = true;
    }

    pub(super) fn stopped(&mut self) -> io::Result<()> {
        if std::mem::take(&mut self.played) {
            let output = self.command()?.arg(GAME_EXIT).output()?;
            if !output.status.success() {
                return Err(io::Error::other(format!("{}: {}", output.status, String::from_utf8_lossy(&output.stderr).trim())));
            }
        }
        Ok(())
    }
}
