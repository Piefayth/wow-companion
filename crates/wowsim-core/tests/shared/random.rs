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
    pub fn from_words(seed: &[u32]) -> Self {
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
}
