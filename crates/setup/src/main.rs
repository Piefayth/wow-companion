//! The companion's settings window: everything `wow-companion run` needs, picked by
//! looking and pressing instead of typed as arguments. It writes the settings file
//! (crates/settings) and can run `doctor` against it. Day to day the companion
//! stays in the game; this is for the first run and for changing hardware.
#![windows_subsystem = "windows"]

mod game;
mod look;
mod models;
mod python;

use std::{
    os::windows::process::CommandExt,
    path::{Path, PathBuf},
    process::Command,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, AtomicU32, Ordering},
    },
    thread,
    time::{Duration, Instant, SystemTime},
};

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use eframe::egui::{self, RichText};
use look::Status;
use wow_companion_pad as pad;
use wow_companion_settings::{AGENT_OFF, Settings, blizzard, changes::Changes, harvest as harvest_settings, platform};

/// Child processes (claude, the companion, tasklist) open no console window.
const NO_WINDOW: u32 = 0x0800_0000;

/// The agent models offered, as Claude Code's aliases, with what each is for.
/// Which ones this account may use is checked when the window opens.
const AGENT_MODELS: &[(&str, &str, &str)] = &[
    ("opus", "Opus", "the default: the most careful with your addons"),
    ("fable", "Fable", "the newest family"),
    ("sonnet", "Sonnet", "faster, a little less careful"),
    ("haiku", "Haiku", "fastest, for simple asks"),
];

fn main() -> eframe::Result<()> {
    // what "Start with Windows" runs: start the watcher with no window at all
    // (this exe has none; wow-companion.exe would flash a console), then leave
    if std::env::args().any(|arg| arg == "--start") {
        start_watcher();
        return Ok(());
    }
    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_inner_size([720.0, 860.0])
            .with_min_inner_size([560.0, 480.0])
            .with_title(format!("WoW Companion settings ({})", wow_companion_settings::VERSION)),
        ..Default::default()
    };
    eframe::run_native(
        "WoW Companion settings",
        options,
        Box::new(|cc| {
            look::apply(&cc.egui_ctx);
            Ok(Box::new(Setup::new()))
        }),
    )
}

