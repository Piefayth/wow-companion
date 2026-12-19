use super::*;
use std::collections::BTreeSet;
type Point = (f64, f64);
type Bound = (f64, f64, f64, f64);

fn distance((x, y): Point, (a, b): Point) -> f64 {
    (x - a).hypot(y - b)
}
fn cross((x, y): Point, (a, b): Point, (c, d): Point) -> f64 {
    (a - x) * (d - y) - (b - y) * (c - x)
}
fn two(a: Point, b: Point) -> (Point, f64) {
    let mid = ((a.0 + b.0) / 2., (a.1 + b.1) / 2.);
    (mid, distance(a, mid))
}
fn three(a: Point, b: Point, c: Point) -> (Point, f64) {
    let d = 2. * cross(a, b, c);
    if d == 0. {
        return [two(a, b), two(a, c), two(b, c)]
            .into_iter()
            .max_by(|a, b| a.1.total_cmp(&b.1))
            .unwrap();
    }
    let sq = |(x, y): Point| x * x + y * y;
    let p = (
        (sq(a) * (b.1 - c.1) + sq(b) * (c.1 - a.1) + sq(c) * (a.1 - b.1)) / d,
        (sq(a) * (c.0 - b.0) + sq(b) * (a.0 - c.0) + sq(c) * (b.0 - a.0)) / d,
    );
    (p, distance(a, p))
}
fn smallest(mut points: Vec<Point>) -> f64 {
    points.sort_by(|a, b| a.partial_cmp(b).unwrap());
    points.dedup();
    let mut hull = vec![];
    for _ in 0..2 {
        let base = hull.len();
        for &p in &points {
            while hull.len() >= base + 2
                && cross(hull[hull.len() - 2], hull[hull.len() - 1], p) <= 0.
            {
                hull.pop();
            }
            hull.push(p);
        }
        hull.pop();
        points.reverse();
    }
    let mut circle = (points[0], 0.);
    let outside = |c: (Point, f64), p| distance(c.0, p) > c.1 + 1e-9;
    for (i, &p) in hull.iter().enumerate() {
        if !outside(circle, p) {
            continue;
        }
        circle = (p, 0.);
        for (j, &q) in hull[..i].iter().enumerate() {
            if !outside(circle, q) {
                continue;
            }
            circle = two(p, q);
            for &r in &hull[..j] {
                if outside(circle, r) {
                    circle = three(p, q, r)
                }
            }
        }
    }
    circle.1
}
fn inside(bounds: &[Bound], p: Point, slack: f64) -> bool {
    bounds.iter().all(|&(x, y, lo, hi)| {
        let d = distance(p, (x, y));
        lo - slack <= d && d <= hi + slack
    })
}
fn tight(bounds: &[Bound], (x, y): Point, r: f64, g: f64, n: i32, spot: bool) {
    let mut fit = vec![];
    for i in -n..=n {
        for j in -n..=n {
            let p = (x + f64::from(i) * g, y + f64::from(j) * g);
            if inside(bounds, p, 0.5 * 2f64.sqrt()) {
                fit.push(p)
            }
        }
    }
    if fit.is_empty() && !spot {
        return;
    }
    let need = if fit.is_empty() { 0. } else { smallest(fit) };
    assert!(
        r <= (need + g) / std::f64::consts::FRAC_PI_8.cos() + 1e-6,
        "radius {r}, needed {need}"
    );
}
#[test]
fn places() {
    let mut g = properties::rules();
    g.fixture("places");
    #[derive(serde::Deserialize)]
    struct Spot {
        x: f64,
        y: f64,
        r: f64,
        bounds: Vec<(f64, f64, f64, Option<f64>)>,
    }
    let spots: Vec<Spot> = serde_json::from_value(g.eval("return SPOTS")).unwrap();
    for s in spots {
        let bounds = s
            .bounds
            .into_iter()
            .map(|(x, y, lo, hi)| (x, y, lo, hi.unwrap_or(f64::INFINITY)))
            .collect::<Vec<_>>();
        tight(&bounds, (s.x, s.y), s.r, 0.25, (s.r * 4.) as i32 + 2, true)
    }
}
#[derive(serde::Deserialize)]
struct Shape {
    step: f64,
    n: usize,
    squares: Vec<(i32, i32)>,
    lines: Vec<Vec<f64>>,
    traps: Vec<[f64; 6]>,
    queries: Vec<(f64, f64, bool, f64, f64, f64, f64)>,
    heat: Vec<(i32, i32, i32, i32)>,
    rectangle: Vec<(i32, i32)>,
    within: bool,
}
fn check_shape(s: Shape, bounds: &[Bound], points: &[Point]) {
    let side = s.step;
    assert_eq!(s.squares.len(), s.n);
    let have = s.squares.iter().copied().collect::<BTreeSet<_>>();
    let cell = |x: f64, y: f64| ((x / side).floor() as i32, (y / side).floor() as i32);
    for &(i, j) in &have {
        assert!(inside(
            bounds,
            ((f64::from(i) + 0.5) * side, (f64::from(j) + 0.5) * side),
            side * 2f64.sqrt() / 2.
        ))
    }
    for (x, y, yes, near, nx, ny, far) in s.queries {
        assert_eq!(yes, have.contains(&cell(x, y)));
        let mut min = f64::INFINITY;
        let mut max = 0f64;
        for &(i, j) in &have {
            let a = f64::from(i) * side;
            let b = f64::from(j) * side;
            min = min.min(
                (a - x)
                    .max(0.)
                    .max(x - a - side)
                    .hypot((b - y).max(0.).max(y - b - side)),
            );
            max = max.max(
                (x - a)
                    .abs()
                    .max((x - a - side).abs())
                    .hypot((y - b).abs().max((y - b - side).abs())),
            );
        }
        assert!(
            (min - near).abs() < 1e-6
                && (max - far).abs() < 1e-6
                && (distance((x, y), (nx, ny)) - near).abs() < 1e-6
        );
    }
    let mut edges = vec![];
    for line in &s.lines {
        assert!(line.len() >= 6);
        for i in (0..line.len()).step_by(2) {
            let (x, y) = (line[i], line[i + 1]);
            let j = (i + 2) % line.len();
            assert!(
                !have.contains(&cell(x, y))
                    || (x / side).rem_euclid(1.) <= 1e-9
                    || (y / side).rem_euclid(1.) <= 1e-9
            );
            edges.push((x, y, line[j], line[j + 1]));
        }
    }
    let contains = |x: f64, y: f64| {
        edges
            .iter()
            .filter(|&&(a, b, c, d)| (b > y) != (d > y) && x < a + (c - a) * (y - b) / (d - b))
            .count()
            % 2
            == 1
    };
    let e = 1e-6;
    for &(i, j) in s.squares.iter().take(600) {
        for (dx, dy) in [
            (e, e),
            (1. - e, e),
            (e, 1. - e),
            (1. - e, 1. - e),
            (0.5, 0.5),
        ] {
            assert!(contains(
                (f64::from(i) + dx) * side,
                (f64::from(j) + dy) * side
            ))
        }
    }
    for &[y0, y1, a, b, c, d] in &s.traps {
        assert!(y0 < y1 && a <= c + 1e-9 && b <= d + 1e-9)
    }
    for &(x, y) in points {
        let filled = s.traps.iter().any(|&[y0, y1, a, b, c, d]| {
            let f = (y - y0) / (y1 - y0);
            y0 <= y && y < y1 && a + (b - a) * f <= x && x < c + (d - c) * f
        });
        assert_eq!(filled, contains(x, y));
    }
    let rect = s.rectangle.into_iter().collect::<BTreeSet<_>>();
    for &(i, j) in have.union(&rect) {
        let got = s
            .heat
            .iter()
            .find(|&&(row, a, b, _)| row == j && a <= i && i <= b)
            .map_or(0, |v| v.3);
        assert_eq!(
            got,
            2 * i32::from(have.contains(&(i, j))) + i32::from(rect.contains(&(i, j)))
        );
    }
    assert_eq!(s.within, rect.is_subset(&have));
}
#[test]
fn regions() {
    let mut g = properties::rules();
    let mut rnd = Random::new(71346);
    for _ in 0..60 {
        let t = (rnd.unit() * 100., rnd.unit() * 100.);
        let mut bounds = vec![];
        for _ in 0..rnd.int(1, 6) {
            let p = (rnd.unit() * 200. - 50., rnd.unit() * 200. - 50.);
            let d = distance(t, p);
            let k = rnd.below(3);
            let lo = if k == 0 {
                0.
            } else {
                (d - rnd.unit() * 4.).max(0.)
            };
            let hi = if k == 1 {
                f64::INFINITY
            } else {
                d + rnd.unit() * 4.
            };
            bounds.push((p.0, p.1, lo, hi));
        }
        bounds.push((
            t.0 + rnd.unit() * 60. - 30.,
            t.1 + rnd.unit() * 60. - 30.,
            0.,
            60.,
        ));
        if rnd.unit() < 0.3 {
            bounds.push((t.0, t.1, 70., 80.))
        }
        let &(tx, ty, _, limit) = bounds.iter().min_by(|a, b| a.3.total_cmp(&b.3)).unwrap();
        let mut sample = |x: f64, y: f64, r: f64, n| {
            (0..n)
                .map(|_| {
                    (
                        x + (rnd.unit() * 2. - 1.) * r,
                        y + (rnd.unit() * 2. - 1.) * r,
                    )
                })
                .collect::<Vec<Point>>()
        };
        let allowed = sample(tx, ty, limit, 3000)
            .into_iter()
            .chain([t])
            .filter(|&p| inside(&bounds, p, 0.))
            .collect::<Vec<_>>();
        g.set("bounds", &json!(bounds));
        let region=g.eval("for i,b in ipairs(bounds) do bounds[i]={x=b[1],y=b[2],lo=b[3],hi=b[4] or math.huge} end region=G.Region(bounds) return region and {region.x,region.y,region.r}");
        if region.is_null() {
            assert!(allowed.is_empty());
            continue;
        }
        let [x, y, r]: [f64; 3] = serde_json::from_value(region).unwrap();
        assert!(allowed.iter().all(|&p| distance((x, y), p) <= r + 1e-6));
        g.set("allowed", &json!(allowed));
        g.set("queries", &json!(sample(x, y, r + 10., 50)));
        let result = g.eval(include_str!("shape.lua"));
        if result.is_null() {
            assert!(allowed.is_empty())
        } else {
            check_shape(
                serde_json::from_value(result).unwrap(),
                &bounds,
                &sample(x, y, r + 10., 200),
            )
        }
        if r <= 15. {
            tight(&bounds, (x, y), r, r / 25., 26, false)
        }
    }
}
