//! Minimal NumPy `.npz` / `.npy` reader for comparing against Python's cached ADT bakes.
use anyhow::{Context, Result, bail, ensure};
use flate2::read::DeflateDecoder;
use std::collections::HashMap;
use std::io::Read;
use std::path::Path;

pub struct NpyArray {
    pub descr: String,
    pub fortran_order: bool,
    pub shape: Vec<usize>,
    pub data: Vec<u8>,
}

/// Read all entries from a `.npz` archive (ZIP of `.npy` files).
pub fn read_npz(path: &Path) -> Result<HashMap<String, NpyArray>> {
    let raw = std::fs::read(path).with_context(|| format!("read npz {}", path.display()))?;
    // Locate End of Central Directory (EOCD) signature 0x06054b50
    let eocd_sig = [0x50, 0x4b, 0x05, 0x06];
    let min_pos = raw.len().saturating_sub(65557);
    let mut eocd = None;
    for pos in (min_pos..=raw.len().saturating_sub(22)).rev() {
        if raw[pos..pos + 4] == eocd_sig {
            eocd = Some(pos);
            break;
        }
    }
    let eocd = eocd.context("ZIP EOCD not found")?;
    let total_entries = u16::from_le_bytes(raw[eocd + 10..eocd + 12].try_into().unwrap()) as usize;
    let cd_offset = u32::from_le_bytes(raw[eocd + 16..eocd + 20].try_into().unwrap()) as usize;

    let mut out = HashMap::with_capacity(total_entries);
    let mut at = cd_offset;
    for _ in 0..total_entries {
        ensure!(at + 46 <= raw.len() && &raw[at..at + 4] == b"PK\x01\x02", "bad ZIP central dir");
        let method = u16::from_le_bytes(raw[at + 10..at + 12].try_into().unwrap());
        let comp_size = u32::from_le_bytes(raw[at + 20..at + 24].try_into().unwrap()) as usize;
        let name_len = u16::from_le_bytes(raw[at + 28..at + 30].try_into().unwrap()) as usize;
        let extra_len = u16::from_le_bytes(raw[at + 30..at + 32].try_into().unwrap()) as usize;
        let comment_len = u16::from_le_bytes(raw[at + 32..at + 34].try_into().unwrap()) as usize;
        let local_off = u32::from_le_bytes(raw[at + 42..at + 46].try_into().unwrap()) as usize;
        let name = std::str::from_utf8(&raw[at + 46..at + 46 + name_len])?.to_string();
        at += 46 + name_len + extra_len + comment_len;

        ensure!(
            local_off + 30 <= raw.len() && &raw[local_off..local_off + 4] == b"PK\x03\x04",
            "bad ZIP local header"
        );
        let l_name_len = u16::from_le_bytes(raw[local_off + 26..local_off + 28].try_into().unwrap()) as usize;
        let l_extra_len = u16::from_le_bytes(raw[local_off + 28..local_off + 30].try_into().unwrap()) as usize;
        let data_start = local_off + 30 + l_name_len + l_extra_len;
        let comp = &raw[data_start..data_start + comp_size];
        let payload = match method {
            0 => comp.to_vec(),
            8 => {
                let mut dec = DeflateDecoder::new(comp);
                let mut buf = Vec::new();
                dec.read_to_end(&mut buf)?;
                buf
            }
            m => bail!("unsupported ZIP compression method {m}"),
        };
        let key = name.strip_suffix(".npy").unwrap_or(&name).to_string();
        out.insert(key, parse_npy(&payload)?);
    }
    Ok(out)
}

fn parse_npy(b: &[u8]) -> Result<NpyArray> {
    ensure!(b.len() >= 10 && &b[..6] == b"\x93NUMPY", "not an npy file");
    let major = b[6];
    let (hdr_len, hdr_start) = if major == 1 {
        (u16::from_le_bytes(b[8..10].try_into().unwrap()) as usize, 10)
    } else if major == 2 || major == 3 {
        (u32::from_le_bytes(b[8..12].try_into().unwrap()) as usize, 12)
    } else {
        bail!("unsupported npy version {major}");
    };
    let hdr = std::str::from_utf8(&b[hdr_start..hdr_start + hdr_len])?;
    let descr = extract_quoted(hdr, "'descr'")?;
    let fortran_order = hdr.contains("'fortran_order': True");
    let shape = extract_shape(hdr)?;
    Ok(NpyArray {
        descr,
        fortran_order,
        shape,
        data: b[hdr_start + hdr_len..].to_vec(),
    })
}

fn extract_quoted(hdr: &str, key: &str) -> Result<String> {
    let idx = hdr.find(key).with_context(|| format!("missing {key} in {hdr}"))?;
    let rest = &hdr[idx + key.len()..];
    let colon = rest.find(':').context("missing colon")?;
    let after = rest[colon + 1..].trim_start();
    let q = after.as_bytes()[0];
    ensure!(q == b'\'' || q == b'"', "expected quote in {hdr}");
    let end = after[1..].find(q as char).context("unterminated quote")?;
    Ok(after[1..1 + end].to_string())
}

fn extract_shape(hdr: &str) -> Result<Vec<usize>> {
    let idx = hdr.find("'shape'").context("missing shape")?;
    let rest = &hdr[idx + 7..];
    let lp = rest.find('(').context("missing (")?;
    let rp = rest[lp + 1..].find(')').context("missing )")?;
    let inner = rest[lp + 1..lp + 1 + rp].trim();
    if inner.is_empty() {
        return Ok(Vec::new());
    }
    let mut out = Vec::new();
    for part in inner.split(',') {
        let p = part.trim();
        if !p.is_empty() {
            out.push(p.parse()?);
        }
    }
    Ok(out)
}
