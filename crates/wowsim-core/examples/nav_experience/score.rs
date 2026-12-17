use serde_json::{Value, json};
use std::ffi::CStr;
use wowsim_core::lua_ffi::{self as ffi, LUA_GLOBALSINDEX, Result, lua_State};
type Point = (f64, f64);

unsafe fn opt_f64_field(l: *mut lua_State, tbl: i32, key: &CStr) -> Result<Option<f64>> {
    unsafe {
        ffi::lua_getfield(l, tbl, key.as_ptr());
        let val = if ffi::lua_type(l, -1) == ffi::LUA_TNIL {
            None
        } else {
            Some(ffi::arg_f64(l, -1).map_err(ffi::Error)?)
        };
        ffi::lua_pop(l, 1);
        Ok(val)
    }
}

unsafe fn opt_str_field(l: *mut lua_State, tbl: i32, key: &CStr) -> Result<Option<String>> {
    unsafe {
        ffi::lua_getfield(l, tbl, key.as_ptr());
        let val = if ffi::lua_type(l, -1) == ffi::LUA_TNIL {
            None
        } else {
            Some(ffi::arg_string(l, -1).map_err(ffi::Error)?)
        };
        ffi::lua_pop(l, 1);
        Ok(val)
    }
}

unsafe fn opt_u32_field(l: *mut lua_State, tbl: i32, key: &CStr) -> Result<Option<u32>> {
    Ok(unsafe { opt_f64_field(l, tbl, key)? }.map(|v| v as u32))
}

unsafe fn f64_field(l: *mut lua_State, tbl: i32, key: &CStr) -> Result<f64> {
    unsafe { opt_f64_field(l, tbl, key)? }
        .ok_or_else(|| ffi::Error(format!("missing number field {key:?}")))
}

unsafe fn str_field(l: *mut lua_State, tbl: i32, key: &CStr) -> Result<String> {
    unsafe { opt_str_field(l, tbl, key)? }
        .ok_or_else(|| ffi::Error(format!("missing string field {key:?}")))
}

unsafe fn bool_field(l: *mut lua_State, tbl: i32, key: &CStr) -> bool {
    unsafe {
        ffi::lua_getfield(l, tbl, key.as_ptr());
        let v = ffi::lua_toboolean(l, -1) != 0;
        ffi::lua_pop(l, 1);
        v
    }
}

#[derive(Default)]
pub struct Frame {
    pub angle: Option<f64>,
    pub target: Option<Point>,
    pub mode: String,
    pub issue: Option<String>,
    pub seq: Option<u32>,
    pub route: Option<String>,
    pub left: Option<f64>,
    pub action: Option<String>,
    pub busy: bool,
    pub wet: bool,
    line: Option<Point>,
    linked: bool,
    alpha: f64,
    arrow: f64,
    jobs: f64,
    reason: Option<String>,
    quote: Option<f64>,
    change: Option<Value>,
}
impl Frame {
    pub fn read(l: *mut lua_State, t: f64, dt: f64, facing: f64, speed: f64) -> Result<Self> {
        unsafe {
            ffi::protect(l, |l| {
                ffi::lua_getfield(l, LUA_GLOBALSINDEX, c"tick".as_ptr());
                ffi::lua_pushnumber(l, t);
                ffi::lua_pushnumber(l, dt);
                ffi::lua_pushnumber(l, facing);
                ffi::lua_pushnumber(l, speed);
                ffi::pcall(l, 4, 1)?;
                let a = ffi::lua_gettop(l);
                let change = {
                    ffi::lua_getfield(l, a, c"change".as_ptr());
                    let v = if ffi::lua_type(l, -1) == ffi::LUA_TNIL {
                        None
                    } else {
                        Some(ffi::to_json(l, -1)?)
                    };
                    ffi::lua_pop(l, 1);
                    v
                };
                Ok(Self {
                    angle: opt_f64_field(l, a, c"angle")?,
                    target: opt_f64_field(l, a, c"x")?.zip(opt_f64_field(l, a, c"y")?),
                    mode: str_field(l, a, c"mode")?,
                    issue: opt_str_field(l, a, c"issue")?,
                    reason: opt_str_field(l, a, c"reason")?,
                    seq: opt_u32_field(l, a, c"seq")?,
                    route: opt_str_field(l, a, c"route")?,
                    quote: opt_f64_field(l, a, c"quote")?,
                    change,
                    left: opt_f64_field(l, a, c"left")?,
                    action: opt_str_field(l, a, c"action")?,
                    line: opt_f64_field(l, a, c"lx")?.zip(opt_f64_field(l, a, c"ly")?),
                    linked: bool_field(l, a, c"linked"),
                    alpha: f64_field(l, a, c"alpha")?,
                    arrow: f64_field(l, a, c"arrow")?,
                    jobs: f64_field(l, a, c"jobs")?,
                    busy: bool_field(l, a, c"busy"),
                    wet: bool_field(l, a, c"wet"),
                })
            })
        }
    }
}

