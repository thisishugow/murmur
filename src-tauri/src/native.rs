use crate::i18n::Message as Msg;
use std::{
    ffi::{c_char, c_void},
    ptr, slice,
};
use tokio::sync::oneshot;
use zeroize::{Zeroize, Zeroizing};

unsafe extern "C" {
    fn murmur_capture_target(command: i32, text: *mut *mut c_char, length: *mut usize) -> i32;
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

pub fn capture(command: bool) -> Result<Zeroizing<String>, Msg> {
    let mut text = ptr::null_mut();
    let mut length = 0;
    let status = unsafe { murmur_capture_target(i32::from(command), &mut text, &mut length) };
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
        5 => Err(Msg::FillFocus),
        6 => Err(Msg::FillKeyboardPermission),
        7 => Err(Msg::FillClipboardChanged),
        8 => Err(Msg::FillUnconfirmed),
        _ => Err(Msg::FillTarget),
    };
    let _ = callback.send(result);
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{i18n::Locale, model::Status};

    #[test]
    fn insertion_codes_map_to_localized_status() {
        let cases = [
            (0, None),
            (1, Some(Msg::FillPermission)),
            (2, Some(Msg::FillTarget)),
            (3, Some(Msg::FillSecure)),
            (4, Some(Msg::FillSelection)),
            (5, Some(Msg::FillFocus)),
            (6, Some(Msg::FillKeyboardPermission)),
            (7, Some(Msg::FillClipboardChanged)),
            (8, Some(Msg::FillUnconfirmed)),
        ];
        for (code, expected) in cases {
            let (sender, mut receiver) = oneshot::channel::<Result<(), Msg>>();
            insert_finished(Box::into_raw(Box::new(sender)).cast(), code);
            let result = receiver.try_recv().unwrap();
            assert_eq!(result, expected.map_or(Ok(()), Err));
            let Some(reason) = expected else { continue };
            let mut status: Status = Status {
                phase: "ready".into(),
                text: "SYNTHETIC_TRANSCRIPT".into(),
                message: reason.into(),
                ..Default::default()
            };
            status.message.push(Msg::ResultOnClipboard);
            for locale in [Locale::En, Locale::ZhTw] {
                let localized = status.localized(locale);
                assert!(localized.message.starts_with(reason.text(locale)));
                assert!(localized
                    .message
                    .ends_with(Msg::ResultOnClipboard.text(locale)));
            }
        }
    }
}
