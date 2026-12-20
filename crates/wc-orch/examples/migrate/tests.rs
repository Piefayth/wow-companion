use super::*;
use wc_orch::commands;

#[test]
fn migrate_live_journals_including_the_upgrade_action() -> Result<()> {
    let temp = tempfile::tempdir()?;
    let repo = temp.path();
    let git = |args: &[&str]| git::git(repo, args);
    git(&["init", "-q", "-b", "main"])?;
    git(&["config", "user.name", "Orch"])?;
    git(&["config", "user.email", "orch@test"])?;
    git(&["commit", "--allow-empty", "-qm", "base"])?;
    let base = git(&["rev-parse", "HEAD"])?;
    let mut heads = vec![];
    let mut merges = vec![];
    let mut members = vec![];
    for id in ["a", "b"] {
        let branch = format!("orch/{id}");
        git(&["checkout", "-qb", &branch, &base])?;
        git(&["commit", "--allow-empty", "-qm", id])?;
        heads.push(git(&["rev-parse", "HEAD"])?);
        git(&["checkout", "-q", "main"])?;
        git(&["merge", "--no-ff", "-q", "-m", &format!("Merge {branch} ({id}): {id}"), &branch])?;
        merges.push(git(&["rev-parse", "HEAD"])?);
        members.push(json!({"id":id, "branch":branch, "title":id}));
    }
    let store = Store::open(repo.join("board"))?;
    store.edit_queue(|q| {
        q.policy.repo = repo.to_string_lossy().into_owned();
        q.policy.base_branch = "main".into();
        q.policy.tries = 4;
        q.tasks.push(Task::new("a".parse()?, "a"));
        q.tasks.push(Task::new("b".parse()?, "b"));
        q.tasks.push(Task::new("queued".parse()?, "queued"));
        Ok(())
    })?;
    let id = "a".parse()?;
    let b = "b".parse()?;
    let outputs = store.outputs_dir(&id, "a1");
    fs::create_dir_all(outputs.join("lib"))?;
    fs::write(outputs.join(APPLY_SCRIPT), "Get-Content $PSScriptRoot/lib/message")?;
    fs::write(outputs.join("lib/message"), "approved")?;
    let tip = &merges[1];
    let short = &tip[..9];
    fs::write(store.job_path("ab"), json!({"cards":members}).to_string())?;
    for (i, card) in [&id, &b].into_iter().enumerate() {
        let work = format!("{card}1");
        fs::write(store.job_path(&work), json!({"cards":[members[i]]}).to_string())?;
        let mut revision = json!({"outcome":"revision", "head":heads[i], "ahead":1});
        if i == 0 {
            revision["outputs"] = json!(["apply.ps1", "lib/message"]);
            revision["summary"] = json!("upgrade");
            revision["plan"] = json!({"script":"apply.ps1","description":"upgrade"});
        }
        let mut events = vec![
            json!({"event":"stopped"}),
            json!({"event":"granted","answer":"go"}),
            json!({"event":"launched","kind":"work","job":work,"slot":"slot-1"}),
            json!({"event":"finished","job":work,"outcome":revision}),
            json!({"event":"launched","kind":"check","job":"c","slot":"slot-1"}),
            json!({"event":"finished","job":"c","outcome":{"outcome":"vote","revision":work,"gate":"checks",
                "verdict":{"verdict":"pass","judged":{"base":base,"head":heads[i]}}}}),
        ];
        if i == 0 {
            events.push(json!({"event":"approved","revision":work}));
        }
        events.push(json!({"event":"launched","kind":"merge","job":"ab","slot":"merge"}));
        events.push(json!({"event":"finished","job":"ab","outcome":{"outcome":"merged","commit":short}}));
        if i == 0 {
            events.push(json!({"event":"launched","kind":"apply","job":"f","slot":"apply"}));
        }
        let mut bytes = vec![];
        for mut e in events {
            e["ts"] = json!(10);
            serde_json::to_writer(&mut bytes, &e)?;
            bytes.push(b'\n');
        }
        fs::write(store.journal_path(card), bytes)?;
    }
    let dir = repo.join("staging");
    fs::create_dir(&dir)?;
    let original = sources(&store)?;
    assert!(store.journal(&id).is_err());
    let staged = store.locked(|writer| stage(writer, &dir))?;
    assert_eq!(sources(&store)?, original);
    assert_eq!(staged.state(&id)?.running.unwrap().kind, JobKind::Apply);
    assert!(store.locked(|writer| publish(writer, &dir)).is_err(), "the old executor still owns Apply");
    let append = |value: Value| fs::write(store.journal_path(&id), [&original[&id][..], format!("{value}\n").as_bytes()].concat());
    append(json!({"event":"stopped","ts":11}))?;
    assert!(store.locked(|writer| publish(writer, &dir)).is_err(), "a concurrent stop must not be lost");
    assert!(!store.root.join(BACKUP).exists());
    append(json!({"event":"finished","job":"f","ts":11,
        "outcome":{"outcome":"applied","revision":"a1","at":short,"ok":true}}))?;
    let completed = fs::read(store.journal_path(&id))?;
    store.locked(|writer| publish(writer, &dir))?;
    assert_eq!(fs::read(store.root.join(BACKUP).join("a.jsonl"))?, completed);
    assert!(store.locked(|writer| stage(writer, &repo.join("again"))).is_err());
    let status = commands::status(&store, None)?;
    assert_eq!(status.cards[2].state.stage, Stage::Work);
    for (i, card) in status.cards[..2].iter().enumerate() {
        assert!(card.state.is_done());
        assert_eq!(card.state.answers, ["go"]);
        assert_eq!(card.state.remaining, 3);
        let r = card.state.current_revision().unwrap();
        assert_eq!(r.revision.head, heads[i]);
        assert_eq!(r.revision.branch, members[i]["branch"]);
        assert_eq!(r.revision.base, base);
        assert_eq!(r.effects.landed.as_ref(), Some(tip));
        assert_eq!(r.effects.contribution.as_ref(), Some(&merges[i]));
    }
    let r = status.cards[0].state.current_revision().unwrap();
    assert_eq!(r.effects.applied.as_ref().unwrap().at, *tip);
    fs::write(outputs.join("lib/message"), "edited")?;
    assert_eq!(store.read_output(&id, "a1", "lib/message")?.0, b"approved");
    let restored = store.locked(|w| w.action_dir(&id, &r.revision.outputs))?;
    assert_eq!(fs::read(restored.path().join("lib/message"))?, b"approved");
    Ok(())
}
