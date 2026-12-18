//! 錄音期間把預設輸出裝置靜音，錄音結束立刻恢復。
//!
//! 裝置以 UID 辨識。靜音前把 UID 寫入殘留紀錄檔；紀錄檔是「我們讓它靜音」的唯一依據，
//! 恢復、結束 App 與下次啟動的閃退復原都走同一個 `restore`，所以每次靜音只會恢復一次。
//! 恢復時只在裝置仍是靜音才解除，使用者自己解除或原本就靜音的都不會被改動。
//! 錄音中切換預設輸出裝置時只恢復原本被靜音的那一個，新裝置不跟著靜音。
use std::{
    ffi::{c_char, CStr, CString},
    fs,
    io::Write,
    os::unix::fs::OpenOptionsExt,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
};

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum State {
    /// 找不到該 UID 的裝置。
    Missing,
    /// 裝置沒有可設定的輸出靜音（例如 DisplayPort 螢幕喇叭）。
    Unsupported,
    Muted(bool),
}

pub trait Output: Send + Sync {
    fn default_uid(&self) -> Option<String>;
    fn state(&self, uid: &str) -> State;
    fn set(&self, uid: &str, muted: bool) -> bool;
}

unsafe extern "C" {
    fn murmur_output_default_uid(buffer: *mut c_char, capacity: usize) -> i32;
    fn murmur_output_mute_state(uid: *const c_char) -> i32;
    fn murmur_output_set_mute(uid: *const c_char, muted: i32) -> i32;
}

pub struct System;
impl Output for System {
    fn default_uid(&self) -> Option<String> {
        let mut buffer = [0 as c_char; 512];
        // 橋接最多寫入 capacity 個位元組並補結尾 NUL。
        unsafe {
            if murmur_output_default_uid(buffer.as_mut_ptr(), buffer.len()) != 0 {
                return None;
            }
            CStr::from_ptr(buffer.as_ptr())
                .to_str()
                .ok()
                .map(str::to_owned)
        }
    }
    fn state(&self, uid: &str) -> State {
        let Ok(uid) = CString::new(uid) else {
            return State::Missing;
        };
        match unsafe { murmur_output_mute_state(uid.as_ptr()) } {
            -1 => State::Missing,
            0 => State::Muted(false),
            1 => State::Muted(true),
            _ => State::Unsupported,
        }
    }
    fn set(&self, uid: &str, muted: bool) -> bool {
        CString::new(uid)
            .is_ok_and(|uid| unsafe { murmur_output_set_mute(uid.as_ptr(), i32::from(muted)) } == 0)
    }
}

pub struct Mute {
    out: Box<dyn Output>,
    record: PathBuf,
    /// 持有鎖才能讀寫紀錄與裝置；值為「已關閉」，App 結束後不再靜音。
    closed: Mutex<bool>,
}

/// 靜音的唯一擁有者：離開作用域（任何結束路徑）即恢復。
pub struct Guard(Arc<Mute>);

impl Drop for Guard {
    fn drop(&mut self) {
        self.0.restore();
    }
}

impl Mute {
    pub fn new(out: Box<dyn Output>, dir: &Path) -> Arc<Self> {
        Arc::new(Self {
            out,
            record: dir.join("muted-output"),
            closed: Mutex::new(false),
        })
    }

    pub fn system(dir: &Path) -> Arc<Self> {
        Self::new(Box::new(System), dir)
    }

    /// 靜音目前預設輸出裝置。已靜音、不支援或任何失敗都回傳 None，錄音照常。
    pub fn engage(self: &Arc<Self>) -> Option<Guard> {
        let closed = self.closed.lock().ok()?;
        if *closed {
            return None;
        }
        let uid = self.out.default_uid()?;
        if self.out.state(&uid) != State::Muted(false) {
            return None;
        }
        self.write_record(&uid).ok()?;
        if !self.out.set(&uid, true) {
            let _ = fs::remove_file(&self.record);
            return None;
        }
        Some(Guard(self.clone()))
    }

    /// 依殘留紀錄恢復。紀錄只在恢復成功、裝置已不在或已被解除時清除；
    /// 解除失敗則保留，留待下次啟動的 `recover` 再試一次。
    fn restore(&self) {
        let Ok(_closed) = self.closed.lock() else {
            return;
        };
        self.restore_locked();
    }

    fn restore_locked(&self) {
        let Ok(uid) = fs::read_to_string(&self.record) else {
            return;
        };
        let uid = uid.trim();
        let done = match self.out.state(uid) {
            State::Muted(true) => self.out.set(uid, false),
            _ => true,
        };
        if done {
            let _ = fs::remove_file(&self.record);
        }
    }

