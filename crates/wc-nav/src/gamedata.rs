//! Reading cached DB2 CSV tables from `%LOCALAPPDATA%\wow-companion\gamedata\<build>\`.
use anyhow::{Context, Result, bail};
use std::collections::HashMap;
use std::path::PathBuf;

use crate::env;

pub struct Table {
    pub headers: Vec<String>,
    header_idx: HashMap<String, usize>,
    pub rows: Vec<Vec<String>>,
}

impl Table {
    pub fn col(&self, name: &str) -> Result<usize> {
        self.header_idx
            .get(name)
            .copied()
            .with_context(|| format!("missing CSV column '{name}'"))
    }

    pub fn get<'a>(&self, row: &'a [String], col: usize) -> &'a str {
        row.get(col).map(String::as_str).unwrap_or("")
    }
}

/// Parse RFC 4180 CSV bytes (handles quoted fields, escaped `""`, embedded newlines, CRLF/LF, UTF-8 BOM).
pub fn parse_csv(mut text: &str) -> Result<Table> {
    if let Some(stripped) = text.strip_prefix('\u{feff}') {
        text = stripped;
    }
    let bytes = text.as_bytes();
    let mut i = 0;
    let mut rows: Vec<Vec<String>> = Vec::new();
    let mut row: Vec<String> = Vec::new();

    while i < bytes.len() {
        let mut field = String::new();
        if bytes[i] == b'"' {
            i += 1;
            while i < bytes.len() {
                if bytes[i] == b'"' {
                    if i + 1 < bytes.len() && bytes[i + 1] == b'"' {
                        field.push('"');
                        i += 2;
                    } else {
                        i += 1;
                        break;
                    }
                } else {
                    let start = i;
                    while i < bytes.len() && bytes[i] != b'"' {
                        i += 1;
                    }
                    field.push_str(&text[start..i]);
                }
            }
            // Skip any trailing spaces before comma/newline (none expected in standard CSV).
            while i < bytes.len() && bytes[i] != b',' && bytes[i] != b'\r' && bytes[i] != b'\n' {
                i += 1;
            }
        } else {
            let start = i;
            while i < bytes.len() && bytes[i] != b',' && bytes[i] != b'\r' && bytes[i] != b'\n' {
                i += 1;
            }
            field.push_str(&text[start..i]);
        }
        row.push(field);

        if i < bytes.len() && bytes[i] == b',' {
            i += 1;
            // If trailing comma at EOF, push empty final field.
            if i == bytes.len() {
                row.push(String::new());
                rows.push(std::mem::take(&mut row));
            }
        } else {
            if i < bytes.len() && bytes[i] == b'\r' {
                i += 1;
            }
            if i < bytes.len() && bytes[i] == b'\n' {
                i += 1;
            }
            rows.push(std::mem::take(&mut row));
        }
    }

    if rows.is_empty() {
        bail!("empty CSV table");
    }
    let headers = rows.remove(0);
    let header_idx: HashMap<String, usize> = headers
        .iter()
        .enumerate()
        .map(|(idx, h)| (h.clone(), idx))
        .collect();
    Ok(Table {
        headers,
        header_idx,
        rows,
    })
}

pub fn table_path(build: &str, name: &str) -> PathBuf {
    env::home_dir()
        .join("gamedata")
        .join(build)
        .join(format!("{name}.csv"))
}

pub fn load_table(build: &str, name: &str) -> Result<Table> {
    let path = table_path(build, name);
    let text = std::fs::read_to_string(&path).with_context(|| {
        format!(
            "missing cached DB2 table {} (expected at {})",
            name,
            path.display()
        )
    })?;
    parse_csv(&text).with_context(|| format!("parse CSV {}", path.display()))
}