struct Setup {
    /// The file as this window last read or wrote it, and when it was modified.
    /// The file is the truth: the window shows what it says and writes only
    /// what the player changes here, so an edit made elsewhere while the window
    /// is open (by hand, by another window) is never written over.
    settings: Settings,
    file_modified: Option<SystemTime>,
    /// the game folder as the player named it (the client folder, or the one holding
    /// `_forever_`); `addons`, the setting, is its client's Interface\AddOns
    game: String,
    addons: String,
    model: String,
    pad: String,
    mic: String,
    agent: String,
    /// `cpu` when the player chose the CPU build
    engine: String,
    /// `whisper`, `streaming` or `none` (unset is none: requests are typed), and
    /// the streaming model's folder
    speech: String,
    stream_model: String,
    /// the Forever clients Battle.net records (game.rs)
    found_games: Vec<String>,
    models: Vec<String>,
    /// a model file typed by hand, outside the folders searched
    other_model: bool,
    pads: Vec<(u16, u16, String)>,
    mics: Vec<String>,
    meter: Meter,
    /// Claude Code's `claude` command, None when it is not on PATH
    claude: Option<Claude>,
    /// Optional extra agent CLIs (`codex`, `agy`) on PATH, probed off the UI thread
    extra_clis: Arc<Mutex<ExtraClis>>,
    /// alias -> None while checking, Some(Ok) usable, Some(Err(why)) not
    agents: Arc<Mutex<Vec<(&'static str, Option<Result<(), String>>)>>>,
    /// output of doctor or the last save
    report: Arc<Mutex<String>>,
    /// the try-it test: what it is doing, and what it heard
    talk: Arc<Mutex<Talk>>,
    /// the talk button (set on the game's settings page), read on its own thread
    held_on_pad: Arc<AtomicBool>,
    /// the pad and its `talk` setting, as the file has them
    pad_target: Arc<Mutex<(String, Option<String>)>>,
    /// the companion listens to the same button; then the pad does not record here
    companion_running: bool,
    /// whether the hold (pad or mouse) was down last frame
    was_held: bool,
    saved: bool,
    download: Arc<Mutex<models::Download>>,
    cancel: Arc<AtomicBool>,
    /// what uninstall would remove, looked up when that section opens
    changes: Option<Changes>,
    remove_agent_addons: bool,
    confirm_uninstall: bool,
    uninstalled: Option<Vec<String>>,
    /// the game and the companion running, when the changes were looked up
    running: (bool, bool),
    /// "Start with Windows", as the system has it
    autostart: bool,
    /// what the watcher says (waiting, listening, paused...), None if none runs
    watcher: Option<String>,
    /// when the companion's state was last looked at
    looked: Instant,
    /// the agents' Python and their tools' packages
    python: Arc<Mutex<python::Python>>,
    /// Blizzard's API client as blizzard.toml last had it, and as edited here
    blizzard: Settings,
    client_id: String,
    client_secret: String,
    region: String,
    ruleset: String,
    /// the region the game's Config.wtf names, and the AddOns folder it was read for
    game_region: (String, Option<&'static str>),
    auction_test: AuctionCheck,
    /// Harvest sharing token as harvest.toml last had it, and as edited here
    harvest_token: String,
    saved_harvest_token: String,
}

#[derive(Default)]
struct AuctionCheck {
    client: Settings,
    result: Arc<Mutex<AuctionTest>>,
}

impl AuctionCheck {
    fn for_client(&mut self, client: &Settings) -> &Arc<Mutex<AuctionTest>> {
        if self.client != *client {
            self.client = client.clone();
            self.result = Arc::default();
        }
        &self.result
    }
}

/// The auction data's Test: one snapshot fetched by tools/auctions.py.
#[derive(Clone, Default)]
enum AuctionTest {
    #[default]
    Idle,
    Running,
    /// whether it worked, and what it said
    Done(bool, String),
}

#[derive(Clone, Default)]
enum Talk {
    #[default]
    Idle,
    Listening(Instant),
    Transcribing,
    /// `device`: the graphics card Whisper ran on; None is the CPU
    Heard { text: String, timing: String, device: Option<String> },
    Failed { why: String, details: String },
}

impl Setup {
    fn new() -> Self {
        let settings = Settings::load();
        let value = |key: &str| settings.get(key).unwrap_or_default().to_string();
        let client = blizzard::load();
        let harvest_tok = harvest_settings::token().unwrap_or_default();
        let mut setup = Self {
            client_id: client.get("client_id").unwrap_or_default().to_string(),
            client_secret: client.get("client_secret").unwrap_or_default().to_string(),
            region: client.get("region").unwrap_or_default().to_string(),
            ruleset: client.get("ruleset").unwrap_or_default().to_string(),
            blizzard: client,
            game_region: (String::new(), None),
            auction_test: AuctionCheck::default(),
            harvest_token: harvest_tok.clone(),
            saved_harvest_token: harvest_tok,
            python: Arc::default(),
            game: String::new(),
            addons: value("addons"),
            model: value("model"),
            pad: value("pad"),
            mic: value("mic"),
            agent: value("agent"),
            engine: value("engine"),
            speech: value("speech"),
            stream_model: value("stream_model"),
            settings,
            file_modified: file_modified(),
            found_games: game::found().iter().map(|client| client.display().to_string()).collect(),
            models: find_models(),
            other_model: false,
            pads: Vec::new(),
            mics: Vec::new(),
            meter: Meter::default(),
            claude: Claude::find(),
            extra_clis: probe_extra_clis(),
            agents: Arc::new(Mutex::new(AGENT_MODELS.iter().map(|(alias, ..)| (*alias, None)).collect())),
            report: Arc::default(),
            talk: Arc::default(),
            held_on_pad: Arc::default(),
            pad_target: Arc::default(),
            companion_running: companion_running(),
            was_held: false,
            saved: false,
            download: Arc::default(),
            cancel: Arc::default(),
            changes: None,
            remove_agent_addons: false,
            confirm_uninstall: false,
            uninstalled: None,
            running: (false, false),
            autostart: platform::autostart().is_some(),
            watcher: platform::watcher_status(),
            looked: Instant::now(),
        };
        setup.refresh_devices();
        setup.game = match game::of_addons(Path::new(&setup.addons)) {
            Some(client) if !setup.addons.is_empty() => client.display().to_string(),
            _ => setup.found_games.first().cloned().unwrap_or_default(),
        };
        if setup.model.is_empty() {
            setup.model = setup.models.first().cloned().unwrap_or_default();
        }
        setup.other_model = !setup.model.is_empty() && !setup.models.contains(&setup.model);
        // a first run takes the controller there is; after that the file says,
        // and no pad there is a keyboard and mouse
        if setup.pad.is_empty() && !Settings::path().is_some_and(|path| path.exists()) {
            if let Some((vid, pid, _)) = setup.pads.first() {
                setup.pad = format!("{vid:04x}:{pid:04x}");
            }
        }
        setup.watch_pad();
        setup.check_agents();
        python::check(Arc::clone(&setup.python), tools());
        thread::spawn(|| VIDEO_MEMORY.get_or_init(models::video_memory));
        setup
    }

    fn refresh_devices(&mut self) {
        self.pads = pad::gamepads().unwrap_or_default();
        self.mics = cpal::default_host()
            .input_devices()
            .map(|devices| devices.filter_map(|d| d.description().ok().map(|d| d.name().to_string())).collect())
            .unwrap_or_default();
    }

    fn fields(&mut self) -> [(&'static str, &mut String); 8] {
        [
            ("addons", &mut self.addons),
            ("model", &mut self.model),
            ("pad", &mut self.pad),
            ("mic", &mut self.mic),
            ("agent", &mut self.agent),
            ("engine", &mut self.engine),
            ("speech", &mut self.speech),
            ("stream_model", &mut self.stream_model),
        ]
    }

    /// What the player changed here goes into the file as it is now; Blizzard's client
    /// into its own file when it changed.
    fn save(&mut self) {
        let client = self.edited_client();
        if !self.save_client(client) { return; }
        let read = self.settings.clone();
        let mut changes = Vec::new();
        for (key, value) in self.fields() {
            if value.trim() != read.get(key).unwrap_or_default() {
                changes.push((key, value.trim().to_owned()));
            }
        }
        let modified = file_modified();
        let result = Settings::update(|file| {
            for (key, value) in changes { file.set(key, &value); }
            Ok(())
        });
        let message = match result {
            Ok(file) => {
                for (key, field) in self.fields() {
                    *field = file.get(key).unwrap_or_default().to_owned();
                }
                self.saved = true;
                self.settings = file;
                self.file_modified = modified;
                "Settings saved.".into()
            }
            Err(err) => format!("Could not save: {err}"),
        };
        *self.report.lock().unwrap() = message;
    }

    /// The file changed outside this window: what it changed is shown as it
    /// now says.
    fn follow_file(&mut self) {
        let modified = file_modified();
        if modified == self.file_modified {
            return;
        }
        self.file_modified = modified;
        let file = match Settings::read() {
            Ok(file) => file,
            Err(err) => { *self.report.lock().unwrap() = format!("Could not read settings: {err}"); return; }
        };
        let read = std::mem::replace(&mut self.settings, file.clone());
        let (mic, addons) = (self.mic.clone(), self.addons.clone());
        for (key, value) in self.fields() {
            if file.get(key) != read.get(key) {
                *value = file.get(key).unwrap_or_default().to_string();
            }
        }
        if self.addons != addons {
            self.game = game::of_addons(Path::new(&self.addons)).map(|client| client.display().to_string()).unwrap_or_default();
        }
        if self.mic != mic && self.meter.on() {
            self.meter.watch(&self.mic);
        }
        self.other_model = !self.model.is_empty() && !self.models.contains(&self.model);
    }
}

impl eframe::App for Setup {
    // eframe 0.37 hands the app its root Ui instead of a Context
    fn ui(&mut self, ui: &mut egui::Ui, _frame: &mut eframe::Frame) {
        ui.ctx().request_repaint_after(Duration::from_millis(33));
        self.follow_file();
        *self.pad_target.lock().unwrap() = (self.pad.clone(), self.settings.get("talk").map(str::to_string));

        egui::Panel::bottom("actions")
            .frame(egui::Frame::new().fill(look::BAR).inner_margin(egui::Margin::symmetric(24, 14)))
            .show(ui, |ui| self.actions(ui));

        egui::CentralPanel::default()
            .frame(egui::Frame::new().fill(look::BACKGROUND))
            .show(ui, |ui| {
                egui::ScrollArea::vertical().auto_shrink(false).show(ui, |ui| {
                    egui::Frame::new().inner_margin(egui::Margin { left: 24, right: 24, top: 22, bottom: 24 }).show(
                        ui,
                        |ui| {
                            ui.label(RichText::new("WoW Companion").size(26.0).strong().color(look::TEXT));
                            ui.label(
                                RichText::new("Say or type what you want, and it happens in game. Eight things to set up; speech and the auction data are optional.")
                                    .color(look::MUTED),
                            );
                            ui.add_space(14.0);
                            self.game(ui);
                            self.controller(ui);
                            self.microphone(ui);
                            self.speech(ui);
                            self.agent(ui);
                            self.python(ui);
                            self.auction_data(ui);
                            self.harvest_sharing(ui);
                            self.starting(ui);
                            ui.add_space(6.0);
                            let header = egui::CollapsingHeader::new(
                                RichText::new("What this put on your PC, and uninstall").color(look::MUTED),
                            )
                            .id_salt("changes")
                            .show(ui, |ui| self.what_changed(ui));
                            if header.body_returned.is_none() {
                                // looked up again each time it opens
                                self.changes = None;
                            }
                        },
                    );
                });
            });
    }
}

// the cards
impl Setup {
    fn game(&mut self, ui: &mut egui::Ui) {
        let client = game::client(Path::new(self.game.trim()));
        // the setting follows the folder shown; install makes AddOns in a fresh game
        self.addons = client.as_deref().map(|client| game::addons(client).display().to_string()).unwrap_or_default();
        let status = match (&client, self.game.trim().is_empty()) {
            (Some(_), _) => Status::Ready("found"),
            (None, true) => Status::Todo("not found"),
            (None, false) => Status::Problem("no game there"),
        };
        look::card(ui, 1, "Game", status, |ui| {
            ui.label(RichText::new("The game's folder: World of Warcraft, or the _forever_ folder in it").color(look::MUTED));
            if self.found_games.len() > 1 || (!self.found_games.is_empty() && !self.found_games.contains(&self.game)) {
                egui::ComboBox::from_id_salt("game")
                    .width(ui.available_width())
                    .selected_text(&self.game)
                    .show_ui(ui, |ui| {
                        for found in &self.found_games {
                            ui.selectable_value(&mut self.game, found.clone(), found);
                        }
                    });
            }
            ui.add(
                egui::TextEdit::singleline(&mut self.game)
                    .desired_width(f32::INFINITY)
                    .hint_text(r"C:\Program Files (x86)\World of Warcraft\_forever_"),
            );
            match &client {
                Some(_) => {
                    let note = if Path::new(&self.addons).is_dir() { "Addons go in" } else { "Install makes" };
                    ui.label(RichText::new(format!("{note} {}", self.addons)).small().color(look::MUTED));
                    ui.add_space(4.0);
                    if ui.button("Install the addons into the game").clicked() {
                        self.install();
                    }
                    ui.label(
                        RichText::new("Install only from here: the addons need files it writes, so copying them by hand cannot work.")
                            .small()
                            .color(look::MUTED),
                    );
                }
                None if self.found_games.is_empty() && self.game.trim().is_empty() => {
                    ui.label(RichText::new("Battle.net has no record of WoW: Forever on this PC. Paste the folder it is installed in (Battle.net: the game's cog, Show in Explorer).").color(look::MUTED));
                }
                None => {
                    ui.colored_label(look::BAD, format!("No {} there, nor in a _forever_ folder in it.", game::EXE));
                }
            }
        });
    }

    fn controller(&mut self, ui: &mut egui::Ui) {
        let talk = self.talk();
        let status = match (self.pad.is_empty(), self.pad_connected(), &talk) {
            (true, _, None) => Status::Todo("set the talk key in the game"),
            (true, _, Some(_)) => Status::Ready("keyboard and mouse"),
            (false, false, _) => Status::Problem("not connected"),
            (false, true, None) => Status::Todo("set its talk button in the game"),
            (false, true, Some(_)) => Status::Ready("ready"),
        };
        look::card(ui, 2, "Controller", status, |ui| {
            ui.horizontal(|ui| {
                egui::ComboBox::from_id_salt("pad")
                    .width((ui.available_width() - 90.0).max(200.0))
                    .selected_text(self.pad_name())
                    .show_ui(ui, |ui| {
                        ui.selectable_value(&mut self.pad, String::new(), NO_PAD);
                        for (vid, pid, name) in &self.pads {
                            let id = format!("{vid:04x}:{pid:04x}");
                            ui.selectable_value(&mut self.pad, id.clone(), format!("{}  ({id})", pad_label(*vid, name)));
                        }
                    });
                if ui.button("Refresh").clicked() {
                    self.refresh_devices();
                }
            });
            if pad::split(&self.pad).ok() == Some(pad::XINPUT) && talk.is_some_and(|talk| talk.name() == "PADSYSTEM") {
                ui.label(
                    RichText::new(
                        "Windows opens Xbox Game Bar on the Guide button. Turn that off: Settings > Gaming > Xbox Game Bar > \"Open Xbox Game Bar using this button on a controller\".",
                    )
                    .small()
                    .color(look::WARN),
                );
            }
        });
    }

    /// Whether a speech engine is chosen: without one no mic is used.
    fn hears(&self) -> bool {
        matches!(self.speech.as_str(), "whisper" | "streaming")
    }

    fn microphone(&mut self, ui: &mut egui::Ui) {
        // the meter listens only while speech is on
        if self.hears() != self.meter.on() {
            if self.hears() {
                self.meter.watch(&self.mic);
            } else {
                self.meter = Meter::default();
            }
        }
        if !self.hears() {
            look::card(ui, 3, "Microphone", Status::Ready("not used"), |ui| {
                ui.label(RichText::new("Speech is off (below), so no microphone is used.").color(look::MUTED));
            });
            return;
        }
        let level = self.meter.level();
        let status = if self.meter.error().is_some() {
            Status::Problem("no signal")
        } else if level > 0.02 {
            Status::Ready("hearing you")
        } else {
            Status::Ready("connected")
        };
        look::card(ui, 3, "Microphone", status, |ui| {
            let before = self.mic.clone();
            egui::ComboBox::from_id_salt("mic")
                .width(ui.available_width())
                .selected_text(if self.mic.is_empty() { "Windows default" } else { self.mic.as_str() })
                .show_ui(ui, |ui| {
                    ui.selectable_value(&mut self.mic, String::new(), "Windows default");
                    for name in &self.mics {
                        ui.selectable_value(&mut self.mic, name.clone(), name);
                    }
                });
            if self.mic != before {
                self.meter.watch(&self.mic);
            }
            ui.add_space(4.0);
            look::level(ui, (level * 8.0).min(1.0));
            match self.meter.error() {
                Some(err) => {
                    ui.colored_label(look::BAD, err);
                }
                None => {
                    ui.label(RichText::new("Say something: the bar should move.").small().color(look::MUTED));
                }
            }
        });
    }

    fn speech(&mut self, ui: &mut egui::Ui) {
        let talk = self.talk.lock().unwrap().clone();
        let status = match &talk {
            _ if !self.hears() => Status::Ready("off: requests are typed"),
            Talk::Heard { .. } => Status::Ready("works"),
            Talk::Failed { .. } => Status::Problem("failed"),
            Talk::Listening(_) | Talk::Transcribing => Status::Busy("testing"),
            Talk::Idle if self.speech == "streaming" && !self.streaming_ready() => Status::Todo("needs a model"),
            Talk::Idle if self.speech == "whisper" && self.model.is_empty() => Status::Todo("needs a model"),
            Talk::Idle => Status::Todo("untested"),
        };
        look::card(ui, 4, "Speech recognition", status, |ui| {
            ui.label(RichText::new("Engine").color(look::MUTED));
            ui.horizontal(|ui| {
                if ui.radio(self.speech == "whisper", "Whisper (graphics card)").clicked() {
                    self.speech = "whisper".into();
                }
                if ui.radio(self.speech == "streaming", "Streaming (CPU)").clicked() {
                    self.speech = "streaming".into();
                }
                if ui.radio(!self.hears(), "None: type instead").clicked() {
                    self.speech = "none".into();
                }
            });
            ui.label(
                RichText::new("Whisper is the more accurate: it hears the whole clip when you let go, then writes it, which takes half a second or more. Streaming hears you while you talk and has the text the moment you let go, and leaves the graphics card to the game, but gets a few more words wrong. With none, nothing is downloaded and no microphone is used: you type your requests in the game's Companion window, and can turn speech on later here or on the game's settings page.")
                    .small()
                    .color(look::MUTED),
            );
            ui.add_space(6.0);
            match self.speech.as_str() {
                "whisper" => self.whisper_model(ui),
                "streaming" => self.streaming(ui),
                _ => return,
            }
            ui.add_space(10.0);
            self.try_it(ui, &talk);
        });
    }

    /// The streaming model: downloaded and complete, or the offer to download it.
    fn streaming_ready(&self) -> bool {
        !self.stream_model.is_empty() && wow_companion_settings::stream_model::missing(Path::new(&self.stream_model)).is_empty()
    }

    fn streaming(&mut self, ui: &mut egui::Ui) {
        if self.download_progress(ui) {
            return;
        }
        // downloaded before (or by another window): found in its folder
        if !self.streaming_ready() {
            if let Some(found) = models::streaming_folder() {
                if wow_companion_settings::stream_model::missing(&found).is_empty() {
                    self.stream_model = found.display().to_string();
                    self.save();
                }
            }
        }
        if self.streaming_ready() {
            ui.label(RichText::new(format!("{}: downloaded", models::STREAMING.name)).color(look::GOOD));
            return;
        }
        egui::Frame::new()
            .fill(look::ACCENT.gamma_multiply(0.08))
            .stroke(egui::Stroke::new(1.0, look::ACCENT.gamma_multiply(0.4)))
            .corner_radius(8)
            .inner_margin(egui::Margin::same(12))
            .show(ui, |ui| {
                ui.set_width(ui.available_width());
                ui.label(RichText::new(format!("{} ({})", models::STREAMING.name, size(models::STREAMING.bytes))).strong());
                ui.label(RichText::new(models::STREAMING.about).small().color(look::MUTED));
                ui.horizontal_wrapped(|ui| {
                    ui.label(RichText::new("Licensed by NVIDIA Corporation under the").small().color(look::MUTED));
                    ui.hyperlink_to(RichText::new("NVIDIA Open Model License").small(), models::STREAMING_LICENSE);
                    ui.label(RichText::new("(downloading it means you accept it).").small().color(look::MUTED));
                });
                if ui.add(look::primary("Download")).clicked() {
                    models::start(&models::STREAMING, Arc::clone(&self.download), Arc::clone(&self.cancel));
                }
            });
    }

    fn whisper_model(&mut self, ui: &mut egui::Ui) {
        ui.label(RichText::new("Whisper model").color(look::MUTED));
        egui::ComboBox::from_id_salt("model")
            .width(ui.available_width())
            .selected_text(if self.other_model { "Another file...".to_string() } else { model_label(&self.model) })
            .show_ui(ui, |ui| {
                for found in &self.models {
                    if ui.selectable_label(!self.other_model && &self.model == found, model_label(found)).clicked() {
                        self.model = found.clone();
                        self.other_model = false;
                    }
                }
                if ui.selectable_label(self.other_model, "Another file...").clicked() {
                    self.other_model = true;
                }
            });
        if self.other_model {
            ui.add(egui::TextEdit::singleline(&mut self.model).desired_width(f32::INFINITY).hint_text(r"C:\...\ggml-large-v3-turbo.bin"));
        }
        if !self.download_progress(ui) {
            self.whisper_offers(ui);
        }
    }

    /// Hold to talk with the engine chosen above, what it heard, and (for
    /// Whisper) where it ran.
    fn try_it(&mut self, ui: &mut egui::Ui, talk: &Talk) {
        ui.label(RichText::new("Test").color(look::MUTED));
        let has_talk = self.talk().is_some();
        let via_pad = !self.companion_running && has_talk;
        let hint = match (talk, via_pad) {
            (Talk::Listening(_), _) => "Listening... let go when you're done.",
            (Talk::Transcribing, _) => "Working out what you said...",
            (_, true) => "Hold your talk button or this button, and say something.",
            (_, false) => "Hold this button and say something.",
        };
        let busy = matches!(talk, Talk::Transcribing);
        let mouse_held = look::hold_button(ui, hint, matches!(talk, Talk::Listening(_)), busy, self.meter.level());
        if self.companion_running && has_talk {
            ui.label(
                RichText::new("The companion is running and listens to your talk button too, so only the button above records here.")
                    .small()
                    .color(look::MUTED),
            );
        }
        let held = !busy && (mouse_held || (via_pad && self.held_on_pad.load(Ordering::Relaxed)));
        self.hold(held);
        let whisper = self.speech == "whisper";

        match talk {
            Talk::Heard { text, timing, device } => {
                ui.add_space(6.0);
                look::quote(ui, if text.is_empty() { "(nothing)" } else { text });
                ui.label(RichText::new(format!("{timing} on {}", device.as_deref().unwrap_or("the CPU"))).small().color(look::MUTED));
                if whisper && device.is_none() && self.engine != "cpu" {
                    ui.colored_label(look::WARN, "This ran on the CPU: the GPU build found no usable graphics card.");
                }
            }
            Talk::Failed { why, details } => {
                ui.add_space(6.0);
                ui.colored_label(look::BAD, why);
                if !details.is_empty() {
                    ui.collapsing("Details", |ui| {
                        ui.label(RichText::new(details).monospace().small());
                    });
                }
            }
            _ => {}
        }
        if !whisper {
            return;
        }

        ui.add_space(8.0);
        let cpu_ready = companion().is_some_and(|exe| exe.with_file_name("wow-companion-cpu.exe").exists());
        ui.horizontal(|ui| {
            ui.label(RichText::new("Runs on").small().color(look::MUTED));
            if self.engine == "cpu" {
                ui.label(RichText::new("CPU").small().strong());
                if ui.small_button("Use the graphics card").clicked() {
                    self.engine.clear();
                    self.save();
                }
            } else {
                ui.label(RichText::new("graphics card").small().strong());
                if cpu_ready && matches!(talk, Talk::Failed { .. }) && ui.small_button("Use the CPU instead (slower)").clicked() {
                    self.engine = "cpu".into();
                    self.save();
                }
            }
        });
        if self.engine == "cpu" {
            // measured: large-v3-turbo on the CPU took 16.5 s for 6 s of speech
            ui.label(
                RichText::new("On the CPU the large model takes about 16 s per sentence: pick ggml-small.bin or ggml-base.en.bin.")
                    .small()
                    .color(look::WARN),
            );
        }
    }

    fn agent(&mut self, ui: &mut egui::Ui) {
        let agents = self.agents.lock().unwrap().clone();
        let off = self.agent == AGENT_OFF;
        let chosen = if self.agent.is_empty() { "opus".to_string() } else { self.agent.clone() };
        let chosen = chosen.as_str();
        let chosen_state = agents.iter().find(|(alias, _)| *alias == chosen).and_then(|(_, state)| state.clone());
        let status = if off {
            Status::Ready("off: dictation only")
        } else if self.claude.is_none() {
            Status::Problem("Claude Code missing")
        } else if self.claude.as_ref().is_some_and(|claude| claude.signed_in == Some(false)) {
            Status::Problem("Claude Code signed out")
        } else {
            match &chosen_state {
                None if agents.iter().any(|(alias, _)| *alias == chosen) => Status::Busy("checking"),
                Some(Err(_)) => Status::Problem("model unavailable"),
                _ => Status::Ready("ready"),
            }
        };
        look::card(ui, 5, "Agent", status, |ui| {
            ui.label(
                RichText::new(
                    "The agents are Claude Code, Anthropic's command-line program (its `claude` command), on your own Claude subscription. Only they need it: with the agent Off, everything you say goes to the chat box and nothing needs Claude.",
                )
                .color(look::MUTED),
            );
            match &self.claude {
                None => {
                    ui.colored_label(
                        look::BAD,
                        "No `claude` command on this PC. Install Claude Code with its Windows installer (claude.com/claude-code; \
                         in PowerShell: irm https://claude.ai/install.ps1 | iex), run `claude` once in a terminal to sign in, \
                         then reopen this window. Or choose Off below.",
                    );
                }
                Some(claude) if claude.signed_in == Some(false) => {
                    ui.colored_label(
                        look::BAD,
                        format!(
                            "Claude Code {} ({}) is signed out: run `claude` once in a terminal to sign in, then reopen this window.",
                            claude.version,
                            claude.program.display()
                        ),
                    );
                }
                Some(claude) => {
                    ui.label(
                        RichText::new(format!("Claude Code {}: {}", claude.version, claude.program.display())).color(look::MUTED),
                    );
                }
            }
            ui.add_space(4.0);
            let selected = if off {
                "Off"
            } else {
                AGENT_MODELS.iter().find(|(alias, ..)| *alias == chosen).map(|(_, name, _)| *name).unwrap_or(chosen)
            };
            egui::ComboBox::from_id_salt("agent")
                .width(ui.available_width())
                .selected_text(selected)
                .show_ui(ui, |ui| {
                    for (alias, name, about) in AGENT_MODELS {
                        let state = agents.iter().find(|(a, _)| a == alias).and_then(|(_, s)| s.clone());
                        let ready = self.claude.as_ref().is_some_and(|claude| claude.signed_in != Some(false));
                        let suffix = match &state {
                            None if !ready => "",
                            None => "  (checking...)",
                            Some(Ok(())) => "",
                            Some(Err(_)) => "  (not on this account)",
                        };
                        let usable = ready && !matches!(state, Some(Err(_)));
                        let value = if *alias == "opus" { String::new() } else { alias.to_string() };
                        ui.add_enabled_ui(usable, |ui| {
                            ui.selectable_value(&mut self.agent, value, format!("{name}: {about}{suffix}"));
                        });
                    }
                    ui.selectable_value(
                        &mut self.agent,
                        AGENT_OFF.to_string(),
                        "Off: dictation only, everything you say goes to the chat box",
                    );
                });
            if let (false, Some(Err(why))) = (off, &chosen_state) {
                ui.colored_label(look::BAD, why);
            }
            let note = if off {
                "No agent and no Claude Code: Install leaves the agent's addons out of the game."
            } else {
                "The agent runs on your PC with full permissions, so it can write and install addons (it always asks first)."
            };
            ui.label(RichText::new(note).small().color(look::MUTED));
            ui.add_space(6.0);
            ui.horizontal(|ui| {
                ui.label(RichText::new("Other agent CLIs (optional)").strong().size(13.0));
                if ui.small_button("Look again").clicked() {
                    self.claude = Claude::find();
                    self.extra_clis = probe_extra_clis();
                }
            });
            let (probing, codex, agy) = {
                let state = self.extra_clis.lock().unwrap();
                (state.probing, state.codex.clone(), state.agy.clone())
            };
            let named = |base: &str, version: &str| {
                if version.is_empty() { base.to_string() } else { format!("{base} {version}") }
            };
            if probing {
                ui.label(RichText::new("Checking for optional agent CLIs...").small().color(look::MUTED));
            } else {
                match &codex {
                    None => {
                        ui.label(
                            RichText::new("Codex (GPT): not found on PATH. Install with `npm i -g @openai/codex`, run `codex login`, then click Look again.")
                                .small()
                                .color(look::MUTED),
                        );
                    }
                    Some(cli) if cli.signed_in == Some(false) => {
                        ui.colored_label(
                            look::BAD,
                            format!(
                                "{} ({}) is signed out: run `codex login` in a terminal, then click Look again.",
                                named("Codex (GPT)", &cli.version),
                                cli.program.display()
                            ),
                        );
                    }
                    Some(cli) => {
                        ui.label(
                            RichText::new(format!("{}: {} (ready)", named("Codex (GPT)", &cli.version), cli.program.display()))
                                .small()
                                .color(look::GOOD),
                        );
                    }
                }
                match &agy {
                    None => {
                        ui.label(
                            RichText::new("Agy (Gemini): not found on PATH. Install the Antigravity CLI (`agy`) and sign in, then click Look again.")
                                .small()
                                .color(look::MUTED),
                        );
                    }
                    Some(cli) => {
                        ui.label(
                            RichText::new(format!("{}: {} (found)", named("Agy (Gemini)", &cli.version), cli.program.display()))
                                .small()
                                .color(look::GOOD),
                        );
                    }
                }
            }
            ui.label(
                RichText::new("Ask an agent (or edit settings.toml) to assign a conversation to `codex` or `agy`.")
                    .small()
                    .color(look::MUTED),
            );
        });
    }

    fn actions(&mut self, ui: &mut egui::Ui) {
        ui.horizontal(|ui| {
            if ui.add(look::primary("Save")).clicked() {
                self.save();
            }
            if ui.button("Save and check everything").clicked() {
                self.save();
                let report = Arc::clone(&self.report);
                *report.lock().unwrap() = "Checking...".into();
                thread::spawn(move || {
                    let out = companion().map(|exe| Command::new(exe).arg("doctor").creation_flags(NO_WINDOW).output());
                    *report.lock().unwrap() = match out {
                        Some(Ok(out)) => format!("{}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr)),
                        Some(Err(err)) => format!("Could not run the check: {err}"),
                        None => "wow-companion.exe was not found next to this window.".into(),
                    };
                });
            }
            if self.saved {
                ui.label(RichText::new("Saved").color(look::GOOD));
            }
        });
        let report = self.report.lock().unwrap().clone();
        if !report.is_empty() {
            ui.add_space(8.0);
            egui::ScrollArea::vertical().max_height(150.0).show(ui, |ui| {
                ui.label(RichText::new(report).monospace().size(12.0).color(look::MUTED));
            });
        }
    }
}

// the agents' Python (python.rs) and Blizzard's auction data (tools/auctions.py)
impl Setup {
    fn python(&mut self, ui: &mut egui::Ui) {
        let state = self.python.lock().unwrap().clone();
        let status = match &state {
            python::Python::Checking => Status::Busy("checking"),
            python::Python::Missing(_) => Status::Problem("missing"),
            python::Python::Found { lacking, .. } if lacking.is_empty() => Status::Ready("ready"),
            python::Python::Found { .. } => Status::Todo("needs packages"),
            python::Python::Installing { .. } => Status::Busy("installing"),
            python::Python::Failed { .. } => Status::Problem("failed"),
        };
        look::card(ui, 6, "Python", status, |ui| {
            ui.label(
                RichText::new("The agents' tools (prices, auction data, plans) are Python scripts: they need Python 3.10 or newer and a few packages.")
                    .color(look::MUTED),
            );
            ui.add_space(4.0);
            match &state {
                python::Python::Checking => {}
                python::Python::Missing(why) => {
                    ui.colored_label(look::BAD, why);
                    ui.horizontal_wrapped(|ui| {
                        ui.hyperlink_to("Download Python", python::DOWNLOAD);
                        ui.label(
                            RichText::new("and tick \"Add python.exe to PATH\" while installing it. Without it the agents' tools do not run.")
                                .small()
                                .color(look::MUTED),
                        );
                    });
                    if ui.button("Look again").clicked() {
                        python::check(Arc::clone(&self.python), tools());
                    }
                }
                python::Python::Found { version, packages, lacking } => {
                    if lacking.is_empty() {
                        ui.label(RichText::new(format!("Python {version}, with every package the tools use.")).color(look::GOOD));
                    } else {
                        ui.label(format!("Python {version}. Not installed yet: {}.", lacking.join(", ")));
                        if ui.add(look::primary("Install them")).clicked() {
                            python::install(Arc::clone(&self.python), tools(), packages.clone());
                        }
                        ui.label(RichText::new(format!("With pip, into {packages}")).small().color(look::MUTED));
                    }
                }
                python::Python::Installing { log } => {
                    ui.label(RichText::new("Installing with pip...").color(look::MUTED));
                    let tail: Vec<&str> = log.lines().rev().take(6).collect();
                    let tail: Vec<&str> = tail.into_iter().rev().collect();
                    ui.label(RichText::new(tail.join("\n")).monospace().small().color(look::MUTED));
                }
                python::Python::Failed { log } => {
                    ui.colored_label(look::BAD, "That did not work (the details say why).");
                    egui::CollapsingHeader::new("Details").id_salt("python-details").show(ui, |ui| {
                        ui.label(RichText::new(log).monospace().small());
                    });
                    if ui.button("Try again").clicked() {
                        python::check(Arc::clone(&self.python), tools());
                    }
                }
            }
        });
    }

    /// The region the game connects to (its Config.wtf), read again when the AddOns
    /// folder changes; None when it names none.
    fn game_region(&mut self) -> Option<&'static str> {
        if self.game_region.0 != self.addons {
            let client = Path::new(&self.addons).parent().and_then(Path::parent);
            self.game_region = (self.addons.clone(), client.and_then(blizzard::region_of_game));
        }
        self.game_region.1
    }

    /// Effective inputs shared by the test and blizzard.toml.
    fn edited_client(&mut self) -> Settings {
        let mut client = Settings::default();
        for (key, value) in [("client_id", &self.client_id), ("client_secret", &self.client_secret), ("region", &self.region), ("ruleset", &self.ruleset)] {
            client.set(key, value.trim());
        }
        // the game's region goes with a client entered here, never alone
        if let Some(region) = self.game_region().filter(|_| client != Settings::default()) {
            client.set("region", region);
        }
        client
    }

    fn save_client(&mut self, client: Settings) -> bool {
        if client == self.blizzard {
            return true;
        }
        match blizzard::save(&client) {
            Ok(_) => {
                self.blizzard = client;
                true
            }
            Err(err) => {
                *self.report.lock().unwrap() = format!("Could not save the auction data's client: {err}");
                false
            }
        }
    }

    fn auction_data(&mut self, ui: &mut egui::Ui) {
        let client = self.edited_client();
        let test = self.auction_test.for_client(&client).lock().unwrap().clone();
        let filled = [&self.client_id, &self.client_secret, &self.ruleset].iter().all(|v| !v.trim().is_empty());
        let status = match &test {
            AuctionTest::Running => Status::Busy("testing"),
            AuctionTest::Done(true, _) => Status::Ready("works"),
            AuctionTest::Done(false, _) => Status::Problem("test failed"),
            AuctionTest::Idle if filled => Status::Ready("set"),
            AuctionTest::Idle => Status::Todo("optional"),
        };
        let game_region = self.game_region();
        look::card(ui, 7, "Auction data", status, |ui| {
            ui.label(
                RichText::new("Blizzard's own auction data: every auction of your realm's three auction houses, each fetched once its last snapshot is 15 minutes old, without scanning in the game. The agents' price and market tools read it. It needs a free API client of your own: sign in at develop.battle.net, create a client (any name, no redirect URL), and paste its ID and secret here. They stay on this PC.")
                    .color(look::MUTED),
            );
            ui.hyperlink_to("Create a client at develop.battle.net", "https://develop.battle.net/access/clients");
            ui.add_space(4.0);
            ui.label(RichText::new("Client ID").color(look::MUTED));
            ui.add(egui::TextEdit::singleline(&mut self.client_id).desired_width(f32::INFINITY));
            ui.label(RichText::new("Client secret").color(look::MUTED));
            ui.add(egui::TextEdit::singleline(&mut self.client_secret).password(true).desired_width(f32::INFINITY));
            ui.horizontal(|ui| {
                ui.label(RichText::new("Region").color(look::MUTED));
                match game_region {
                    Some(region) => {
                        ui.label(RichText::new(region.to_uppercase()).strong());
                        ui.label(RichText::new("(the game's, from its Config.wtf)").small().color(look::MUTED));
                    }
                    None => {
                        egui::ComboBox::from_id_salt("region")
                            .selected_text(if self.region.is_empty() { "Choose".to_string() } else { self.region.to_uppercase() })
                            .show_ui(ui, |ui| {
                                for region in blizzard::REGIONS {
                                    ui.selectable_value(&mut self.region, region.to_string(), region.to_uppercase());
                                }
                            });
                    }
                }
            });
            ui.horizontal(|ui| {
                ui.label(RichText::new("Realm type").color(look::MUTED));
                let chosen = blizzard::RULESETS.iter().find(|(id, _)| *id == self.ruleset).map(|(_, name)| *name).unwrap_or("Choose");
                egui::ComboBox::from_id_salt("ruleset").selected_text(chosen).show_ui(ui, |ui| {
                    for (id, name) in blizzard::RULESETS {
                        ui.selectable_value(&mut self.ruleset, id.to_string(), name);
                    }
                });
            });
            ui.label(
                RichText::new("Your realm's type as the game's realm list shows it (the game keeps no record of it on disk).")
                    .small()
                    .color(look::MUTED),
            );
            ui.add_space(4.0);
            let ready = filled && (game_region.is_some() || !self.region.is_empty());
            if ui.add_enabled(ready && !matches!(test, AuctionTest::Running), egui::Button::new("Test")).clicked() {
                let client = self.edited_client();
                let result = Arc::clone(self.auction_test.for_client(&client));
                if !self.save_client(client) { return; }
                *result.lock().unwrap() = AuctionTest::Running;
                thread::spawn(move || {
                    let out = wow_companion_settings::tool("auctions.py", &["test"]).output();
                    *result.lock().unwrap() = match out {
                        Ok(out) => AuctionTest::Done(
                            out.status.success(),
                            format!("{}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr)).trim().to_string(),
                        ),
                        Err(_) => AuctionTest::Done(false, "Python was not found: the Python card above.".into()),
                    };
                });
            }
            match &test {
                AuctionTest::Running => {
                    ui.label(RichText::new("Fetching one snapshot of your house from Blizzard...").color(look::MUTED));
                }
                AuctionTest::Done(ok, said) => {
                    ui.colored_label(if *ok { look::GOOD } else { look::BAD }, said);
                }
                AuctionTest::Idle => {}
            }
            ui.label(
                RichText::new("While the companion's watcher runs (Start, game open or not) it looks every 5 minutes, fetches each house whose snapshot is 15 minutes old, and keeps nothing past Blizzard's 30 days. A scan in the game (Scan on the Companion window's Auction tab) is optional and adds the moments you are at the house.")
                    .small()
                    .color(look::MUTED),
            );
        });
    }

    fn harvest_sharing(&mut self, ui: &mut egui::Ui) {
        let trimmed = self.harvest_token.trim().to_string();
        if trimmed != self.saved_harvest_token {
            match harvest_settings::save(&trimmed) {
                Ok(_) => self.saved_harvest_token = trimmed.clone(),
                Err(err) => *self.report.lock().unwrap() = format!("Could not save the Harvest token: {err}"),
            }
        }
        let status = if trimmed.is_empty() { Status::Todo("optional") } else { Status::Ready("set") };
        look::card(ui, 8, "Harvest sharing", status, |ui| {
            ui.label(
                RichText::new("Optional: paste your Harvest contributor token to automatically upload closed Harvest chunks when the game saves.")
                    .color(look::MUTED),
            );
            ui.add_space(4.0);
            ui.label(RichText::new("Contributor token").color(look::MUTED));
            ui.add(egui::TextEdit::singleline(&mut self.harvest_token).password(true).desired_width(f32::INFINITY));
            if !trimmed.is_empty() {
                ui.label(
                    RichText::new(format!("Uploads gzipped chunks to {} in the background.", harvest_settings::url()))
                        .small()
                        .color(look::MUTED),
                );
            }
        });
    }
}

// starting the companion: it wakes with WoW (wow-companion start, the watcher)
impl Setup {
    fn starting(&mut self, ui: &mut egui::Ui) {
        if self.looked.elapsed() > Duration::from_secs(2) {
            self.looked = Instant::now();
            self.watcher = platform::watcher_status();
            self.companion_running = companion_running();
        }
        let status = match self.watcher.as_deref() {
            Some("listening") => Status::Ready("listening"),
            Some("paused") => Status::Busy("paused"),
            Some("waiting") => Status::Ready("waiting for WoW"),
            Some("gave-up") => Status::Problem("stopped after crashes"),
            Some(_) => Status::Busy("starting"),
            None if self.companion_running => Status::Ready("running"),
            None => Status::Todo("not started"),
        };
        look::card(ui, 8, "Start", status, |ui| {
            ui.label(
                RichText::new("The companion wakes when you start WoW and sleeps when you close it. Its icon in the notification area shows its state; right-click it to pause or quit.")
                    .color(look::MUTED),
            );
            ui.add_space(4.0);
            ui.horizontal(|ui| {
                let mut wanted = self.autostart;
                if ui.checkbox(&mut wanted, "Start with Windows").changed() {
                    let command = std::env::current_exe().ok().map(|exe| format!("\"{}\" --start", exe.display()));
                    let result = if wanted { platform::set_autostart(command.as_deref()) } else { platform::set_autostart(None) };
                    match result {
                        Ok(()) => {
                            self.autostart = wanted;
                            self.changes = None;
                        }
                        Err(err) => *self.report.lock().unwrap() = format!("Could not change Start with Windows: {err}"),
                    }
                }
                if self.watcher.is_none() && ui.button("Start now").clicked() {
                    start_watcher();
                    self.looked = Instant::now() - Duration::from_secs(10);
                    *self.report.lock().unwrap() = "Started: the companion wakes when you start WoW.".into();
                }
            });
            if self.watcher.as_deref() == Some("gave-up") {
                ui.colored_label(look::BAD, "It stopped 3 times in 10 minutes. Restart WoW to try again; crash.log in %LOCALAPPDATA%\\wow-companion has why.");
            }
        });
    }
}

// installing, and what it changed (crates/settings/src/changes.rs)
impl Setup {
    fn install(&mut self) {
        // what the window shows, the agent choice among it, is what gets installed
        self.save();
        let addons = self.addons.clone();
        let report = Arc::clone(&self.report);
        *report.lock().unwrap() = "Installing...".into();
        thread::spawn(move || {
            let out = companion().map(|exe| Command::new(exe).arg("install").arg(&addons).creation_flags(NO_WINDOW).output());
            *report.lock().unwrap() = match out {
                Some(Ok(out)) if out.status.success() => String::from_utf8_lossy(&out.stdout).into_owned(),
                Some(Ok(out)) => format!(
                    "{}{}
The install did not finish: the line above says why. Close the game if it holds a file, or if access was denied, give your account write access to that folder; then Install again.",
                    String::from_utf8_lossy(&out.stdout),
                    String::from_utf8_lossy(&out.stderr)
                ),
                Some(Err(err)) => format!("Could not run the install: {err}. Unzip the whole release and run this window from it."),
                None => "wow-companion.exe was not found next to this window: unzip the whole release and run this window from it.".into(),
            };
        });
    }

    fn what_changed(&mut self, ui: &mut egui::Ui) {
        let addons = Some(Path::new(&self.addons)).filter(|path| path.is_dir());
        let muted = |ui: &mut egui::Ui, text: String| {
            ui.label(RichText::new(text).color(look::MUTED));
        };
        if let Some(failed) = &self.uninstalled {
            if failed.is_empty() {
                ui.colored_label(look::GOOD, "Removed. To finish, close this window and delete its folder:");
            } else {
                ui.colored_label(look::BAD, "Some things could not be removed (close what holds them and try again):");
                for line in failed {
                    muted(ui, line.clone());
                }
                ui.label("The rest is gone. The program folder is yours to delete:");
            }
            muted(ui, program_folder());
            return;
        }
        if self.changes.is_none() {
            // looked up once per opening, not every frame
            self.running = (game_running(), companion_running());
        }
        let changes = self.changes.get_or_insert_with(|| Changes::find(addons));

        if changes.is_empty() {
            muted(ui, "Nothing of the companion's is installed outside this folder.".into());
        }
        if !changes.folders.is_empty() {
            let names: Vec<String> =
                changes.folders.iter().filter_map(|f| f.file_name()).map(|n| n.to_string_lossy().to_string()).collect();
            let slots = names.iter().filter(|name| name.starts_with("WowCompanion_S")).count();
            let mut named: Vec<String> = names.into_iter().filter(|name| !name.starts_with("WowCompanion_S")).collect();
            if slots > 0 {
                named.push(format!("{slots} message slots (WowCompanion_S001...)"));
            }
            ui.label("Addons in the game's AddOns folder");
            muted(ui, named.join(", "));
        }
        if !changes.saved.is_empty() {
            let n = changes.saved.len();
            ui.label("Our addon's saved data in the game's WTF folder");
            muted(ui, format!("{n} file{} (WowCompanion*.lua)", if n == 1 { "" } else { "s" }));
        }
        if !changes.agent_addons.is_empty() {
            ui.label("Addons the agent installed for you (kept unless you tick the box)");
            let list: Vec<&str> = changes.agent_addons.iter().map(|(name, _)| name.as_str()).collect();
            muted(ui, list.join(", "));
            ui.checkbox(&mut self.remove_agent_addons, "Remove these too");
        }
        if let Some(data) = &changes.data {
            ui.label("Settings, conversations, logs, backups, the auction data and the tools' Python packages");
            muted(ui, data.display().to_string());
        }
        ui.label("This program's folder (and a speech model downloaded into it)");
        muted(ui, format!("{}  (delete it yourself afterwards)", program_folder()));
        match &changes.startup {
            Some((command, place)) => {
                ui.label("Starts with Windows (the checkbox above)");
                muted(ui, format!("{place} = {command}"));
            }
            None => muted(ui, "Nothing in the registry, no services, nothing starts with Windows.".into()),
        }
        if changes.is_empty() {
            return;
        }

        ui.add_space(6.0);
        let (game, companion) = self.running;
        if game || companion {
            ui.colored_label(
                look::WARN,
                match (game, companion) {
                    (true, true) => "Close the game and quit the companion (its tray icon) to uninstall.",
                    (true, false) => "Close the game to uninstall: it holds these files.",
                    _ => "Quit the companion to uninstall (its tray icon's Quit).",
                },
            );
            if ui.small_button("Look again").clicked() {
                self.changes = None;
            }
            return;
        }
        if !self.confirm_uninstall {
            if ui.button("Uninstall...").clicked() {
                self.confirm_uninstall = true;
            }
            return;
        }
        ui.colored_label(
            look::BAD,
            "This deletes everything listed above, your conversations and settings too. It can't be undone.",
        );
        let mut remove = false;
        ui.horizontal(|ui| {
            let button = egui::Button::new(RichText::new("Remove it all").color(look::TEXT)).fill(look::BAD.gamma_multiply(0.6));
            remove = ui.add(button).clicked();
            if ui.button("Cancel").clicked() {
                self.confirm_uninstall = false;
            }
        });
        if remove {
            let failed = changes.remove(self.remove_agent_addons);
            self.uninstalled = Some(failed);
            self.confirm_uninstall = false;
        }
    }
}

/// The folder this window runs from (the unzipped release).
fn program_folder() -> String {
    std::env::current_exe().ok().and_then(|exe| exe.parent().map(|dir| dir.display().to_string())).unwrap_or_default()
}

/// Whether World of Warcraft is running.
fn game_running() -> bool {
    platform::process_count("Wow.exe") > 0
}

// the pad: its name and its talk button
impl Setup {
    fn pad_connected(&self) -> bool {
        self.pads.iter().any(|(vid, pid, _)| format!("{vid:04x}:{pid:04x}") == self.pad)
    }

    fn pad_name(&self) -> String {
        self.pads
            .iter()
            .find(|(vid, pid, _)| format!("{vid:04x}:{pid:04x}") == self.pad)
            .map(|(vid, _, name)| pad_label(*vid, name))
            .unwrap_or_else(|| if self.pad.is_empty() { NO_PAD.into() } else { format!("{} (not connected)", self.pad) })
    }

    /// The talk button: as the game's settings page set it, else this pad's default.
    fn talk(&self) -> Option<pad::Bound> {
        let (vid, pid) = if self.pad.is_empty() { (0, 0) } else { pad::split(&self.pad).ok()? };
        pad::bound("talk", self.settings.get("talk"), vid, pid).ok().flatten()
    }

    /// Reads whether the talk button is held, on its own thread, so the try-it
    /// test can use the real button.
    fn watch_pad(&self) {
        let target = Arc::clone(&self.pad_target);
        let held = Arc::clone(&self.held_on_pad);
        thread::spawn(move || {
            let mut open: Option<(String, pad::Pad)> = None;
            loop {
                let (id, talk) = target.lock().unwrap().clone();
                if open.as_ref().is_none_or(|(was, _)| *was != id) {
                    open = pad::split(&id).ok().and_then(|(vid, pid)| pad::Pad::open(vid, pid).ok()).map(|p| (id.clone(), p));
                }
                let (vid, pid) = pad::split(&id).unwrap_or((0, 0));
                if let Some(Err(_)) = open.as_mut().map(|(_, device)| device.refresh()) {
                    open = None;
                }
                let down = pad::bound("talk", talk.as_deref(), vid, pid).ok().flatten().is_some_and(|talk| {
                    talk.presses.iter().all(|button| match button {
                        pad::Button::Pad(press) => open.as_ref().is_some_and(|(_, device)| device.held(press)),
                        pad::Button::Key(vk) => pad::keyboard::held(*vk),
                    })
                });
                held.store(down, Ordering::Relaxed);
                // a pad chosen and not there is looked for once a second
                thread::sleep(Duration::from_millis(if open.is_some() || id.is_empty() { 10 } else { 1000 }));
            }
        });
    }
}

/// The graphics card's memory, read once on a thread (PowerShell is slow to start).
static VIDEO_MEMORY: std::sync::OnceLock<Option<u64>> = std::sync::OnceLock::new();

// getting a model
impl Setup {
    /// The one download at a time, either engine's: its progress (true while it
    /// runs, so the offers wait), its result put in the settings, or why it failed.
    fn download_progress(&mut self, ui: &mut egui::Ui) -> bool {
        let state = self.download.lock().unwrap().clone();
        match state {
            models::Download::Running { file, done, total } => {
                let name = models::by_file(file).map(|m| m.name).unwrap_or(file);
                ui.label(RichText::new(format!("Downloading {name}: {} of {}", size(done), size(total))).color(look::MUTED));
                ui.horizontal(|ui| {
                    look::level(ui, if total > 0 { done as f32 / total as f32 } else { 0.0 });
                });
                if ui.small_button("Cancel").clicked() {
                    self.cancel.store(true, Ordering::Relaxed);
                }
                true
            }
            models::Download::Checking { file } => {
                let name = models::by_file(file).map(|m| m.name).unwrap_or(file);
                ui.label(RichText::new(format!("Checking {name}...")).color(look::MUTED));
                true
            }
            models::Download::Done(path) => {
                *self.download.lock().unwrap() = models::Download::Idle;
                if models::streaming_folder().is_some_and(|folder| folder == path) {
                    self.stream_model = path.display().to_string();
                    self.speech = "streaming".into();
                } else {
                    self.models = find_models();
                    self.model = path.display().to_string();
                    self.other_model = false;
                    self.speech = "whisper".into();
                }
                self.save();
                *self.report.lock().unwrap() = "Model downloaded and checked. Hold the button below and say something.".into();
                false
            }
            models::Download::Failed(why) => {
                ui.colored_label(look::BAD, why);
                false
            }
            models::Download::Idle => false,
        }
    }

    /// The Whisper model this PC should have, if it lacks it, and the others.
    fn whisper_offers(&mut self, ui: &mut egui::Ui) {
        let installed = self.models.clone();
        let have = |file: &str| installed.iter().any(|m| Path::new(m).file_name().is_some_and(|n| n == file));
        let video = VIDEO_MEMORY.get().copied().flatten();
        let best = models::recommended(self.engine == "cpu", video);
        let chosen_ok = !self.model.is_empty() && Path::new(&self.model).is_file();
        if !have(best.file) {
            ui.add_space(4.0);
            egui::Frame::new()
                .fill(look::ACCENT.gamma_multiply(0.08))
                .stroke(egui::Stroke::new(1.0, look::ACCENT.gamma_multiply(0.4)))
                .corner_radius(8)
                .inner_margin(egui::Margin::same(12))
                .show(ui, |ui| {
                    ui.set_width(ui.available_width());
                    let lead = if chosen_ok { "Better for this PC" } else { "Recommended for this PC" };
                    ui.label(RichText::new(format!("{lead}: {} ({})", best.name, size(best.bytes))).strong());
                    ui.label(RichText::new(best.about).small().color(look::MUTED));
                    if ui.add(look::primary("Download")).clicked() {
                        models::start(best, Arc::clone(&self.download), Arc::clone(&self.cancel));
                    }
                });
        }
        ui.collapsing(RichText::new("Other models").small().color(look::MUTED), |ui| {
            for model in models::MODELS {
                ui.horizontal(|ui| {
                    ui.label(RichText::new(format!("{} ({})", model.name, size(model.bytes))).small());
                    if have(model.file) {
                        ui.label(RichText::new("downloaded").small().color(look::GOOD));
                    } else if ui.small_button("Download").clicked() {
                        models::start(model, Arc::clone(&self.download), Arc::clone(&self.cancel));
                    }
                });
                ui.label(RichText::new(model.about).small().color(look::MUTED));
            }
        });
    }
}

/// Bytes as MB or GB.
fn size(bytes: u64) -> String {
    if bytes >= 1_000_000_000 { format!("{:.1} GB", bytes as f64 / 1e9) } else { format!("{} MB", bytes / 1_000_000) }
}

// the try-it test
impl Setup {
    /// Called every frame with whether the hold is down: starts recording on the
    /// press, and on the release hands the clip to the companion's own build.
    fn hold(&mut self, held: bool) {
        if held && !self.was_held {
            self.meter.record(true);
            *self.talk.lock().unwrap() = Talk::Listening(Instant::now());
        }
        if !held && self.was_held {
            let clip = self.meter.record(false);
            let started = match &*self.talk.lock().unwrap() {
                Talk::Listening(at) => *at,
                _ => Instant::now(),
            };
            if started.elapsed() < Duration::from_millis(400) || clip.samples.is_empty() {
                *self.talk.lock().unwrap() =
                    Talk::Failed { why: "Too short: hold it the whole time you speak.".into(), details: String::new() };
            } else {
                self.transcribe(clip);
            }
        }
        self.was_held = held;
    }

    fn transcribe(&mut self, clip: Clip) {
        // saved first: the companion reads `engine` to pick its build
        self.save();
        let model = self.model.clone();
        let streaming = self.speech == "streaming";
        let stream_model = self.stream_model.clone();
        let talk = Arc::clone(&self.talk);
        *talk.lock().unwrap() = Talk::Transcribing;
        thread::spawn(move || {
            let result = (|| {
                let exe = companion().ok_or("wow-companion.exe was not found next to this window.")?;
                let wav = std::env::temp_dir().join("wow-companion-setup-test.wav");
                std::fs::write(&wav, clip.wav()).map_err(|e| format!("Could not save the recording: {e}"))?;
                // the engine chosen above: Whisper on its model file, or the
                // streaming engine on its folder, fed at the pace of speech
                let (command, model) = if streaming { ("transcribe-stream", &stream_model) } else { ("transcribe", &model) };
                let out = Command::new(exe)
                    .arg(command)
                    .arg(model)
                    .arg(&wav)
                    .creation_flags(NO_WINDOW)
                    .output();
                let _ = std::fs::remove_file(&wav);
                let out = out.map_err(|e| e.to_string())?;
                Ok::<_, String>((String::from_utf8_lossy(&out.stdout).into_owned(), String::from_utf8_lossy(&out.stderr).into_owned()))
            })();
            *talk.lock().unwrap() = match result {
                Err(why) => Talk::Failed { why, details: String::new() },
                Ok((stdout, stderr)) => judge(&stdout, &stderr),
            };
        });
    }

    /// Which agent models this account may use: one tiny request each, with no
    /// tools and no project files, in parallel.
    fn check_agents(&self) {
        let Some(claude) = self.claude.as_ref().filter(|claude| claude.signed_in != Some(false)) else {
            return;
        };
        for (alias, ..) in AGENT_MODELS {
            let agents = Arc::clone(&self.agents);
            let program = claude.program.clone();
            thread::spawn(move || {
                let state = check_agent(&program, alias);
                if let Some(entry) = agents.lock().unwrap().iter_mut().find(|(a, _)| a == alias) {
                    entry.1 = Some(state);
                }
            });
        }
    }
}

fn check_agent(claude: &Path, alias: &str) -> Result<(), String> {
    use std::io::Write;
    let mut child = Command::new(claude)
        .args(["-p", "--model", alias, "--system-prompt", "Reply with the single word ok.", "--tools", ""])
        .args(["--strict-mcp-config", "--no-session-persistence", "--disable-slash-commands", "--output-format", "json"])
        .current_dir(std::env::temp_dir())
        .stdin(std::process::Stdio::piped())
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::piped())
        .creation_flags(NO_WINDOW)
        .spawn()
        .map_err(|e| e.to_string())?;
    if let Some(mut stdin) = child.stdin.take() {
        let _ = stdin.write_all(b"ok?");
    }
    let out = child.wait_with_output().map_err(|e| e.to_string())?;
    // `--output-format json`: one result object
    let result = serde_json::from_slice::<serde_json::Value>(&out.stdout).ok();
    if out.status.success() && result.as_ref().is_some_and(|result| result["is_error"] == false) {
        return Ok(());
    }
    // Claude Code's own message, when it gave one
    let reason = result
        .as_ref()
        .and_then(|result| result["result"].as_str())
        .map(str::to_string)
        .unwrap_or_else(|| String::from_utf8_lossy(&out.stderr).trim().to_string());
    Err(if reason.is_empty() { "This model did not answer.".into() } else { reason })
}

/// A recording: interleaved samples at the mic's own rate.
#[derive(Default)]
struct Clip {
    samples: Vec<f32>,
    channels: u16,
    rate: u32,
}

impl Clip {
    /// As a 16-bit PCM WAV, which the companion's `transcribe` reads (and
    /// resamples for Whisper).
    fn wav(&self) -> Vec<u8> {
        let data = (self.samples.len() * 2) as u32;
        let block = self.channels * 2;
        let mut out = Vec::with_capacity(44 + data as usize);
        out.extend_from_slice(b"RIFF");
        out.extend_from_slice(&(36 + data).to_le_bytes());
        out.extend_from_slice(b"WAVEfmt ");
        out.extend_from_slice(&16u32.to_le_bytes());
        out.extend_from_slice(&1u16.to_le_bytes());
        out.extend_from_slice(&self.channels.to_le_bytes());
        out.extend_from_slice(&self.rate.to_le_bytes());
        out.extend_from_slice(&(self.rate * block as u32).to_le_bytes());
        out.extend_from_slice(&block.to_le_bytes());
        out.extend_from_slice(&16u16.to_le_bytes());
        out.extend_from_slice(b"data");
        out.extend_from_slice(&data.to_le_bytes());
        for sample in &self.samples {
            out.extend_from_slice(&((sample.clamp(-1.0, 1.0) * i16::MAX as f32) as i16).to_le_bytes());
        }
        out
    }
}

/// The chosen mic, live: its level for the meter, and a recording while the
/// try-it button is held.
#[derive(Default)]
struct Meter {
    stream: Option<cpal::Stream>,
    level: Arc<AtomicU32>,
    recording: Arc<AtomicBool>,
    clip: Arc<Mutex<Clip>>,
    error: Option<String>,
}

impl Meter {
    fn watch(&mut self, wanted: &str) {
        self.stream = None;
        self.error = None;
        self.level.store(0, Ordering::Relaxed);
        match self.open(wanted) {
            Ok(stream) => self.stream = Some(stream),
            Err(err) => self.error = Some(err),
        }
    }

    /// Start (true) or stop (false) recording; stopping hands back the clip.
    fn record(&mut self, on: bool) -> Clip {
        if on {
            let mut clip = self.clip.lock().unwrap();
            clip.samples.clear();
            self.recording.store(true, Ordering::Relaxed);
            return Clip::default();
        }
        self.recording.store(false, Ordering::Relaxed);
        let mut clip = self.clip.lock().unwrap();
        Clip { samples: std::mem::take(&mut clip.samples), channels: clip.channels, rate: clip.rate }
    }

    fn open(&self, wanted: &str) -> Result<cpal::Stream, String> {
        let host = cpal::default_host();
        let device = if wanted.is_empty() {
            host.default_input_device()
        } else {
            let wanted = wanted.to_lowercase();
            host.input_devices()
                .map_err(|e| e.to_string())?
                .find(|d| d.description().is_ok_and(|d| d.name().to_lowercase().contains(&wanted)))
        }
        .ok_or("That microphone is not connected.")?;
        let config = device.default_input_config().map_err(|e| e.to_string())?;
        {
            let mut clip = self.clip.lock().unwrap();
            clip.channels = config.channels();
            clip.rate = config.sample_rate();
        }
        let level = Arc::clone(&self.level);
        let recording = Arc::clone(&self.recording);
        let clip = Arc::clone(&self.clip);
        let report = move |samples: &mut dyn Iterator<Item = f32>| {
            let keep = recording.load(Ordering::Relaxed);
            let mut clip = if keep { clip.lock().ok() } else { None };
            let (mut sum, mut n) = (0.0f32, 0u32);
            for x in samples {
                sum += x * x;
                n += 1;
                if let Some(clip) = clip.as_mut() {
                    clip.samples.push(x);
                }
            }
            if n > 0 {
                level.store((sum / n as f32).sqrt().to_bits(), Ordering::Relaxed);
            }
        };
        let fail = |err| eprintln!("microphone error: {err}");
        let stream = match config.sample_format() {
            cpal::SampleFormat::F32 => {
                device.build_input_stream(config.config(), move |data: &[f32], _: &_| report(&mut data.iter().copied()), fail, None)
            }
            cpal::SampleFormat::I16 => device.build_input_stream(
                config.config(),
                move |data: &[i16], _: &_| report(&mut data.iter().map(|s| *s as f32 / i16::MAX as f32)),
                fail,
                None,
            ),
            other => return Err(format!("Unsupported sample format {other:?}.")),
        }
        .map_err(|e| e.to_string())?;
        stream.play().map_err(|e| e.to_string())?;
        Ok(stream)
    }

    /// Whether it watches a mic (open, or failed to open).
    fn on(&self) -> bool {
        self.stream.is_some() || self.error.is_some()
    }

    fn level(&self) -> f32 {
        f32::from_bits(self.level.load(Ordering::Relaxed))
    }

    fn error(&self) -> Option<&str> {
        self.error.as_deref()
    }
}

/// What the companion's `transcribe` or `transcribe-stream` heard, how fast, and
/// on which device: their last line of output, JSON. Without it the run failed,
/// and everything it printed is the details.
fn judge(stdout: &str, stderr: &str) -> Talk {
    let result = stdout.lines().last().and_then(|line| serde_json::from_str::<serde_json::Value>(line).ok());
    let Some(result) = result else {
        return Talk::Failed { why: "Speech recognition did not run (see details).".into(), details: format!("{stdout}{stderr}").trim().to_string() };
    };
    let text = result["text"].as_str().unwrap_or_default().to_string();
    let (audio, took) = (result["audio_seconds"].as_f64().unwrap_or_default(), result["took_ms"].as_u64().unwrap_or_default());
    let timing = if result["engine"] == "streaming" {
        format!("{audio:.1}s of audio; the text {took} ms after it ended")
    } else {
        format!("{audio:.1}s of audio transcribed in {:.2}s", took as f64 / 1000.0)
    };
    Talk::Heard { text, timing, device: result["device"].as_str().map(str::to_string) }
}

/// A model file as the dropdown shows it: its name and size.
fn model_label(path: &str) -> String {
    if path.is_empty() {
        return "None".into();
    }
    let name = Path::new(path).file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_else(|| path.to_string());
    match std::fs::metadata(path) {
        Ok(meta) => format!("{name}  ({:.1} GB)", meta.len() as f64 / 1e9),
        Err(_) => format!("{name}  (missing)"),
    }
}

/// A controller as a player knows it: by its maker, since adapters report
/// names like "HID VHF Driver".
/// The controller choice that is none: the talk key is a key or mouse button.
const NO_PAD: &str = "None: keyboard and mouse";

fn pad_label(vid: u16, name: &str) -> String {
    match vid {
        0x054c => "PlayStation controller (DualSense layout)".into(),
        0xffff => "Xbox controller".into(),
        0x045e => "Xbox controller".into(),
        0x057e => "Nintendo controller".into(),
        _ if name.trim().is_empty() => "Controller".into(),
        _ => name.to_string(),
    }
}

/// Whisper model files in the usual places: the companion's folder's models, and
/// %LOCALAPPDATA%\wow-companion\models.
fn find_models() -> Vec<String> {
    let mut dirs = vec![home().join("models")];
    if let Some(base) = wow_companion_settings::dir() {
        dirs.push(base.join("models"));
    }
    let mut found = Vec::new();
    for dir in dirs {
        for entry in std::fs::read_dir(&dir).into_iter().flatten().flatten() {
            let path = entry.path();
            if path.extension().is_some_and(|ext| ext == "bin") {
                let path = std::fs::canonicalize(&path).unwrap_or(path);
                let path = path.display().to_string().trim_start_matches(r"\\?\").to_string();
                if !found.contains(&path) {
                    found.push(path);
                }
            }
        }
    }
    found
}

/// Claude Code as found on PATH (platform::claude: claude.exe, or an npm install's
/// claude.cmd), its version, and whether it is signed in, from `claude auth status`,
/// which sends no request (None when it cannot say).
struct Claude {
    program: PathBuf,
    version: String,
    signed_in: Option<bool>,
}

impl Claude {
    fn find() -> Option<Claude> {
        let program = platform::claude().ok()?;
        let run = |args: &[&str]| Command::new(&program).args(args).creation_flags(NO_WINDOW).output().ok();
        let version = run(&["--version"])
            .filter(|out| out.status.success())
            .map(|out| String::from_utf8_lossy(&out.stdout).split_whitespace().next().unwrap_or_default().to_string())
            .unwrap_or_default();
        let signed_in = run(&["auth", "status"])
            .and_then(|out| serde_json::from_slice::<serde_json::Value>(&out.stdout).ok())
            .and_then(|status| status["loggedIn"].as_bool());
        Some(Claude { program, version, signed_in })
    }
}

/// An optional extra agent CLI (`codex`, `agy`) on PATH, its version, and whether
/// a local auth check succeeded (None when no local check is run).
#[derive(Clone)]
struct ExtraCli {
    program: PathBuf,
    version: String,
    signed_in: Option<bool>,
}

#[derive(Default)]
struct ExtraClis {
    probing: bool,
    codex: Option<ExtraCli>,
    agy: Option<ExtraCli>,
}

fn probe_extra_clis() -> Arc<Mutex<ExtraClis>> {
    let state = Arc::new(Mutex::new(ExtraClis { probing: true, codex: None, agy: None }));
    let slot = Arc::clone(&state);
    thread::spawn(move || {
        let codex = ExtraCli::find("codex", Some(&["login", "status"]));
        let agy = ExtraCli::find("agy", None);
        if let Ok(mut guard) = slot.lock() {
            guard.codex = codex;
            guard.agy = agy;
            guard.probing = false;
        }
    });
    state
}

impl ExtraCli {
    fn find(name: &str, auth_args: Option<&[&str]>) -> Option<ExtraCli> {
        let program = platform::find_program(name)?;
        let run = |args: &[&str]| Command::new(&program).args(args).creation_flags(NO_WINDOW).output().ok();
        let version = run(&["--version"])
            .filter(|out| out.status.success())
            .map(|out| String::from_utf8_lossy(&out.stdout).trim().to_string())
            .unwrap_or_default();
        let signed_in = auth_args.and_then(|args| run(args).map(|out| out.status.success()));
        Some(ExtraCli { program, version, signed_in })
    }
}

/// When the settings file was last modified; None while there is none.
fn file_modified() -> Option<SystemTime> {
    std::fs::metadata(Settings::path()?).ok()?.modified().ok()
}

/// Whether the companion is running: the lock it holds while it runs.
fn companion_running() -> bool {
    platform::lock_exists(platform::COMPANION_LOCK)
}

/// `wow-companion start`, with no window.
fn start_watcher() {
    if let Some(exe) = companion() {
        let _ = Command::new(exe).arg("start").creation_flags(NO_WINDOW).spawn();
    }
}

/// The companion's folder, which holds its tools: the nearest folder holding this
/// window's exe that has them, the unzipped release it runs from, or in development
/// the checkout whose crates/setup/target/ holds it; never a path written in at build
/// time (the settings crate's home()).
fn home() -> PathBuf {
    let exe = std::env::current_exe().unwrap_or_default();
    exe.ancestors()
        .skip(1)
        .find(|dir| dir.join("tools").join("game.py").is_file())
        .unwrap_or_else(|| exe.parent().unwrap_or(Path::new(".")))
        .to_path_buf()
}

fn tools() -> PathBuf {
    home().join("tools")
}

/// wow-companion.exe in the companion's folder: beside this window's exe in a release,
/// the checkout's build in development (the two are built in different target folders).
fn companion() -> Option<PathBuf> {
    let home = home();
    [home.join("wow-companion.exe"), home.join("target").join("debug").join("wow-companion.exe")].into_iter().find(|exe| exe.exists())
}

#[cfg(test)]
mod tests {
    use super::{AuctionCheck, AuctionTest, Clip, Settings, Talk, judge};
    use std::sync::Arc;

    #[test]
    fn editing_credentials_retires_even_an_unfinished_test() {
        let mut check = AuctionCheck::default();
        let mut client = Settings::default();
        client.set("client_id", "first");
        let worker = Arc::clone(check.for_client(&client));
        *worker.lock().unwrap() = AuctionTest::Running;
        client.set("client_id", "second");
        assert!(matches!(*check.for_client(&client).lock().unwrap(), AuctionTest::Idle));
        *worker.lock().unwrap() = AuctionTest::Done(true, String::new());
        client.set("client_id", "first");
        assert!(matches!(*check.for_client(&client).lock().unwrap(), AuctionTest::Idle));
    }

    #[test]
    fn a_transcript_is_read_from_its_json_line_with_its_device() {
        let stdout = "model loaded in 1.66s\n6.1s of audio transcribed in 0.29s\ntext: Put Moonfire on the right bar.\n\
            {\"engine\":\"whisper\",\"text\":\"Put Moonfire on the right bar.\",\"audio_seconds\":6.1,\"took_ms\":290,\"device\":\"CUDA0 (NVIDIA GeForce RTX 4090)\"}\n";
        match judge(stdout, "") {
            Talk::Heard { text, timing, device } => {
                assert_eq!(text, "Put Moonfire on the right bar.");
                assert_eq!(timing, "6.1s of audio transcribed in 0.29s");
                assert_eq!(device.as_deref(), Some("CUDA0 (NVIDIA GeForce RTX 4090)"));
            }
            _ => panic!("expected a transcript"),
        }
    }

    #[test]
    fn a_failed_load_fails_and_says_so() {
        assert!(matches!(judge("", "Error: failed to load model\n"), Talk::Failed { .. }));
    }

    #[test]
    fn a_clip_writes_a_wav_header_the_reader_accepts() {
        let wav = Clip { samples: vec![0.0, 0.5, -0.5, 1.0], channels: 2, rate: 48_000 }.wav();
        assert_eq!(&wav[..4], b"RIFF");
        assert_eq!(&wav[8..16], b"WAVEfmt ");
        assert_eq!(wav.len(), 44 + 8);
        assert_eq!(u32::from_le_bytes(wav[24..28].try_into().unwrap()), 48_000);
    }
}
