//! One reducer for stdout and explicit drafts. Only stdout flushes send Mail summaries.
use std::path::PathBuf;
use crate::{channel, message::Msg, runs::{Phase, Run}, stream::{self, View, clip}};

const FAILED: &str = "Failed: ";
pub(super) const LABEL: usize = (stream::DETAIL - 1) / 2 - FAILED.len();

#[derive(Clone, Copy, Debug, PartialEq)]
#[repr(u8)]
pub enum Tool { Read = 1, Search, Web, Command, Edit, Helper, Other }

pub enum Progress<'a> {
    Ready,
    Start { id: &'a str, tool: Tool, label: &'a str },
    End { id: &'a str, failed: bool },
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
    tool: Tool,
    label: String,
}

#[derive(Default)]
enum Chat {
    #[default]
    Open,
    Published(u32),
    Answer,
}

#[derive(Default)]
pub(super) struct Round {
    dir: PathBuf,
    chat: Chat,
    slot: String,
    window: Option<u64>,
    active: Vec<Call>,
    recent: Vec<Call>,
    view: View,
    disabled: bool,
    context: Option<Msg>,
    fallback: String,
    panel: Option<Vec<u8>>,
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
        state
    }

    fn poll(&mut self) {
        let v = &mut self.view;
        if self.disabled || v.attempt == 0 { return }
        if let Some(panel) = super::panel::take(&self.dir, &self.slot, v.lead_job, v.attempt) {
            stream::panel(v, panel);
        }
        if self.read_chat(false) { stream::offer(self.view.clone(), None); }
    }

    fn read_chat(&mut self, restore: bool) -> bool {
        let v = &mut self.view;
        let seen = match self.chat {
            Chat::Open => 0,
            Chat::Published(n) => n,
            Chat::Answer => return false,
        };
        let Some((serial, body)) = super::draft::take(&self.dir, &self.slot, v.lead_job, v.attempt, restore) else { return false };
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
        self.view.phase = phase;
        self.view.caption = clip(caption, stream::CAPTION, false).0;
        self.view.detail = clip(detail, stream::DETAIL, true).0;
    }

    fn activity(&mut self) {
        self.view.active_tools = self.active.len() as u16;
        self.view.active_helpers = self.active.iter().filter(|c| c.tool == Tool::Helper).count() as u16;
        let phase = if self.view.active_helpers > 0 { 3 } else { 2 };
        // Keep current work above the last result.
        let mut lines = self.active.iter().rev().chain(&self.recent);
        let action = lines.next().unwrap().label.clone();
        let detail = match lines.next() {
            Some(previous) => format!("{action}\n{}", previous.label),
            None => action.clone(),
        };
        self.show(phase, &action, &detail);
    }

    pub(super) fn reduce(&mut self, fact: Progress) {
        use Progress::*;
        match fact {
            Poll => self.poll(),
            Ready => if self.view.phase == 0 { self.show(1, "Thinking", "") },
            Thinking(text) => self.show(1, "Thinking", text),
            Commentary(text) => self.show(2, "Activity", text),
            Panel(bytes) => self.panel = Some(bytes),
            Draft(text, omitted) => {
                // Tool boundaries and the opening of StructuredOutput can
                // supply empty snapshots before the first real say delta.
                if text.is_empty() && matches!(self.chat, Chat::Published(_)) { return }
                if !text.is_empty() { self.chat = Chat::Answer; }
                let (body, clipped) = clip(text, stream::PREVIEW, false);
                self.view.preview = body;
                self.view.omitted = omitted || clipped;
                if text.is_empty() {
                    if !self.active.is_empty() || !self.recent.is_empty() { self.activity() }
                    else if self.view.phase != 1 { self.show(2, "Working", "") }
                } else {
                    self.view.phase = 4;
                    self.view.caption = "Writing".into();
                }
            }
            Start { id, tool, label } => {
                if self.disabled { return }
                let label = clip(label, LABEL, false).0.replace('\n', " ");
                if let Some(call) = self.active.iter_mut().find(|call| call.id == id) {
                    call.tool = tool;
                    call.label = label;
                } else if self.active.len() == 256 || id.len() > 1024 {
                    self.disabled = true;
                    return;
                } else {
                    self.recent.retain(|call| call.id != id);
                    self.active.push(Call { id: id.into(), tool, label });
                }
                self.view.tool = tool as u8;
                self.view.tool_event = 1;
                self.activity();
            }
            End { id, failed } => {
                let Some(at) = self.active.iter().position(|call| call.id == id) else { return };
                let mut call = self.active.remove(at);
                self.view.tool = call.tool as u8;
                self.view.tool_event = if failed { 3 } else { 2 };
                call.label.insert_str(0, if failed { FAILED } else { "Done: " });
                self.recent.truncate(1);
                self.recent.insert(0, call);
                self.activity();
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
                self.panel = Some(Vec::new());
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
                stream::offer(self.view.clone(), self.panel.take());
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
        views.push(round.view.clone());
    }
    views
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn explicit_edits_survive_tools_until_the_answer_takes_over() {
        use Progress::*;
        let dir = stream::fixtures().join(format!("chat-round-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let put = |s: &str, append| crate::agent::draft::write(&dir, "", 42, 1, Some(&mut s.as_bytes()), append).unwrap();
        let round = || Round { dir: dir.clone(), view: View { lead_job: 42, attempt: 1, ..View::default() }, ..Round::default() };
        let mut r = round();
        put("one", false);
        r.reduce(Poll);
        assert_eq!(r.view.preview, "one");
        r.reduce(Start { id: "x", tool: Tool::Command, label: "Reading" });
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
        r.reduce(End { id: "x", failed: false });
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
            r.reduce(Progress::Start { id: &n.to_string(), tool: Tool::Read, label: &text });
            assert_eq!(r.disabled, n == 256);
        }
        assert_eq!(r.view.preview.len(), stream::PREVIEW);
        assert_eq!((r.active.len(), r.view.detail.len(), r.view.caption.len()), (256, 137, 68));
        assert!(!Round::default().disabled);
    }

    #[test]
    fn enrichment_keeps_order_and_completion_replaces_the_call() {
        use Progress::*;
        let mut r = Round::default();
        r.reduce(Start { id: "a", tool: Tool::Read, label: "Reading" });
        r.reduce(Start { id: "b", tool: Tool::Helper, label: "Helper: Review" });
        r.reduce(Start { id: "a", tool: Tool::Read, label: "Reading Stream.lua" });
        assert_eq!(r.view.detail, "Helper: Review\nReading Stream.lua");
        assert_eq!((r.view.phase, r.view.active_tools, r.view.active_helpers), (3, 2, 1));
        r.reduce(End { id: "b", failed: true });
        assert_eq!(r.view.detail, "Reading Stream.lua\nFailed: Helper: Review");
        r.reduce(End { id: "a", failed: false });
        r.reduce(End { id: "a", failed: false });
        assert_eq!(r.view.detail, "Done: Reading Stream.lua\nFailed: Helper: Review");
        r.reduce(Thinking(&format!("{}end", "a".repeat(160))));
        assert!(r.view.detail.ends_with("end"));
        r.reduce(Start { id: "c", tool: Tool::Command, label: "Running cargo test" });
        r.reduce(Draft("", false));
        assert_eq!(r.view.detail, "Running cargo test\nDone: Reading Stream.lua");
    }
}
