//! One reducer for stdout and explicit drafts. Only stdout flushes send Mail summaries.
use std::{path::PathBuf, time::Instant};
use super::draft;
use crate::{channel, message::Msg, runs::{Phase, Run}, stream::{self, Status, Step, View, clip}};
pub(super) use stream::LABEL;

#[derive(Clone, Copy, Debug, PartialEq)]
#[repr(u8)]
pub enum Tool { Read = 1, Search, Web, Command, Edit, Helper, Other }

pub enum Progress<'a> {
    Ready,
    /// The live label explains why. A more specific row can name the operation in Details.
    Start { id: &'a str, tool: Tool, label: &'a str, row: Option<&'a str> },
    Child { id: &'a str, label: &'a str },
    End { id: &'a str, failed: bool, secs: Option<u16> },
    Thinking(&'a str),
    Commentary(&'a str),
    Draft(&'a str, bool),
    Panel(Vec<u8>),
    Compacting,
    Compacted(u64),
    Continuing,
    Finishing(Option<&'a str>),
    Problem { quota: bool },
    Poll,
    Record,
    Flush,
}

struct Call {
    id: String,
    started: Instant,
    step: Step,
    headline: String,
}

impl Call {
    fn elapsed(&self, now: Instant) -> u16 {
        now.duration_since(self.started).as_secs().min(u16::MAX as u64) as u16
    }
}

#[derive(Default)]
enum Chat {
    #[default]
    Open,
    Published(u32),
    Answer,
}

#[derive(Default)]
enum Page {
    #[default]
    Open,
    Explicit,
    Answer(Option<Vec<u8>>),
}

#[derive(Default)]
pub(super) struct Round {
    dir: PathBuf,
    chat: Chat,
    slot: String,
    window: Option<u64>,
    active: Vec<Call>,
    helpers: u32,
    recent: Vec<Step>,
    view: View,
    disabled: bool,
    context: Option<Msg>,
    fallback: String,
    panel: Page,
}

impl Round {
    pub(super) fn new(run: &Run, window: Option<u64>, dir: PathBuf) -> Self {
        let mut state = Self {
            slot: run.slot.clone(), window, dir,
            view: View {
                conv: stream::conversation(&run.slot).unwrap(),
                lead_job: run.job, attempt: run.attempt().unwrap(), round: run.round,
                ..View::default()
            },
            ..Self::default()
        };
        match run.phase {
            Phase::Thinking { .. } => state.show(1, "Thinking", ""),
            Phase::Turn(_) if run.round > 0 => state.show(6, "Continuing", ""),
            Phase::Turn(_) => state.show(0, "Starting", ""),
        }
        // Restore the explicit base before replaying stdout. Otherwise its
        // first flush could erase the draft or rewind the revision counter.
        state.read_chat(true);
        if let Some(bytes) = state.read_panel(true) { stream::panel(&state.view, bytes); }
        state
    }

    fn snapshot(&self, now: Instant) -> View {
        let mut v = self.view.clone();
        // Keep helpers in the visible window even during a burst of parent tools.
        let active = |helper| self.active.iter().rev().filter(move |c| c.step.helper.is_some() == helper);
        v.steps = active(true).chain(active(false)).map(|c| Step { secs: c.elapsed(now), ..c.step.clone() })
            .chain(self.recent.iter().cloned()).take(stream::STEPS).collect();
        v
    }

    fn poll(&mut self, now: Instant) {
        let v = &mut self.view;
        if v.attempt == 0 { return }
        if self.disabled { return }
        if let Some(panel) = self.read_panel(false) {
            stream::panel(&self.view, panel);
        }
        if self.read_chat(false) { stream::offer(self.snapshot(now), None); }
    }

    fn panel_file(&self) -> draft::Draft {
        draft::Panel.file(&self.dir, &self.slot, self.view.lead_job, self.view.attempt)
    }

    fn read_panel(&mut self, restore: bool) -> Option<(u32, Vec<u8>)> {
        if matches!(self.panel, Page::Answer(_)) { return None }
        let file = self.panel_file();
        let edit = file.take_panel(restore);
        if let Some((_, bytes)) = &edit {
            self.panel = if bytes.is_empty() { Page::Open } else { Page::Explicit };
        } else if !restore { return None }
        file.publish(edit).unwrap_or_else(|e| { eprintln!("panel snapshot: {e}"); None })
    }

    fn read_chat(&mut self, restore: bool) -> bool {
        let v = &mut self.view;
        let seen = match self.chat {
            Chat::Open => 0,
            Chat::Published(n) => n,
            Chat::Answer => return false,
        };
        let Some((serial, body)) = draft::Chat.file(&self.dir, &self.slot, v.lead_job, v.attempt).take_chat(restore) else { return false };
        if serial <= seen { return false }
        // Count even coalesced edits so replay reconstructs the same order.
        let Some(revision) = v.revision.checked_add(serial - seen) else { self.disabled = true; return false };
        self.chat = Chat::Published(serial);
        v.revision = revision;
        v.preview = body;
        v.omitted = false;
        true
    }

    fn show(&mut self, phase: u8, caption: &str, detail: &str) {
        let v = &mut self.view;
        v.phase = phase;
        v.tool = 0;
        v.tool_event = 0;
        v.caption = caption.into();
        v.detail = clip(detail, stream::DETAIL, true).0.replace('\n', " ");
        if !v.detail.is_empty() {
            v.thought = clip(&v.detail, stream::THOUGHT, true).0;
        }
    }

    fn activity(&mut self, step: Step, headline: String) {
        let v = &mut self.view;
        v.active_tools = self.active.len() as u16;
        v.active_helpers = self.active.iter().filter(|c| c.step.tool == Tool::Helper).count() as u16;
        v.phase = if v.active_helpers > 0 { 3 } else { 2 };
        v.tool = step.tool as u8;
        v.tool_event = step.status as u8;
        v.detail = headline;
        // Mail describes ongoing work even when a parallel call just finished.
        v.caption = match self.active.last() {
            Some(c) => c.headline.clone(),
            None if step.status == Status::Failed => format!("Failed: {}", v.detail),
            None => format!("Done: {}", v.detail),
        };
        if step.status != Status::Running {
            self.recent.insert(0, step);
            self.recent.truncate(stream::STEPS);
        }
    }

    pub(super) fn reduce(&mut self, fact: Progress) {
        self.reduce_at(fact, Instant::now());
    }

    fn reduce_at(&mut self, fact: Progress, now: Instant) {
        use Progress::*;
        match fact {
            Poll => self.poll(now),
            Ready => if self.view.phase == 0 { self.show(1, "Thinking", "") },
            Thinking(text) => self.show(1, "Thinking", text),
            Commentary(text) => self.show(2, "Activity", text),
            // A prefix cannot establish that the rest of the replacement is valid.
            Panel(bytes) => if !matches!(self.panel, Page::Explicit) { self.panel = Page::Answer(Some(bytes)) },
            Draft(text, omitted) => {
                // Tool boundaries and the opening of StructuredOutput can
                // supply empty snapshots before the first real say delta.
                if text.is_empty() && matches!(self.chat, Chat::Published(_)) { return }
                if !text.is_empty() { self.chat = Chat::Answer; }
                let (body, clipped) = clip(text, stream::PREVIEW, false);
                self.view.preview = body;
                self.view.omitted = omitted || clipped;
                if !text.is_empty() { self.show(4, "Writing", "") }
                else if matches!(self.view.phase, 0 | 4) { self.show(2, "Working", "") }
            }
            Start { id, tool, label, row } => {
                if self.disabled { return }
                let line = |s: &str| clip(s.trim(), LABEL, false).0.replace('\n', " ");
                let mut headline = line(label);
                if headline.is_empty() { headline = "Working".into(); }
                let row = row.map(line).filter(|s| !s.is_empty());
                let prior = self.active.iter_mut().find(|call| call.id == id);
                // A liveness snapshot carries no role. Keep the original label,
                // child step and parent phase until a real change arrives.
                if tool == Tool::Helper && prior.as_ref().is_some_and(|c|
                    c.step.helper.is_some() && row.as_ref().is_none_or(|role| c.step.label == *role)) { return }
                // A repeated headline alone must not erase a richer streamed row.
                let label = row.unwrap_or_else(|| match &prior {
                    Some(c) if c.headline == headline => c.step.label.clone(),
                    _ => headline.clone(),
                });
                let helper = (tool == Tool::Helper).then(|| {
                    if let Some(h) = prior.as_ref().and_then(|c| c.step.helper.clone()) { return h }
                    self.helpers += 1;
                    stream::Helper { id: self.helpers, child: String::new() }
                });
                let step = Step { tool, status: Status::Running, secs: 0, label, helper };
                if let Some(call) = prior {
                    call.step = step.clone();
                    call.headline.clone_from(&headline);
                } else if self.active.len() == stream::ACTIVE as usize || id.len() > 1024 {
                    self.disabled = true;
                    return;
                } else {
                    self.view.total_steps = self.view.total_steps.saturating_add(1);
                    self.active.push(Call { id: id.into(), started: now, step: step.clone(), headline: headline.clone() });
                }
                self.activity(step, headline);
            }
            Child { id, label } => {
                if let Some(h) = self.active.iter_mut().find(|c| c.id == id).and_then(|c| c.step.helper.as_mut()) {
                    h.child = clip(label.trim(), LABEL, false).0.replace('\n', " ");
                }
            }
            End { id, failed, secs } => {
                let Some(at) = self.active.iter().position(|call| call.id == id) else { return };
                let mut call = self.active.remove(at);
                call.step.secs = secs.unwrap_or_else(|| call.elapsed(now));
                call.step.status = if failed { Status::Failed } else { Status::Done };
                self.activity(call.step, call.headline);
            }
            Compacting => {
                self.show(5, "Compacting", "");
                self.context = Some(Msg::new("context").text("slot", &self.slot).flag("compacting", true));
            }
            Compacted(tokens) => {
                self.show(2, "Compacted", "");
                let mut msg = Msg::new("context").text("slot", &self.slot).int("tokens", tokens);
                if let Some(window) = self.window { msg = msg.int("window", window); }
                self.context = Some(msg);
            }
            Continuing => self.show(6, "Continuing", ""),
            Finishing(say) => {
                self.chat = Chat::Answer;
                if let Some(text) = say {
                    (self.view.preview, self.view.omitted) = clip(text, stream::PREVIEW, false);
                }
                self.show(7, "Finishing", "");
            }
            Problem { quota } => {
                self.chat = Chat::Answer;
                self.view.preview.clear();
                self.view.omitted = false;
                self.panel = Page::Answer(Some(Vec::new()));
                self.show(8, if quota { "Quota reached" } else { "Problem" }, "");
            }
            Record => match self.view.revision.checked_add(1) {
                Some(n) => self.view.revision = n,
                None => self.disabled = true,
            },
            Flush => {
                if let Some(msg) = self.context.take() { channel::send(&msg); }
                if self.disabled || self.view.revision == 0 { return }
                if self.fallback != self.view.caption {
                    self.fallback.clone_from(&self.view.caption);
                    self.mail(self.fallback.clone(), false);
                }
                let panel = match &mut self.panel {
                    Page::Open | Page::Explicit => None,
                    Page::Answer(pending) => pending.take(),
                };
                let panel = panel.and_then(|bytes| self.panel_file().publish(Some((0, bytes)))
                    .unwrap_or_else(|e| { eprintln!("panel snapshot: {e}"); None }));
                stream::offer(self.snapshot(now), panel);
            }
        }
    }

    fn mail(&self, text: String, immediate: bool) {
        let v = &self.view;
        channel::progress(&self.slot, v.lead_job, v.attempt, (v.round, v.revision), text, immediate);
    }

    pub(super) fn handoff(&self, text: &str) {
        if self.view.revision > 0 { self.mail(clip(text, 160, false).0, true); }
    }
}

#[cfg(test)]
pub(super) fn replay(mut reader: Box<dyn super::engine::Reader>, lines: &str) -> Vec<View> {
    let mut round = Round::default();
    let mut views = Vec::new();
    for line in lines.lines() {
        reader.line(line, &mut |fact| round.reduce(fact));
        round.reduce(Progress::Record);
        views.push(round.snapshot(Instant::now()));
    }
    views
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn explicit_panel_survives_answer_prefixes_until_cleared() {
        use Progress::*;
        let dir = stream::fixtures().join(format!("panel-round-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let file = draft::Panel.file(&dir, "", 42, 1);
        let mut r = Round { dir: dir.clone(), view: View { lead_job: 42, attempt: 1, ..View::default() }, ..Round::default() };
        let page = serde_json::json!({"to":"item:1"});
        file.replace_panel(Some(page.clone())).unwrap();
        let expected = crate::agent::panel::draft(&page).unwrap();
        assert_eq!(r.read_panel(false), Some((1, expected.clone())));
        r.reduce(Start { id: "tool", tool: Tool::Command, label: "Checking", row: None });
        r.reduce(Draft("", false));
        r.reduce(End { id: "tool", failed: false, secs: None });
        r.reduce(Draft("Writing", false));
        assert_eq!(r.read_panel(true), Some((1, expected)));
        let final_page = crate::agent::panel::draft(&serde_json::json!({"to":"item:2"})).unwrap();
        r.reduce(Panel(final_page.clone()));
        assert!(matches!(r.panel, Page::Explicit));
        file.replace_panel(None).unwrap();
        assert_eq!(r.read_panel(false), Some((2, Vec::new())));
        r.reduce(Panel(final_page.clone()));
        r.reduce(Draft("", false));
        r.reduce(Finishing(None));
        assert!(matches!(&r.panel, Page::Answer(Some(bytes)) if *bytes == final_page));
        r.reduce(Problem { quota: false });
        assert!(matches!(&r.panel, Page::Answer(Some(bytes)) if bytes.is_empty()));
        assert!(r.read_panel(false).is_none());
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn explicit_edits_survive_tools_until_the_answer_takes_over() {
        use Progress::*;
        let dir = stream::fixtures().join(format!("chat-round-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let put = |s: &str, append| draft::Chat.file(&dir, "", 42, 1).chat(Some(&mut s.as_bytes()), append).unwrap();
        let round = || Round { dir: dir.clone(), view: View { lead_job: 42, attempt: 1, ..View::default() }, ..Round::default() };
        let mut r = round();
        put("one", false);
        r.reduce(Poll);
        assert_eq!(r.view.preview, "one");
        r.reduce(Start { id: "x", tool: Tool::Command, label: "Reading", row: None });
        r.reduce(Record);
        r.reduce(Commentary("still working"));
        r.reduce(Draft("", false));
        assert_eq!(r.view.preview, "one");
        put("two", false);
        put("\n\nmore", true);
        r.reduce(Poll);
        assert_eq!(r.view.preview, "two\n\nmore");
        assert_eq!(r.view.revision, 4);
        let mut resumed = round();
        assert!(resumed.read_chat(true));
        resumed.reduce(Record);
        resumed.reduce(Poll);
        assert_eq!(resumed.view.preview, r.view.preview);
        assert_eq!(resumed.view.revision, r.view.revision);
        r.reduce(End { id: "x", failed: false, secs: None });
        r.reduce(Draft("", false));
        assert_eq!(r.view.preview, "two\n\nmore");
        r.reduce(Draft("Final", false));
        put("late edit", false);
        r.reduce(Poll);
        assert_eq!(r.view.preview, "Final");
        r.reduce(Finishing(Some("Final answer")));
        assert_eq!(r.view.preview, "Final answer");
        r.reduce(Problem { quota: false });
        r.reduce(Poll);
        assert!(r.view.preview.is_empty());
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn bounded_fields_and_overflow_disable_only_this_round() {
        let mut r = Round::default();
        let text = "🚀".repeat(5000);
        r.reduce(Progress::Draft(&text, false));
        assert_eq!((r.view.preview.len(), r.view.omitted), (stream::PREVIEW, true));
        for n in 0..=256 {
            r.reduce(Progress::Start { id: &n.to_string(), tool: Tool::Read, label: &text, row: None });
            assert_eq!(r.disabled, n == 256);
        }
        assert_eq!(r.view.preview.len(), stream::PREVIEW);
        assert_eq!((r.active.len(), r.view.detail.len(), r.view.caption.len()), (256, LABEL, LABEL));
        assert!(!Round::default().disabled);
    }

    #[test]
    fn enrichment_keeps_start_time_and_parallel_results_keep_their_state() {
        use Progress::*;
        let mut r = Round::default();
        let start = Instant::now();
        let at = |ms| start + std::time::Duration::from_millis(ms);
        r.reduce_at(Start { id: "a", tool: Tool::Read, label: "Reading", row: None }, start);
        r.reduce_at(Start { id: "b", tool: Tool::Helper, label: "Helper: Review", row: Some("Review") }, at(500));
        r.reduce_at(Start { id: "a", tool: Tool::Read, label: "Reading\nStream.lua", row: None }, at(1000));
        assert_eq!((r.view.detail.as_str(), r.view.total_steps), ("Reading Stream.lua", 2));
        assert_eq!((r.view.phase, r.view.active_tools, r.view.active_helpers), (3, 2, 1));
        r.reduce_at(End { id: "b", failed: true, secs: None }, at(2999));
        assert_eq!((r.view.detail.as_str(), r.view.tool, r.view.tool_event), ("Helper: Review", 6, 3));
        assert_eq!(r.view.caption, "Reading Stream.lua");
        let v = r.snapshot(at(4000));
        assert_eq!(v.steps[0], Step { tool: Tool::Read, status: Status::Running, secs: 4, label: v.caption, helper: None });
        assert_eq!(v.steps[1], Step { tool: Tool::Helper, status: Status::Failed, secs: 2, label: "Review".into(),
            helper: Some(stream::Helper { id: 1, child: String::new() }) });
        r.reduce_at(End { id: "a", failed: false, secs: None }, at(70_000_000));
        r.reduce(End { id: "a", failed: false, secs: None });
        assert_eq!((r.recent.len(), r.recent[0].secs, r.view.tool_event), (2, u16::MAX, 2));
    }

    #[test]
    fn helpers_stay_visible_through_parent_bursts_and_role_enrichment() {
        use Progress::*;
        let mut r = Round::default();
        let start = Instant::now();
        let later = start + std::time::Duration::from_secs(12);
        r.reduce_at(Start { id: "h", tool: Tool::Helper, label: "Helper", row: None }, start);
        r.reduce_at(Child { id: "h", label: "Reading Map.lua" }, start);
        r.reduce_at(Start { id: "h", tool: Tool::Helper, label: "Helper: Scout", row: Some("Scout") }, later);
        for i in 0..stream::STEPS {
            r.reduce_at(Start { id: &i.to_string(), tool: Tool::Read, label: "Reading", row: None }, later);
        }
        let v = r.snapshot(later);
        assert_eq!(v.steps.len(), stream::STEPS);
        assert_eq!((v.active_helpers, v.total_steps), (1, stream::STEPS as u16 + 1));
        assert_eq!((v.steps[0].label.as_str(), v.steps[0].secs), ("Scout", 12));
        assert_eq!(v.steps[0].helper, Some(stream::Helper { id: 1, child: "Reading Map.lua".into() }));
    }

    #[test]
    fn history_and_thought_survive_phase_changes() {
        use Progress::*;
        let mut r = Round::default();
        r.reduce(Thinking(&format!("{}\nend", "a".repeat(160))));
        assert!(r.view.detail.ends_with(" end"));
        assert_eq!(r.view.thought.len(), stream::THOUGHT);
        for i in 1..=20 {
            r.reduce(Start { id: "x", tool: Tool::Command, label: &i.to_string(), row: None });
            r.reduce(End { id: "x", failed: false, secs: None });
        }
        r.reduce(Draft("", false));
        assert_eq!((r.view.detail.as_str(), r.view.total_steps), ("20", 20));
        assert!(r.view.thought.ends_with(" end"));
        r.reduce(Commentary("checked\nfiles"));
        assert_eq!((r.view.tool, r.view.tool_event), (0, 0));
        r.reduce(Start { id: "y", tool: Tool::Read, label: "Read", row: None });
        r.reduce(Draft("answer", false));
        let v = r.snapshot(Instant::now());
        assert_eq!((v.phase, v.tool, v.tool_event), (4, 0, 0));
        assert!(v.detail.is_empty());
        assert_eq!(v.thought, "checked files");
        assert_eq!((r.recent.len(), v.steps.len()), (stream::STEPS, stream::STEPS));
        assert_eq!(v.steps[1].label, "20");
        assert_eq!(v.steps.last().unwrap().label, "14");
    }
}
