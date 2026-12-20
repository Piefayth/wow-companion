//! Count startup frames on the saved game. The compiler binds each exception to
//! a local function declaration, independent of aliases and protected calls.
use super::{Result, check_diagnostics, login, pack, script, with_session};
use std::{
    cell::Cell,
    ffi::{CString, c_char, c_int},
    path::PathBuf,
};
use wowsim_core::{lua_ffi::lua_State, vm::Simulator};

const PER_MS: f64 = super::PER_MS as f64;

#[repr(C)]
struct Slice {
    source: *const c_char,
    name: *const c_char,
    work: Cell<f64>,
    definitions: Cell<c_int>,
}

unsafe extern "C" {
    fn wowsim_slices(l: *mut lua_State, slices: *const Slice, count: c_int);
    fn wowsim_frame(l: *mut lua_State) -> f64;
}

fn known() -> Result<Vec<(CString, CString)>> {
    include_str!("../../../../../tools/slice_known.txt")
        .lines()
        .filter(|line| !line.is_empty() && !line.starts_with('#'))
        .map(|line| {
            let (key, _) = line
                .split_once("  ")
                .ok_or("missing reason in slice_known.txt")?;
            let (source, name) = key
                .split_once(' ')
                .ok_or("missing function in slice_known.txt")?;
            Ok((CString::new(format!("@{source}"))?, CString::new(name)?))
        })
        .collect()
}

pub(super) fn run(
    pack: &pack::Pack,
    frames: usize,
    saves: &[PathBuf],
    build: Option<&str>,
) -> Result<()> {
    let symbols = known()?;
    let slots: Vec<_> = symbols
        .iter()
        .map(|(source, name)| Slice {
            source: source.as_ptr(),
            name: name.as_ptr(),
            work: Cell::new(0.),
            definitions: Cell::new(0),
        })
        .collect();
    let count = u16::try_from(slots.len())?;
    with_session(pack, |session| {
        wowsim_core::offline::public_player(session.sim)?;
        // SAFETY: slots and strings outlive this VM, including its boot snapshot.
        // The single-threaded interpreter only writes the two Cell fields.
        unsafe { wowsim_slices(session.sim.raw_state(), slots.as_ptr(), count.into()) };
        // Count the very first update after PLAYER_ENTERING_WORLD.
        login(session, true, saves, build, Some(0))?;
        let budget = script(
            session,
            r#"assert(C_AddOns.IsAddOnLoaded("Harvest_Archive"), "archive not loaded")
               return WC.SLICE + WC.UNIT"#,
        )?
        .as_f64()
        .ok_or("missing scheduler budget")?;
        measure(session.sim, frames, &slots, budget)?;
        for (slot, (source, name)) in slots.iter().zip(&symbols) {
            let key = format!("{} {}", source.to_string_lossy(), name.to_string_lossy());
            let definitions = slot.definitions.get();
            if definitions != 1 {
                return Err(
                    format!("{key}: expected one local function, found {definitions}").into(),
                );
            }
            println!("{key}: {:.2} ms total", slot.work.get() / PER_MS);
        }
        check_diagnostics(session)
    })
}

fn measure(sim: &mut Simulator, frames: usize, slots: &[Slice], budget: f64) -> Result<()> {
    let limit = budget * PER_MS;
    let mut over = 0;
    let mut failed = 0;
    let mut worst = (0., 1);
    let mut previous = 0.;
    let l = sim.raw_state();
    unsafe { wowsim_frame(l) };
    let start = sim.snapshot();
    let mut work = Vec::new();
    for frame in 1..=frames {
        sim.tick(1. / 60.)?;
        let outside = unsafe { wowsim_frame(l) };
        let listed: f64 = slots.iter().map(|s| s.work.get()).sum();
        let total = outside + listed - previous;
        work.push(total);
        previous = listed;
        if total > worst.0 {
            worst = (total, frame);
        }
        if total > limit {
            over += 1;
        }
        if outside > limit {
            failed += 1;
            println!(
                "frame {frame}: {:.2} ms, {:.2} ms outside named work",
                total / PER_MS,
                outside / PER_MS
            );
        }
    }
    // Replay with the normal counter. Every instruction must be accounted for once.
    sim.restore(&start);
    unsafe { wowsim_slices(l, std::ptr::null(), 0) };
    for (index, total) in work.into_iter().enumerate() {
        sim.tick(1. / 60.)?;
        let plain = unsafe { wowsim_frame(l) };
        if total != plain {
            return Err(format!(
                "frame {}: {total} instructions, replay counted {plain}",
                index + 1
            )
            .into());
        }
    }
    println!(
        "{frames} frames, {over} over {budget:.2} ms, {failed} outside named work, worst {:.2} ms (frame {})",
        worst.0 / PER_MS,
        worst.1
    );
    if failed != 0 {
        return Err(format!("{failed} frames over the slice outside tools/slice_known.txt").into());
    }
    Ok(())
}

#[test]
fn declarations_survive_aliases_and_pcall_but_do_not_match_other_files() -> Result<()> {
    let slot = Slice {
        source: c"@A.lua".as_ptr(),
        name: c"known".as_ptr(),
        work: Cell::new(0.),
        definitions: Cell::new(0),
    };
    let mut sim = wowsim_core::pack::load_headless(Default::default())?;
    let l = sim.raw_state();
    // SAFETY: the slot outlives the VM and both names are static.
    unsafe { wowsim_slices(l, &slot, 1) };
    let source = r#"
        local function inner() local n=0 for i=1,100 do n=n+i end return n end
        local function known() local n=inner() return n end
        alias=known
    "#;
    sim.exec_named(source, "@A.lua")?;
    unsafe { wowsim_frame(l) };
    sim.exec_host("assert(pcall(alias))", "@call")?;
    assert_eq!(unsafe { wowsim_frame(l) }, 0.);
    let named = slot.work.take();
    assert!(named > 0.);
    sim.exec_named(source, "@B.lua")?;
    unsafe { wowsim_frame(l) };
    sim.exec_host("assert(pcall(alias))", "@call")?;
    assert_eq!(unsafe { wowsim_frame(l) }, named);
    assert_eq!(slot.work.get(), 0.);
    assert_eq!(slot.definitions.get(), 1);
    Ok(())
}
