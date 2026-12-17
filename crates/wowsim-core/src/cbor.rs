//! C_EncodingUtil's CBOR, native as the game's own is: a C call, never counted as Lua
//! instructions. An array is a table whose keys are exactly 1..n; any other table is a map in
//! `next` order. A whole number within 2^53 is an integer, any other number a double; a string is
//! a text string; booleans are simple values and anything else is null. Reading back: an array a
//! list, a map a table, a byte or text string a string, a float the double its bits are, a tag the
//! item after it.
use crate::lua_ffi::{self as ffi, LUA_TBOOLEAN, LUA_TNUMBER, LUA_TSTRING, LUA_TTABLE, lua_State};
use std::ffi::c_int;

const MAX_DEPTH: usize = 200;

fn head(out: &mut Vec<u8>, major: u8, v: u64) {
    let m = major << 5;
    if v < 24 {
        out.push(m | v as u8);
    } else if v < 256 {
        out.extend([m | 24, v as u8]);
    } else if v < 65536 {
        out.push(m | 25);
        out.extend((v as u16).to_be_bytes());
    } else if v < 4294967296 {
        out.push(m | 26);
        out.extend((v as u32).to_be_bytes());
    } else {
        out.push(m | 27);
        out.extend(v.to_be_bytes());
    }
}

const LIMIT: f64 = 9007199254740992.0;

fn number(out: &mut Vec<u8>, v: f64) {
    if v.fract() == 0.0 && (-LIMIT..=LIMIT).contains(&v) {
        if v >= 0.0 {
            head(out, 0, v as u64)
        } else {
            head(out, 1, (-1.0 - v) as u64)
        }
    } else {
        out.push(0xfb);
        // NaN as the one quiet NaN, whatever its payload or sign
        let bits = if v.is_nan() { 0x7ff8_0000_0000_0000 } else { v.to_bits() };
        out.extend(bits.to_be_bytes());
    }
}

/// The value at `idx` appended to `out`.
unsafe fn encode(l: *mut lua_State, idx: c_int, out: &mut Vec<u8>, depth: usize) -> Result<(), String> {
    unsafe {
        let idx = ffi::abs_index(l, idx);
        match ffi::lua_type(l, idx) {
            LUA_TTABLE => {
                if depth > MAX_DEPTH {
                    return Err("SerializeCBOR: tables nested too deep".into());
                }
                if ffi::lua_checkstack(l, 4) == 0 {
                    return Err("SerializeCBOR: stack overflow".into());
                }
                let (mut count, mut array) = (0u64, true);
                let mut most = 0f64;
                ffi::lua_pushnil(l);
                while ffi::lua_next(l, idx) != 0 {
                    count += 1;
                    if array {
                        if ffi::lua_type(l, -2) == LUA_TNUMBER {
                            let k = ffi::lua_tonumber(l, -2);
                            if k >= 1.0 && k.fract() == 0.0 {
                                most = most.max(k);
                            } else {
                                array = false;
                            }
                        } else {
                            array = false;
                        }
                    }
                    ffi::lua_pop(l, 1);
                }
                if count > 0 && array && most == count as f64 {
                    head(out, 4, count);
                    for i in 1..=count {
                        ffi::lua_rawgeti(l, idx, i as c_int);
                        let r = encode(l, -1, out, depth + 1);
                        ffi::lua_pop(l, 1);
                        r?;
                    }
                } else {
                    head(out, 5, count);
                    ffi::lua_pushnil(l);
                    while ffi::lua_next(l, idx) != 0 {
                        let r = encode(l, -2, out, depth + 1).and_then(|_| encode(l, -1, out, depth + 1));
                        if r.is_err() {
                            ffi::lua_pop(l, 2);
                            return r;
                        }
                        ffi::lua_pop(l, 1);
                    }
                }
            }
            LUA_TSTRING => {
                let s = ffi::read_bytes(l, idx).unwrap_or_default();
                head(out, 3, s.len() as u64);
                out.extend_from_slice(s);
            }
            LUA_TNUMBER => number(out, ffi::lua_tonumber(l, idx)),
            LUA_TBOOLEAN => out.push(if ffi::lua_toboolean(l, idx) != 0 { 0xf5 } else { 0xf4 }),
            _ => out.push(0xf6),
        }
        Ok(())
    }
}

