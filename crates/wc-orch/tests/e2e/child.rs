//! Subprocesses for the real executor and its blocking setup command.
//! The scripted agent stays in the parent to inspect the live store.
use super::*;
use anyhow::{Context, Result, ensure};
use std::{
    env,
    io::{self, BufRead, BufReader, Read, Write},
    process::{Command, Stdio},
};

#[derive(serde::Serialize, serde::Deserialize)]
enum Reply {
    Update(Progress),
    Done(Report),
}

struct Script;

impl Agents for Script {
    fn run(&self, req: &Request, progress: &mut dyn FnMut(&Progress)) -> Result<Report> {
        eprintln!("{}", serde_json::to_string(req)?);
        for line in io::stdin().lines() {
            match serde_json::from_str(&line?)? {
                Reply::Update(p) => {
                    progress(&p);
                    eprintln!();
                }
                Reply::Done(report) => return Ok(report),
            }
        }
        anyhow::bail!("agent disconnected")
    }
}

#[test]
#[ignore = "executor subprocess for the e2e launcher"]
fn executor() -> Result<()> {
    let store = Store::open(env::var_os("WC_TEST_STORE").context("store")?.into())?;
    exec::main(&store, &store.job_path(&env::var("WC_TEST_JOB")?), &Script)
}

#[test]
#[ignore = "setup subprocess held until the executor is stopped"]
fn hold_setup() -> Result<()> {
    let port: u16 = fs::read_to_string("marker")?.trim().parse()?;
    let mut stream = std::net::TcpStream::connect(("127.0.0.1", port))?;
    stream.read_exact(&mut [0])?;
    anyhow::bail!("setup released without stopping the executor")
}

fn respond(mut input: impl Read, mut out: impl Write, agents: &dyn Agents, line: &str) -> Result<()> {
    let mut req: serde_json::Value = serde_json::from_str(line).with_context(|| line.to_owned())?;
    let attachments: Vec<PathBuf> = serde_json::from_value(req["attachments"].take())?;
    let request = Request {
        worker: req["worker"].as_str().context("worker")?,
        model: req["model"].as_str(),
        effort: req["effort"].as_str(),
        dir: Path::new(req["dir"].as_str().context("dir")?),
        prompt: req["prompt"].as_str().context("prompt")?,
        output_schema: req["output_schema"].as_str(),
        resume: req["resume"].as_str(),
        attachments: &attachments,
        outputs_dir: req["outputs_dir"].as_str().map(Path::new),
        path_first: req["path_first"].as_str().map(PathBuf::from),
        temp_dir: req["temp_dir"].as_str().map(Path::new),
        last_message: Path::new(req["last_message"].as_str().context("last_message")?),
    };
    let report = agents.run(&request, &mut |p| {
        writeln!(out, "{}", serde_json::to_string(&Reply::Update(p.clone())).unwrap()).unwrap();
        // The next assertion may inspect the progress just published.
        input.read_exact(&mut [0]).unwrap();
    })?;
    writeln!(out, "{}", serde_json::to_string(&Reply::Done(report))?)?;
    Ok(())
}

pub fn launch(store: &Store, job: &JobSpec, agents: &dyn Agents) -> Result<()> {
    let mut cmd = Command::new(env::current_exe()?);
    cmd.args(["--ignored", "--exact", "child::executor", "--nocapture"])
        .env("WC_TEST_STORE", &store.root).env("WC_TEST_JOB", &job.id)
        .stdout(Stdio::null()).stderr(Stdio::piped());
    let mut child = exec::spawn(store, job, cmd)?;
    let mut input = BufReader::new(child.stderr.take().unwrap());
    let mut line = String::new();
    let response = if input.read_line(&mut line)? > 0 {
        respond(&mut input, child.stdin.take().unwrap(), agents, &line)
    } else {
        Ok(())
    };
    input.read_to_string(&mut line)?;
    let status = child.wait()?;
    response?;
    ensure!(status.success(), "executor {status}: {line}");
    Ok(())
}
