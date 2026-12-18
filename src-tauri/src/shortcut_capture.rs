use super::{App, Runtime, ShortcutPress};
use crate::i18n::Message as Msg;
use serde::Serialize;
use std::{cell::RefCell, collections::BTreeSet, ffi::c_void, sync::Mutex};
use tauri::{Emitter, Manager};
use tauri_plugin_global_shortcut::{Code, GlobalShortcutExt, Shortcut};

const ESCAPE: u16 = 0x35;
const PROMPT: Msg = Msg::CapturePrompt;
const EVENT: &str = "murmur-shortcut-capture";
type Callback = extern "C" fn(kind: u8, key: u16, modifiers: u8, repeated: u8);

unsafe extern "C" {
    fn murmur_shortcut_capture_start(window: *mut c_void, handler: Callback) -> i32;
    fn murmur_shortcut_capture_stop();
    fn murmur_shortcut_modifiers() -> u8;
    fn murmur_shortcut_poll_release(enabled: u8);
    fn murmur_shortcut_key_down(key: u16) -> u8;
}

thread_local! {
    // 只有主執行緒上的 AppKit 回呼能取用此控制代碼，錄製結束時立即釋放。
    static CALLBACK_APP: RefCell<Option<App>> = const { RefCell::new(None) };
}

#[derive(Debug, PartialEq, Eq)]
enum End {
    Candidate(String),
    Cancelled,
}

#[derive(Debug, PartialEq, Eq)]
enum Signal {
    Down { key: u16, mods: u8, repeat: bool },
    Up { key: u16, mods: u8 },
    Modifiers(u8),
    Cancel(u8),
    ReleasePoll(u8),
}

struct Notice {
    phase: &'static str,
    shortcut: String,
    message: Msg,
}

impl Notice {
    fn listening(mods: u8, message: Msg) -> Self {
        Self {
            phase: "listening",
            shortcut: modifier_names(mods),
            message,
        }
    }

    fn cancelled() -> Self {
        Self {
            phase: "cancelled",
            shortcut: String::new(),
            message: Msg::CaptureCancelled,
        }
    }

    fn release(shortcut: String) -> Self {
        Self {
            phase: "listening",
            shortcut,
            message: Msg::CaptureRelease,
        }
    }
}

pub(super) struct Capture {
    restore: Option<Shortcut>,
    keys: BTreeSet<u16>,
    modifiers: u8,
    end: Option<End>,
}

impl Capture {
    fn new(restore: Option<Shortcut>, modifiers: u8) -> Self {
        Self {
            restore,
            keys: BTreeSet::new(),
            modifiers,
            end: None,
        }
    }

    fn ready(&self) -> bool {
        self.end.is_some() && self.keys.is_empty() && self.modifiers == 0
    }

    fn needs_release_poll(&self) -> bool {
        !self.keys.is_empty() || (self.end.is_some() && self.modifiers != 0)
    }

    fn cancel(&mut self, modifiers: u8) -> Option<Notice> {
        if self.end == Some(End::Cancelled) {
            return None;
        }
        self.modifiers |= modifiers;
        self.end = Some(End::Cancelled);
        Some(Notice::cancelled())
    }

    fn event(&mut self, signal: Signal, mut is_down: impl FnMut(u16) -> bool) -> Option<Notice> {
        match signal {
            Signal::Cancel(mods) => self.cancel(mods),
            Signal::ReleasePoll(mods) => {
                self.keys.retain(|&key| is_down(key));
                self.modifiers = mods;
                None
            }
            Signal::Up { key, mods } => {
                self.keys.remove(&key);
                self.modifiers = mods;
                None
            }
            Signal::Modifiers(mods) => {
                self.modifiers = mods;
                if self.end.is_none() {
                    Some(Notice::listening(mods, PROMPT))
                } else {
                    None
                }
            }
            Signal::Down { key, mods, repeat } => {
                self.modifiers = mods;
                let first = self.keys.is_empty();
                self.keys.insert(key);
                if key == ESCAPE {
                    return self.cancel(mods);
                }
                if repeat || !first || self.end.is_some() {
                    return None;
                }
                if mods == 0 {
                    return Some(Notice::listening(mods, Msg::CaptureModifier));
                }
                let Some(code) = physical_code(key) else {
                    return Some(Notice::listening(mods, Msg::CaptureUnsupported));
                };
                let value = format!("{}+{code}", modifier_names(mods));
                self.end = Some(End::Candidate(value.clone()));
                Some(Notice::release(value))
            }
        }
    }

    fn resume(&self, register: impl FnOnce(Shortcut) -> Result<(), ()>) -> Result<(), ()> {
        match self.restore {
            Some(old) => register(old),
            None => Ok(()),
        }
    }
}

