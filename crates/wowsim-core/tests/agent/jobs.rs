use super::*;
use random::Random;
use serde_json::{Value, json};
use std::collections::BTreeMap;

fn model() -> Game {
    let mut g = Game::new();
    g.run("WC={}");
    g.files("_Agent", "JobsModel");
    g
}
#[test]
fn previews() {
    model().case("previews")
}
#[test]
fn heartbeat() {
    model().run(
        r#"
 local t,heard,id=0,false,1790000000000
 local m=WC.JobsModel.new{now=function() return t end,wall=function() return 1.79e12+t end,
 heard=function() return heard end,command=error,store={},lines={},changed=function() end}
 m:Mail{{kind="job",slot="",job=id,state="running",lead=id,attempt=1}}
 local h,w=m:Work("")
 assert(not h and w.away and not w.text and not w.since and #w.ids==1 and w.ids[1]==id)
 m:CancelJob(id)
 t=20000 m:Tick()
 assert(not m:Job(id).cancel)
 heard=true
 local _,w=m:Work("")
 assert(not w.away and not w.text and w.since)
 heard=false
 m:Mail{{kind="job",slot="",job=id,state="answered"}}
 assert(not select(2,m:Work("")) and m:EndOf({id})=="answered")
 "#,
    )
}

#[derive(Clone)]
enum Event {
    Speak(&'static str),
    Words(usize),
    Gather(usize),
    Answer(&'static str, u32),
    Cancel,
    Now,
    Command(usize, usize),
    Ack(usize),
    Next(&'static str),
    Mail(Value, Option<Value>),
}
use Event::*;

#[derive(Default)]
struct Job {
    slot: &'static str,
    id: u64,
    state: &'static str,
    clips: u32,
    last: f64,
    lead: u64,
    run: u32,
    interrupted: bool,
}
struct Schedule<'a> {
    g: &'a mut Game,
    rng: Random,
    now: f64,
    seq: usize,
    events: BTreeMap<(u64, usize), Event>,
    jobs: Vec<Job>,
    run: u32,
}
impl Schedule<'_> {
    fn later(&mut self, min: f64, max: f64, ev: Event) {
        let t = self.now
            + min
            + if min == max {
                0.
            } else {
                (max - min) * self.rng.unit()
            };
        if self.rng.unit() < if matches!(ev, Command(..)) { 0.25 } else { 0. } {
            return;
        }
        self.seq += 1;
        self.events.insert((t.to_bits(), self.seq), ev);
    }
    fn projection(&self) -> Value {
        Value::Array(
            self.jobs
                .iter()
                .filter(|j| j.state != "hearing")
                .map(|j| {
                    let mut v = json!({"kind":"job","job":j.id,"slot":j.slot,"state":j.state});
                    if j.state == "running" {
                        v["lead"] = json!(j.lead);
                        v["attempt"] = json!(j.run)
                    }
                    v
                })
                .collect(),
        )
    }
    fn send(&mut self, msg: Option<Value>) {
        let ev = Mail(self.projection(), msg);
        for _ in 0..if self.rng.unit() < 0.15 { 2 } else { 1 } {
            self.later(300., 4000., ev.clone())
        }
    }
    fn line(&mut self, i: usize, who: &str) {
        let j = &self.jobs[i];
        let mut v = json!({"kind":"line","slot":j.slot,"job":j.id,"who":who});
        if who == "error" {
            v["text"] = json!("nothing heard")
        }
        let msg = self.g.call("return numbered(...)", &v);
        self.send(Some(msg))
    }
    fn next(&mut self, slot: &'static str) {
        let batch = self
            .jobs
            .iter_mut()
            .filter(|j| j.slot == slot && matches!(j.state, "queued" | "running"))
            .collect::<Vec<_>>();
        if !batch.iter().any(|j| j.state == "queued")
            || batch.iter().any(|j| j.state == "running" && !j.interrupted)
        {
            return;
        }
        self.run += 1;
        let lead = batch[0].id;
        for j in batch {
            j.state = "running";
            j.run = self.run;
            j.lead = lead;
            j.interrupted = false
        }
        self.send(None);
        self.later(2000., 15000., Answer(slot, self.run));
    }
    fn event(&mut self, ev: Event) {
        match ev {
            Speak(slot) => {
                let i = self
                    .jobs
                    .iter()
                    .position(|j| {
                        j.slot == slot && j.state == "hearing" && self.now - j.last <= 500.
                    })
                    .unwrap_or_else(|| {
                        let id = (1790000000000. + self.now) as u64;
                        let id = id.max(self.jobs.last().map_or(0, |j| j.id + 1));
                        self.jobs.push(Job {
                            id,
                            slot,
                            state: "hearing",
                            ..Default::default()
                        });
                        self.send(Some(
                            json!({"kind":"job","job":id,"slot":slot,"state":"hearing"}),
                        ));
                        self.jobs.len() - 1
                    });
                self.jobs[i].last = self.now;
                self.jobs[i].clips += 1;
                self.later(300., 12000., Words(i))
            }
            Words(i) => {
                let j = &mut self.jobs[i];
                j.clips -= 1;
                if j.state == "hearing" && j.clips == 0 {
                    self.later(500., 500., Gather(i))
                }
            }
            Gather(i) => {
                let j = &mut self.jobs[i];
                if j.state != "hearing" || j.clips != 0 {
                    return;
                }
                let slot = j.slot;
                if self.rng.unit() < 0.15 {
                    j.state = "failed";
                    self.line(i, "error")
                } else {
                    j.state = "queued";
                    self.line(i, "you");
                    if !self
                        .jobs
                        .iter()
                        .any(|j| j.slot == slot && j.state == "running")
                    {
                        self.next(slot)
                    }
                }
            }
            Answer(slot, run) => {
                let mut first = None;
                for (i, j) in self.jobs.iter_mut().enumerate() {
                    if j.run == run && j.state == "running" {
                        j.state = "answered";
                        first.get_or_insert(i);
                    }
                }
                if let Some(i) = first {
                    self.line(i, "claude")
                }
                self.next(slot)
            }
            Next(slot) => self.next(slot),
            Now | Cancel => {
                let now = matches!(ev, Now);
                let choices = self.g.call("return choices(...)", &json!(now));
                if let Some(ids) = choices.as_array() {
                    if !ids.is_empty() {
                        let id = ids[self.rng.below(ids.len() as u32) as usize]
                            .as_u64()
                            .unwrap();
                        self.g
                            .call("local a=... press(a[1],a[2])", &json!([id, now]));
                    }
                }
            }
            Command(i, n) => {
                let slot = self.jobs[i].slot;
                if n > 0 {
                    self.later(300., 4000., Ack(n));
                    if self.jobs[i].state == "queued" {
                        for j in &mut self.jobs {
                            if j.slot == slot && j.state == "running" {
                                j.interrupted = true
                            }
                        }
                        self.later(100., 800., Next(slot))
                    }
                } else {
                    if matches!(self.jobs[i].state, "hearing" | "queued" | "running") {
                        self.jobs[i].state = "cancelled"
                    }
                    self.send(None);
                    self.next(slot)
                }
            }
            Ack(n) => self.g.run(&format!("acks[{n}](true)")),
            Mail(snapshot, msg) => {
                self.g.call(
                    "local a=... m:Mail(a[1]) if a[2] then receive(a[2]) end",
                    &json!([snapshot, msg]),
                );
            }
        }
    }
    fn commands(&mut self) {
        let sent = self.g.eval("local c=commands commands={} return c");
        for c in sent.as_array().into_iter().flatten() {
            let i = self.jobs.iter().position(|j| j.id == c[0]).unwrap();
            self.later(500., 2000., Command(i, c[1].as_u64().unwrap() as usize))
        }
    }
    fn run(&mut self) {
        self.g.case("schedule");
        let mut t = 0.;
        for _ in 0..self.rng.int(2, 7) {
            let delays = [
                300. + 1100. * self.rng.unit(),
                1600. + 2400. * self.rng.unit(),
                4000. + 16000. * self.rng.unit(),
            ];
            t += self.rng.pick(&delays);
            let slot = self.rng.pick(&["", "", "l1"]);
            self.later(t, t, Speak(slot));
            if self.rng.unit() < 0.5 {
                self.later(t + 100., t + 6000., Cancel)
            }
            for _ in 0..3 {
                self.later(t + 100., t + 15000., Now)
            }
        }
        let mut step = 0.;
        while step < t + 90000. {
            step += 200.;
            while self
                .events
                .first_key_value()
                .is_some_and(|(&(bits, _), _)| f64::from_bits(bits) <= step)
            {
                let ((bits, _), event) = self.events.pop_first().unwrap();
                self.now = f64::from_bits(bits);
                self.g.run(&format!("now={}", self.now));
                self.event(event);
                self.commands();
            }
            self.now = step;
            self.g.run(&format!("now={step} m:Tick()"));
            self.commands();
            if self.events.is_empty()
                && self
                    .jobs
                    .iter()
                    .all(|j| !matches!(j.state, "hearing" | "running" | "queued"))
                && self.g.eval(
                    "for _, j in pairs(m.jobs) do if (j.sending and not j.sending.received) or j.cancel then return false end end return true",
                ) == true
            {
                break;
            }
        }
        assert!(
            self.jobs
                .iter()
                .all(|j| !matches!(j.state, "hearing" | "running" | "queued"))
        );
        self.g.call("verify(...)", &self.projection());
    }
}
#[test]
fn delivery_and_reload() {
    let mut g = model();
    for seed in 1..=500 {
        Schedule {
            g: &mut g,
            rng: Random::new(seed),
            now: 0.,
            seq: 0,
            events: BTreeMap::new(),
            jobs: vec![],
            run: 0,
        }
        .run()
    }
}
