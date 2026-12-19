//! Environment discovery (game folder, LocalAppData, checkout root) and below-normal priority setup.
use anyhow::{Context, Result, bail};
use std::path::{Path, PathBuf};

pub fn local_app_data() -> PathBuf {
    std::env::var_os("LOCALAPPDATA")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."))
}

pub fn home_dir() -> PathBuf {
    local_app_data().join("wow-companion")
}

fn addons_dir() -> Option<PathBuf> {
    wow_companion_settings::Settings::read().ok()?.get("addons").map(PathBuf::from)
}

pub fn client_dir() -> Option<PathBuf> {
    wow_companion_settings::client_dir(&addons_dir()?).map(Path::to_path_buf)
}

pub fn need_client_dir() -> Result<PathBuf> {
    client_dir().with_context(|| {
        format!(
            "the game's folder is not set: choose it in the setup window ({})",
            home_dir().join("settings.toml").display()
        )
    })
}

pub fn installed_build() -> Result<wc_casc::Build> {
    let addons = addons_dir().context("choose the game folder in setup")?;
    let root = wow_companion_settings::game_root(&addons).context("invalid AddOns directory")?;
    wc_casc::Build::read(root)
}

pub fn storage() -> Result<wc_casc::Storage> {
    installed_build()?.open()
}

/// Find the checkout root holding `addon/` and `crates/`.
pub fn checkout_root() -> Result<PathBuf> {
    if let Ok(p) = std::env::var("WC_CHECKOUT") {
        let pb = PathBuf::from(p);
        if pb.join("addon").is_dir() {
            return Ok(pb);
        }
    }
    if let Ok(cwd) = std::env::current_dir() {
        for anc in cwd.ancestors() {
            if anc.join("addon").is_dir() && anc.join("crates").is_dir() {
                return Ok(anc.to_path_buf());
            }
        }
    }
    let manifest = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
    if let Some(root) = manifest.parent().and_then(Path::parent) {
        if root.join("addon").is_dir() {
            return Ok(root.to_path_buf());
        }
    }
    bail!("cannot locate repository checkout root holding addon/ and crates/")
}

/// Resolve the main checkout root (following a worktree's `.git` file if needed), read-only for `player/`.
pub fn main_checkout_root(root: &Path) -> PathBuf {
    let dotgit = root.join(".git");
    if !dotgit.is_file() {
        return root.to_path_buf();
    }
    let Ok(text) = std::fs::read_to_string(&dotgit) else {
        return root.to_path_buf();
    };
    let Some(rest) = text.strip_prefix("gitdir:") else {
        return root.to_path_buf();
    };
    let mut gitdir = root.join(rest.trim());
    let common = gitdir.join("commondir");
    let alternates = gitdir.join("objects").join("info").join("alternates");
    if let Ok(ctext) = std::fs::read_to_string(&common) {
        gitdir = gitdir.join(ctext.trim());
    } else if let Some(objects) = std::fs::read_to_string(&alternates).ok().and_then(|a| a.lines().next().map(PathBuf::from)) {
        // a repository borrowing another's objects (wc-dev plant's overlay): that one's checkout
        gitdir = objects.parent().map(Path::to_path_buf).unwrap_or(gitdir);
    }
    let canonical = std::fs::canonicalize(&gitdir).unwrap_or(gitdir);
    canonical
        .parent()
        .map(Path::to_path_buf)
        .unwrap_or_else(|| root.to_path_buf())
}

/// The player data folder (`player/` in this checkout or main checkout).
pub fn player_data_dir(root: &Path) -> PathBuf {
    let own = root.join("player");
    if own.is_dir() {
        return own;
    }
    main_checkout_root(root).join("player")
}

#[test]
fn worktree_player_data() -> std::io::Result<()> {
    use std::fs;
    let root = std::env::temp_dir().join(format!("wc-nav-worktree-{}", std::process::id()));
    fs::create_dir(&root)?;
    let git = root.join(".git/worktrees/w");
    let wt = root.join("worktrees/w");
    fs::create_dir_all(&git)?;
    fs::create_dir_all(&wt)?;
    fs::write(git.join("commondir"), "../..\n")?;
    fs::write(wt.join(".git"), "gitdir: ../../.git/worktrees/w\n")?;
    let data = root.join("player");
    fs::create_dir(&data)?;
    fs::write(data.join("profile.md"), "terms")?;
    assert_eq!(player_data_dir(&root), data);
    assert_eq!(player_data_dir(&wt).canonicalize()?, data.canonicalize()?);
    assert_eq!(fs::read(player_data_dir(&wt).join("profile.md"))?, b"terms");
    fs::create_dir(wt.join("player"))?;
    assert_eq!(player_data_dir(&wt), wt.join("player"));
    fs::remove_dir_all(root)
}

/// Set process priority to BELOW_NORMAL_PRIORITY_CLASS so background bakes never starve WoW.
pub fn set_below_normal_priority() {
    #[cfg(windows)]
    {
        const BELOW_NORMAL_PRIORITY_CLASS: u32 = 0x0000_4000;
        #[link(name = "kernel32")]
        unsafe extern "system" {
            fn GetCurrentProcess() -> *mut std::ffi::c_void;
            fn SetPriorityClass(h_process: *mut std::ffi::c_void, dw_priority_class: u32) -> i32;
        }
        unsafe {
            let _ = SetPriorityClass(GetCurrentProcess(), BELOW_NORMAL_PRIORITY_CLASS);
        }
    }
}

/// Number of logical CPUs allowed by the current process affinity mask / Job Object.
pub fn allowed_cpus() -> usize {
    #[cfg(windows)]
    {
        #[link(name = "kernel32")]
        unsafe extern "system" {
            fn GetCurrentProcess() -> *mut std::ffi::c_void;
            fn GetProcessAffinityMask(
                h_process: *mut std::ffi::c_void,
                lp_process_affinity_mask: *mut usize,
                lp_system_affinity_mask: *mut usize,
            ) -> i32;
        }
        let mut proc_mask: usize = 0;
        let mut sys_mask: usize = 0;
        let ok = unsafe {
            GetProcessAffinityMask(GetCurrentProcess(), &mut proc_mask, &mut sys_mask)
        };
        if ok != 0 {
            let n = proc_mask.count_ones() as usize;
            if n > 0 {
                return n;
            }
        }
    }
    std::thread::available_parallelism()
        .map(|n| n.get())
        .unwrap_or(1)
}
