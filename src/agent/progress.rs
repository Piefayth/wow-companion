//! One reducer per stdout round. Only a flush can publish a snapshot or Mail summary.
use crate::{channel, message::Msg, runs::{Phase, Run}, stream::{self, View, clip}};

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
    Compacting,
    Compacted(u64),
    Continuing,
    Finishing,
    Problem { quota: bool },
    Record,
    Flush,
}

struct Call {
    id: String,
    tool: Tool,
    label: String,
}

#[derive(Default)]
pub(super) struct Round {
    slot: String,
    window: Option<u64>,
    active: Vec<Call>,
    view: View,
    disabled: bool,
    context: Option<Msg>,
    fallback: String,
}

impl Round {
    pub(super) fn new(run: &Run, window: Option<u64>) -> Self {
        let mut state = Self {
            slot: run.slot.clone(), window,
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
        state
    }

    fn show(&mut self, phase: u8, caption: &str, detail: &str) {
        self.view.phase = phase;
        self.view.caption = clip(caption, 112, false).0;
        self.view.detail = clip(detail, 160, false).0;
        if !matches!(phase, 4 | 7) {
            self.view.preview.clear();
            self.view.omitted = false;
        }
    }

    fn activity(&mut self, tool: Tool, event: u8, label: &str) {
        self.view.active_tools = self.active.len() as u16;
        self.view.active_helpers = self.active.iter().filter(|c| c.tool == Tool::Helper).count() as u16;
        self.view.tool = tool as u8;
        self.view.tool_event = event;
        let phase = if self.view.active_helpers > 0 { 3 } else { 2 };
        let action = self.active.last().map(|c| c.label.clone()).unwrap_or_else(||
            format!("{} {label}", if event == 3 { "Failed" } else { "Finished" }));
        self.show(phase, &action, &action);
    }

    pub(super) fn reduce(&mut self, fact: Progress) {
        use Progress::*;
        match fact {
            Ready => if self.view.phase == 0 { self.show(1, "Thinking", "") },
            Thinking(text) => self.show(1, "Thinking", text),
            Commentary(text) => self.show(2, "Activity", text),
            Draft("", _) => self.show(2, "Working", ""),
            Draft(text, omitted) => {
                self.show(4, "Writing", "");
                let (tail, clipped) = clip(text, 696, true);
                self.view.preview = tail;
                self.view.omitted = omitted || clipped;
            }
            Start { id, tool, label } => {
                if self.disabled { return }
                self.active.retain(|call| call.id != id);
                if self.active.len() == 256 || id.len() > 1024 {
                    self.disabled = true;
                    return;
                }
                self.active.push(Call { id: id.into(), tool, label: clip(label, 160, false).0 });
                self.activity(tool, 1, label);
            }
            End { id, failed } => {
                let Some(at) = self.active.iter().position(|call| call.id == id) else { return };
                let call = self.active.remove(at);
                self.activity(call.tool, if failed { 3 } else { 2 }, &call.label);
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
            Finishing => self.show(7, "Finishing", ""),
            Problem { quota } => self.show(8, if quota { "Quota reached" } else { "Problem" }, ""),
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
                stream::offer(self.view.clone());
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
    fn bounded_fields_and_overflow_disable_only_this_round() {
        let mut r = Round::default();
        let text = "🚀".repeat(300);
        r.reduce(Progress::Draft(&text, false));
        assert_eq!((r.view.preview.len(), r.view.omitted), (696, true));
        for n in 0..=256 {
            r.reduce(Progress::Start { id: &n.to_string(), tool: Tool::Read, label: &text });
            assert_eq!(r.disabled, n == 256);
        }
        assert_eq!((r.active.len(), r.view.detail.len(), r.view.caption.len()), (256, 160, 112));
        assert!(!Round::default().disabled);
    }
}
