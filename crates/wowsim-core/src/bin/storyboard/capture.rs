use super::*;

pub(crate) struct Options<'a> {
    pub size: &'a str,
    pub mode: &'a str,
    pub screens: Option<&'a str>,
    pub cols: usize,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Scene {
    Empty,
    Cold,
    Rich,
    Agent,
}

fn scene(state: &str) -> Scene {
    match state {
        "empty" => Scene::Empty,
        "cold" | "loading" => Scene::Cold,
        "populated" | "active" => Scene::Rich,
        "transcript" | "live_v2" => Scene::Agent,
        _ => unreachable!(),
    }
}

pub(crate) fn snapshot_meta(s: &mut Session, path: Option<&Path>) -> Result<(V, Image)> {
    let start = Instant::now();
    let (render, image) = s.render(1, Some(40.), path)?;
    let image = image.unwrap();
    let mut meta = s.run(&json!({"op":"audit"}))?;
    let mut diag = s.sim.eval_json(
        "local d=Diagnostics(true) d.time=GetTime() return d",
        "@capture",
        &V::Null,
    )?;
    let blank = render["non_blank_coverage"].as_f64().unwrap() <= 0.01 || render["pixel_std"].as_f64().unwrap() <= 1.;
    for (key, field) in [("errors", "lua_errors"), ("problems", "wc_problems")] {
        meta[field] = if diag[key] == json!({}) {
            json!([])
        } else {
            diag[key].take()
        };
    }
    let failed = blank
        || meta["lua_errors"] != json!([])
        || meta["wc_problems"] != json!([])
        || meta["overlap_count"] != 0
        || meta["overflow_count"] != 0;
    let status = if failed {
        "FAIL"
    } else if meta["visible_fontstrings"] == 0 {
        "WARN"
    } else {
        "PASS"
    };
    meta["status"] = json!(status);
    meta["width"] = json!(image.w);
    meta["height"] = json!(image.h);
    meta["sim_time"] = diag["time"].take();
    meta["wall_ms"] = json!(start.elapsed().as_secs_f64() * 1000.);
    meta["is_blank_flash"] = json!(blank);
    meta["non_blank_coverage"] = render["non_blank_coverage"].clone();
    meta["pixel_std"] = render["pixel_std"].clone();
    Ok((meta, image))
}

fn capture(s: &mut Session, out: &Path, slug: &str) -> Result<(V, Image)> {
    let file = format!("frames/{slug}.png");
    let (mut meta, image) = snapshot_meta(s, Some(&out.join(&file)))?;
    meta["slug"] = json!(slug);
    meta["png_path"] = json!(file);
    Ok((meta, image))
}

pub(crate) fn goto_screen(s: &mut Session, screen: &str) -> Result<()> {
    let arg = (screen == "compendium:item").then_some(13468);
    s.run(&json!({"op":"goto","screen":screen,"arg":arg}))?;
    Ok(())
}

pub(crate) fn screen_frame(s: &mut Session, out: &Path, (screen, state): (&str, &str)) -> Result<(V, Image)> {
    match state {
        "transcript" => {}
        "live_v2" => {
            for _ in 0..3 {
                stream::deliver(s)?;
            }
            s.tick(0.05, 10)?;
        }
        "loading" => {
            s.sim.call_global_noargs("SellOpen")?;
            s.tick(0.05, 14)?;
        }
        _ => goto_screen(s, screen)?,
    }
    s.sim
        .eval_json("if __wc then __wc.story(...) end", "@capture", &json!(screen))?;
    let slug = format!("{}__{state}", screen.replace(':', "_"));
    let (mut meta, image) = capture(s, out, &slug)?;
    meta["screen"] = json!(screen);
    meta["state"] = json!(state);
    meta["title"] = json!(screen);

    Ok((meta, image))
}

