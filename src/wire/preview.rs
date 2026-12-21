use super::{ACTIVE, Activity, CAPTION, Chars, DETAIL, Draft, LABEL, List, Message, PREVIEW, STEPS, Slot, THOUGHT, UInt};

#[derive(Clone, Copy, Debug, PartialEq)]
#[repr(u8)]
pub enum Tool { Read = 1, Search, Web, Command, Edit, Helper, Other }

#[derive(Clone, Copy, Debug, PartialEq)]
#[repr(u8)]
pub enum Status { Running = 1, Done, Failed }

#[derive(Clone, Debug, PartialEq)]
pub struct Helper {
    pub id: u32,
    pub child: String,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Step {
    pub tool: Tool,
    pub status: Status,
    pub secs: u16,
    pub label: String,
    pub helper: Option<Helper>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct View {
    pub conv: u8,
    pub phase: u8,
    pub tool: u8,
    pub tool_event: u8,
    pub omitted: bool,
    pub active_tools: u16,
    pub active_helpers: u16,
    pub total_steps: u16,
    pub steps: Vec<Step>,
    pub thought: String,
    pub lead_job: u64,
    pub attempt: u32,
    pub through: Option<u64>,
    pub round: u32,
    pub revision: u32,
    pub detail: String,
    pub preview: String,
    pub caption: String,
}

impl View {
    pub fn valid(&self) -> bool {
        let line = |s: &str, max| s.len() <= max && !s.chars().any(char::is_control);
        let running = (self.active_tools as usize).min(STEPS);
        let helpers = self.steps.iter().take(running).filter(|s| s.tool == Tool::Helper).count() as u16;
        let event = match self.tool_event {
            0 => self.tool == 0,
            1 => self.tool != 0 && self.active_tools > 0,
            2 | 3 => self.tool != 0 && self.total_steps > self.active_tools,
            _ => false,
        };
        (self.conv as usize) < Slot::COUNT && self.phase <= 8 && self.tool <= 7
            && event && (self.tool == 0 || (1..=LABEL).contains(&self.detail.len()))
            && self.active_tools <= ACTIVE.min(self.total_steps)
            && (helpers..=helpers + self.active_tools - running as u16).contains(&self.active_helpers)
            && self.steps.len() == (self.total_steps as usize).min(STEPS)
            && self.steps.iter().enumerate().all(|(i, s)| (s.status == Status::Running) == (i < running)
                && !s.label.is_empty() && line(&s.label, LABEL)
                && (s.tool == Tool::Helper) == s.helper.is_some()
                && s.helper.as_ref().is_none_or(|h| h.id > 0 && line(&h.child, LABEL)))
            && (1..1 << 53).contains(&self.lead_job) && self.attempt > 0 && self.revision > 0
            && line(&self.detail, DETAIL) && line(&self.caption, CAPTION) && line(&self.thought, THOUGHT)
            && self.preview.len() <= PREVIEW
    }

    pub fn same_activity(&self, other: &Self) -> bool {
        self.phase == other.phase && self.tool == other.tool && self.tool_event == other.tool_event
            && self.active_tools == other.active_tools && self.active_helpers == other.active_helpers
            && self.total_steps == other.total_steps && self.steps == other.steps && self.thought == other.thought
            && self.detail == other.detail && self.caption == other.caption
    }

    pub(crate) fn activity_bytes(&self) -> Vec<u8> {
        let steps = self.steps.iter().map(|step| super::Step {
            tool: UInt(step.tool as u64), status: UInt(step.status as u64), secs: UInt(step.secs.into()),
            label: Chars(step.label.clone()),
            helper: step.helper.as_ref().map(|h| super::Helper { id: UInt(h.id.into()), child: Chars(h.child.clone()) }),
        }).collect();
        Message::Activity(Activity {
            slot: self.slot(), lead: UInt(self.lead_job), attempt: UInt(self.attempt.into()),
            through: self.through.map(UInt), round: UInt(self.round.into()), revision: UInt(self.revision.into()),
            phase: UInt(self.phase.into()), tool: UInt(self.tool.into()), event: UInt(self.tool_event.into()),
            active: UInt(self.active_tools.into()), helpers: UInt(self.active_helpers.into()), total: UInt(self.total_steps.into()),
            detail: Chars(self.detail.clone()), caption: Chars(self.caption.clone()), thought: Chars(self.thought.clone()),
            steps: List(steps),
        }).encode().expect("validated activity").1
    }

    pub(crate) fn draft_bytes(&self) -> Vec<u8> {
        Message::Draft(Draft {
            slot: self.slot(), lead: UInt(self.lead_job), attempt: UInt(self.attempt.into()),
            through: self.through.map(UInt), round: UInt(self.round.into()), revision: UInt(self.revision.into()),
            text: Chars(self.preview.clone()), omitted: self.omitted,
        }).encode().expect("validated draft").1
    }

    fn slot(&self) -> Slot { Slot::conversations().nth(self.conv.into()).unwrap() }
}
