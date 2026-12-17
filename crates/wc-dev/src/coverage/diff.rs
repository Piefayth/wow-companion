//! Sound Lua 5.1 diff-to-coverage mapping for test selection.
//!
//! # Soundness argument
//!
//! Our test suites are deterministic (fixed PRNG seeds in `verify::suites::SEEDS`,
//! instruction/simulated clocks rather than wall-clock branching). When a suite runs
//! under `WC_COVERAGE`, the Lua 5.1 VM's `LUA_HOOKLINE` fires on every executed
//! `(prototype_index, source_line)` of every unmodified addon `.lua` chunk loaded
//! (including top-level load-time code in prototype 0). Therefore, holding all
//! non-addon inputs fixed, a suite whose execution never reaches any semantically
//! altered instruction in a changed addon file produces the identical execution trace
//! and outcome.
//!
//! # Inputs that break pure Lua line-coverage equivalence (and how each is routed)
//!
//! 1. **Test suites and Python harnesses (`tools/**/*.py`)**: routed via the Python AST
//!    import graph (`python::Tools.graph` transitive closure).
//! 2. **The simulator itself (`crates/wowsim-core/**`, `tools/wowsim/snapshot.lua`,
//!    `tools/wowsim/probe.lua`, `tools/luagame_ui.lua`)**: routed via the tool graph
//!    (`wowsim/native`, `wowsim/client`, `luagame`) so any `crates/wowsim-core` change
//!    selects every simulator test.
//! 3. **Data files, docs, fixtures, and `.toc` manifests**: non-addon data files read
//!    by a test are recorded per suite via `WC_INPUTS` (`SuiteCoverage.read_files`);
//!    `.toc` manifests are owned solely by the static addon/manifest dependency graph
//!    (boot catalog discovery reads every `.toc` in `addon/` without booting unrelated
//!    addons, and `.toc` changes can add new files a suite did not load at recording).
//! 4. **Addon `.lua` files read as raw text or modified before compilation** (e.g.
//!    regex checks across `addon/*/*.lua`, function slicing, source concatenation):
//!    detected by exact `opened > matched` accounting in `tools/cover_lua.py` and
//!    stored in `SuiteCoverage.read_files`, so any change selects that suite.
//! 5. **Generated addon files and data packs (`addons::generated`)**: line-level diffing
//!    is skipped (table literals and data lookups can change on key absence/presence);
//!    routed at whole-file granularity to every suite that executed or read the file.
//! 6. **Missing or stale recordings** (no cache entry for a suite, or the base file's
//!    content hash differs from `ExecutedFile.hash`): unrecorded suites fall back to
//!    the static addon/tool graph; stale file hashes conservatively select every suite
//!    that executed that file at recording time.
//! 7. **Lua 5.1 compilation errors** (syntax error, >200 locals, >60 upvalues): if the
//!    modified file fails to compile under Lua 5.1, every suite that loaded the file is
//!    selected (`FileMatch::WholeFile`).
//!
//! # Lua 5.1 diff rule (derived from Lua 5.1 grammar and bytecode semantics)
//!
//! - Every Lua 5.1 chunk compiles into a tree of function prototypes `P_0, P_1, ..., P_k`
//!   (`P_0` is the load-time main chunk; each `P_i` with `i >= 1` has compiler-emitted
//!   `start..=end` and exact `parent`). An uncalled prototype's body never executes
//!   (upvalue boxing in Lua 5.1 is semantically transparent to Lua code, excluding
//!   `debug.getupvalue` introspection).
//! - Comments and whitespace outside string literals produce zero Lua 5.1 tokens: if
//!   the new file compiles cleanly and has the identical Lua 5.1 token sequence, no Lua
//!   execution changes (`FileMatch::Unchanged`).
//! - Edit hunks `(old [a, b), new [c, d))` come from an exact minimum-edit Myers diff.
//!   Hunks intersecting zero non-comment tokens in both old and new versions are ignored.
//! - **Purely added lines (`a == b`)**: inserted at the gap between old line `a - 1`
//!   and old line `a`. Neighbour lines alone are NOT sound in Lua 5.1 (e.g. inserting
//!   `elseif`/`else` before `end` intercepts a jump from an earlier executed `if` even
//!   when neither immediate neighbour executed; inserting `local` shadows outer bindings
//!   across the enclosing block; inserting into an empty function body has no interior
//!   lines). Therefore, a pure addition selects every suite that executed ANY line of
//!   the innermost prototype `P_enc` strictly enclosing the gap (`start <= a - 1` and
//!   `a <= end`, or `P_0` if none). If the added lines compile at a shallower prototype
//!   nesting depth in the new file (e.g. closing `P_enc` with `end` and emitting outer
//!   code), selection widens up `P_enc`'s parent chain to that shallower depth.
//! - **Modified or removed lines (`a < b`)**:
//!   - If ALL of: (i) `old` has at least one token; (ii) neither `old` nor `new` tokens
//!     contain any Lua 5.1 control-flow, scope, or short-circuit keyword (`and`, `break`,
//!     `do`, `else`, `elseif`, `end`, `for`, `function`, `if`, `in`, `local`, `or`,
//!     `repeat`, `return`, `then`, `until`, `while`); (iii) no token crosses the hunk's
//!     line boundaries; (iv) `( )`, `{ }`, `[ ]` are balanced in both `old` and `new`;
//!     and (v) every token-bearing old line `L` is strictly inside the same prototype `P`
//!     (not on any nested prototype boundary) and `L` is in `P`'s executable line table:
//!     then the edit cannot alter any CFG edge, lexical binding, or bytecode outside
//!     `[a, b)`, so only suites that executed `(P, L)` for some token-bearing `L` are
//!     selected.
//!   - Otherwise (control-flow/scope/short-circuit keyword, non-executable line such as
//!     a multi-line string/table/uninitialized `local`, prototype boundary `start`/`end`,
//!     unbalanced delimiters, or code replacing a blank/comment line): select every suite
//!     that executed ANY line of each enclosing prototype covering `[a, b)` (both `P_i`
//!     and `parent(P_i)` on a prototype boundary `start`/`end`), widened to any shallower
//!     compiled depth in the new file.