struct Reader<'a> {
    s: &'a [u8],
    i: usize,
}
impl Reader<'_> {
    fn take(&mut self, n: usize) -> Result<&[u8], String> {
        let end = self.i.checked_add(n).filter(|&e| e <= self.s.len()).ok_or("DeserializeCBOR: truncated")?;
        let out = &self.s[self.i..end];
        self.i = end;
        Ok(out)
    }
    fn uint(&mut self, n: usize) -> Result<u64, String> {
        Ok(self.take(n)?.iter().fold(0u64, |v, &b| v << 8 | b as u64))
    }
}

/// The next item pushed onto the stack.
unsafe fn decode(l: *mut lua_State, r: &mut Reader, depth: usize) -> Result<(), String> {
    unsafe {
        if depth > MAX_DEPTH || ffi::lua_checkstack(l, 3) == 0 {
            return Err("DeserializeCBOR: items nested too deep".into());
        }
        let first = r.take(1)?[0];
        let (major, info) = (first >> 5, first & 31);
        if major == 7 {
            match info {
                25 => {
                    let h = r.uint(2)? as u32;
                    let (sign, exp, man) = (if h & 0x8000 != 0 { -1.0 } else { 1.0 }, (h >> 10) & 31, (h & 1023) as f64);
                    let v = match exp {
                        31 if man == 0.0 => sign / 0.0,
                        31 => f64::NAN,
                        0 => sign * man * 2f64.powi(-24),
                        e => sign * (man + 1024.0) * 2f64.powi(e as i32 - 25),
                    };
                    ffi::lua_pushnumber(l, v)
                }
                26 => ffi::lua_pushnumber(l, f32::from_bits(r.uint(4)? as u32) as f64),
                27 => ffi::lua_pushnumber(l, f64::from_bits(r.uint(8)?)),
                20 | 21 => ffi::lua_pushboolean(l, (info == 21) as c_int),
                _ => ffi::lua_pushnil(l),
            }
            return Ok(());
        }
        let v: f64 = match info {
            0..=23 => info as f64,
            24 => r.uint(1)? as f64,
            25 => r.uint(2)? as f64,
            26 => r.uint(4)? as f64,
            27 => {
                // (past 2^53 a double holds it rounded: its halves summed once, a negative's one added first)
                let (hi, lo) = (r.uint(4)? as f64, r.uint(4)? as f64);
                if major == 1 {
                    ffi::lua_pushnumber(l, -(hi * 4294967296.0 + (lo + 1.0)));
                    return Ok(());
                }
                hi * 4294967296.0 + lo
            }
            _ => return Err("DeserializeCBOR: indefinite or reserved length".into()),
        };
        match major {
            0 => ffi::lua_pushnumber(l, v),
            1 => ffi::lua_pushnumber(l, -1.0 - v),
            2 | 3 => {
                let s = r.take(v as usize)?;
                ffi::push_bytes(l, s);
            }
            4 => {
                ffi::lua_createtable(l, v.min(1048576.0) as c_int, 0);
                for k in 1..=v as u64 {
                    decode(l, r, depth + 1)?;
                    ffi::lua_rawseti(l, -2, k as c_int);
                }
            }
            5 => {
                ffi::lua_createtable(l, 0, v.min(1048576.0) as c_int);
                for _ in 0..v as u64 {
                    decode(l, r, depth + 1)?;
                    decode(l, r, depth + 1)?;
                    if ffi::lua_type(l, -2) == ffi::LUA_TNIL || ffi::lua_type(l, -2) == LUA_TNUMBER && ffi::lua_tonumber(l, -2).is_nan() {
                        return Err("DeserializeCBOR: a map key is nil or NaN".into());
                    }
                    ffi::lua_rawset(l, -3);
                }
            }
            _ => return decode(l, r, depth + 1), // a tag: the item after it is the item
        }
        Ok(())
    }
}

pub unsafe extern "C-unwind" fn serialize(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let mut out = Vec::new();
            encode(l, 1, &mut out, 0)?;
            ffi::push_bytes(l, &out);
            Ok(1)
        })
    }
}

pub unsafe extern "C-unwind" fn deserialize(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let bytes = ffi::read_bytes(l, 1).ok_or("DeserializeCBOR: expected a string")?;
            // the source stays on the stack, so the borrowed bytes live through the read
            let mut r = Reader { s: bytes, i: 0 };
            decode(l, &mut r, 0)?;
            Ok(1)
        })
    }
}
