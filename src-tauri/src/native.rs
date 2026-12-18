use crate::i18n::Message as Msg;
use std::{
    ffi::{c_char, c_void},
    ptr, slice,
};
use tokio::sync::oneshot;
use zeroize::{Zeroize, Zeroizing};

unsafe extern "C" {
    fn murmur_capture_target(
        command: i32,
        text: *mut *mut c_char,
        length: *mut usize,
        key: u16,
        mods: u8,
    ) -> i32;
    fn murmur_show_without_activation(window: *mut std::ffi::c_void);
    fn murmur_preferred_languages(length: *mut usize) -> *mut c_char;
    fn murmur_watch_locale(callback: Option<extern "C" fn()>);
    fn murmur_insert(
        text: *const u8,
        length: usize,
        callback: extern "C" fn(*mut c_void, i32),
        context: *mut c_void,
    );
    fn murmur_release_target();
    fn murmur_stage_result(text: *const u8, length: usize) -> i32;
    fn murmur_result_on_clipboard() -> i32;
    fn murmur_app_name(length: *mut usize) -> *mut c_char;
    fn murmur_free(value: *mut c_char, length: usize);
    fn murmur_ax_permission() -> i32;
    fn murmur_mic_permission() -> i32;
    fn murmur_request_mic();
    fn murmur_open_permission(microphone: i32);
    fn murmur_copy(text: *const u8, length: usize) -> i32;
    fn murmur_has_key() -> i32;
    fn murmur_get_key(length: *mut usize) -> *mut c_char;
    fn murmur_set_key(key: *const u8, length: usize) -> i32;
    fn murmur_delete_key() -> i32;
}

fn take(ptr: *mut c_char, length: usize) -> String {
    if ptr.is_null() {
        return String::new();
    }
    // 橋接回傳共有 length 個位元組的配置，讀完後由同一橋接清除並釋放。
    unsafe {
        let bytes = slice::from_raw_parts(ptr.cast::<u8>(), length);
        let value = std::str::from_utf8(bytes).unwrap_or_default().to_owned();
        murmur_free(ptr, length);
        value
    }
}

pub fn capture(command: bool, key: u16, mods: u8) -> Result<Zeroizing<String>, Msg> {
    let mut text = ptr::null_mut();
    let mut length = 0;
    let status =
        unsafe { murmur_capture_target(i32::from(command), &mut text, &mut length, key, mods) };
    let selected = Zeroizing::new(take(text, length));
    match status {
        3 => Err(Msg::SecureField),
        1 if command => Err(Msg::SelectionPermission),
        _ if command && selected.is_empty() => Err(Msg::SelectionUnverified),
        _ => Ok(selected),
    }
}

pub fn insert(text: &str) -> oneshot::Receiver<Result<(), Msg>> {
    let (callback, result) = oneshot::channel();
    let context = Box::into_raw(Box::new(callback)).cast();
    unsafe { murmur_insert(text.as_ptr(), text.len(), insert_finished, context) };
    result
}

extern "C" fn insert_finished(context: *mut c_void, status: i32) {
    // 原生橋接無論成功、失敗或取消都只完成一次回呼。
    let callback = unsafe { Box::from_raw(context.cast::<oneshot::Sender<Result<(), Msg>>>()) };
    let result = match status {
        0 => Ok(()),
        1 => Err(Msg::FillPermission),
        3 => Err(Msg::FillSecure),
        4 => Err(Msg::FillSelection),
        5 => Err(Msg::FillRole),
        6 => Err(Msg::FillWatch),
        7 => Err(Msg::FillFocus),
        8 => Err(Msg::FillRange),
        9 => Err(Msg::FillValue),
        10 => Err(Msg::FillReadOnly),
        11 => Err(Msg::FillRejected),
        12 => Err(Msg::FillInput),
        13 => Err(Msg::FillInvalid),
        14 => Err(Msg::FillUnconfirmed),
        15 => Err(Msg::FillKeyboardText),
        16 => Err(Msg::FillKeyboardPermission),
        17 => Err(Msg::FillClipboard),
        18 => Err(Msg::FillUnchanged),
        19 => Err(Msg::FillUnreadable),
        20 => Err(Msg::FillDifferent),
        21 => Err(Msg::FillClipboardChanged),
        22 => Err(Msg::FillComposition),
        23 => Err(Msg::FillAXFocusUnsupported),
        24 => Err(Msg::FillAXFocusWatch),
        25 => Err(Msg::FillAXSelectionWatch),
        26 => Err(Msg::FillListenPermission),
        27 => Err(Msg::FillInputWatch),
        28 => Err(Msg::FillAXObserver),
        29 => Err(Msg::FillAXValueWatch),
        30 => Err(Msg::FillTapCreate),
        31 => Err(Msg::FillTapSource),
        32 => Err(Msg::FillWatchUnconfirmed),
        33 => Err(Msg::FillFocusUnconfirmed),
        34 => Err(Msg::FillTargetWindow),
        35 => Err(Msg::FillAXWindowWatch),
        36 => Err(Msg::FillRoleUnavailable),
        37 => Err(Msg::FillSubroleUnavailable),
        38 => Err(Msg::FillEditableUnverified),
        39 => Err(Msg::FillRoleChanged),
        40 => Err(Msg::FillAXRangeUnverified),
        41 => Err(Msg::FillAXValueUnavailable),
        42 => Err(Msg::FillWebPositionUnverified),
        43 => Err(Msg::FillSelectedTextMismatch),
        44 => Err(Msg::FillPlaceholderConflict),
        45 => Err(Msg::FillWebMarkersUnavailable),
        _ => Err(Msg::FillTarget),
    };
    let _ = callback.send(result);
}