use super::bytecode::{self, Function};
use crate::lexer::{self, Token};
use anyhow::Result;
use std::collections::BTreeSet;

#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum FileMatch {
    /// Identical Lua 5.1 token stream and valid compilation: zero Lua hits affected.
    Unchanged,
    /// Entire file affected (compile error, generated file, stale hash, or whole-file query).
    WholeFile,
    /// Affected specific `(proto_index, line)` pairs and/or entire `proto_index` prototypes.
    Targets {
        lines: BTreeSet<(u32, u32)>,
        protos: BTreeSet<u32>,
    },
}

impl FileMatch {
    pub(crate) fn matches_hits(&self, hits: &[(u32, u32)]) -> bool {
        match self {
            Self::Unchanged => false,
            Self::WholeFile => !hits.is_empty(),
            Self::Targets { lines, protos } => hits
                .iter()
                .any(|&(p, l)| protos.contains(&p) || lines.contains(&(p, l))),
        }
    }
}

/// 1-based half-open line intervals `[old_start, old_end)` and `[new_start, new_end)`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Hunk {
    old_start: u32,
    old_end: u32,
    new_start: u32,
    new_end: u32,
}

#[derive(Clone, Copy)]
struct SpanToken<'a> {
    s: &'a str,
    start_line: u32,
    end_line: u32,
}

fn span_tokens<'a>(tokens: &[Token<'a>]) -> Vec<SpanToken<'a>> {
    tokens
        .iter()
        .map(|t| {
            let nl = memchr::memchr_iter(b'\n', t.s.as_bytes()).count();
            SpanToken {
                s: t.s,
                start_line: t.line as u32,
                end_line: (t.line + nl) as u32,
            }
        })
        .collect()
}

fn is_control_or_scope_keyword(s: &str) -> bool {
    matches!(
        s,
        "and"
            | "break"
            | "do"
            | "else"
            | "elseif"
            | "end"
            | "for"
            | "function"
            | "if"
            | "in"
            | "local"
            | "or"
            | "repeat"
            | "return"
            | "then"
            | "until"
            | "while"
    )
}

