use super::{
    game::{Game, function, read},
    random::Random,
    temp::Temp,
};
use serde_json::{Value, json};
use std::collections::{BTreeMap, BTreeSet};

fn model() -> Game {
    let mut g = Game::new();
    g.run("Harvest={}");
    g.run(&read("addon/Harvest/Model.lua"));
    g.run("M=Harvest.Model");
    g
}

#[path = "reader.rs"]
mod reader;
use reader::*;
#[path = "queries.rs"]
mod queries;
use queries::*;

#[path = "journal.rs"]
mod journal;

#[path = "records.rs"]
mod history;

#[path = "collector.rs"]
mod collector;

#[path = "measure.rs"]
mod measure;

#[path = "lives.rs"]
mod lives;
