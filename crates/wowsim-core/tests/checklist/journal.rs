use serde_json::{Value, json};

// MT19937 with a one-word init_by_array seed. The recorded regression seeds
// identify complete worlds, including every draw before the first record.
pub struct Random {
    words: [u32; 624],
    at: usize,
}
impl Random {
    pub fn new(seed: u32) -> Self {
        Self::from_words(&[seed])
    }
    pub(super) fn from_words(seed: &[u32]) -> Self {
        let mut w = [0u32; 624];
        w[0] = 19650218;
        let mix = |x: u32, c| (x ^ (x >> 30)).wrapping_mul(c);
        for i in 1..624 {
            w[i] = mix(w[i - 1], 1812433253).wrapping_add(i as u32)
        }
        let mut i = 1;
        for pass in 0..2 {
            for step in 0..if pass == 0 { 624.max(seed.len()) } else { 623 } {
                w[i] = if pass == 0 {
                    (w[i] ^ mix(w[i - 1], 1664525))
                        .wrapping_add(seed[step % seed.len()])
                        .wrapping_add((step % seed.len()) as u32)
                } else {
                    (w[i] ^ mix(w[i - 1], 1566083941)).wrapping_sub(i as u32)
                };
                i += 1;
                if i == 624 {
                    w[0] = w[623];
                    i = 1
                }
            }
        }
        w[0] = 1 << 31;
        Self { words: w, at: 624 }
    }
    fn next(&mut self) -> u32 {
        let w = &mut self.words;
        if self.at == 624 {
            for i in 0..624 {
                let v = (w[i] & 0x80000000) | (w[(i + 1) % 624] & 0x7fffffff);
                w[i] = w[(i + 397) % 624] ^ (v >> 1) ^ ((v & 1) * 0x9908b0df);
            }
            self.at = 0;
        }
        let mut x = w[self.at];
        self.at += 1;
        x ^= x >> 11;
        x ^= (x << 7) & 0x9d2c5680;
        x ^= (x << 15) & 0xefc60000;
        x ^ (x >> 18)
    }
    pub fn below(&mut self, n: u32) -> u32 {
        assert!(n > 0);
        loop {
            let v = self.next() >> n.leading_zeros();
            if v < n {
                return v;
            }
        }
    }
    pub fn int(&mut self, a: u32, b: u32) -> u32 {
        a + self.below(b - a + 1)
    }
    pub fn pick<T: Copy>(&mut self, items: &[T]) -> T {
        items[self.below(items.len() as u32) as usize]
    }
    pub fn unit(&mut self) -> f64 {
        ((u64::from(self.next() >> 5) << 26) + u64::from(self.next() >> 6)) as f64
            / 9007199254740992.
    }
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