    /// 啟動時復原上次閃退留下的靜音；嘗試一次後無論結果都清除紀錄，不會永久留著。
    pub fn recover(&self) {
        self.restore();
        let _ = fs::remove_file(&self.record);
    }

    /// App 結束：同步恢復並拒絕之後的靜音（程序結束不會執行執行緒的解構）。
    pub fn shutdown(&self) {
        let Ok(mut closed) = self.closed.lock() else {
            return;
        };
        *closed = true;
        self.restore_locked();
    }

    fn write_record(&self, uid: &str) -> std::io::Result<()> {
        if let Some(dir) = self.record.parent() {
            fs::create_dir_all(dir)?;
        }
        let mut file = fs::OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(&self.record)?;
        file.write_all(uid.as_bytes())?;
        file.sync_all()
    }
}

#[cfg(test)]
pub mod tests {
    use super::*;
    use std::collections::HashMap;

    #[derive(Default)]
    pub struct Fake {
        pub default: Mutex<Option<String>>,
        pub devices: Mutex<HashMap<String, State>>,
        pub writes: Mutex<Vec<(String, bool)>>,
        pub fail_set: Mutex<bool>,
    }
    impl Fake {
        pub fn with(devices: &[(&str, State)], default: &str) -> Arc<Self> {
            let fake = Arc::new(Self::default());
            *fake.default.lock().unwrap() = Some(default.into());
            for (uid, state) in devices {
                fake.devices.lock().unwrap().insert((*uid).into(), *state);
            }
            fake
        }
        pub fn writes(&self) -> Vec<(String, bool)> {
            self.writes.lock().unwrap().clone()
        }
        pub fn state_of(&self, uid: &str) -> State {
            self.devices.lock().unwrap()[uid]
        }
    }
    impl Output for Arc<Fake> {
        fn default_uid(&self) -> Option<String> {
            self.default.lock().unwrap().clone()
        }
        fn state(&self, uid: &str) -> State {
            self.devices
                .lock()
                .unwrap()
                .get(uid)
                .copied()
                .unwrap_or(State::Missing)
        }
        fn set(&self, uid: &str, muted: bool) -> bool {
            if *self.fail_set.lock().unwrap() {
                return false;
            }
            self.writes.lock().unwrap().push((uid.into(), muted));
            if let Some(State::Muted(state)) = self.devices.lock().unwrap().get_mut(uid) {
                *state = muted;
            }
            true
        }
    }

    fn fixture(devices: &[(&str, State)]) -> (Arc<Fake>, Arc<Mute>, tempfile::TempDir) {
        let fake = Fake::with(devices, devices[0].0);
        let dir = tempfile::tempdir().unwrap();
        let mute = Mute::new(Box::new(fake.clone()), dir.path());
        (fake, mute, dir)
    }
    const SPEAKER: &str = "speaker";

    #[test]
    fn mutes_then_restores_exactly_once() {
        let (fake, mute, dir) = fixture(&[(SPEAKER, State::Muted(false))]);
        let guard = mute.engage().unwrap();
        assert_eq!(fake.state_of(SPEAKER), State::Muted(true));
        assert!(dir.path().join("muted-output").exists());
        drop(guard);
        assert_eq!(fake.state_of(SPEAKER), State::Muted(false));
        assert!(!dir.path().join("muted-output").exists());
        mute.restore();
        mute.shutdown();
        assert_eq!(
            fake.writes(),
            vec![(SPEAKER.into(), true), (SPEAKER.into(), false)]
        );
    }

    #[test]
    fn already_muted_is_left_alone() {
        let (fake, mute, dir) = fixture(&[(SPEAKER, State::Muted(true))]);
        assert!(mute.engage().is_none());
        assert!(fake.writes().is_empty());
        assert!(!dir.path().join("muted-output").exists());
        assert_eq!(fake.state_of(SPEAKER), State::Muted(true));
    }

    #[test]
    fn user_unmute_during_recording_is_respected() {
        let (fake, mute, dir) = fixture(&[(SPEAKER, State::Muted(false))]);
        let guard = mute.engage().unwrap();
        fake.devices
            .lock()
            .unwrap()
            .insert(SPEAKER.into(), State::Muted(false));
        drop(guard);
        assert_eq!(fake.writes(), vec![(SPEAKER.into(), true)]);
        assert!(!dir.path().join("muted-output").exists());
    }