fn modifier_names(bits: u8) -> String {
    [(1, "Ctrl"), (2, "Alt"), (4, "Shift"), (8, "Super")]
        .into_iter()
        .filter_map(|(mask, name)| (bits & mask != 0).then_some(name))
        .collect::<Vec<_>>()
        .join("+")
}

pub(super) fn begin(app: &App) -> Result<(), Msg> {
    let window = app.get_webview_window("main").ok_or(Msg::CaptureWindow)?;
    let pointer = window.ns_window().map_err(|_| Msg::CaptureNative)?;
    let state = app.state::<Mutex<Runtime>>();
    let mut runtime = state.lock().unwrap();
    if runtime.status.busy() {
        return Err(Msg::CaptureBusy);
    }
    if runtime.capture.is_some() {
        return Err(Msg::CaptureActive);
    }
    if runtime.press.is_down() {
        return Err(Msg::CaptureHeld);
    }
    let old = runtime
        .activation
        .filter(|key| app.global_shortcut().is_registered(*key));
    if unsafe { murmur_shortcut_capture_start(pointer, receive) } != 0 {
        return Err(Msg::CaptureFocus);
    }
    if let Some(key) = old {
        let (key_code, _) = platform_keys(key);
        if key_code != u16::MAX && unsafe { murmur_shortcut_key_down(key_code) } != 0 {
            unsafe { murmur_shortcut_capture_stop() };
            return Err(Msg::CaptureHeld);
        }
        if app.global_shortcut().unregister(key).is_err() {
            unsafe { murmur_shortcut_capture_stop() };
            return Err(Msg::CapturePause);
        }
    }
    let mods = unsafe { murmur_shortcut_modifiers() };
    runtime.capture = Some(Capture::new(old, mods));
    CALLBACK_APP.with_borrow_mut(|handle| *handle = Some(app.clone()));
    drop(runtime);
    publish(app, Notice::listening(mods, PROMPT));
    Ok(())
}

pub(super) fn cancel(app: &App) {
    handle_signal(app, Signal::Cancel(unsafe { murmur_shortcut_modifiers() }));
}

pub(super) fn shutdown(app: &App) {
    if let Some(state) = app.try_state::<Mutex<Runtime>>() {
        state.lock().unwrap().capture = None;
    }
    stop_monitor();
}

extern "C" fn receive(kind: u8, key: u16, mods: u8, repeat: u8) {
    let app = CALLBACK_APP.with_borrow(Clone::clone);
    let Some(app) = app else { return };
    let signal = match kind {
        1 => Signal::Down {
            key,
            mods,
            repeat: repeat != 0,
        },
        2 => Signal::Up { key, mods },
        3 => Signal::Modifiers(mods),
        4 => Signal::Cancel(unsafe { murmur_shortcut_modifiers() }),
        5 => Signal::ReleasePoll(mods),
        _ => return,
    };
    handle_signal(&app, signal);
}

fn handle_signal(app: &App, signal: Signal) {
    let state = app.state::<Mutex<Runtime>>();
    let (notice, ready, poll_release) = {
        let mut runtime = state.lock().unwrap();
        let Some(capture) = runtime.capture.as_mut() else {
            return;
        };
        let notice = capture.event(signal, |key| unsafe { murmur_shortcut_key_down(key) != 0 });
        (notice, capture.ready(), capture.needs_release_poll())
    };
    if let Some(notice) = notice {
        publish(app, notice);
    }
    if ready {
        finish(app);
    } else {
        unsafe { murmur_shortcut_poll_release(u8::from(poll_release)) };
    }
}

fn stop_monitor() {
    unsafe { murmur_shortcut_capture_stop() };
    CALLBACK_APP.with_borrow_mut(|handle| *handle = None);
}

fn finish(app: &App) {
    stop_monitor();
    let state = app.state::<Mutex<Runtime>>();
    let (result, end) = {
        let mut runtime = state.lock().unwrap();
        let Some(capture) = runtime.capture.take() else {
            return;
        };
        let shortcuts = app.global_shortcut();
        let result = capture.resume(|key| shortcuts.register(key).map_err(|_| ()));
        if result.is_err() {
            runtime.activation = None;
        }
        runtime.press = ShortcutPress::default();
        (result, capture.end)
    };
    if result.is_err() {
        publish(
            app,
            Notice {
                phase: "error",
                shortcut: String::new(),
                message: Msg::ShortcutRollbackOld,
            },
        );
    } else if let Some(End::Candidate(shortcut)) = end {
        publish(
            app,
            Notice {
                phase: "candidate",
                shortcut,
                message: Msg::CaptureCandidate,
            },
        );
    }
}

