pub fn blp(bytes: &[u8]) -> Result<(u32, u32, Vec<u8>), String> {
    if bytes.len() < 88 || !bytes.starts_with(b"BLP2") {
        return Err("expected BLP2".into());
    }
    let num = |i: usize| u32::from_le_bytes(bytes[i..i + 4].try_into().unwrap()) as usize;
    let (w, h) = (num(12), num(16));
    let data = bytes
        .get(num(20)..)
        .and_then(|v| v.get(..num(84)))
        .ok_or("truncated BLP")?;
    if bytes[8] == 3 && w.checked_mul(h).and_then(|n| n.checked_mul(4)) == Some(data.len()) {
        let mut rgba = data.to_vec();
        for pixel in rgba.chunks_exact_mut(4) {
            pixel.swap(0, 2);
        }
        return Ok((w as u32, h as u32, rgba));
    }
    if bytes[8] != 2 {
        return Err(format!("unsupported BLP encoding {}", bytes[8]));
    }
    let stride = if bytes[10] == 0 { 8 } else { 16 };
    let cols = w.div_ceil(4);
    if cols
        .checked_mul(h.div_ceil(4))
        .and_then(|n| n.checked_mul(stride))
        != Some(data.len())
    {
        return Err("invalid BLP size".into());
    }
    let mut rgba = vec![
        0;
        w.checked_mul(h)
            .and_then(|n| n.checked_mul(4))
            .ok_or("BLP dimensions")?
    ];
    let mut block = [0; 64];
    for (i, src) in data.chunks_exact(stride).enumerate() {
        match bytes[10] {
            0 => bcdec_rs::bc1(src, &mut block, 16),
            1 => bcdec_rs::bc2(src, &mut block, 16),
            7 => bcdec_rs::bc3(src, &mut block, 16),
            _ => return Err("unsupported BLP codec".into()),
        }
        let x = i % cols * 4;
        let y = i / cols * 4;
        let len = (w - x).min(4) * 4;
        for j in 0..(h - y).min(4) {
            let offset = ((y + j) * w + x) * 4;
            rgba[offset..offset + len].copy_from_slice(&block[j * 16..j * 16 + len])
        }
    }
    Ok((w as u32, h as u32, rgba))
}
#[cfg(feature = "lua")]
#[derive(Clone, Copy, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Atlas {
    pub file: u32,
    pub width: f32,
    pub height: f32,
    pub left_tex_coord: f32,
    pub right_tex_coord: f32,
    pub top_tex_coord: f32,
    pub bottom_tex_coord: f32,
    pub tiles_horizontally: bool,
    pub tiles_vertically: bool,
}
