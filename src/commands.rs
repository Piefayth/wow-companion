//! The command line: every command is one value (its name, its arguments, what it does, and
//! the function that runs it), and both `main`'s dispatch and the usage text read this table.
//! A command can have several forms, one entry each; the first whose `run` takes the
//! arguments runs.

use std::{io, path::{Path, PathBuf}};

use wow_companion_settings::Settings;
use wow_companion_voice as voice;

use crate::conversation::Mode;
use crate::{agent, backups, context, doctor, hook, install, lifecycle, requests, restart, strip, watcher};

type Run = fn(&[String]) -> Option<io::Result<()>>;

struct Command {
    name: &'static str,
    args: &'static str,
    help: &'static str,
    run: Run,
}

const fn command(name: &'static str, args: &'static str, help: &'static str, run: Run) -> Command {
    Command { name, args, help, run }
}

/// The AddOns folder: the one given, else the settings' (the setup window writes it).
fn addons(given: Option<&String>) -> io::Result<PathBuf> {
    given.map(PathBuf::from).or_else(|| Settings::load().get("addons").map(PathBuf::from)).ok_or_else(|| {
        io::Error::other("no AddOns folder set: run wow-companion-setup, or give it after the command")
    })
}

/// The words after a conversation, joined: None when there are none.
fn words(rest: &[String]) -> Option<String> {
    (!rest.is_empty()).then(|| rest.join(" "))
}