fn publish(app: &App, notice: Notice) {
    #[derive(Clone, Serialize)]
    struct Payload {
        phase: &'static str,
        shortcut: String,
        message: &'static str,
    }
    let _ = app.emit_to(
        "main",
        EVENT,
        Payload {
            phase: notice.phase,
            shortcut: notice.shortcut,
            message: notice.message.text(super::locale(app)),
        },
    );
}

pub(super) fn physical_code(key: u16) -> Option<Code> {
    // 使用與 global-hotkey macOS 實作相同的實體鍵碼，避免輸入法和 Option 字元轉換影響辨識。
    use Code::*;
    Some(match key {
        0x00 => KeyA,
        0x01 => KeyS,
        0x02 => KeyD,
        0x03 => KeyF,
        0x04 => KeyH,
        0x05 => KeyG,
        0x06 => KeyZ,
        0x07 => KeyX,
        0x08 => KeyC,
        0x09 => KeyV,
        0x0b => KeyB,
        0x0c => KeyQ,
        0x0d => KeyW,
        0x0e => KeyE,
        0x0f => KeyR,
        0x10 => KeyY,
        0x11 => KeyT,
        0x12 => Digit1,
        0x13 => Digit2,
        0x14 => Digit3,
        0x15 => Digit4,
        0x16 => Digit6,
        0x17 => Digit5,
        0x18 => Equal,
        0x19 => Digit9,
        0x1a => Digit7,
        0x1b => Minus,
        0x1c => Digit8,
        0x1d => Digit0,
        0x1e => BracketRight,
        0x1f => KeyO,
        0x20 => KeyU,
        0x21 => BracketLeft,
        0x22 => KeyI,
        0x23 => KeyP,
        0x24 => Enter,
        0x25 => KeyL,
        0x26 => KeyJ,
        0x27 => Quote,
        0x28 => KeyK,
        0x29 => Semicolon,
        0x2a => Backslash,
        0x2b => Comma,
        0x2c => Slash,
        0x2d => KeyN,
        0x2e => KeyM,
        0x2f => Period,
        0x30 => Tab,
        0x31 => Space,
        0x32 => Backquote,
        0x33 => Backspace,
        0x40 => F17,
        0x41 => NumpadDecimal,
        0x43 => NumpadMultiply,
        0x45 => NumpadAdd,
        0x4b => NumpadDivide,
        0x4c => NumpadEnter,
        0x4e => NumpadSubtract,
        0x4f => F18,
        0x50 => F19,
        0x51 => NumpadEqual,
        0x52 => Numpad0,
        0x53 => Numpad1,
        0x54 => Numpad2,
        0x55 => Numpad3,
        0x56 => Numpad4,
        0x57 => Numpad5,
        0x58 => Numpad6,
        0x59 => Numpad7,
        0x5a => F20,
        0x5b => Numpad8,
        0x5c => Numpad9,
        0x60 => F5,
        0x61 => F6,
        0x62 => F7,
        0x63 => F3,
        0x64 => F8,
        0x65 => F9,
        0x67 => F11,
        0x69 => F13,
        0x6a => F16,
        0x6b => F14,
        0x6d => F10,
        0x6f => F12,
        0x71 => F15,
        0x72 => Insert,
        0x73 => Home,
        0x74 => PageUp,
        0x75 => Delete,
        0x76 => F4,
        0x77 => End,
        0x78 => F2,
        0x79 => PageDown,
        0x7a => F1,
        0x7b => ArrowLeft,
        0x7c => ArrowRight,
        0x7d => ArrowDown,
        0x7e => ArrowUp,
        _ => return None,
    })
}

pub(super) fn platform_keys(shortcut: Shortcut) -> (u16, u8) {
    use tauri_plugin_global_shortcut::Modifiers;
    let key = (0..=0x7e)
        .find(|&key| physical_code(key) == Some(shortcut.key))
        .unwrap_or(u16::MAX);
    let mods = [
        (Modifiers::CONTROL, 1),
        (Modifiers::ALT, 2),
        (Modifiers::SHIFT, 4),
        (Modifiers::SUPER, 8),
    ]
    .into_iter()
    .fold(0, |flags, (modifier, bit)| {
        if shortcut.mods.contains(modifier) {
            flags | bit
        } else {
            flags
        }
    });
    (key, mods)
}