#[cfg(test)]
mod monitor_tests {
    use super::*;
    use crate::{i18n::Locale, model::Status};
    use std::{collections::BTreeSet, path::PathBuf};

    #[test]
    fn monitor_replay_localizes_hud_status() {
        let cases = [
            (6, Msg::FillWatch),
            (23, Msg::FillAXFocusUnsupported),
            (24, Msg::FillAXFocusWatch),
            (25, Msg::FillAXSelectionWatch),
            (26, Msg::FillListenPermission),
            (27, Msg::FillInputWatch),
            (28, Msg::FillAXObserver),
            (29, Msg::FillAXValueWatch),
            (30, Msg::FillTapCreate),
            (31, Msg::FillTapSource),
            (32, Msg::FillWatchUnconfirmed),
            (33, Msg::FillFocusUnconfirmed),
        ];
        if let Some(path) = std::env::var_os("MURMUR_MONITOR_REPLAY") {
            let replay = std::fs::read_to_string(PathBuf::from(path)).unwrap();
            let reported: BTreeSet<i32> = replay
                .lines()
                .filter_map(|line| line.strip_prefix("monitor-code "))
                .map(|code| code.parse().unwrap())
                .collect();
            let expected = cases.iter().map(|(code, _)| *code).chain([0]).collect();
            assert_eq!(reported, expected);
        }

        let mut payloads = Vec::new();
        for (code, expected) in cases {
            let (sender, mut receiver) = oneshot::channel::<Result<(), Msg>>();
            let context = Box::into_raw(Box::new(sender)).cast();
            insert_finished(context, code);
            let actual = receiver.try_recv().unwrap().unwrap_err();
            assert_eq!(actual, expected);
            let mut status: Status = Status {
                phase: "ready".into(),
                text: "MONITOR_SYNTHETIC_TRANSCRIPT".into(),
                ..Status::default()
            };
            status.message.push(actual);
            // 模擬 finish_text 已確認結果仍由本次貼上流程持有的分支。
            status.message.push(Msg::ResultOnClipboard);
            for locale in [Locale::En, Locale::ZhTw] {
                let localized = status.localized(locale);
                assert!(localized.message.starts_with(expected.text(locale)));
                assert!(localized
                    .message
                    .ends_with(Msg::ResultOnClipboard.text(locale)));
                payloads.push(
                    serde_json::json!({ "code": code, "locale": locale, "status": localized }),
                );
            }
        }
        if let Some(path) = std::env::var_os("MURMUR_MONITOR_HUD_PAYLOADS") {
            std::fs::write(PathBuf::from(path), serde_json::to_vec(&payloads).unwrap()).unwrap();
        }
    }

