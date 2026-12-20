//! One main checkout, one pending landing. Journals remain the record of completed work.
use super::Writer;
use crate::{
    atomic_file::write_atomic,
    git::{self, Land},
    machine::{Event, Outcome},
    model::{CardId, Policy},
};
use anyhow::{Context, Result, bail};
use serde::{Deserialize, Serialize};
use std::{fs, io::ErrorKind, path::PathBuf};

#[derive(Serialize, Deserialize)]
pub(crate) struct Contribution {
    pub id: CardId,
    pub branch: String,
    pub head: String,
    pub commit: String,
}

#[derive(Serialize, Deserialize)]
struct Landing {
    job: String,
    repo: PathBuf,
    base: String,
    after_merge: bool,
    // Full contribution commits in merge order. The last is the exact target.
    members: Vec<Contribution>,
}

impl Landing {
    fn target(&self) -> Result<&str> {
        self.members.last().map(|m| m.commit.as_str()).context("empty landing")
    }

    fn finish(&self, writer: &Writer, result: Land) -> Result<()> {
        for member in &self.members {
            if writer.state(&member.id)?.active_job().is_none_or(|r| r.job != self.job) {
                continue;
            }
            let job = self.job.clone();
            let event = match result {
                Land::Landed => Event::Finished {
                    job,
                    outcome: Outcome::Merged {
                        commit: self.target()?.into(), contribution: member.commit.clone(), after_merge: self.after_merge,
                    },
                    tokens: 0,
                },
                Land::BaseMoved => Event::Released { job },
            };
            writer.record(&member.id, event)?;
        }
        if result == Land::Landed {
            for member in &self.members {
                let reference = format!("refs/heads/{}", member.branch);
                let _ = git::git_ok(&self.repo, &["update-ref", "-d", &reference, &member.head]);
            }
        }
        fs::remove_file(writer.landing_path())?;
        Ok(())
    }
}

impl Writer<'_> {
    fn landing_path(&self) -> PathBuf {
        self.root.join("landing.json")
    }

    /// Run before any writer can stop, delete, declare a job lost or retry a merge.
    pub(super) fn reconcile_landing(&self) -> Result<()> {
        let bytes = match fs::read(self.landing_path()) {
            Err(e) if e.kind() == ErrorKind::NotFound => return Ok(()),
            result => result?,
        };
        let pending: Landing = serde_json::from_slice(&bytes)?;
        let result = git::landing_status(&pending.repo, &pending.base, pending.target()?)?;
        pending.finish(self, result)?;
        self.release(crate::schedule::MERGE_SLOT, &pending.job)
    }

    pub(crate) fn land(&self, policy: &Policy, job: &str, from: &str, members: Vec<Contribution>) -> Result<Land> {
        let pending = Landing {
            job: job.into(), repo: PathBuf::from(&policy.repo), base: policy.base_branch.clone(),
            after_merge: !policy.after_merge.is_empty(), members,
        };
        let target = pending.target()?;
        for member in &pending.members {
            if !git::rev(&pending.repo, &format!("refs/heads/{}", member.branch)).is_ok_and(|head| head == member.head) {
                bail!("{} moved or disappeared. Submit a new revision.", member.branch);
            }
        }
        write_atomic(&self.landing_path(), &serde_json::to_vec(&pending)?)?;
        let result = match git::land(&pending.repo, &pending.base, from, target) {
            Ok(result) => result,
            Err(error) => match git::landing_status(&pending.repo, &pending.base, target)? {
                Land::Landed => Land::Landed,
                Land::BaseMoved => {
                    fs::remove_file(self.landing_path())?;
                    return Err(error);
                }
            },
        };
        pending.finish(self, result)?;
        Ok(result)
    }
}
