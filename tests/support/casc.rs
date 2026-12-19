use std::{
    fs,
    path::{Path, PathBuf},
};

// Valid storage with a WDC5 header for every required item table, but no sections.
pub fn malformed_tables(records: u32) -> Vec<(u32, Vec<u8>)> {
    let all14: &[(u32, u32)] = &[
        (1284818, 0xB191_1544),
        (1283021, 0xB94A_5807),
        (1283022, 0x029D_50FE),
        (1277741, 0xFFBB_8DC2),
        (1277743, 0xE0A6_BB08),
        (1277739, 0xF297_2767),
        (1277738, 0xD8C5_FD43),
        (1277742, 0x80A1_A0FA),
        (6156256, 0x30E3_2F7A),
        (6156258, 0xC2C8_66AF),
        (6156257, 0x72FD_7ADB),
        (1310245, 0x5D8C_EFA6),
        (1343609, 0x8E74_1A98),
        (1314689, 0x8645_BB79),
    ];
    let mut tables: Vec<_> = all14
        .iter()
        .map(|&(id, hash)| {
            let mut header = vec![0; 204];
            header[..4].copy_from_slice(b"WDC5");
            header[136..140].copy_from_slice(&records.to_le_bytes());
            header[152..156].copy_from_slice(&hash.to_le_bytes());
            (id, header)
        })
        .collect();
    tables.sort_by_key(|(id, _)| *id);
    tables
}

pub fn write_storage(root: &Path, tables: &[(u32, Vec<u8>)]) -> (PathBuf, Vec<u8>) {
    use wc_casc::content_key;
    let folder = root.join("Data/data");
    let config = root.join("Data/config/aa/bb");
    fs::create_dir_all(&folder).unwrap();
    fs::create_dir_all(&config).unwrap();
    fs::create_dir_all(root.join("_forever_")).unwrap();
    let build_key = "aabbccdd000000000000000000000000";
    fs::write(root.join(".build.info"),
        format!("Active!DEC:1|Product!STRING:0|Version!STRING:0|Build Key!HEX:16\n1|wowf|1.2.3.456|{build_key}\n")).unwrap();

    let mut root_data = b"TSFM".to_vec();
    for word in [100, 0, tables.len() as u32, 0x1000_0000, 2] {
        root_data.extend(word.to_le_bytes());
    }
    let mut next = 0;
    for (id, _) in tables {
        root_data.extend((id - next).to_le_bytes());
        next = id + 1;
    }
    for (_, data) in tables {
        root_data.extend(content_key(data));
    }

    let mut archive = vec![];
    let mut idx = vec![0; 24];
    idx[..4].copy_from_slice(&8u32.to_le_bytes());
    idx[12..16].copy_from_slice(&[4, 5, 9, 30]);
    idx[16..20].copy_from_slice(&((tables.len() as u32 + 2) * 18).to_le_bytes());
    let mut store = |bytes: &[u8]| {
        let entry = [b"BLTE\0\0\0\0N".as_slice(), bytes].concat();
        let key = content_key(&entry);
        idx.extend(&key[..9]);
        idx.push(0);
        idx.extend((archive.len() as u32).to_be_bytes());
        idx.extend((30 + entry.len() as u32).to_le_bytes());
        archive.extend([0u8; 30]);
        archive.extend(entry);
        (content_key(bytes), key)
    };
    let mut keys: Vec<_> = tables.iter().map(|(_, data)| store(data)).collect();
    let root_keys = store(&root_data);
    keys.push(root_keys);
    keys.sort();
    let mut enc = vec![0; 22 + 32 + 1024];
    enc[..9].copy_from_slice(b"EN\x01\x10\x10\0\x01\0\x01");
    enc[9..13].copy_from_slice(&1u32.to_be_bytes());
    enc[22..38].copy_from_slice(&keys[0].0);
    for ((ck, ek), entry) in keys.iter().zip(enc[54..].chunks_exact_mut(38)) {
        entry[0] = 1;
        entry[6..22].copy_from_slice(ck);
        entry[22..].copy_from_slice(ek);
    }
    let (ck, ek) = store(&enc);
    let hex = |b: [u8; 16]| b.iter().map(|x| format!("{x:02x}")).collect::<String>();
    fs::write(
        config.join(build_key),
        format!(
            "encoding = {} {}\nroot = {}\n",
            hex(ck),
            hex(ek),
            hex(root_keys.0)
        ),
    )
    .unwrap();
    fs::write(folder.join("0000000001.idx"), idx).unwrap();
    let path = folder.join("data.000");
    fs::write(&path, &archive).unwrap();
    (path, archive)
}
