use crate::i18n::Message as Msg;
use crate::model::Stored;
use std::{
    fs,
    io::Write,
    path::Path,
    sync::atomic::{AtomicU64, Ordering},
};
static SAVE_ID: AtomicU64 = AtomicU64::new(0);
use std::os::unix::fs::OpenOptionsExt;

pub fn load(path: &Path) -> Result<Stored, Msg> {
    match fs::read(path) {
        Ok(bytes) => {
            let stored: Stored = serde_json::from_slice(&bytes).map_err(|_| Msg::StorageInvalid)?;
            stored.settings.validate()?;
            Ok(stored)
        }
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Stored::default()),
        Err(_) => Err(Msg::StorageRead),
    }
}
pub fn save(path: &Path, stored: &Stored) -> Result<(), Msg> {
    let dir = path.parent().ok_or(Msg::StoragePath)?;
    fs::create_dir_all(dir).map_err(|_| Msg::StorageDirectory)?;
    let mut clean = stored.clone();
    if !clean.settings.history_enabled {
        clean.history.clear();
    }
    clean.history.truncate(100);
    let bytes = serde_json::to_vec_pretty(&clean).map_err(|_| Msg::StorageEncode)?;
    let temp = path.with_extension(format!(
        "{}.{}.tmp",
        std::process::id(),
        SAVE_ID.fetch_add(1, Ordering::Relaxed)
    ));
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&temp)
        .map_err(|_| Msg::StorageWrite)?;
    let result = file
        .write_all(&bytes)
        .and_then(|_| file.sync_all())
        .and_then(|_| fs::rename(&temp, path))
        .map_err(|_| Msg::StorageCommit);
    if result.is_err() {
        let _ = fs::remove_file(&temp);
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::History;
    use std::os::unix::fs::PermissionsExt;
    #[test]
    fn history_is_opt_in_and_private_on_disk() {
        let dir = std::env::temp_dir().join(format!(
            "murmur-storage-test-{}-{}",
            std::process::id(),
            SAVE_ID.fetch_add(1, Ordering::Relaxed)
        ));
        let path = dir.join("settings.json");
        let mut stored = Stored::default();
        stored.history.push(History {
            id: 1,
            text: "PRIVATE_TEST_ONLY".into(),
            mode: "raw".into(),
            app: "Synthetic".into(),
            seconds: 1.0,
        });
        save(&path, &stored).unwrap();
        assert!(!fs::read_to_string(&path)
            .unwrap()
            .contains("PRIVATE_TEST_ONLY"));
        assert_eq!(
            fs::metadata(&path).unwrap().permissions().mode() & 0o777,
            0o600
        );
        stored.settings.history_enabled = true;
        save(&path, &stored).unwrap();
        assert_eq!(load(&path).unwrap().history[0].text, "PRIVATE_TEST_ONLY");
        stored.settings.history_enabled = false;
        save(&path, &stored).unwrap();
        assert!(load(&path).unwrap().history.is_empty());
        fs::remove_dir_all(dir).unwrap();
    }
    #[test]
    fn corrupt_settings_are_not_silently_overwritten() {
        let dir = std::env::temp_dir().join(format!(
            "murmur-corrupt-test-{}-{}",
            std::process::id(),
            SAVE_ID.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&dir).unwrap();
        let path = dir.join("settings.json");
        fs::write(&path, "corrupt").unwrap();
        assert!(load(&path).is_err());
        assert_eq!(fs::read_to_string(&path).unwrap(), "corrupt");
        fs::remove_dir_all(dir).unwrap();
    }
}