impl Options<'_> {
    fn session<T>(&self, root: &Path, scene: Scene, f: impl FnOnce(&mut Session) -> Result<T>) -> Result<T> {
        let start = |s: &mut Session| {
            s.run(&json!({"op":"size","size":self.size}))?;
            if self.mode == "mouse" {
                s.run(&json!({"op":"mode","mode":self.mode}))?;
            }
            match scene {
                Scene::Empty => s.sim.exec(
                    r#"
                    FIRE("AUCTION_HOUSE_SHOW")
                    FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW",Enum.PlayerInteractionType.Auctioneer)
                    FIRE("MAIL_SHOW")
                    FIRE("MAIL_INBOX_UPDATE")
                "#,
                )?,
                Scene::Agent => {
                    s.run(&json!({"op":"goto","screen":"chat"}))?;
                }
                _ => {}
            }
            f(s)
        };
        if scene == Scene::Agent {
            stream::connected(root, include_str!("draft.json"), start)
        } else {
            with_session(&pack::Pack::load(root, &[])?, |s| {
                wowsim_core::offline::public_player(s.sim)?;
                if scene == Scene::Cold {
                    s.sim.exec(include_str!("auction.lua"))?;
                    s.sim.exec(include_str!("sell.lua"))?;
                }
                let fixtures = (scene == Scene::Rich).then(|| s.pack.fixtures());
                s.run(&json!({"op":"boot","fixtures":fixtures}))?;
                start(s)
            })
        }
    }

    fn group(&self, root: &Path, out: &Path, group: Scene) -> Result<Vec<(usize, V, Image)>> {
        let mut frames = vec![];
        let mut wanted = ORDER
            .iter()
            .enumerate()
            .filter(|(_, (screen, state))| {
                scene(state) == group
                    && self.screens.is_none_or(|filters| {
                        let family = screen.split_once(':').unwrap().0;
                        filters.split(',').any(|f| {
                            [
                                family,
                                *screen,
                                &format!("{screen}:{state}"),
                                &format!("{screen}/{state}"),
                            ]
                            .iter()
                            .any(|key| f.trim().eq_ignore_ascii_case(key))
                        })
                    })
            })
            .peekable();
        if wanted.peek().is_none() {
            return Ok(frames);
        }
        self.session(root, group, |s| {
            for (i, &(screen, state)) in wanted {
                let (meta, image) = screen_frame(s, out, (screen, state))?;
                frames.push((i, meta, image));
            }
            Ok(())
        })?;
        Ok(frames)
    }

    pub(super) fn storyboard(&self, root: &Path, out: &Path) -> Result<V> {
        // Each group boots its own Lua VM. Only finished captures leave the worker.
        let mut frames = std::thread::scope(|scope| -> Result<_> {
            let jobs = [Scene::Empty, Scene::Cold, Scene::Rich, Scene::Agent]
                .map(|group| scope.spawn(wc_tickets::parallel::worker(move || self.group(root, out, group).map_err(|e| e.to_string()))));
            let mut frames = vec![];
            for job in jobs {
                frames.extend(job.join().unwrap()?);
            }
            Ok(frames)
        })?;
        frames.sort_by_key(|(i, _, _)| *i);
        if frames.is_empty() {
            return Err("no matching screens".into());
        }
        let path = out.join("storyboard.png");
        let cells = frames
            .iter()
            .map(|(_, e, img)| {
                (
                    format!(
                        "{}  {}  {}",
                        e["screen"].as_str().unwrap(),
                        e["state"].as_str().unwrap(),
                        e["status"].as_str().unwrap()
                    ),
                    Some(img),
                )
            })
            .collect::<Vec<_>>();
        sheet(&path, self.cols, &cells)?;
        let entries = frames.into_iter().map(|(_, meta, _)| meta).collect::<Vec<_>>();
        let count = |status: &str| entries.iter().filter(|e| e["status"] == status).count();
        Ok(
            json!({"ok":count("FAIL")==0,"failed":count("FAIL"),"passed":count("PASS"),"warned":count("WARN"),"total":entries.len(),
            "entries":entries,"contact_sheet":path,"screen_w":1280,"screen_h":800}),
        )
    }

    pub(super) fn filmstrip(&self, root: &Path, out: &Path, name: &str) -> Result<V> {
        let (group, labels) = if name == FILMS[0] {
            (
                Scene::Cold,
                [
                    "open_uncached",
                    "wave1_lotus_cached",
                    "wave2_all_cached",
                    "prices_resolved",
                ],
            )
        } else if name == FILMS[1] {
            (
                Scene::Agent,
                ["chat_only", "panel_draft_v1", "panel_draft_v2", "panel_draft_v3"],
            )
        } else {
            return Err(format!("unknown filmstrip {name}, available: {}", FILMS.join(", ")).into());
        };
        self.session(root, group, |s| {
            let mut images = Vec::<Image>::new();
            let mut frames = vec![];
            for (i, label) in labels.into_iter().enumerate() {
                let trace = if group == Scene::Cold {
                    s.sim
                        .exec(["SellOpen()", "CacheItems(13468)", "CacheItems(15417,12363)", "Resolve()"][i])?;
                    s.tick(0.05, if i == 3 { 14 } else { 5 })?;
                    let mut trace = s.sim.eval_json("return Trace()", "@sell", &V::Null)?;
                    if trace["cached_ids"] == json!({}) {
                        trace["cached_ids"] = json!([]);
                    }
                    trace
                } else {
                    if i > 0 {
                        stream::deliver(s)?;
                    }
                    s.tick(0.05, if i == 0 { 5 } else { 10 })?;
                    s.sim.eval_json(
                        "return {panel_open=not not WC.Panel.IsOpen(''),panel_title=WC.Panel.Title('')}",
                        "@panel",
                        &V::Null,
                    )?
                };
                let (mut meta, image) = capture(s, out, &format!("{i:02}_{label}"))?;
                meta["state_trace"] = trace;
                meta["index"] = json!(i);
                meta["label"] = json!(label);
                let metrics = images.last().map_or_else(
                    || json!({"mae":0.,"ssim":1.,"changed_ratio":0.,"max_abs_diff":0}),
                    |prev| prev.diff(&image).0,
                );
                for k in ["mae", "ssim", "changed_ratio", "max_abs_diff"] {
                    meta[format!("{k}_prev")] = metrics[k].clone();
                }
                meta["is_duplicate"] = json!(i > 0 && metrics["max_abs_diff"] == 0 && metrics["size_changed"] == false);
                images.push(image);
                frames.push(meta);
            }
            let path = out.join("filmstrip.png");
            let cells = frames
                .iter()
                .zip(&images)
                .map(|(f, img)| {
                    (
                        format!("{}  {}", f["label"].as_str().unwrap(), f["status"].as_str().unwrap()),
                        Some(img),
                    )
                })
                .collect::<Vec<_>>();
            sheet(&path, self.cols, &cells)?;
            let duplicates = frames.iter().filter(|f| f["is_duplicate"] == true).count();
            let blanks = frames.iter().filter(|f| f["is_blank_flash"] == true).count();
            Ok(
                json!({"name":name,"frames":frames,"filmstrip_png":path,"total_frames":frames.len(),
                "unique_frames":frames.len()-duplicates,"duplicate_frames":duplicates,"blank_flashes":blanks,
                "transitions":frames.len()-1-duplicates,"ok":frames.iter().all(|f|f["status"]!="FAIL")}),
            )
        })
    }
}
