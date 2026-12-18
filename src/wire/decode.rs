use super::{CATALOG, Chars, DEPTH, Item, KEYS, Line, UINT, UInt, Value, panel};
use std::collections::BTreeSet;

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn byte(&mut self) -> Option<u8> { self.0.split_off_first().copied() }

    fn count(&mut self) -> Option<usize> {
        Some(u16::from_be_bytes([self.byte()?, self.byte()?]) as usize)
    }

    fn text(&mut self, n: usize) -> Option<&'a str> {
        std::str::from_utf8(self.0.split_off(..n)?).ok()
    }

    fn value(&mut self, depth: usize) -> Option<Value> {
        if depth > DEPTH { return None }
        Some(match self.byte()? {
            b @ 0..=1 => Value::Bool(b == 1),
            2 => {
                let n = self.count()?;
                Value::Text(self.text(n)?.into())
            }
            3 => {
                let n = self.byte()?;
                let f = self.text(n.into())?.parse::<f64>().ok()?;
                if !f.is_finite() { return None }
                if f.fract() == 0.0 && f.abs() <= UINT as f64 { Value::Int(f as i128) }
                else { Value::Float(f) }
            }
            4 => {
                let mut items = Vec::new();
                for _ in 0..self.count()? { items.push(self.value(depth + 1)?); }
                Value::List(items)
            }
            5 => {
                let mut entries = Vec::new();
                let mut seen = BTreeSet::new();
                for _ in 0..self.count()? {
                    let key = match self.byte()? {
                        0 => {
                            let n = self.byte()?;
                            let key = self.text(n.into())?;
                            if !panel::valid_key(key) { return None }
                            key
                        }
                        id => *KEYS.get(id as usize - 1)?,
                    };
                    if !seen.insert(key) { return None }
                    entries.push((key.into(), self.value(depth + 1)?));
                }
                Value::Map(entries)
            }
            6 => {
                let n = self.byte()?;
                if !(1..=7).contains(&n) { return None }
                let mut v = 0u64;
                for _ in 0..n { v = v * 256 + u64::from(self.byte()?); }
                if v > UINT { return None }
                Value::Int(v.into())
            }
            _ => return None,
        })
    }
}

// Consume each declared field once. Any leftover field invalidates the message.
pub(super) struct Fields(Vec<(String, Value)>);
impl Fields {
    pub(super) fn take<T: Input>(&mut self, key: &str) -> Option<T::Output> {
        match self.0.iter().position(|(k, _)| k == key) {
            Some(at) => T::read(self.0.swap_remove(at).1),
            None => T::missing(),
        }
    }
}

pub(super) trait Input {
    type Output;
    fn missing() -> Option<Self::Output> { None }
    fn read(value: Value) -> Option<Self::Output>;
}
impl<const N: usize, const SINGLE: bool> Input for Chars<N, SINGLE> {
    type Output = String;
    fn read(value: Value) -> Option<String> {
        let Value::Text(s) = value else { return None };
        (s.len() <= N && !s.chars().any(|c| c.is_control() && (SINGLE || c != '\n'))).then_some(s)
    }
}
impl<const MAX: u64, const MIN: u64> Input for UInt<MAX, MIN> {
    type Output = u64;
    fn read(value: Value) -> Option<u64> {
        let Value::Int(i) = value else { return None };
        let n = u64::try_from(i).ok()?;
        (MIN..=MAX).contains(&n).then_some(n)
    }
}
impl<T: Input> Input for Option<T> {
    type Output = Option<T::Output>;
    fn missing() -> Option<Self::Output> { Some(None) }
    fn read(value: Value) -> Option<Self::Output> { T::read(value).map(Some) }
}
impl Input for bool {
    type Output = bool;
    fn read(value: Value) -> Option<bool> {
        if let Value::Bool(b) = value { Some(b) } else { None }
    }
}

pub(crate) fn decode(bytes: &[u8], carrier: &str) -> Option<Item> {
    let mut reader = Reader(bytes);
    let Value::Map(map) = reader.value(0)? else { return None };
    if !reader.0.is_empty() { return None }
    let mut fields = Fields(map);
    let name = fields.take::<Line>("kind")?;
    let kind = CATALOG.iter().find(|k| k.name == name)?;
    if !kind.carriers.contains(&carrier) || bytes.len() > kind.cap { return None }
    let item = Item::read(kind.name, &mut fields)?;
    fields.0.is_empty().then_some(item)
}