    #[test]
    fn selection_statuses_localize_hud() {
        let cases = [
            (0, Msg::Inserted),
            (4, Msg::FillSelection),
            (14, Msg::FillUnconfirmed),
            (18, Msg::FillUnchanged),
            (19, Msg::FillUnreadable),
            (20, Msg::FillDifferent),
            (40, Msg::FillAXRangeUnverified),
            (41, Msg::FillAXValueUnavailable),
            (42, Msg::FillWebPositionUnverified),
            (43, Msg::FillSelectedTextMismatch),
            (44, Msg::FillPlaceholderConflict),
            (45, Msg::FillWebMarkersUnavailable),
        ];
        let mut payloads = Vec::new();
        for (code, expected) in cases {
            let (sender, mut receiver) = oneshot::channel::<Result<(), Msg>>();
            insert_finished(Box::into_raw(Box::new(sender)).cast(), code);
            let result = receiver.try_recv().unwrap();
            assert_eq!(result, if code == 0 { Ok(()) } else { Err(expected) });
            let mut status: Status = Status {
                phase: "ready".into(),
                text: "SELECTION_SYNTHETIC_TRANSCRIPT".into(),
                message: expected.into(),
                ..Default::default()
            };
            if code != 0 {
                status.message.push(Msg::ResultOnClipboard);
            }
            for locale in [Locale::En, Locale::ZhTw] {
                let localized = status.localized(locale);
                let reason = expected.text(locale);
                if code == 0 {
                    assert_eq!(localized.message, reason);
                } else if code == 4 || code >= 40 {
                    assert!(reason.ends_with(if locale == Locale::En {
                        "No paste was sent."
                    } else {
                        "未派送貼上。"
                    }));
                } else {
                    assert!(reason.ends_with(if locale == Locale::En {
                        "Check the field."
                    } else {
                        "請查看欄位。"
                    }));
                }
                payloads.push(
                    serde_json::json!({ "code": code, "locale": locale, "status": localized }),
                );
            }
        }
        if let Some(path) = std::env::var_os("MURMUR_SELECTION_HUD_PAYLOADS") {
            std::fs::write(PathBuf::from(path), serde_json::to_vec(&payloads).unwrap()).unwrap();
        }
    }
}

pub fn show_without_activation(window: &tauri::WebviewWindow) {
    if let Ok(pointer) = window.ns_window() {
        unsafe { murmur_show_without_activation(pointer) };
    }
}

pub fn preferred_languages() -> String {
    let mut length = 0;
    take(unsafe { murmur_preferred_languages(&mut length) }, length)
}

pub fn watch_locale(callback: Option<extern "C" fn()>) {
    unsafe { murmur_watch_locale(callback) };
}

pub fn release() {
    unsafe { murmur_release_target() }
}

pub fn stage_result(text: &str) -> bool {
    unsafe { murmur_stage_result(text.as_ptr(), text.len()) != 0 }
}

pub fn result_on_clipboard() -> bool {
    unsafe { murmur_result_on_clipboard() != 0 }
}

pub fn app_name() -> String {
    let mut length = 0;
    take(unsafe { murmur_app_name(&mut length) }, length)
}

pub fn ax_permission() -> bool {
    unsafe { murmur_ax_permission() != 0 }
}

pub fn mic_permission() -> i32 {
    unsafe { murmur_mic_permission() }
}

pub fn request_mic() {
    unsafe { murmur_request_mic() }
}

pub fn open_permission(mic: bool) {
    unsafe { murmur_open_permission(i32::from(mic)) }
}

pub fn copy(text: &str) -> Result<(), Msg> {
    if unsafe { murmur_copy(text.as_ptr(), text.len()) } == 0 {
        Ok(())
    } else {
        Err(Msg::ClipboardWrite)
    }
}

#[derive(PartialEq, Eq)]
pub enum KeyPresence {
    Missing,
    Present,
    Unavailable,
}

pub fn key_presence() -> KeyPresence {
    match unsafe { murmur_has_key() } {
        0 => KeyPresence::Missing,
        1 => KeyPresence::Present,
        _ => KeyPresence::Unavailable,
    }
}

pub fn key() -> Result<Zeroizing<String>, Msg> {
    let mut length = 0;
    let mut key = take(unsafe { murmur_get_key(&mut length) }, length);
    if valid_key(&key) {
        Ok(Zeroizing::new(key))
    } else {
        key.zeroize();
        Err(Msg::KeyUnavailable)
    }
}

fn valid_key(key: &str) -> bool {
    (10..=4096).contains(&key.len()) && key.bytes().all(|byte| byte.is_ascii_graphic())
}

pub fn save_key(key: &str) -> Result<(), Msg> {
    let key = key.trim();
    if !valid_key(key) {
        return Err(Msg::InvalidKey);
    }
    let status = unsafe { murmur_set_key(key.as_ptr(), key.len()) };
    if status == 0 {
        Ok(())
    } else {
        Err(Msg::KeyWrite)
    }
}

pub fn delete_key() -> Result<(), Msg> {
    if unsafe { murmur_delete_key() } == 0 {
        Ok(())
    } else {
        Err(Msg::KeyDelete)
    }
}
