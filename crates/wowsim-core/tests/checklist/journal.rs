use serde_json::{Value, json};

#[path = "../shared/random.rs"]
mod random;
pub use random::Random;

impl Random {
    fn quests(&mut self, max: u32) -> Vec<u32> {
        let mut pool = (1..=9).collect::<Vec<_>>();
        let mut q = vec![];
        for _ in 0..self.below(max + 1) {
            q.push(pool.swap_remove(self.below(pool.len() as u32) as usize))
        }
        q.sort();
        q
    }
    fn ids(&mut self, max: u32) -> Option<String> {
        let q = self.quests(max);
        (!q.is_empty()).then(|| q.iter().map(u32::to_string).collect::<Vec<_>>().join(","))
    }
    pub fn record(&mut self, map: u32, npc: u32, obj: u32) -> Value {
        let x = self.below(1001);
        let y = self.below(1001);
        let kind = self.pick(&[
            "unit", "unit", "dialog", "dialog", "vendor", "trainer", "handin", "offer", "offer",
            "loot", "vignette", "kill", "corpse", "at", "done", "done", "log", "level", "skill",
        ]);
        let mut rec = match kind {
            "done" => {
                json!({"base":self.unit()<0.4,"add":self.ids(4),"drop":if self.unit()<0.2 {self.ids(1)} else {None}})
            }
            "log" => {
                json!({"rows":self.quests(3).into_iter().map(|quest|json!({"quest":quest,"state":self.pick(&["held","ready","ready","failed"])})).collect::<Vec<_>>()})
            }
            "skill" => json!({"line":self.pick(&[182,393]),"rank":self.int(1,3)}),
            "level" => json!({"level":self.int(1,12)}),
            "unit" => {
                json!({"via":self.pick(&["plate","soft"]),"npc":npc,"level":10,"class":"normal","reaction":self.int(1,8),"dead":self.pick(&[true,false]),"attack":self.unit()<0.4})
            }
            "vendor" => {
                json!({"npc":npc,"hid":self.pick(&[None,Some(2)]),"repair":self.pick(&[None,Some(true),Some(false)]),
 "rows":(0..self.below(4)).map(|_|json!({"item":self.int(1,99),"price":5,"stack":1,"stock":self.pick(&[-1,-1,0,3]),"usable":self.pick(&[true,false])})).collect::<Vec<_>>()})
            }
            "trainer" => {
                json!({"npc":npc,"filtered":self.pick(&[Some(true),Some(false),Some(false),None]),"hid":self.pick(&[None,None,Some(1)]),"reaction":self.int(4,8),
 "rows":(0..self.below(4)).map(|_|json!({"spell":self.int(1,99),"cost":self.pick(&[0,10]),"level":self.pick(&[0,5]),"state":self.pick(&["available","unavailable"]),"rank":(self.unit()<0.5).then_some(35)})).collect::<Vec<_>>()})
            }
            "kill" => json!({"k":self.int(1,30),"npc":npc,"group":self.pick(&[0,0,2])}),
            "corpse" => {
                json!({"k":self.int(1,30),"npc":npc,"result":self.pick(&["lootable","empty","tagged","unknown"]),"by":"read"})
            }
            "at" => json!({}),
            _ => {
                let src = if matches!(kind, "dialog" | "offer") {
                    self.pick(&["npc", "npc", "object"])
                } else {
                    self.pick(&["npc", "object"])
                };
                let mut r = match kind {
                    "dialog" => json!({"what":self.pick(&["merchant","gossip","quest"])}),
                    "handin" => json!({"quest":self.int(1,9)}),
                    "offer" => {
                        json!({"window":self.pick(&["gossip","greeting","detail","progress","reward"]),"hid":self.pick(&[None,None,Some(1)]),
 "rows":self.quests(3).into_iter().map(|quest|json!({"quest":quest,"state":self.pick(&["offer","offer","active","ready"])})).collect::<Vec<_>>()})
                    }
                    "loot" => {
                        json!({"window":if src=="object"{self.pick(&["open","open","herb","mine"])}else{"kill"},"group":0,"copper":3})
                    }
                    "vignette" => json!({"vignette":self.int(1,50),"type":0}),
                    _ => unreachable!(),
                };
                r["src"] = json!(src);
                r["id"] = json!(if src == "npc" { npc } else { obj });
                r
            }
        };
        rec["kind"] = json!(kind);
        if matches!(
            kind,
            "unit" | "vendor" | "trainer" | "dialog" | "loot" | "vignette" | "kill" | "at"
        ) {
            rec["map"] = json!(map);
            rec["x"] = json!(x);
            rec["y"] = json!(y);
        }
        rec
    }
}