const COMMANDS: &[Command] = &[
    command("install", "<AddOns>", "lay down the companion's addons and its slots", |a| match a {
        [addons] => Some(install::install(Path::new(addons))),
        _ => None,
    }),
    command("loaded", "[AddOns]", "whether the running game has loaded the last install", |a| match a {
        [] | [_] => Some(addons(a.first()).and_then(|addons| install::loaded(&addons))),
        _ => None,
    }),
    command("run", "[AddOns] [options]", "the whole thing: options given win over the settings file's", |a| Some(crate::run::run(a))),
    command("start", "", "the watcher: wake with WoW, hidden, with a tray icon", |a| a.is_empty().then(watcher::start)),
    command(watcher::WATCH, "", "the watcher itself, which `start` runs from a copy", |a| a.is_empty().then(watcher::serve)),
    command(watcher::GAME_EXIT, "", "prepare the stream for the next game after WoW closes", |a| {
        a.is_empty().then(|| {
            let settings = Settings::read()?;
            if settings.get("agent") != Some(wow_companion_settings::AGENT_OFF)
                && let Some(path) = settings.get("addons")
            {
                let addons = Path::new(path);
                crate::stream::maintain(addons, || context::stream_build(addons))?;
            }
            Ok(())
        })
    }),
    command("stop", "", "end the companion and the watcher cleanly", |a| a.is_empty().then(lifecycle::stop)),
    command("restart", "", "ask the running companion and watcher to move onto the newest build once idle", |a| {
        a.is_empty().then(restart::request_restart)
    }),
    command("doctor", "[AddOns]", "every link of the chain, checked", |a| match a {
        [] | [_] => Some(addons(a.first()).and_then(|addons| doctor::run(&addons))),
        _ => None,
    }),
    command("data-home", "[<folder> | --default]", "show or move the unified player data home (outside the program folder, off C: when configured)", |a| {
        crate::data::command(a).map(|result| {
            if result? {
                install::rebuild_modules(None)?;
            }
            Ok(())
        })
    }),
    command("mcp", "", "serve game, research and live draft tools over stdio", |a| a.is_empty().then(crate::mcp::serve)),
    command("mcp", "--dev", "serve developer engineering tools over stdio (dev conversations and repo agents only)", |a| {
        matches!(a, [flag] if flag == "--dev").then(crate::mcp::serve_dev)
    }),
    command("dev-permission", "", "exit 0 when developer execution is allowed for this environment", |a| {
        a.is_empty().then(|| Settings::read().and_then(|s| Mode::Dev.require(&s)))
    }),
    command("items", "[--] <id|name>... | compare | summary | list | pack | snapshot | effects | resolve | availability | table-path | build | bake-build", "Forever item facts, stats, comparisons, pack and client DB2 tables", |a| {
        Some(crate::items::command(a))
    }),
    command("auctions", "fetch | tick | gone <id|name>... [--house H] [--hours N] | status | last | test", "Blizzard Auction House snapshots, demand and departures", |a| {
        Some(crate::auctions::command(a))
    }),
    command("quest-requirements", "ID ...", "quest prerequisites published by Blizzard", |a| {
        (!a.is_empty()).then(|| crate::auctions::quest_requirements(a))
    }),
    command("audit", "[--minutes N] [--slot NAME] [--grep TEXT]", "merge game and PC audit timelines", |a| Some(crate::diagnostics::audit(a))),
    command("chatshot", "IMAGE NAME [X0 Y0 X1 Y1] [--max WIDTH]", "prepare a chat texture and print its markup", |a| Some(crate::chatshot::command(a))),
    command("perf", "[report | startup | reset | plans | bench]", "read live Lua timings", |a| Some(crate::diagnostics::perf(a))),
    command("triage", "[--live] [--sv-only] [--sv-dir DIR] [--json]", "inspect the daemon, saves and live diagnostics", |a| {
        Some(Mode::Dev.require(&Settings::load()).and_then(|()| crate::diagnostics::triage(a)).map(|text| println!("{text}")))
    }),
    command("hairlines", "[--keep shot.png]", "measure the live game's one-pixel borders and dividers", |a| Some(crate::diagnostics::hairlines(a))),
    command("houselog", "[visits] [--unanswered]", "inspect saved auction house visits", |a| Some(crate::diagnostics::houselog(a))),
    command("taint-audit", "[--read] [--grep TEXT] [--out FILE]", "inspect game values written by addons", |a| Some(crate::diagnostics::taint(a))),
    command("recipes", "recipe | uses | makes | item NAME_OR_ID | catalogue", "recipes, teachers, vendors and item requirements", |a| Some(crate::recipes::command(a))),
    command("harvest", "[ACTION [ID ... | CHARACTER]] | snapshot [DIR | LAST_CHUNK | -]", "personal observations, quest history and verified journal exports", |a| Some(crate::harvest_report::command(a))),
    command("harvest-upload", "", "upload pending chunks for the selected installation", |a| a.is_empty().then(crate::harvest::upload)),
    command("harvest-pull", "[--dest DIR] [--env FILE]", "download new inbox objects", |a| Some(crate::harvest::pull(a))),
    command("harvest-archive", "status | build", "verify or compile the private journal archive", |a| match a {
        [mode] => Some(crate::mcp::dev::archive(mode)),
        _ => None,
    }),
    command("feedback", "bug|suggestion|other TITLE [--body TEXT | --file PATH]", "submit a report to the developer", |a| Some(crate::harvest::feedback(a))),
    command("combatlog", "read | status | creature NAME_OR_ID", "index logs or read creature health and spells", |a| Some(crate::combatlog::command(a))),
    command("availability", "", "publish item availability from EG Link and client recipes", |args| args.is_empty().then(crate::availability::bake)),
    command("market", "sales [house] [n] | gaps [n] | dips [house] | board [house] [--top N] [--items ID]... | history <id|name>... [--house H]", "offline auction house scans, board, dips, gaps and item history", |a| {
        Some(crate::market_report::command(a))
    }),
    command("plan", "PROFESSION TARGET [CRAFT ...] [--errands FILE] [--plan NAME] [--after PLAN]", "live profession plan and errands", |a| Some(crate::plan::command(a))),
    command("farm", "[LEVEL] [--zone TEXT] [--character NAME] [--band N] [--top N] [--sort per_kill|corpses] | mob NAME_OR_ID | sources [ITEM] [--days N]", "rank solo kills and trace auction items to sources", |a| Some(crate::farm::command(a))),
    command("journal", "ACTION [SUBJECT] [--of NAME] [options]", "research beliefs, questions, predictions and scores", |a| Some(crate::journal::command(a))),
    command("crafts", "[house] [--skill NAME] [--rank LO-HI] [--min-demand N] [--known] [--sort COLUMN] [--stdout]", "every client craft priced at an auction house with demand and margins", |a| {
        Some(crate::crafts::command(a))
    }),
    command("follow-ups", "<ticket>", "pick up queued player messages for the calling launch", |a| match a {
        [ticket] => Some(crate::turn::followups::command(ticket)),
        _ => None,
    }),
    command("chat-draft", "<conversation> [--append] [--file <path>] | <conversation> --clear", "preview Chat text during a running request", |a| crate::turn::draft::command(a, crate::turn::draft::Chat)),
    command("panel-draft", "<conversation> [--add] [--file <path>] [--title <text>] [--lead <text>] [--to <address>] [--part <name>] | <conversation> --clear", "preview a page, append sections or update its header", |a| crate::turn::draft::command(a, crate::turn::draft::Panel)),
    command("tell", "<conversation> <text>", "a typed request to the running companion, from Dev", |a| match a {
        [slot, rest @ ..] => words(rest).map(|w| crate::typed::tell(crate::jobs::Sender::Dev, slot, &w)),
        _ => None,
    }),
    command("note", "<conversation> <text>", "the same, from the companion's own tools", |a| match a {
        [slot, rest @ ..] => words(rest).map(|w| crate::typed::tell(crate::jobs::Sender::Companion, slot, &w)),
        _ => None,
    }),
    command("ponder", "<conversation> <text>", "the same, its run beginning with the conversation's thinking time", |a| match a {
        [slot, rest @ ..] => words(rest).map(|w| crate::typed::tell(crate::jobs::Sender::Think, slot, &w)),
        _ => None,
    }),
    command("think", "<AddOns> <text> [keep]", "the agent's answer, sent nowhere (keep: a folder for its stream and answer.json)", |a| match a {
        [addons, spoken] => Some(requests::think(Path::new(addons), spoken, None)),
        [addons, spoken, keep] => Some(requests::think(Path::new(addons), spoken, Some(Path::new(keep)))),
        _ => None,
    }),
    command("reflect", "<conversation> <said> [think model] [turn model]", "thinking time, then the turn, by hand with no job in the game", |a| match a {
        [slot, said, models @ ..] if models.len() <= 2 => {
            let addons = Settings::load().get("addons").map(PathBuf::from).unwrap_or_default();
            let model = |n: usize| models.get(n).map(String::as_str).filter(|m| !m.is_empty());
            Some(agent::reflect(slot, &agent::setup(&addons), said, model(0), model(1)))
        }
        _ => None,
    }),
    command("context", "<AddOns> <out>", "bars, bindings, macros, spellbook", |a| match a {
        [addons, out] => Some(context::pull(Path::new(addons), "context", Path::new(out))),
        _ => None,
    }),
    command("context", "<AddOns>", "what the agent and the speech engine are given", |a| match a {
        [addons] => {
            let addons = Path::new(addons);
            println!("{}", context::agent_context(addons).unwrap_or_else(|| "no context yet".into()));
            println!("\n-- vocabulary: {}", context::vocabulary(addons).join(", "));
            Some(Ok(()))
        }
        _ => None,
    }),
    command("strip", "[--watch <s> <file> <id> | --chat | --look <item ID> ... | --send <lua>]", "the data strip: what it shows now, or an agent's reader", |a| {
        Some(strip::command(a))
    }),
    command("dev-load", "<worktree> [--restore | --preview <id> <previous> <lease-seconds>] | --renew/--release <id>", "run changed addon files, restore installed files, or lend changes to a preview", |a| match a {
        [op, id] if op == "--renew" || op == "--release" => Some(crate::dev_load::lease(id, op == "--release")),
        [worktree] => Some(crate::dev_load::command(Path::new(worktree), crate::dev_load::Mode::Load)),
        [worktree, flag] if flag == "--restore" => Some(crate::dev_load::command(Path::new(worktree), crate::dev_load::Mode::Restore)),
        [worktree, flag, id, previous, seconds] if flag == "--preview" => Some(crate::dev_load::command(Path::new(worktree),
            crate::dev_load::Mode::Preview { id, previous, seconds: seconds.parse().ok().filter(|s| *s > 0)? })),
        _ => None,
    }),
    command("sim-stream", "[dir]", "WoWSim FSB2 frames on stdin/stdout, or a font bank under dir", |a| match a {
        [] => Some(crate::stream::sim_frames()),
        [dir] => {
            let mut seen = crate::turn::draft::Seen::default();
            Some(crate::stream::sim_stream(Path::new(dir), |stream| crate::turn::draft::sim_carry(&mut seen, stream)))
        },
        _ => None,
    }),
    command("restore-save", "[file]", "the newest good copy of the save file back, game closed", |a| match a {
        [] | [_] => Some(addons(None).and_then(|addons| backups::restore(&addons, a.first().map(Path::new)))),
        _ => None,
    }),
    command("hook", "<background|fetch|follow-ups|stop|precompact>", "the agents' Claude Code hooks", |a| match a {
        [what] if what == "background" => Some(hook::background()),
        [what] if what == "follow-ups" => Some(hook::followups()),
        [what] if what == "fetch" => Some(hook::fetch()),
        [what] if what == "stop" => Some(hook::stop()),
        [what] if what == "precompact" => Some(hook::precompact()),
        _ => None,
    }),
    command("engine-hook", "<engine> <args>...", "the hooks another agent CLI's runs call (src/agent/engine.rs)", |a| match a {
        [engine, args @ ..] => Some(agent::engine::hook(engine, args)),
        _ => None,
    }),
    command("video", "<words>", "the video over the game", |a| (!a.is_empty()).then(|| video(a))),
    command("video-window", "", "the video's own window (the video command starts it)", |a| a.is_empty().then(video_window)),
    command("pads", "", "list HID devices", |a| a.is_empty().then(wow_companion_pad::list)),
    command("pads", "<vid:pid>", "one pad's buttons going down and up", |a| match a {
        [id] => Some(wow_companion_pad::watch(id)),
        _ => None,
    }),
    command("buzz", "", "rumble the chosen pad", |a| {
        a.is_empty().then(|| match Settings::load().get("pad") {
            Some(id) => wow_companion_pad::buzz(id),
            None => Err(io::Error::other("no controller chosen: pick it in the setup window")),
        })
    }),
    command("mics", "", "list input devices", |a| a.is_empty().then(voice::microphones)),
    command("speakers", "", "list output devices", |a| a.is_empty().then(voice::speakers)),
    command("formats", "<mic>", "the formats a mic offers", |a| match a {
        [fragment] => Some(voice::formats(fragment)),
        _ => None,
    }),
    command("miccheck", "<mic> [wake]", "record from a mic and say what came", |a| match a {
        [fragment] => Some(voice::miccheck(Some(fragment), None)),
        [fragment, wake] => Some(voice::miccheck(Some(fragment), Some(wake))),
        _ => None,
    }),
    command("reconnect", "[mic]", "reconnect a Bluetooth mic in place", |a| match a {
        [] => Some(voice::reconnect(Settings::load().get("mic"))),
        [mic] => Some(voice::reconnect(Some(mic.as_str()))),
        _ => None,
    }),
    command("voice", "[options]", "hold the button and speak", |a| Some(Settings::read().and_then(|file| {
        voice::Roster::read(&file).publish();
        voice::listen(&crate::run::with_settings(a, &file), |_| Ok(()), |event| {
            if let voice::Event::Log(text) = event { println!("{text}"); }
            Ok(())
        })
    }))),
    command("transcribe", "<model> <clip.wav>", "Whisper alone on a recorded clip, timed", |a| match a {
        [model, wav] => Some(voice::transcribe_file(Path::new(model), Path::new(wav))),
        _ => None,
    }),
    command("transcribe-stream", "<model folder> <clip.wav>", "the streaming engine on a clip at the pace of speech", |a| match a {
        [folder, wav] => {
            let vocabulary = Settings::load().get("addons").map(|addons| context::vocabulary(Path::new(&addons))).unwrap_or_default();
            Some(voice::transcribe_stream_file(Path::new(folder), Path::new(wav), &vocabulary))
        }
        _ => None,
    }),
];