pub(super) fn refresh_message(app: &App) {
    let notice = {
        let state = app.state::<Mutex<Runtime>>();
        let runtime = state.lock().unwrap();
        runtime
            .capture
            .as_ref()
            .and_then(|capture| match &capture.end {
                Some(End::Candidate(shortcut)) => Some(Notice::release(shortcut.clone())),
                Some(End::Cancelled) => None,
                None => Some(Notice::listening(capture.modifiers, PROMPT)),
            })
    };
    if let Some(notice) = notice {
        publish(app, notice);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn down(key: u16, mods: u8, repeat: bool) -> Signal {
        Signal::Down { key, mods, repeat }
    }

    #[test]
    fn modifier_preview_and_physical_chords_round_trip_through_parser() {
        let mut capture = Capture::new(None, 0);
        let preview = capture.event(Signal::Modifiers(3), |_| false).unwrap();
        assert_eq!(preview.shortcut, "Ctrl+Alt");
        let preview = capture.event(down(0x31, 3, false), |_| false).unwrap();
        assert_eq!(preview.message, Msg::CaptureRelease);
        assert_eq!(preview.shortcut, "Ctrl+Alt+Space");
        let Some(End::Candidate(candidate)) = capture.end else {
            panic!("應接受組合鍵")
        };
        let parsed = candidate.parse::<Shortcut>().unwrap();
        assert_eq!(parsed.key, Code::Space);
        assert_eq!(platform_keys(parsed), (0x31, 3));
        assert_eq!(platform_keys("Super+KeyQ".parse().unwrap()), (0x0c, 8));
        for key in 0..=0x7e {
            if let Some(code) = physical_code(key) {
                let candidate = format!("Ctrl+{code}").parse::<Shortcut>().unwrap();
                assert_eq!(platform_keys(candidate), (key, 1));
            }
        }
    }

    #[test]
    fn ready_only_after_repeated_key_and_modifiers_release() {
        let old = "Ctrl+Alt+Space".parse().unwrap();
        let mut capture = Capture::new(Some(old), 3);
        capture.event(down(0x31, 3, false), |_| false);
        assert!(!capture.ready());
        capture.event(down(0x31, 3, true), |_| false);
        capture.event(Signal::Up { key: 0x31, mods: 3 }, |_| false);
        assert!(!capture.ready());
        capture.event(Signal::Modifiers(0), |_| false);
        assert!(capture.ready());
        assert_eq!(
            capture.resume(|key| {
                assert_eq!(key, old);
                Ok(())
            }),
            Ok(())
        );
    }

    #[test]
    fn escape_and_blur_discard_candidate_and_keep_original_for_restore() {
        let old = "Ctrl+Alt+Space".parse().unwrap();
        let mut capture = Capture::new(Some(old), 8);
        capture.event(down(0x0c, 8, false), |_| false);
        let cancellation = capture.event(Signal::Cancel(8), |_| false).unwrap();
        assert_eq!(cancellation.phase, "cancelled");
        assert!(capture.event(Signal::Cancel(8), |_| false).is_none());
        capture.event(Signal::ReleasePoll(0), |_| true);
        assert!(!capture.ready());
        capture.event(Signal::ReleasePoll(0), |_| false);
        assert!(capture.ready());
        assert_eq!(capture.end, Some(End::Cancelled));
        assert_eq!(
            capture.resume(|key| {
                assert_eq!(key, old);
                Err(())
            }),
            Err(())
        );

        let mut capture = Capture::new(Some(old), 0);
        let cancellation = capture.event(down(ESCAPE, 0, false), |_| false).unwrap();
        assert_eq!(cancellation.phase, "cancelled");
        assert!(!capture.ready());
        capture.event(
            Signal::Up {
                key: ESCAPE,
                mods: 0,
            },
            |_| false,
        );
        assert!(capture.ready());
    }

    #[test]
    fn plain_keys_and_initial_autorepeat_do_not_become_candidates() {
        let mut capture = Capture::new(None, 0);
        let invalid = capture.event(down(0x31, 0, false), |_| false).unwrap();
        assert_eq!(invalid.message, Msg::CaptureModifier);
        capture.event(Signal::Up { key: 0x31, mods: 2 }, |_| false);
        assert!(capture.event(down(0x31, 2, true), |_| false).is_none());
        assert!(capture.end.is_none());
        assert_eq!(capture.resume(|_| unreachable!()), Ok(()));
    }

    #[test]
    fn recovers_a_missing_key_up_before_any_candidate() {
        let mut capture = Capture::new(None, 0);
        capture.event(Signal::Modifiers(9), |_| false);
        assert!(!capture.needs_release_poll());
        assert!(capture.end.is_none());

        capture.event(down(0x01, 0, false), |_| false);
        assert!(capture.needs_release_poll());
        assert!(capture.end.is_none());
        capture.event(Signal::ReleasePoll(8), |_| false);
        assert!(!capture.needs_release_poll());

        let preview = capture.event(down(0x26, 8, false), |_| false).unwrap();
        assert_eq!(preview.shortcut, "Super+KeyJ");
        assert!(capture.needs_release_poll());
        capture.event(Signal::Modifiers(0), |_| false);
        capture.event(Signal::ReleasePoll(0), |key| key == 0x26);
        assert!(!capture.ready());
        capture.event(Signal::ReleasePoll(0), |_| false);
        assert!(capture.ready());
    }
}