fn delimiters_balanced(tokens: &[SpanToken<'_>]) -> bool {
    let mut stack = Vec::new();
    for t in tokens {
        match t.s {
            "(" | "{" | "[" => stack.push(t.s),
            ")" => {
                if stack.pop() != Some("(") {
                    return false;
                }
            }
            "}" => {
                if stack.pop() != Some("{") {
                    return false;
                }
            }
            "]" => {
                if stack.pop() != Some("[") {
                    return false;
                }
            }
            _ => {}
        }
    }
    stack.is_empty()
}

fn proto_depths(protos: &[Function]) -> Vec<usize> {
    let mut depths = vec![0usize; protos.len()];
    for (i, f) in protos.iter().enumerate() {
        if let Some(p) = f.parent {
            depths[i] = depths[p as usize] + 1;
        }
    }
    depths
}

/// Innermost prototype strictly enclosing the gap between `after_line` and `after_line + 1`.
fn innermost_for_gap(protos: &[Function], depths: &[usize], after_line: u32) -> usize {
    let next_line = after_line + 1;
    let mut best = 0usize;
    for (i, f) in protos.iter().enumerate().skip(1) {
        if f.start <= after_line && next_line <= f.end && depths[i] >= depths[best] {
            best = i;
        }
    }
    best
}

/// Enclosing prototype(s) for a 1-based line `line`.
/// On a nested prototype boundary (`start == line || end == line`), returns BOTH the
/// nested prototype and its parent; otherwise returns the unique innermost prototype.
fn enclosing_for_line(protos: &[Function], depths: &[usize], line: u32) -> (Vec<usize>, bool) {
    let mut boundary = Vec::new();
    for (i, f) in protos.iter().enumerate().skip(1) {
        if f.start == line || f.end == line {
            boundary.push(i);
            if let Some(p) = f.parent {
                boundary.push(p as usize);
            }
        }
    }
    if !boundary.is_empty() {
        boundary.sort_unstable();
        boundary.dedup();
        return (boundary, true);
    }
    let mut best = 0usize;
    for (i, f) in protos.iter().enumerate().skip(1) {
        if f.start < line && line < f.end && depths[i] >= depths[best] {
            best = i;
        }
    }
    (vec![best], false)
}

/// Minimum prototype nesting depth in `new_protos` among lines in `[new_start, new_end)`.
fn min_new_depth(new_protos: &[Function], new_depths: &[usize], new_start: u32, new_end: u32) -> Option<usize> {
    let mut best: Option<usize> = None;
    for line in new_start..new_end {
        // Check active bytecode lines first, plus lexical enclosure for non-bytecode lines.
        for (i, f) in new_protos.iter().enumerate() {
            if f.lines.contains_key(&line) {
                best = Some(best.map_or(new_depths[i], |b| b.min(new_depths[i])));
            }
        }
        let (encs, _) = enclosing_for_line(new_protos, new_depths, line);
        for e in encs {
            best = Some(best.map_or(new_depths[e], |b| b.min(new_depths[e])));
        }
    }
    best
}

fn widen_to_depth(protos: &[Function], depths: &[usize], start_proto: usize, target_depth: usize, out: &mut BTreeSet<u32>) {
    let mut cur = start_proto;
    out.insert(cur as u32);
    while depths[cur] > target_depth {
        let Some(parent) = protos[cur].parent else {
            break;
        };
        cur = parent as usize;
        out.insert(cur as u32);
    }
}

/// Analyze a Lua 5.1 file diff from `base_src` (recorded version) to `new_src` (working version).
pub(crate) fn analyze_diff(base_src: &str, new_src: &str) -> Result<FileMatch> {
    let base_src = bytecode::normalize_source(base_src);
    let new_src = bytecode::normalize_source(new_src);

    let Ok(new_protos) = bytecode::prototypes(new_src) else {
        return Ok(FileMatch::WholeFile);
    };
    let base_code = lexer::lex(base_src);
    let new_code = lexer::lex(new_src);
    if base_code.tokens.len() == new_code.tokens.len()
        && base_code
            .tokens
            .iter()
            .zip(&new_code.tokens)
            .all(|(a, b)| a.s == b.s)
    {
        return Ok(FileMatch::Unchanged);
    }

    let base_protos = bytecode::prototypes(base_src)?;
    let base_depths = proto_depths(&base_protos);
    let new_depths = proto_depths(&new_protos);
    let base_tokens = span_tokens(&base_code.tokens);
    let new_tokens = span_tokens(&new_code.tokens);

    let old_lines: Vec<&str> = base_src.lines().collect();
    let new_lines: Vec<&str> = new_src.lines().collect();
    let hunks = myers_hunks(&old_lines, &new_lines);

    let mut target_lines = BTreeSet::new();
    let mut target_protos = BTreeSet::new();

    for hunk in hunks {
        let old_toks: Vec<SpanToken<'_>> = base_tokens
            .iter()
            .copied()
            .filter(|t| t.end_line >= hunk.old_start && t.start_line < hunk.old_end)
            .collect();
        let new_toks: Vec<SpanToken<'_>> = new_tokens
            .iter()
            .copied()
            .filter(|t| t.end_line >= hunk.new_start && t.start_line < hunk.new_end)
            .collect();

        if old_toks.is_empty() && new_toks.is_empty() {
            continue;
        }

        let new_min_d = min_new_depth(&new_protos, &new_depths, hunk.new_start, hunk.new_end);

        // Pure addition (or code replacing pure comments/blanks).
        if hunk.old_start == hunk.old_end {
            let enc = innermost_for_gap(&base_protos, &base_depths, hunk.old_start - 1);
            let min_d = new_min_d.map_or(base_depths[enc], |d| d.min(base_depths[enc]));
            widen_to_depth(&base_protos, &base_depths, enc, min_d, &mut target_protos);
            continue;
        }

        // Check whether this modified/removed hunk is a pure straight-line executable edit.
        let straight_line_proto = if !old_toks.is_empty()
            && old_toks
                .iter()
                .all(|t| !is_control_or_scope_keyword(t.s) && t.start_line >= hunk.old_start && t.end_line < hunk.old_end)
            && new_toks
                .iter()
                .all(|t| !is_control_or_scope_keyword(t.s) && t.start_line >= hunk.new_start && t.end_line < hunk.new_end)
            && delimiters_balanced(&old_toks)
            && delimiters_balanced(&new_toks)
        {
            let mut single_proto: Option<usize> = None;
            let mut ok = true;
            for line in hunk.old_start..hunk.old_end {
                let line_has_tok = old_toks.iter().any(|t| t.start_line <= line && line <= t.end_line);
                if !line_has_tok {
                    continue;
                }
                let (encs, is_boundary) = enclosing_for_line(&base_protos, &base_depths, line);
                if is_boundary || encs.len() != 1 {
                    ok = false;
                    break;
                }
                let p = encs[0];
                if !base_protos[p].lines.contains_key(&line) {
                    ok = false;
                    break;
                }
                if let Some(prev) = single_proto {
                    if prev != p {
                        ok = false;
                        break;
                    }
                } else {
                    single_proto = Some(p);
                }
            }
            if ok { single_proto } else { None }
        } else {
            None
        };

        if let Some(p) = straight_line_proto {
            for line in hunk.old_start..hunk.old_end {
                if old_toks.iter().any(|t| t.start_line <= line && line <= t.end_line) {
                    target_lines.insert((p as u32, line));
                }
            }
        } else {
            for line in hunk.old_start..hunk.old_end {
                let (encs, _) = enclosing_for_line(&base_protos, &base_depths, line);
                for enc in encs {
                    let min_d = new_min_d.map_or(base_depths[enc], |d| d.min(base_depths[enc]));
                    widen_to_depth(&base_protos, &base_depths, enc, min_d, &mut target_protos);
                }
            }
        }
    }

    if target_lines.is_empty() && target_protos.is_empty() {
        Ok(FileMatch::Unchanged)
    } else {
        Ok(FileMatch::Targets {
            lines: target_lines,
            protos: target_protos,
        })
    }
}

/// Exact linear-space Myers (1986) diff returning contiguous 1-based half-open hunks.
fn myers_hunks(old: &[&str], new: &[&str]) -> Vec<Hunk> {
    let mut ops = Vec::new();
    let mut vf = Vec::new();
    let mut vb = Vec::new();
    myers_recurse(old, 0, old.len(), new, 0, new.len(), &mut vf, &mut vb, &mut ops);

    // Coalesce adjacent non-equal ops into contiguous 1-based hunks.
    let mut hunks = Vec::new();
    let mut i = 0;
    while i < ops.len() {
        if matches!(ops[i], Op::Eq) {
            i += 1;
            continue;
        }
        let mut old_start = None;
        let mut old_end = 0usize;
        let mut new_start = None;
        let mut new_end = 0usize;
        let mut cur_old = 0usize;
        let mut cur_new = 0usize;
        while i < ops.len() && !matches!(ops[i], Op::Eq) {
            match ops[i] {
                Op::Del(oi, ni) => {
                    if old_start.is_none() {
                        old_start = Some(oi);
                        cur_new = ni;
                    }
                    old_end = oi + 1;
                    cur_old = oi + 1;
                }
                Op::Ins(oi, ni) => {
                    if new_start.is_none() {
                        new_start = Some(ni);
                        cur_old = oi;
                    }
                    new_end = ni + 1;
                    cur_new = ni + 1;
                }
                Op::Eq => unreachable!(),
            }
            i += 1;
        }
        let (os, oe) = match old_start {
            Some(s) => (s, old_end),
            None => (cur_old, cur_old),
        };
        let (ns, ne) = match new_start {
            Some(s) => (s, new_end),
            None => (cur_new, cur_new),
        };
        hunks.push(Hunk {
            old_start: (os + 1) as u32,
            old_end: (oe + 1) as u32,
            new_start: (ns + 1) as u32,
            new_end: (ne + 1) as u32,
        });
    }
    hunks
}

#[derive(Clone, Copy)]
enum Op {
    Eq,
    Del(usize, usize),
    Ins(usize, usize),
}

#[allow(clippy::too_many_arguments)]
fn myers_recurse(
    old: &[&str],
    mut o0: usize,
    mut o1: usize,
    new: &[&str],
    mut n0: usize,
    mut n1: usize,
    vf: &mut Vec<isize>,
    vb: &mut Vec<isize>,
    ops: &mut Vec<Op>,
) {
    // Strip common prefix.
    while o0 < o1 && n0 < n1 && old[o0] == new[n0] {
        ops.push(Op::Eq);
        o0 += 1;
        n0 += 1;
    }
    // Strip common suffix (emit after recursive middle).
    let mut suffix = 0;
    while o0 < o1 && n0 < n1 && old[o1 - 1] == new[n1 - 1] {
        o1 -= 1;
        n1 -= 1;
        suffix += 1;
    }

    let n = o1 - o0;
    let m = n1 - n0;
    if n == 0 {
        for j in n0..n1 {
            ops.push(Op::Ins(o0, j));
        }
    } else if m == 0 {
        for i in o0..o1 {
            ops.push(Op::Del(i, n0));
        }
    } else {
        let (sx, sy, tx, ty) = middle_snake(&old[o0..o1], &new[n0..n1], vf, vb);
        myers_recurse(old, o0, o0 + sx, new, n0, n0 + sy, vf, vb, ops);
        for _ in 0..(tx - sx) {
            ops.push(Op::Eq);
        }
        myers_recurse(old, o0 + tx, o1, new, n0 + ty, n1, vf, vb, ops);
    }

    for _ in 0..suffix {
        ops.push(Op::Eq);
    }
}

/// Eugene Myers (1986) Section 4b middle-snake finder in O(N + M) space.
fn middle_snake(a: &[&str], b: &[&str], vf: &mut Vec<isize>, vb: &mut Vec<isize>) -> (usize, usize, usize, usize) {
    let n = a.len() as isize;
    let m = b.len() as isize;
    let delta = n - m;
    let odd = (delta & 1) != 0;
    let max_d = (n + m + 1) / 2;
    let offset = max_d + 1;
    let size = (2 * offset + 1) as usize;
    vf.resize(size, 0);
    vb.resize(size, 0);
    vf[(offset + 1) as usize] = 0;
    vb[(offset + 1) as usize] = 0;

    for d in 0..=max_d {
        // Forward step on diagonals k in -d..=d step 2.
        let mut k = -d;
        while k <= d {
            let down = k == -d || (k != d && vf[(offset + k - 1) as usize] < vf[(offset + k + 1) as usize]);
            let mut x = if down {
                vf[(offset + k + 1) as usize]
            } else {
                vf[(offset + k - 1) as usize] + 1
            };
            let mut y = x - k;
            let (sx, sy) = (x, y);
            while x < n && y < m && a[x as usize] == b[y as usize] {
                x += 1;
                y += 1;
            }
            vf[(offset + k) as usize] = x;
            if odd && (delta - (d - 1)..=delta + (d - 1)).contains(&k) {
                let back_k = delta - k;
                let bx = n - vb[(offset + back_k) as usize];
                if x >= bx {
                    return (sx as usize, sy as usize, x as usize, y as usize);
                }
            }
            k += 2;
        }

        // Backward step on reverse diagonals k in -d..=d step 2.
        let mut k = -d;
        while k <= d {
            let up = k == -d || (k != d && vb[(offset + k - 1) as usize] < vb[(offset + k + 1) as usize]);
            let mut u = if up {
                vb[(offset + k + 1) as usize]
            } else {
                vb[(offset + k - 1) as usize] + 1
            };
            let mut v = u - k;
            let (tu, tv) = (u, v);
            while u < n && v < m && a[(n - 1 - u) as usize] == b[(m - 1 - v) as usize] {
                u += 1;
                v += 1;
            }
            vb[(offset + k) as usize] = u;
            if !odd && (delta - d..=delta + d).contains(&k) {
                let fwd_k = delta - k;
                let fx = vf[(offset + fwd_k) as usize];
                let bx = n - u;
                if fx >= bx {
                    let sx = (n - u) as usize;
                    let sy = (m - v) as usize;
                    let tx = (n - tu) as usize;
                    let ty = (m - tv) as usize;
                    return (sx, sy, tx, ty);
                }
            }
            k += 2;
        }
    }
    unreachable!("Myers middle snake always terminates")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn myers_exact_hunks_on_edge_cases() {
        assert_eq!(myers_hunks(&[], &[]), vec![]);
        assert_eq!(myers_hunks(&["a", "b"], &["a", "b"]), vec![]);
        // Pure insertion at start, middle, end.
        assert_eq!(
            myers_hunks(&["a", "b"], &["x", "a", "b"]),
            vec![Hunk { old_start: 1, old_end: 1, new_start: 1, new_end: 2 }]
        );
        assert_eq!(
            myers_hunks(&["a", "b"], &["a", "x", "y", "b"]),
            vec![Hunk { old_start: 2, old_end: 2, new_start: 2, new_end: 4 }]
        );
        assert_eq!(
            myers_hunks(&["a", "b"], &["a", "b", "x"]),
            vec![Hunk { old_start: 3, old_end: 3, new_start: 3, new_end: 4 }]
        );
        // Pure deletion and replacement.
        assert_eq!(
            myers_hunks(&["a", "b", "c"], &["a", "c"]),
            vec![Hunk { old_start: 2, old_end: 3, new_start: 2, new_end: 2 }]
        );
        assert_eq!(
            myers_hunks(&["a", "b", "c"], &["a", "B", "c"]),
            vec![Hunk { old_start: 2, old_end: 3, new_start: 2, new_end: 3 }]
        );
    }

    #[test]
    fn lua51_comment_only_edit_is_unchanged() -> Result<()> {
        let base = "local x = 1\nlocal function f()\n\treturn x\nend\n";
        let edited = "-- header\nlocal x = 1 -- inline\nlocal function f()\n\t-- body note\n\treturn x\nend\n";
        assert_eq!(analyze_diff(base, edited)?, FileMatch::Unchanged);
        Ok(())
    }

    #[test]
    fn lua51_syntax_error_selects_whole_file() -> Result<()> {
        let base = "local function f()\n\treturn 1\nend\n";
        let broken = "local function f()\n\treturn =\nend\n";
        assert_eq!(analyze_diff(base, broken)?, FileMatch::WholeFile);
        Ok(())
    }

    #[test]
    fn lua51_straight_line_edit_in_branch_targets_exact_line() -> Result<()> {
        let base = "\
local function f(x)
\tif x == 1 then
\t\ty = 10
\tend
\treturn y
end
";
        let edited = "\
local function f(x)
\tif x == 1 then
\t\ty = 20
\tend
\treturn y
end
";
        let m = analyze_diff(base, edited)?;
        assert_eq!(
            m,
            FileMatch::Targets {
                lines: BTreeSet::from([(1, 3)]),
                protos: BTreeSet::new(),
            }
        );
        // Suite that only ran x=2 (lines 2, 5) is NOT matched; suite that ran x=1 (lines 2, 3, 5) IS.
        assert!(!m.matches_hits(&[(0, 1), (1, 2), (1, 5)]));
        assert!(m.matches_hits(&[(0, 1), (1, 2), (1, 3), (1, 5)]));
        Ok(())
    }

    #[test]
    fn lua51_added_elseif_widens_to_enclosing_function_not_uncalled_or_top_level() -> Result<()> {
        let base = "\
local function f(x)
\tif x == 1 then
\t\treturn 'a'
\tend
\treturn 'b'
end
";
        let edited = "\
local function f(x)
\tif x == 1 then
\t\treturn 'a'
\telseif x == 2 then
\t\treturn 'c'
\tend
\treturn 'b'
end
";
        let m = analyze_diff(base, edited)?;
        assert_eq!(
            m,
            FileMatch::Targets {
                lines: BTreeSet::new(),
                protos: BTreeSet::from([1]),
            }
        );
        // Suite that merely loaded the file (proto 0) is NOT selected; suite that called f(2) (proto 1) IS.
        assert!(!m.matches_hits(&[(0, 1), (0, 6)]));
        assert!(m.matches_hits(&[(0, 1), (1, 2), (1, 5)]));
        Ok(())
    }

    #[test]
    fn lua51_load_time_change_targets_top_level_chunk() -> Result<()> {
        let base = "local a = 1\nlocal function f()\n\treturn a\nend\n";
        let edited = "local a = 2\nlocal function f()\n\treturn a\nend\n";
        let m = analyze_diff(base, edited)?;
        assert!(m.matches_hits(&[(0, 1), (0, 4)]));

        // Pure top-level addition between functions also targets proto 0.
        let added = "local a = 1\nlocal function f()\n\treturn a\nend\nboot()\n";
        let m2 = analyze_diff(base, added)?;
        assert_eq!(
            m2,
            FileMatch::Targets {
                lines: BTreeSet::new(),
                protos: BTreeSet::from([0]),
            }
        );
        assert!(m2.matches_hits(&[(0, 1)]));
        Ok(())
    }

    #[test]
    fn lua51_function_split_escape_widens_to_outer_prototype() -> Result<()> {
        let base = "\
local function f()
\ta()
\tb()
end
";
        let edited = "\
local function f()
\ta()
end
top_level_side_effect()
local function g()
\tb()
end
";
        let m = analyze_diff(base, edited)?;
        // Escaped proto 1 into proto 0: must select suites that only executed proto 0!
        assert!(m.matches_hits(&[(0, 1)]));
        Ok(())
    }

    #[test]
    fn lua51_same_line_closures_have_exact_parent_not_sibling() -> Result<()> {
        let base = "\
local a, b = function() return 1 end, function() return 2 end
local function c()
\treturn b()
end
";
        let protos = bytecode::prototypes(base)?;
        assert_eq!(protos.len(), 4);
        assert_eq!(protos[0].parent, None);
        assert_eq!(protos[1].parent, Some(0));
        assert_eq!(protos[2].parent, Some(0));
        assert_eq!(protos[3].parent, Some(0));
        // Empty function body still executes on its `end` line in Lua 5.1.
        let empty = "local function e()\nend\n";
        let ep = bytecode::prototypes(empty)?;
        assert_eq!(ep.len(), 2);
        assert!(ep[1].lines.contains_key(&2));
        Ok(())
    }

    #[test]
    fn lua51_multiline_string_and_uninitialized_local_widen_to_enclosing() -> Result<()> {
        let base = "\
local function f()
\tlocal x
\tlocal s = [[
hello
world
]]
\treturn s, x
end
";
        let edited_str = base.replace("hello", "hi");
        let m1 = analyze_diff(base, &edited_str)?;
        assert!(m1.matches_hits(&[(1, 3), (1, 7)]));
        assert!(!m1.matches_hits(&[(0, 1)]));

        let removed_local = base.replace("\tlocal x\n", "");
        let m2 = analyze_diff(base, &removed_local)?;
        assert!(m2.matches_hits(&[(1, 3), (1, 7)]));
        assert!(!m2.matches_hits(&[(0, 1)]));
        Ok(())
    }
}
