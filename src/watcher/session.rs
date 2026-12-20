//! The executable may be replaced between observing the client and launching the command.
use std::{io, process::Command};
use wow_companion_settings::{WATCH_SOURCE, platform};

pub(crate) const GAME_EXIT: &str = "game-exit";

pub(super) struct Session {
    exit: Command,
    played: bool,
}

impl Session {
    pub(super) fn new(mut exit: Command) -> Self {
        platform::hide_window(exit.arg(GAME_EXIT).env_remove(WATCH_SOURCE));
        Self { exit, played: false }
    }

    pub(super) fn playing(&mut self) {
        self.played = true;
    }

    pub(super) fn stopped(&mut self) -> io::Result<()> {
        if std::mem::take(&mut self.played) {
            let output = self.exit.output()?;
            if !output.status.success() {
                return Err(io::Error::other(format!("{}: {}", output.status, String::from_utf8_lossy(&output.stderr).trim())));
            }
        }
        Ok(())
    }
}
