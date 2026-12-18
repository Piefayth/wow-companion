use super::*;
use std::f64::consts::TAU;

#[derive(Default)]
struct Square {
    i: i32,
    j: i32,
    looks: i32,
    there: i32,
    blocked: bool,
    visited: bool,
    seen: bool,
    fresh: bool,
}
impl Square {
    fn key(&self) -> String {
        format!("{} {}", self.i, self.j)
    }
    fn heat(&self) -> f64 {
        self.there as f64 / (self.looks + 10) as f64
    }
    fn wilson(&self, sign: f64) -> f64 {
        let n = self.looks as f64;
        let p = self.there as f64 / n;
        let z = 1.959964;
        let k = z * z / n;
        (p + k / 2. + sign * z * ((p * (1. - p) + k / 4.) / n).sqrt()) / (1. + k)
    }
}

#[test]
fn crown() -> Result<()> {
    let lua = game(&["Harvest_Checklist/Grid", "Harvest_Checklist/Places"])?;
    let check: Function = lua
        .load(
            r#"
        local T=HarvestChecklist.Places
        local function equal(a,b)
            if a==b then return end
            assert(a and b)
            for k,v in pairs(a) do assert(b[k]==v,k) end
            for k,v in pairs(b) do assert(a[k]==v,k) end
        end
        local function check(rows,data,i,j,blocked,visited,seen,fresh,current)
            local shape={step=4,rows=rows}
            local function keep(x,y) return not blocked[math.floor(x/4).." "..math.floor(y/4)] end
            local ways,best,under,unlooked=T.Crown(shape,data,i,j,keep,visited,seen,fresh,current,10)
            local job=T.CrownJob(shape,data,i,j,keep,visited,seen,fresh,current,10)
            local n=0
            while not job.Step(function() return false end) do n=n+1 assert(n<=10000) end
            equal(job.best,best) equal(job.under,under) equal(job.unlooked,unlooked)
            for k=1,12 do equal(job.ways[k],ways[k]) end
            return ways,best,under,unlooked
        end
        local rows={}
        for j=0,20 do rows[j]={0,20} end
        local ways=check(rows,nil,10,10,{},{},{},{})
        for _,p in ipairs({{0,-5,1},{5,0,4},{0,5,7},{-5,0,10}}) do
            assert(ways[p[3]].unknown)
            local w=check({[10+p[2]]={10+p[1],10+p[1]}},nil,10,10,{},{},{},{})
            for k=1,12 do assert((w[k]~=nil)==(k==p[3])) end
        end
        return check
    "#,
        )
        .eval()?;
    let mut rng = Rng::with_seed(11);
    for case in 0..400 {
        let j0 = rng.i32(0..=40);
        let h = rng.i32(3..=30);
        let rows = lua.create_table()?;
        let mut squares = Vec::new();
        for j in j0..j0 + h {
            let mut i = rng.i32(0..=20);
            let mut runs = vec![];
            for _ in 0..rng.usize(1..=3) {
                let lo = i + rng.i32(0..=4);
                let hi = lo + rng.i32(0..=15);
                runs.extend([lo, hi]);
                squares.extend((lo..=hi).map(|i| Square {
                    i,
                    j,
                    ..Default::default()
                }));
                i = hi + 2;
            }
            rows.set(j, runs)?;
        }
        let looks = lua.create_table()?;
        let there = lua.create_table()?;
        let blocked = lua.create_table()?;
        let fresh = lua.create_table()?;
        let visited = lua.create_table()?;
        let seen = lua.create_table()?;
        for s in &mut squares {
            let r = rng.f64();
            s.blocked = r < 0.05;
            if r < 0.25 {
                s.fresh = rng.f64() < 0.2
            } else {
                s.looks = if r < 0.4 { rng.i32(1..=40) } else { rng.i32(10..=60) };
                if rng.bool() {
                    s.there = rng.i32(0..=s.looks)
                }
                s.visited = rng.f64() < 0.05;
                s.seen = !s.visited && rng.f64() < 0.04;
                for (t, v) in [(&looks, s.looks), (&there, s.there)] {
                    if !t.contains_key(s.j)? {
                        t.set(s.j, lua.create_table()?)?
                    }
                    t.get::<Table>(s.j)?.set(s.i, v)?;
                }
            }
            for (t, v) in [
                (&blocked, s.blocked),
                (&fresh, s.fresh),
                (&visited, s.visited),
                (&seen, s.seen),
            ] {
                if v {
                    t.set(s.key(), true)?
                }
            }
        }
        let (pi, pj) = if rng.bool() {
            let s = rng.choice(&squares).unwrap();
            (s.i, s.j)
        } else {
            (rng.i32(-5..=40), rng.i32(j0 - 5..=j0 + h + 5))
        };
        let mut raw = [-1f64; 12];
        let mut notch = raw;
        let mut unknown = [false; 12];
        let mut candidates = vec![];
        let mut unlooked = None;
        let mut under = None;
        let mut best: Option<(&Square, i32)> = None;
        for s in squares.iter().filter(|s| !s.blocked) {
            let (dx, dy) = (s.i - pi, s.j - pj);
            if (dx, dy) == (0, 0) {
                under = Some(s);
                continue;
            }
            let k = (((dx as f64).atan2(-dy as f64) / TAU * 12. + 0.5).floor() as i32).rem_euclid(12) as usize;
            let d = 16 * (dx * dx + dy * dy);
            if s.looks < 10 {
                unknown[k] = true;
                if !s.visited && !s.fresh {
                    unlooked = Some(unlooked.unwrap_or(d).min(d))
                }
            } else if s.visited {
                notch[k] = notch[k].max(s.heat())
            } else {
                raw[k] = raw[k].max(s.heat());
                if !s.seen && s.there > 0 {
                    candidates.push(s);
                    if best.is_none_or(|(b, dist)| {
                        s.heat() > b.heat() + 1e-12 || (s.heat() - b.heat()).abs() < 1e-12 && d < dist
                    }) {
                        best = Some((s, d))
                    }
                }
            }
        }
        let current = if rng.bool() { rng.choice(candidates) } else { None };
        if let (Some(c), Some((b, _))) = (current, best) {
            if b.wilson(-1.) <= c.wilson(1.) {
                best = Some((c, 0))
            }
        }
        let data = lua.create_table_from([("looks", looks), ("there", there)])?;
        let (ways, target, here, next): (Table, Option<Table>, Option<Table>, Option<Table>) = check.call((
            rows,
            data,
            pi,
            pj,
            blocked,
            visited,
            seen,
            fresh,
            current.map(Square::key),
        ))?;
        let peak = raw.into_iter().fold(0., f64::max);
        for k in 0..12 {
            let w = ways.get::<Option<Table>>(k + 1)?;
            if raw[k] >= 0. {
                let w = w.unwrap();
                assert!(!w.get::<bool>("unknown")?);
                assert_eq!(w.get::<bool>("notched")?, notch[k] >= raw[k]);
                let heat = if peak > 0. { raw[k] / peak } else { 0. };
                assert!((w.get::<f64>("w")? - heat).abs() < 1e-9, "{case}/{k}");
            } else if notch[k] >= 0. {
                let w = w.unwrap();
                assert!(w.get::<bool>("notched")? && w.get::<f64>("w")? == 0.);
            } else if unknown[k] {
                assert!(w.unwrap().get::<bool>("unknown")?)
            } else {
                assert!(w.is_none())
            }
        }
        assert_eq!(target.is_some(), best.is_some());
        if let Some((b, _)) = best {
            let t = target.unwrap();
            assert_eq!(
                (t.get::<f64>("x")?, t.get::<f64>("y")?),
                ((4 * b.i + 2) as f64, (4 * b.j + 2) as f64),
                "{case}"
            );
        }
        assert_eq!(next.map(|t| t.get::<f64>("d2")).transpose()?, unlooked.map(f64::from));
        assert_eq!(here.is_some(), under.is_some());
        if let Some(s) = under {
            let t = here.unwrap();
            assert_eq!(
                (t.get("looks")?, t.get("there")?, t.get("visited")?),
                (s.looks, s.there, s.visited)
            );
        }
    }
    Ok(())
}