#[derive(Default)]
pub struct Stats {
    arrow: Vec<f64>,
    jobs: Vec<f64>,
    full: Vec<f64>,
    routes: Vec<Value>,
    seq: Option<u32>,
    swaps: u32,
    identical: u32,
    last_route: Option<String>,
    max_blank: u32,
    run: u32,
    hidden: u32,
    line_up: bool,
    line_losses: u32,
    restored: u32,
    visible: u32,
    gaps: u32,
    blank: u32,
    fade: u32,
    startup: u32,
    behind: u32,
    stale: u32,
    back: u32,
    flips: u32,
    turns: u32,
    last: Option<f64>,
    sample: Option<f64>,
    sample_at: f64,
    started: bool,
    pub blocked: u32,
    chords: u32,
    compared: u32,
    opposed: u32,
    distance: f64,
    issues: std::collections::BTreeMap<String, u32>,
}
impl Stats {
    // Arrow.lua logs three lost-route attempts in five seconds. Require identical
    // service sequence, price, position and no direction on the third attempt.
    pub fn thrashing(&self) -> bool {
        self.last.is_none()
            && self.routes.last().is_some_and(|v| {
                v["plan"]["why"] == "lost route"
                    && v["count"] == 3
                    && v["until"].as_f64().unwrap() - v["s"].as_f64().unwrap() <= 5.
            })
    }
    pub fn landed(&mut self) {
        self.last = None;
        self.sample = None;
        self.line_up = false;
        self.started = false;
        self.seq = None;
        self.run = 0;
        self.last_route = None;
    }
    pub fn chord(&mut self, hand: Option<f64>, (x, y): Point) {
        self.chords += 1;
        self.distance += x.hypot(y);
        if let Some(a) = hand {
            self.compared += 1;
            self.opposed += (a.cos() * x + a.sin() * y < 0.) as u32;
        }
    }
    pub fn see(&mut self, f: &Frame, hand: Option<f64>, t: f64, pos: Point, d: Point, done: bool) {
        self.line_losses += (self.line_up && f.line.is_none() && !done) as u32;
        self.line_up = f.line.is_some();
        self.arrow.push(f.arrow);
        self.jobs.push(f.jobs);
        self.full.push(f.arrow + f.jobs);
        if f.seq.is_some() && self.seq != f.seq {
            let same = self.seq.is_some() && self.last_route == f.route;
            self.swaps += self.seq.is_some() as u32;
            self.identical += same as u32;
            let mut row = json!({"why":f.reason,"path":f.route,"quote":f.quote,"xy":pos});
            if let Some(change) = &f.change {
                row["change"] = change.clone();
            }
            if self.last.is_none()
                && hand.is_none()
                && same
                && self.routes.last().is_some_and(|v| v["plan"] == row)
            {
                let v = self.routes.last_mut().unwrap();
                v["until"] = json!(t);
                v["count"] = json!(v["count"].as_u64().unwrap() + 1);
            } else {
                self.routes.push(json!({"s":t,"plan":row,"count":1}));
            }
            self.last_route = f.route.clone();
            self.seq = f.seq;
        }
        if let Some(a) = hand {
            self.restored += (self.started && self.last.is_none()) as u32;
            self.started = true;
            self.visible += 1;
            self.run = 0;
            self.hidden += f.line.is_none() as u32;
            self.fade += (f.alpha < 1.) as u32;
            self.stale += (!f.linked) as u32;
            if let Some((x, y)) = f.line {
                self.behind += ((x - pos.0) * d.0 + (y - pos.1) * d.1 < 0.) as u32
            }
            self.back += (a.cos() * d.0 + a.sin() * d.1 < 0.) as u32;
            if let Some(prev) = self.last {
                self.flips += ((a - prev).cos() < 0.) as u32
            }
            if self.sample.is_none() || t >= self.sample_at {
                if let Some(prev) = self.sample {
                    self.turns += ((a - prev).cos() < 0.) as u32
                }
                self.sample = hand;
                self.sample_at = t + 0.2;
            }
        } else if !done {
            if self.started {
                self.blank += 1;
                self.run += 1;
                self.max_blank = self.max_blank.max(self.run);
                self.gaps += self.last.is_some() as u32;
            } else {
                self.startup += 1
            }
            *self
                .issues
                .entry(f.issue.as_ref().unwrap_or(&f.mode).clone())
                .or_default() += 1;
            self.sample = None;
        }
        self.last = hand;
    }
    pub fn finish(mut self, row: &mut Value) {
        let mut data = json!({"frames":self.full.len(),"routes":self.routes,"gaps":self.gaps,"blank":self.blank,
            "swaps":self.swaps,"sameSteps":self.identical,"startup":self.startup,
            "lineLosses":self.line_losses,"restored":self.restored,
            "visible":self.visible,"longestGap":self.max_blank,"noLine":self.hidden,
            "fade":self.fade,"behind":self.behind,"stale":self.stale,"back":self.back,
            "flips":self.flips,"turns":self.turns,"blocked":self.blocked,"issues":self.issues,
            "chords":self.chords,"compared":self.compared,"opposed":self.opposed,"yards":(row["result"]=="observed").then_some(self.distance),
            "arrow":timing(&mut self.arrow),"jobs":timing(&mut self.jobs),"full":timing(&mut self.full)});
        row.as_object_mut()
            .unwrap()
            .append(data.as_object_mut().unwrap())
    }
}
fn timing(xs: &mut [f64]) -> Value {
    xs.sort_by(f64::total_cmp);
    json!({"ms":xs.iter().sum::<f64>(),"max":xs.last(),"p99":xs[(xs.len()*99).div_ceil(100)-1],
        "over16":xs.iter().filter(|&&x|x>16.).count()})
}
pub fn choice(
    direct: Option<f64>,
    ground: Option<f64>,
    lower: Option<f64>,
    taken: bool,
) -> Option<&'static str> {
    let fare = direct?;
    let faster = match (ground, lower) {
        (Some(w), _) if w == fare => return Some("tie"),
        (Some(w), _) => w > fare,
        (None, None) => return Some(if taken { "crossing" } else { "not boarded" }),
        (_, Some(w)) if w > fare => true,
        _ => return Some("no comparison"),
    };
    Some(match (faster, taken) {
        (true, true) => "faster taken",
        (false, false) => "slower declined",
        (true, false) => "faster not taken",
        (false, true) => "slower taken",
    })
}
fn totals(rows: &[&Value]) -> Value {
    let mut sum = json!({"trips":rows.len()});
    for key in [
        "frames",
        "visible",
        "gaps",
        "blank",
        "swaps",
        "sameSteps",
        "lineLosses",
        "restored",
        "noLine",
        "startup",
        "fade",
        "behind",
        "stale",
        "back",
        "flips",
        "turns",
        "blocked",
        "chords",
        "compared",
        "opposed",
    ] {
        sum[key] = json!(rows.iter().map(|r| r[key].as_u64().unwrap()).sum::<u64>());
    }
    for k in ["arrow", "jobs", "full"] {
        sum[k] = json!({"ms":rows.iter().map(|r|r[k]["ms"].as_f64().unwrap()).sum::<f64>(),
            "max":rows.iter().map(|r|r[k]["max"].as_f64().unwrap()).reduce(f64::max),
            "over16":rows.iter().map(|r|r[k]["over16"].as_u64().unwrap()).sum::<u64>()});
    }
    for field in ["s", "best", "gapS", "carried", "walked", "yards"] {
        let values = rows.iter().filter_map(|r| r[field].as_f64());
        sum[field] = json!({"count":values.clone().count(),"sum":values.sum::<f64>()});
    }
    sum["longestGap"] = json!(rows.iter().map(|r| r["longestGap"].as_u64().unwrap()).max());
    for r in rows {
        if let Some(choice) = r["choice"].as_str() {
            sum["choices"][choice] = json!(sum["choices"][choice].as_u64().unwrap_or_default() + 1)
        }
        let result = r["result"].as_str().unwrap();
        sum["results"][result] = json!(sum["results"][result].as_u64().unwrap_or_default() + 1)
    }
    sum
}
pub fn report(rows: Vec<Value>) -> Value {
    let (real, synth): (Vec<_>, Vec<_>) = rows.iter().partition(|r| r["result"] == "observed");
    json!({"overall":{"recorded":totals(&real),"synthetic":totals(&synth)},"trips":rows})
}
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn gap_breaks_world_turn_and_landing_starts_a_new_wait() {
        let mut s = Stats::default();
        let f = Frame {
            alpha: 1.,
            linked: true,
            line: Some((-1., 0.)),
            ..Default::default()
        };
        for (i, hand) in [Some(0.), None, None, Some(std::f64::consts::PI), Some(0.)]
            .into_iter()
            .enumerate()
        {
            s.see(&f, hand, i as f64, (0., 0.), (1., 0.), false);
        }
        s.landed();
        s.see(&f, None, 5., (0., 0.), (0., 0.), false);
        assert_eq!(
            (
                s.flips,
                s.turns,
                s.gaps,
                s.max_blank,
                s.startup,
                s.back,
                s.behind
            ),
            (1, 1, 1, 2, 1, 1, 3)
        );
    }

    #[test]
    fn same_stationary_rejection_in_the_arrow_window() {
        let mut s = Stats::default();
        for (i, t) in [0., 2., 5.].into_iter().enumerate() {
            let f = Frame {
                seq: Some(i as u32),
                reason: Some("lost route".into()),
                ..Default::default()
            };
            s.see(&f, None, t, (1., 0.), (0., 0.), false);
            assert_eq!(s.thrashing(), i == 2);
        }
    }

    #[test]
    fn a_lower_bound_only_proves_the_faster_ride() {
        let fare = Some(12.);
        assert_eq!(choice(fare, None, Some(13.), true), Some("faster taken"));
        assert_eq!(choice(fare, None, Some(10.), false), Some("no comparison"));
        assert_eq!(
            choice(fare, Some(11.), Some(10.), false),
            Some("slower declined")
        );
        assert_eq!(
            choice(fare, Some(11.), Some(10.), true),
            Some("slower taken")
        );
    }
}
