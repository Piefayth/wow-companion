//! One main checkout, one pending landing. Journals remain the record of completed work.
use super::{Store, Writer};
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
pub(crate) struct Landing {
    pub job: String,
    repo: PathBuf,
    base: String,
    after_merge: bool,
    push: bool,
    // Full contribution commits in merge order. The last is the exact target.
    members: Vec<Contribution>,
}

impl Landing {
    fn target(&self) -> Result<&str> {
        self.members.last().map(|m| m.commit.as_str()).context("empty landing")
    }

    pub fn recover(self, store: &Store) -> Result<()> {
        let result = git::landing_status(&self.repo, &self.base, self.target()?)?;
        self.finish(store, result)
    }

    /// Retain the checkout claim through the push. A retry pushes the same full commit
    /// even if another Git writer has since advanced the local branch.
    pub fn finish(self, store: &Store, result: Land) -> Result<()> {
        store.locked(|writer| self.settle(writer, result))?;
        let base = &self.base;
        let target = self.target()?;
        let warning = (result == Land::Landed && self.push)
            .then(|| git::git(&self.repo, &["push", "-q", "origin", &format!("{target}:refs/heads/{base}")]))
            .and_then(Result::err)
            .map(|e| format!("Landed but not pushed: {e:#}"));
        store.locked(|writer| {
            writer.release(crate::schedule::MERGE_SLOT, &self.job)?;
            let (kind, message) = match result {
                Land::Landed => ("done", format!("Landed on {base} at {target}")),
                Land::BaseMoved => ("info", format!("{base} moved while the batch was being checked; retrying merge on the new {base}")),
            };
            for member in &self.members {
                writer.feed(&member.id, Some(&self.job), kind, &message);
                if let Some(warning) = &warning {
                    writer.feed(&member.id, Some(&self.job), "warn", warning);
                }
            }
            fs::remove_file(writer.landing_path())?;
            Ok(())
        })
    }

    fn settle(&self, writer: &Writer, result: Land) -> Result<()> {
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
        Ok(())
    }
}

impl Store {
    fn landing_path(&self) -> PathBuf {
        self.root.join("landing.json")
    }

    pub(crate) fn pending_landing(&self) -> Result<Option<Landing>> {
        let bytes = match fs::read(self.landing_path()) {
            Err(e) if e.kind() == ErrorKind::NotFound => return Ok(None),
            result => result?,
        };
        Ok(Some(serde_json::from_slice(&bytes)?))
    }
}

impl Writer<'_> {
    pub(crate) fn check_landing(&self, id: &CardId) -> Result<()> {
        if let Some(pending) = self.pending_landing()?
            && pending.members.iter().any(|m| m.id == *id)
        {
            bail!("{id} belongs to pending landing {}", pending.job);
        }
        Ok(())
    }

    pub(crate) fn land(&self, policy: &Policy, job: &str, from: &str, members: Vec<Contribution>) -> Result<(Landing, Land)> {
        if let Some(pending) = self.pending_landing()? {
            bail!("pending landing {} owns the checkout", pending.job);
        }
        let pending = Landing {
            job: job.into(), repo: PathBuf::from(&policy.repo), base: policy.base_branch.clone(),
            after_merge: !policy.after_merge.is_empty(), push: policy.push, members,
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
        Ok((pending, result))
    }
}