    #[test]
    fn unsupported_or_failing_device_does_not_block_recording() {
        let (fake, mute, dir) = fixture(&[(SPEAKER, State::Unsupported)]);
        assert!(mute.engage().is_none());
        assert!(fake.writes().is_empty());
        assert!(!dir.path().join("muted-output").exists());

        let (fake, mute, dir) = fixture(&[(SPEAKER, State::Muted(false))]);
        *fake.fail_set.lock().unwrap() = true;
        assert!(mute.engage().is_none());
        assert!(!dir.path().join("muted-output").exists());

        let fake = Fake::default();
        let dir = tempfile::tempdir().unwrap();
        let mute = Mute::new(Box::new(Arc::new(fake)), dir.path());
        assert!(mute.engage().is_none());
    }

    #[test]
    fn switching_default_device_restores_only_the_muted_one() {
        let (fake, mute, _dir) = fixture(&[
            (SPEAKER, State::Muted(false)),
            ("airpods", State::Muted(false)),
        ]);
        let guard = mute.engage().unwrap();
        *fake.default.lock().unwrap() = Some("airpods".into());
        drop(guard);
        assert_eq!(fake.state_of(SPEAKER), State::Muted(false));
        assert_eq!(fake.state_of("airpods"), State::Muted(false));
        assert_eq!(
            fake.writes(),
            vec![(SPEAKER.into(), true), (SPEAKER.into(), false)]
        );
    }

    #[test]
    fn crash_residue_is_recovered_and_missing_device_touches_nothing() {
        let (fake, mute, dir) = fixture(&[(SPEAKER, State::Muted(false))]);
        std::mem::forget(mute.engage().unwrap());
        assert_eq!(fake.state_of(SPEAKER), State::Muted(true));
        // 模擬重啟：新的 Mute 讀同一個紀錄檔。
        let restarted = Mute::new(Box::new(fake.clone()), dir.path());
        restarted.recover();
        assert_eq!(fake.state_of(SPEAKER), State::Muted(false));
        assert!(!dir.path().join("muted-output").exists());

        // 殘留紀錄指向已不存在的裝置：不動其他裝置，並清除紀錄。
        fs::write(dir.path().join("muted-output"), "gone").unwrap();
        fake.devices
            .lock()
            .unwrap()
            .insert("other".into(), State::Muted(true));
        let before = fake.writes().len();
        restarted.recover();
        assert_eq!(fake.writes().len(), before);
        assert_eq!(fake.state_of("other"), State::Muted(true));
        assert!(!dir.path().join("muted-output").exists());
    }

    #[test]
    fn failed_restore_keeps_record_for_next_start_then_gives_up() {
        let (fake, mute, dir) = fixture(&[(SPEAKER, State::Muted(false))]);
        let guard = mute.engage().unwrap();
        *fake.fail_set.lock().unwrap() = true;
        drop(guard);
        assert!(dir.path().join("muted-output").exists());
        mute.recover();
        assert!(!dir.path().join("muted-output").exists());
    }

    #[test]
    fn shutdown_restores_synchronously_and_blocks_later_mute() {
        let (fake, mute, _dir) = fixture(&[(SPEAKER, State::Muted(false))]);
        let guard = mute.engage().unwrap();
        mute.shutdown();
        assert_eq!(fake.state_of(SPEAKER), State::Muted(false));
        drop(guard);
        assert!(mute.engage().is_none());
        assert_eq!(
            fake.writes(),
            vec![(SPEAKER.into(), true), (SPEAKER.into(), false)]
        );
    }
}

/// 實機驗證用（預設不執行，會真的改系統靜音）：
/// `MURMUR_MUTE_DIR=<紀錄目錄> MURMUR_MUTE_HOLD=<秒> cargo test real_device -- --ignored --nocapture`
/// 先印出原狀，靜音後讀回，等待期間可被強制結束；正常結束時恢復並讀回。
#[cfg(test)]
mod real {
    use super::*;
    #[test]
    #[ignore]
    fn real_device() {
        let dir = PathBuf::from(std::env::var("MURMUR_MUTE_DIR").unwrap());
        let hold: u64 = std::env::var("MURMUR_MUTE_HOLD").unwrap().parse().unwrap();
        let mute = Mute::system(&dir);
        let uid = System.default_uid().unwrap();
        println!("uid={uid} before={:?}", System.state(&uid));
        let guard = mute.engage();
        println!(
            "engaged={} during={:?}",
            guard.is_some(),
            System.state(&uid)
        );
        std::thread::sleep(std::time::Duration::from_secs(hold));
        drop(guard);
        println!("after={:?}", System.state(&uid));
    }
}