const OPTIONS: &str = "options: speech=<whisper|streaming|none> model=<file> stream_model=<folder> talk=<byte:mask|vk:0x.. NAME> mic=<name> cue=<name> volume=<0..1>";

#[cfg(windows)]
fn video(words: &[String]) -> io::Result<()> {
    crate::video::command(words)
}
#[cfg(windows)]
fn video_window() -> io::Result<()> {
    crate::video::window()
}
#[cfg(not(windows))]
fn video(_: &[String]) -> io::Result<()> {
    Err(io::Error::other("the video runs on Windows only"))
}
#[cfg(not(windows))]
fn video_window() -> io::Result<()> {
    video(&[])
}

/// Runs the command `args` names; None when no form of it takes them.
pub(crate) fn dispatch(args: &[String]) -> Option<io::Result<()>> {
    let (name, rest) = args.split_first()?;
    COMMANDS.iter().filter(|c| c.name == name).find_map(|c| (c.run)(rest))
}

/// The usage text for commands available to this caller.
pub(crate) fn usage() -> String {
    usage_for(Mode::caller(&Settings::load()))
}

fn usage_for(mode: Mode) -> String {
    let required = |c: &Command| match c.name {
        "dev-load" => Mode::Live,
        "hairlines" | "triage" | "sim-stream" | "harvest-archive" | "harvest-pull" => Mode::Dev,
        "mcp" if c.args == "--dev" => Mode::Dev,
        _ => Mode::Player,
    };
    let forms: Vec<_> = COMMANDS.iter().filter(|c| mode >= required(c))
        .map(|c| (format!("{} {}", c.name, c.args).trim_end().to_string(), c.help)).collect();
    let width = forms.iter().map(|(form, _)| form.len()).max().unwrap_or(0);
    let mut out = String::from("usage: wow-companion <command> [args]\n");
    for (form, help) in forms {
        out += &format!("  {form:width$}  {help}\n");
    }
    out + "    " + OPTIONS
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_form_is_in_the_developers_usage() {
        let usage = usage_for(Mode::Live);
        for c in COMMANDS {
            assert!(usage.contains(&format!("  {} {}", c.name, c.args).trim_end().to_string()), "{} missing", c.name);
        }
    }

    #[test]
    fn a_form_that_does_not_fit_is_no_command() {
        assert!(dispatch(&["nothing".into()]).is_none());
        assert!(dispatch(&["install".into()]).is_none());
        assert!(dispatch(&["tell".into(), "main".into()]).is_none());
    }
}
