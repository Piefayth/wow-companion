use std::{fs, path::PathBuf};
pub struct Temp(pub PathBuf);
impl Temp {
    pub fn new(label: &str) -> Self {
        let root = std::env::temp_dir().join(format!("wc-market-{label}-{}", std::process::id()));
        fs::create_dir(&root).unwrap();
        Self(root)
    }
}
impl Drop for Temp {
    fn drop(&mut self) {
        fs::remove_dir_all(&self.0).unwrap()
    }
}
