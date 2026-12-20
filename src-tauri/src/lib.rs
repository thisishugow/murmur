mod api;
mod audio;
mod hud;
mod i18n;
mod model;
mod mute;
mod native;
mod shortcut_capture;
mod sse;
mod storage;

use audio::{Audio, Recording};
use i18n::{Language, Locale, Message as Msg, Messages};
use model::{History, Permissions, Settings, Snapshot, Status, Stored};
use std::{
    cell::RefCell,
    ffi::OsStr,
    fs::{self, File, OpenOptions, TryLockError},
    os::unix::fs::OpenOptionsExt,
    path::PathBuf,
    sync::{Arc, Mutex},
    time::Duration,
};
use tauri::{menu::MenuItem, Emitter, Manager};
use tauri_plugin_autostart::{AutoLaunchManager, ManagerExt};
use tauri_plugin_global_shortcut::{Code, GlobalShortcutExt, Shortcut, ShortcutState};
use zeroize::Zeroizing;

type App = tauri::AppHandle;
fn escape() -> Shortcut {
    Shortcut::new(None, Code::Escape)
}
const AUTOSTART_ARG: &str = "--autostart";

fn is_autostart(args: impl IntoIterator<Item = impl AsRef<OsStr>>) -> bool {
    args.into_iter().skip(1).any(|arg| {
        let arg = arg.as_ref();
        // 已安裝的登入項目可能仍使用舊版寫入的參數。
        arg == AUTOSTART_ARG || arg == "--login"
    })
}

struct Context {
    settings: Settings,
    app: String,
    selected: Zeroizing<String>,
}

enum Input {
    Audio(Audio),
    Transcript(Zeroizing<String>),
}

struct Session {
    input: Input,
    context: Context,
    seconds: f64,
}

impl Session {
    fn raw_text(&self) -> &str {
        match &self.input {
            Input::Audio(_) => "",
            Input::Transcript(text) => text.as_str(),
        }
    }
}

#[derive(Default)]
struct ShortcutPress {
    down: bool,
}

#[derive(Debug, PartialEq, Eq)]
enum ShortcutAction {
    None,
    Start,
    Stop,
}

impl ShortcutPress {
    fn is_down(&self) -> bool {
        self.down
    }

    fn event(&mut self, pressed: bool, hold: bool, recording: bool, busy: bool) -> ShortcutAction {
        if self.down == pressed {
            return ShortcutAction::None;
        }
        self.down = pressed;
        match (pressed, hold, recording, busy) {
            (true, false, true, _) | (false, true, true, _) => ShortcutAction::Stop,
            (true, _, _, false) => ShortcutAction::Start,
            _ => ShortcutAction::None,
        }
    }
}

struct Runtime {
    stored: Stored,
    status: Status,
    has_key: bool,
    path: PathBuf,
    storage_error: Option<Msg>,
    locale: Locale,
    usage_dirty: bool,
    recording: Option<Recording>,
    retry: Option<Session>,
    task: Option<tauri::async_runtime::JoinHandle<()>>,
    epoch: u64,
    activation: Option<Shortcut>,
    capture: Option<shortcut_capture::Capture>,
    press: ShortcutPress,
    escape_active: bool,
}

impl Runtime {
    fn snapshot(&self) -> Snapshot {
        Snapshot {
            settings: self.stored.settings.clone(),
            status: self.status.localized(self.locale),
            locale: self.locale,
            has_key: self.has_key,
            permissions: Permissions {
                microphone: native::mic_permission(),
                accessibility: native::ax_permission(),
            },
            history: self.stored.history.clone(),
            usage: self.stored.usage.clone(),
        }
    }

    fn begin(&mut self) -> u64 {
        self.epoch += 1;
        self.retry = None;
        self.epoch
    }

    fn cancel_pending(&mut self) {
        self.begin();
        self.recording = None;
        if let Some(task) = self.task.take() {
            task.abort();
        }
        self.status = Status::idle();
        self.status.message = Msg::CancelledData.into();
        if !self.persist_usage() {
            self.status.phase = "error".into();
        }
    }

    fn record_request(&mut self, seconds: f64) {
        self.stored.usage.requests = self.stored.usage.requests.saturating_add(1);
        self.stored.usage.seconds += seconds;
        self.usage_dirty = true;
    }

    fn persist_usage(&mut self) -> bool {
        if !self.usage_dirty {
            return true;
        }
        match self.persist() {
            Ok(()) => {
                self.usage_dirty = false;
                true
            }
            Err(message) => {
                self.status.message.push(message);
                false
            }
        }
    }

    fn persist(&self) -> Result<(), Msg> {
        if let Some(error) = self.storage_error {
            return Err(error);
        }
        storage::save(&self.path, &self.stored)
    }
}

struct TrayMenu {
    open: MenuItem<tauri::Wry>,
    cancel: MenuItem<tauri::Wry>,
    quit: MenuItem<tauri::Wry>,
}

thread_local! {
    static LOCALE_APP: RefCell<Option<App>> = const { RefCell::new(None) };
}

fn locale(app: &App) -> Locale {
    app.state::<Mutex<Runtime>>().lock().unwrap().locale
}

fn resolve_locale(language: Language) -> Locale {
    if language == Language::System {
        language.resolve(&native::preferred_languages())
    } else {
        language.resolve("")
    }
}

fn refresh_localized_ui(app: &App, current: Locale) {
    if let Some(menu) = app.try_state::<TrayMenu>() {
        let _ = menu.open.set_text(Msg::OpenMenu.text(current));
        let _ = menu.cancel.set_text(Msg::CancelMenu.text(current));
        let _ = menu.quit.set_text(Msg::QuitMenu.text(current));
    }
    if let Some(tray) = app.tray_by_id("murmur") {
        let _ = tray.set_tooltip(Some(Msg::TrayTooltip.text(current)));
    }
    if let Some(window) = app.get_webview_window("hud") {
        let _ = window.set_title(Msg::HudTitle.text(current));
    }
    shortcut_capture::refresh_message(app);
}

extern "C" fn locale_changed() {
    let Some(app) = LOCALE_APP.with_borrow(Clone::clone) else {
        return;
    };
    let current = {
        let state = app.state::<Mutex<Runtime>>();
        let mut data = state.lock().unwrap();
        if data.stored.settings.language != Language::System {
            return;
        }
        let next = resolve_locale(Language::System);
        if next == data.locale {
            return;
        }
        data.locale = next;
        next
    };
    refresh_localized_ui(&app, current);
    emit(&app);
}

fn localize<T>(app: &App, result: Result<T, Msg>) -> Result<T, String> {
    result.map_err(|error| error.text(locale(app)).to_owned())
}

fn emit(app: &App) {
    let handle = app.clone();
    let _ = app.run_on_main_thread(move || {
        let snapshot = handle.state::<Mutex<Runtime>>().lock().unwrap().snapshot();
        let _ = handle.emit("murmur-state", snapshot);
    });
}

fn hud(app: &App, visible: bool) {
    if let Some(window) = app.get_webview_window("hud") {
        if visible {
            if let Ok(Some(monitor)) = window.primary_monitor() {
                let area = monitor.work_area();
                let position = app
                    .state::<Mutex<Runtime>>()
                    .lock()
                    .unwrap()
                    .stored
                    .settings
                    .hud_position;
                let (x, y) = hud::origin(
                    position,
                    (
                        area.position.x,
                        area.position.y,
                        area.size.width,
                        area.size.height,
                    ),
                    monitor.scale_factor(),
                );
                let _ = window.set_position(tauri::PhysicalPosition::new(x, y));
            }
            native::show_without_activation(&window);
        } else {
            let _ = window.hide();
        }
    }
}

fn hide_later(app: App, epoch: u64) {
    tauri::async_runtime::spawn(async move {
        tokio::time::sleep(Duration::from_secs(6)).await;
        let handle = app.clone();
        let _ = app.run_on_main_thread(move || {
            let should_hide = {
                let state = handle.state::<Mutex<Runtime>>();
                let data = state.lock().unwrap();
                data.epoch == epoch && !data.status.busy()
            };
            if should_hide {
                hud(&handle, false);
            }
        });
    });
}

fn enable_escape(app: &App) -> Result<(), Msg> {
    let shortcuts = app.global_shortcut();
    if !shortcuts.is_registered(escape()) {
        shortcuts
            .register(escape())
            .map_err(|_| Msg::EscapeRegister)?;
    }
    app.state::<Mutex<Runtime>>().lock().unwrap().escape_active = true;
    Ok(())
}

fn disable_escape(app: &App) {
    let state = app.state::<Mutex<Runtime>>();
    let was_active = std::mem::take(&mut state.lock().unwrap().escape_active);
    if (was_active || app.global_shortcut().is_registered(escape()))
        && app.global_shortcut().unregister(escape()).is_err()
    {
        state
            .lock()
            .unwrap()
            .status
            .message
            .push(Msg::EscapeRelease);
    }
}

fn failed(data: &mut Runtime, message: Msg, retry: Option<Session>) {
    data.recording = None;
    data.task = None;
    data.status.phase = "error".into();
    data.status.message = message.into();
    data.status.text = retry.as_ref().map_or("", Session::raw_text).to_owned();
    data.status.can_retry = retry.is_some();
    data.retry = retry;
    data.persist_usage();
}

fn publish_error(app: &App, epoch: u64) {
    native::release();
    disable_escape(app);
    emit(app);
    hud(app, true);
    hide_later(app.clone(), epoch);
}

fn fail(app: &App, epoch: u64, message: Msg) {
    {
        let state = app.state::<Mutex<Runtime>>();
        let mut data = state.lock().unwrap();
        if data.epoch != epoch {
            return;
        }
        failed(&mut data, message, None);
    }
    publish_error(app, epoch);
}

fn mute_for(settings: &Settings, mute: &Arc<mute::Mute>) -> Option<Arc<mute::Mute>> {
    settings.mute_while_recording.then(|| mute.clone())
}

fn start(app: &App) {
    let (epoch, settings, has_key) = {
        let state = app.state::<Mutex<Runtime>>();
        let mut data = state.lock().unwrap();
        if data.status.busy() {
            return;
        }
        let epoch = data.begin();
        data.status = Status::idle();
        (epoch, data.stored.settings.clone(), data.has_key)
    };

    let setup = || {
        if !has_key {
            return Err(Msg::NeedKey);
        }
        if native::mic_permission() != 3 {
            return Err(Msg::NeedMic);
        }
        let command = settings.mode == "command";
        let app_name = native::app_name();
        let selected = native::capture(command)?;
        if command && selected.trim().is_empty() {
            return Err(Msg::NeedSelection);
        }
        enable_escape(app)?;
        let mute = mute_for(&settings, app.state::<Arc<mute::Mute>>().inner());
        let (recording, capture) = Recording::start(&settings.microphone, mute)?;
        Ok((
            recording,
            capture,
            Context {
                settings,
                app: app_name,
                selected,
            },
        ))
    };

    let (recording, capture, context) = match setup() {
        Ok(setup) => setup,
        Err(error) => {
            fail(app, epoch, error);
            return;
        }
    };
    let handle = app.clone();
    let state = app.state::<Mutex<Runtime>>();
    let mut data = state.lock().unwrap();
    data.status = Status {
        phase: "recording".into(),
        message: Msg::Listening.into(),
        app: context.app.clone(),
        ..Default::default()
    };
    data.recording = Some(recording);
    data.task = Some(tauri::async_runtime::spawn(async move {
        let result = capture
            .wait(|seconds| {
                update(&handle, epoch, |data| {
                    data.status.seconds = f64::from(seconds)
                });
            })
            .await;
        let main = handle.clone();
        let _ = handle.run_on_main_thread(move || {
            {
                let state = main.state::<Mutex<Runtime>>();
                let mut data = state.lock().unwrap();
                if data.epoch != epoch {
                    return;
                }
                data.recording = None;
                data.task = None;
            }
            match result {
                Ok(audio) => {
                    let seconds = audio.seconds;
                    pipeline(
                        &main,
                        epoch,
                        Session {
                            input: Input::Audio(audio),
                            context,
                            seconds,
                        },
                        true,
                    );
                }
                Err(error) => fail(&main, epoch, error),
            }
        });
    }));
    drop(data);
    emit(app);
    hud(app, true);
}

fn stop(app: &App) {
    let state = app.state::<Mutex<Runtime>>();
    let mut data = state.lock().unwrap();
    if let Some(recording) = &data.recording {
        recording.stop();
        data.status.message = Msg::Stopping.into();
        drop(data);
        emit(app);
    }
}

fn update(app: &App, epoch: u64, change: impl FnOnce(&mut Runtime)) -> bool {
    {
        let state = app.state::<Mutex<Runtime>>();
        let mut data = state.lock().unwrap();
        if data.epoch != epoch {
            return false;
        }
        change(&mut data);
    }
    emit(app);
    true
}

async fn process(app: &App, epoch: u64, session: &mut Session) -> Result<String, Msg> {
    let key = tauri::async_runtime::spawn_blocking(native::key)
        .await
        .map_err(|_| Msg::ReadKey)??;
    let client = api::client()?;
    if let Input::Audio(audio) = &session.input {
        if !update(app, epoch, |data| data.record_request(session.seconds)) {
            return Err(Msg::Cancelled);
        }
        let text = api::transcribe(&client, &key, audio, &session.context.settings, |partial| {
            update(app, epoch, |data| data.status.text = partial);
        })
        .await?;
        session.input = Input::Transcript(Zeroizing::new(text));
    }
    let raw = session.raw_text();
    if session.context.settings.mode == "raw" {
        return Ok(raw.to_owned());
    }
    if !update(app, epoch, |data| {
        data.status.phase = "rewriting".into();
        data.status.message = Msg::Rewriting.into();
        data.status.text = raw.to_owned();
        data.record_request(0.0);
    }) {
        return Err(Msg::Cancelled);
    }
    api::rewrite(
        &client,
        &key,
        raw,
        &session.context.selected,
        &session.context.app,
        &session.context.settings,
    )
    .await
}

fn pipeline(app: &App, epoch: u64, mut session: Session, auto_insert: bool) {
    let state = app.state::<Mutex<Runtime>>();
    let mut data = state.lock().unwrap();
    let rewriting = matches!(session.input, Input::Transcript(_));
    data.status = Status {
        phase: if rewriting {
            "rewriting"
        } else {
            "transcribing"
        }
        .into(),
        message: if rewriting {
            Msg::Rewriting
        } else {
            Msg::Transcribing
        }
        .into(),
        text: session.raw_text().to_owned(),
        app: session.context.app.clone(),
        seconds: session.seconds,
        ..Default::default()
    };
    let handle = app.clone();
    data.task = Some(tauri::async_runtime::spawn(async move {
        let result = process(&handle, epoch, &mut session).await;
        let main = handle.clone();
        let _ =
            handle.run_on_main_thread(move || complete(&main, epoch, session, result, auto_insert));
    }));
    drop(data);
    emit(app);
    hud(app, true);
}

fn complete(
    app: &App,
    epoch: u64,
    session: Session,
    result: Result<String, Msg>,
    auto_insert: bool,
) {
    let state = app.state::<Mutex<Runtime>>();
    if state.lock().unwrap().epoch != epoch {
        return;
    }

    let text = match result {
        Err(message) => {
            failed(&mut state.lock().unwrap(), message, Some(session));
            publish_error(app, epoch);
            return;
        }
        Ok(text) => text,
    };
    if !native::stage_result(&text) {
        finish_text(app, epoch, session, text, Some(Err(Msg::FillClipboard)));
        return;
    }
    if !auto_insert {
        finish_text(app, epoch, session, text, None);
        return;
    }

    let confirmation = native::insert(&text);
    let handle = app.clone();
    let mut data = state.lock().unwrap();
    if data.epoch != epoch {
        return;
    }
    data.status.message = Msg::ConfirmingInsert.into();
    data.task = Some(tauri::async_runtime::spawn(async move {
        let insertion = confirmation.await.unwrap_or(Err(Msg::FillUnconfirmed));
        let main = handle.clone();
        let _ = handle.run_on_main_thread(move || {
            finish_text(&main, epoch, session, text, Some(insertion));
        });
    }));
    drop(data);
    emit(app);
}

fn finish_text(
    app: &App,
    epoch: u64,
    session: Session,
    text: String,
    insertion: Option<Result<(), Msg>>,
) {
    let state = app.state::<Mutex<Runtime>>();
    let mut data = state.lock().unwrap();
    if data.epoch != epoch {
        return;
    }
    native::release();
    data.task = None;
    data.stored.usage.characters = data
        .stored
        .usage
        .characters
        .saturating_add(text.chars().count() as u64);
    data.usage_dirty = true;
    if data.stored.settings.history_enabled {
        let id = data
            .stored
            .history
            .first()
            .map_or(1, |entry| entry.id.saturating_add(1));
        data.stored.history.insert(
            0,
            History {
                id,
                text: text.clone(),
                mode: session.context.settings.mode,
                app: session.context.app,
                seconds: session.seconds,
            },
        );
        data.stored.history.truncate(100);
    }
    data.status.phase = "ready".into();
    data.status.text = text;
    let mut message: Messages = match insertion {
        Some(Ok(())) => Msg::Inserted.into(),
        Some(Err(reason)) => reason.into(),
        None => Msg::Retried.into(),
    };
    if insertion != Some(Ok(())) {
        if native::result_on_clipboard() {
            message.push(Msg::ResultOnClipboard);
        } else {
            message.push(Msg::CopyResult);
        }
    }
    data.status.message = message;
    data.persist_usage();
    drop(data);
    disable_escape(app);
    emit(app);
    hide_later(app.clone(), epoch);
}

fn cancel_inner(app: &App) {
    let (epoch, write_failed) = {
        let state = app.state::<Mutex<Runtime>>();
        let mut data = state.lock().unwrap();
        if !data.status.busy() && data.retry.is_none() && !data.usage_dirty {
            return;
        }
        data.cancel_pending();
        (data.epoch, data.usage_dirty)
    };
    native::release();
    disable_escape(app);
    hud(app, write_failed);
    emit(app);
    if write_failed {
        hide_later(app.clone(), epoch);
    }
}

fn shortcut(app: &App, shortcut: Shortcut, pressed: bool) {
    let state = app.state::<Mutex<Runtime>>();
    let action = {
        let mut data = state.lock().unwrap();
        if shortcut == escape() {
            let cancel = pressed && data.escape_active && data.status.busy();
            drop(data);
            if cancel {
                cancel_inner(app);
            }
            return;
        }
        if data.capture.is_some() || data.activation != Some(shortcut) {
            return;
        }
        let hold = data.stored.settings.activation == "hold";
        let recording = data.recording.is_some();
        let busy = data.status.busy();
        data.press.event(pressed, hold, recording, busy)
    };
    match action {
        ShortcutAction::Start => start(app),
        ShortcutAction::Stop => stop(app),
        ShortcutAction::None => {}
    }
}

#[tauri::command]
fn get_snapshot(state: tauri::State<Mutex<Runtime>>) -> Snapshot {
    state.lock().unwrap().snapshot()
}

#[tauri::command]
fn list_microphones(app: App) -> Result<Vec<String>, String> {
    localize(&app, audio::devices())
}

#[tauri::command]
fn save_api_key(app: App, key: String) -> Result<(), String> {
    let key = Zeroizing::new(key);
    localize(&app, native::save_key(&key))?;
    app.state::<Mutex<Runtime>>().lock().unwrap().has_key = true;
    emit(&app);
    Ok(())
}

#[tauri::command]
fn delete_api_key(app: App) -> Result<(), String> {
    cancel_inner(&app);
    localize(&app, native::delete_key())?;
    app.state::<Mutex<Runtime>>().lock().unwrap().has_key = false;
    emit(&app);
    Ok(())
}

#[tauri::command]
fn open_permission(app: App, kind: String) -> Result<(), String> {
    match kind.as_str() {
        "microphone" if native::mic_permission() == 0 => native::request_mic(),
        "microphone" => native::open_permission(true),
        "accessibility" => native::open_permission(false),
        _ => return localize(&app, Err(Msg::InvalidPermission)),
    }
    Ok(())
}

#[tauri::command]
fn copy_result(app: App, text: String) -> Result<(), String> {
    localize(&app, native::copy(&text))
}

#[tauri::command]
fn cancel(app: App) {
    cancel_inner(&app);
}

#[tauri::command]
fn retry(app: App) -> Result<(), String> {
    localize(&app, retry_inner(&app))
}

fn retry_inner(app: &App) -> Result<(), Msg> {
    let state = app.state::<Mutex<Runtime>>();
    {
        let data = state.lock().unwrap();
        if data.status.busy() {
            return Err(Msg::Processing);
        }
        if data.capture.is_some() {
            return Err(Msg::CaptureInProgress);
        }
        if data.retry.is_none() {
            return Err(Msg::NoRetry);
        }
        if !data.has_key {
            return Err(Msg::NeedKey);
        }
    }

    native::release();
    enable_escape(app)?;
    let (session, epoch) = {
        let mut data = state.lock().unwrap();
        let session = data.retry.take().expect("重試資料已確認");
        (session, data.begin())
    };
    pipeline(app, epoch, session, false);
    Ok(())
}

#[tauri::command]
fn begin_shortcut_capture(window: tauri::WebviewWindow) -> Result<(), String> {
    let app = window.app_handle();
    let result = if window.label() == "main" {
        shortcut_capture::begin(app)
    } else {
        Err(Msg::CaptureWindow)
    };
    localize(app, result)
}

#[tauri::command]
fn cancel_shortcut_capture(window: tauri::WebviewWindow) {
    if window.label() == "main" {
        shortcut_capture::cancel(window.app_handle());
    }
}

#[tauri::command]
fn hide_window(app: App) {
    shortcut_capture::cancel(&app);
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.hide();
    }
}

/// 立即套用並儲存錄音提示位置，並在新位置短暫顯示預覽；與儲存按鈕分開，選了就生效。
#[tauri::command]
fn set_hud_position(app: App, position: hud::HudPosition) -> Result<(), String> {
    let epoch = {
        let state = app.state::<Mutex<Runtime>>();
        let mut data = state.lock().unwrap();
        let old = std::mem::replace(&mut data.stored.settings.hud_position, position);
        if let Err(error) = data.persist() {
            data.stored.settings.hud_position = old;
            return Err(error.text(data.locale).to_owned());
        }
        data.epoch
    };
    emit(&app);
    hud(&app, true);
    hide_later(app.clone(), epoch);
    Ok(())
}

#[tauri::command]
fn clear_history(app: App) -> Result<(), String> {
    {
        let state = app.state::<Mutex<Runtime>>();
        let mut data = state.lock().unwrap();
        let history = std::mem::take(&mut data.stored.history);
        if let Err(error) = data.persist() {
            data.stored.history = history;
            return Err(error.text(data.locale).to_owned());
        }
        data.usage_dirty = false;
    }
    emit(&app);
    Ok(())
}

fn set_autostart(auto: &AutoLaunchManager, enabled: bool) -> Result<(), Msg> {
    if enabled {
        auto.enable()
    } else {
        auto.disable()
    }
    .map_err(|_| Msg::AutostartWrite)
}

fn register_replacement<E>(
    registered: bool,
    register: impl FnOnce() -> Result<(), E>,
) -> Result<bool, Msg> {
    if registered {
        return Ok(false);
    }
    register().map_err(|_| Msg::ShortcutRegister)?;
    Ok(true)
}

#[tauri::command]
fn save_settings(app: App, settings: Settings) -> Result<Snapshot, String> {
    localize(&app, settings.validate())?;
    let shortcut = localize(&app, settings.activation_shortcut())?;
    let state = app.state::<Mutex<Runtime>>();
    let mut data = state.lock().unwrap();
    if data.status.busy() {
        return Err(Msg::BusySettings.text(data.locale).to_owned());
    }

    if data.capture.is_some() {
        return Err(Msg::CaptureInProgress.text(data.locale).to_owned());
    }

    let shortcuts = app.global_shortcut();
    let old_shortcut = data.activation;
    let auto = app.autolaunch();
    let old_autostart = auto
        .is_enabled()
        .map_err(|_| Msg::AutostartRead.text(data.locale).to_owned())?;
    let autostart_changed = settings.autostart != old_autostart;
    let added = register_replacement(shortcuts.is_registered(shortcut), || {
        shortcuts.register(shortcut)
    })
    .map_err(|error| error.text(data.locale).to_owned())?;

    let previous_language = data.stored.settings.language;
    let mut old_removed = false;
    let mut auto_attempted = false;
    let result = (|| {
        if let Some(old) = old_shortcut.filter(|old| *old != shortcut) {
            shortcuts
                .unregister(old)
                .map_err(|_| Msg::ShortcutUnregister)?;
            old_removed = true;
        }
        if autostart_changed {
            auto_attempted = true;
            set_autostart(&auto, settings.autostart)?;
        }
        let mut next = data.stored.clone();
        next.settings = settings;
        if !next.settings.history_enabled {
            next.history.clear();
        }
        storage::save(&data.path, &next)?;
        data.stored = next;
        Ok::<(), Msg>(())
    })();

    if let Err(error) = result {
        let mut details = Messages::from(error);
        if added && shortcuts.unregister(shortcut).is_err() {
            details.push(Msg::ShortcutRollbackNew);
        }
        if old_removed {
            if old_shortcut.is_some_and(|old| shortcuts.register(old).is_err()) {
                data.activation = None;
                details.push(Msg::ShortcutRollbackOld);
            }
            data.press = ShortcutPress::default();
        }
        if auto_attempted && set_autostart(&auto, old_autostart).is_err() {
            details.push(Msg::AutostartRollback);
        }
        return Err(details.render(data.locale));
    }

    if old_shortcut != Some(shortcut) || added {
        data.press = ShortcutPress::default();
    }
    let needs_recovery = data.storage_error.is_some() || old_shortcut.is_none();
    data.activation = Some(shortcut);
    data.storage_error = None;
    data.usage_dirty = false;
    if needs_recovery && data.status.phase == "error" && data.retry.is_none() {
        data.status = Status::idle();
    }
    let language = data.stored.settings.language;
    let next = resolve_locale(language);
    let locale_changed = next != data.locale;
    data.locale = next;
    let snapshot = data.snapshot();
    drop(data);
    if language != previous_language {
        native::watch_locale((language == Language::System).then_some(self::locale_changed));
    }
    if locale_changed {
        refresh_localized_ui(&app, next);
    }
    emit(&app);
    Ok(snapshot)
}

fn show_main(app: &App) {
    if let Some(window) = app.get_webview_window("main") {
        let _ = app.show();
        let _ = window.unminimize();
        let _ = window.show();
        let _ = window.set_focus();
    }
}

fn show_main_if_idle(app: &App) {
    let idle = app
        .try_state::<Mutex<Runtime>>()
        .is_some_and(|state| !state.lock().unwrap().status.busy());
    if idle {
        show_main(app);
    }
}

fn tray_icon() -> tauri::image::Image<'static> {
    // 與 assets/icon.svg 相同的五根圓頭直條：(x, 中線起算的半長)，半徑 38，中心 (510, 512)。
    const BARS: [(f32, f32); 5] = [
        (250.0, 82.0),
        (380.0, 190.0),
        (510.0, 282.0),
        (640.0, 160.0),
        (770.0, 66.0),
    ];
    // 44px 供 Retina 使用；最高直條佔 32px。
    const SIZE: usize = 44;
    const SCALE: f32 = 32.0 / 640.0;
    const SAMPLES: usize = 4;
    let mut rgba = vec![0; SIZE * SIZE * 4];
    for (index, pixel) in rgba.as_chunks_mut::<4>().0.iter_mut().enumerate() {
        let mut covered = 0;
        for sample in 0..SAMPLES * SAMPLES {
            let offset = |step: usize| (step as f32 + 0.5) / SAMPLES as f32;
            let at = |position: usize, step: usize| {
                (position as f32 + offset(step) - SIZE as f32 / 2.0) / SCALE
            };
            let x = at(index % SIZE, sample % SAMPLES) + 510.0;
            let y = at(index / SIZE, sample / SAMPLES);
            if BARS
                .iter()
                .any(|&(bar, half)| (x - bar).hypot((y.abs() - half).max(0.0)) <= 38.0)
            {
                covered += 1;
            }
        }
        // 單色 template：只寫 alpha。
        pixel[3] = (covered * 255 / (SAMPLES * SAMPLES)) as u8;
    }
    tauri::image::Image::new_owned(rgba, SIZE as u32, SIZE as u32)
}

fn lock_instance(app: &App) -> Result<Option<File>, Box<dyn std::error::Error>> {
    let dir = app.path().app_data_dir()?;
    fs::create_dir_all(&dir)?;
    // 官方 plugin 負責一般重複啟動。同步取得檔鎖以補上 socket 尚未監聽的競態。
    let file = OpenOptions::new()
        .create(true)
        .truncate(false)
        .read(true)
        .write(true)
        .mode(0o600)
        .open(dir.join("instance.lock"))?;
    match file.try_lock() {
        Ok(()) => Ok(Some(file)),
        Err(TryLockError::WouldBlock) => Ok(None),
        Err(TryLockError::Error(error)) => Err(error.into()),
    }
}

fn setup(app: &mut tauri::App) -> Result<(), Box<dyn std::error::Error>> {
    app.set_activation_policy(tauri::ActivationPolicy::Accessory);
    let path = app.path().app_data_dir()?.join("settings.json");
    let (mut stored, storage_error) = match storage::load(&path) {
        Ok(value) => (value, None),
        Err(error) => (Stored::default(), Some(error)),
    };
    if !stored.settings.history_enabled {
        stored.history.clear();
    }

    let mut issues = storage_error.map(Messages::from).unwrap_or_default();
    match app.autolaunch().is_enabled() {
        Ok(enabled) => stored.settings.autostart = enabled,
        Err(_) => issues.push(Msg::AutostartRead),
    }
    let activation = stored
        .settings
        .activation_shortcut()
        .ok()
        .filter(|key| app.global_shortcut().register(*key).is_ok());
    if activation.is_none() {
        issues.push(Msg::StartupShortcut);
    }
    let key_presence = native::key_presence();
    let has_key = key_presence == native::KeyPresence::Present;
    if key_presence == native::KeyPresence::Unavailable {
        issues.push(Msg::KeychainStatus);
    }
    let mut status = Status::idle();
    if !issues.is_empty() {
        status.phase = "error".into();
        status.message = issues;
    }

    let mute = mute::Mute::system(path.parent().ok_or(Msg::StoragePath)?);
    mute.recover();
    app.manage(mute);
    let language = stored.settings.language;
    let locale = resolve_locale(language);
    app.manage(Mutex::new(Runtime {
        stored,
        status,
        has_key,
        path,
        storage_error,
        locale,
        usage_dirty: false,
        recording: None,
        retry: None,
        task: None,
        epoch: 0,
        activation,
        capture: None,
        press: ShortcutPress::default(),
        escape_active: false,
    }));
    use tauri::menu::Menu;
    let settings = MenuItem::with_id(
        app,
        "settings",
        Msg::OpenMenu.text(locale),
        true,
        None::<&str>,
    )?;
    let cancel = MenuItem::with_id(
        app,
        "cancel",
        Msg::CancelMenu.text(locale),
        true,
        None::<&str>,
    )?;
    let quit = MenuItem::with_id(app, "quit", Msg::QuitMenu.text(locale), true, None::<&str>)?;
    let menu = Menu::with_items(app, &[&settings, &cancel, &quit])?;
    tauri::tray::TrayIconBuilder::with_id("murmur")
        .icon_templated(tray_icon())
        .tooltip(Msg::TrayTooltip.text(locale))
        .menu(&menu)
        .on_menu_event(|app, event| match event.id.as_ref() {
            "settings" => show_main(app),
            "cancel" => cancel_inner(app),
            "quit" => {
                cancel_inner(app);
                app.exit(0);
            }
            _ => {}
        })
        .build(app)?;
    app.manage(TrayMenu {
        open: settings,
        cancel,
        quit,
    });
    LOCALE_APP.with_borrow_mut(|handle| *handle = Some(app.handle().clone()));
    native::watch_locale((language == Language::System).then_some(locale_changed));
    refresh_localized_ui(app.handle(), locale);
    if !is_autostart(std::env::args_os()) {
        show_main(app.handle());
    }
    Ok(())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .activate_ignoring_other_apps(false)
        .plugin(tauri_plugin_single_instance::init(|app, args, _| {
            if !is_autostart(args) {
                let handle = app.clone();
                let _ = app.run_on_main_thread(move || show_main_if_idle(&handle));
            }
        }))
        .plugin(
            tauri::plugin::Builder::<tauri::Wry>::new("instance-guard")
                .setup(|app, _| match lock_instance(app)? {
                    Some(file) => {
                        app.manage(file);
                        Ok(())
                    }
                    None => std::process::exit(0),
                })
                .build(),
        )
        .plugin(
            tauri_plugin_autostart::Builder::new()
                .macos_launcher(tauri_plugin_autostart::MacosLauncher::LaunchAgent)
                .arg(AUTOSTART_ARG)
                .build(),
        )
        .plugin(
            tauri_plugin_global_shortcut::Builder::new()
                .with_handler(|app, key, event| {
                    let handle = app.clone();
                    let key = *key;
                    let pressed = event.state() == ShortcutState::Pressed;
                    let _ = app.run_on_main_thread(move || shortcut(&handle, key, pressed));
                })
                .build(),
        )
        .setup(setup)
        .on_window_event(|window, event| {
            if window.label() == "main" {
                if let tauri::WindowEvent::CloseRequested { api, .. } = event {
                    api.prevent_close();
                    shortcut_capture::cancel(window.app_handle());
                    let _ = window.hide();
                }
            }
        })
        .invoke_handler(tauri::generate_handler![
            get_snapshot,
            list_microphones,
            save_api_key,
            delete_api_key,
            open_permission,
            copy_result,
            cancel,
            retry,
            begin_shortcut_capture,
            cancel_shortcut_capture,
            hide_window,
            clear_history,
            set_hud_position,
            save_settings
        ])
        .build(tauri::generate_context!())
        .expect("Murmur 無法啟動")
        .run(|app, event| match event {
            tauri::RunEvent::Reopen { .. } => show_main_if_idle(app),
            tauri::RunEvent::ExitRequested { .. } => {
                app.state::<Arc<mute::Mute>>().shutdown();
                shortcut_capture::shutdown(app);
                native::watch_locale(None);
                LOCALE_APP.with_borrow_mut(|handle| *handle = None);
            }
            _ => {}
        });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_explicit_login_flags_suppress_window_opening() {
        assert!(is_autostart(["murmur", AUTOSTART_ARG]));
        assert!(is_autostart(vec![
            "murmur".to_owned(),
            "--login".to_owned()
        ]));
        assert!(!is_autostart(["murmur"]));
        assert!(!is_autostart(["murmur", "-psn_0_1"]));
        assert!(!is_autostart(["--autostart"]));
    }

    fn runtime(path: PathBuf) -> Runtime {
        Runtime {
            stored: Stored::default(),
            status: Status::idle(),
            has_key: true,
            path,
            storage_error: None,
            locale: Locale::default(),
            usage_dirty: false,
            recording: None,
            retry: None,
            task: None,
            epoch: 0,
            activation: None,
            capture: None,
            press: ShortcutPress::default(),
            escape_active: false,
        }
    }

    fn session(input: Input) -> Session {
        Session {
            input,
            context: Context {
                settings: Settings::default(),
                app: "Synthetic".into(),
                selected: Zeroizing::new(String::new()),
            },
            seconds: 1.0,
        }
    }

    #[test]
    fn switch_off_means_no_mute_is_handed_to_the_recorder() {
        let dir = tempfile::tempdir().unwrap();
        let mute = mute::Mute::system(dir.path());
        let mut settings = Settings::default();
        assert!(mute_for(&settings, &mute).is_some());
        settings.mute_while_recording = false;
        assert!(mute_for(&settings, &mute).is_none());
    }

    #[test]
    fn hold_and_toggle_ignore_repeated_key_events() {
        use ShortcutAction::{None, Start, Stop};

        let mut key = ShortcutPress::default();
        assert_eq!(key.event(true, true, false, false), Start);
        assert_eq!(key.event(true, true, true, true), None);
        assert_eq!(key.event(false, true, true, true), Stop);
        assert_eq!(key.event(false, true, true, true), None);

        assert_eq!(key.event(true, false, false, false), Start);
        assert_eq!(key.event(true, false, true, true), None);
        assert_eq!(key.event(false, false, true, true), None);
        assert_eq!(key.event(true, false, true, true), Stop);
        assert_eq!(key.event(false, false, false, true), None);
        assert_eq!(key.event(true, false, false, true), None);
        assert_eq!(key.event(true, false, false, false), None);
    }

    #[test]
    fn failed_stream_drops_partial_preview_and_persists_attempt() {
        let dir = tempfile::tempdir().unwrap();
        let mut data = runtime(dir.path().join("settings.json"));
        data.status.text = "未完成的串流".into();
        data.record_request(1.25);
        let audio = audio::encode(&[0.1; 16_000], 16_000).unwrap();
        failed(
            &mut data,
            Msg::TranscriptStreamLost,
            Some(session(Input::Audio(audio))),
        );

        assert!(data.status.text.is_empty());
        assert!(data.status.can_retry);
        assert!(matches!(data.retry.unwrap().input, Input::Audio(_)));
        let usage = storage::load(&data.path).unwrap().usage;
        assert_eq!(usage.requests, 1);
        assert_eq!(usage.seconds, 1.25);
        assert_eq!(usage.characters, 0);
    }

    #[test]
    fn rewrite_failure_retries_from_completed_transcript_and_cancel_preserves_usage() {
        let dir = tempfile::tempdir().unwrap();
        let mut data = runtime(dir.path().join("settings.json"));
        let epoch = data.begin();
        data.record_request(1.25);
        data.record_request(0.0);
        let input = Input::Transcript(Zeroizing::new("完整原文".into()));
        failed(&mut data, Msg::RewriteIncomplete, Some(session(input)));

        assert_eq!(data.status.text, "完整原文");
        assert!(matches!(
            data.retry.as_ref().unwrap().input,
            Input::Transcript(_)
        ));
        data.record_request(0.0);
        data.cancel_pending();

        assert_ne!(data.epoch, epoch);
        assert!(data.retry.is_none() && data.status.text.is_empty());
        let usage = storage::load(&data.path).unwrap().usage;
        assert_eq!(usage.requests, 3);
        assert_eq!(usage.seconds, 1.25);
    }

    #[test]
    fn failed_usage_write_keeps_counters_and_reports_error() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("settings.json");
        fs::write(&path, "corrupt").unwrap();
        let mut data = runtime(path.clone());
        data.storage_error = Some(storage::load(&path).err().unwrap());
        data.record_request(1.0);
        data.cancel_pending();
        assert_eq!(data.status.phase, "error");
        assert!(data
            .status
            .localized(Locale::ZhTw)
            .message
            .contains("設定檔格式損壞"));
        assert!(data.usage_dirty);
        assert_eq!(data.stored.usage.requests, 1);
        assert_eq!(fs::read_to_string(path).unwrap(), "corrupt");
    }

    #[test]
    fn cancellation_aborts_pending_task() {
        struct Dropped(Option<tokio::sync::oneshot::Sender<()>>);
        impl Drop for Dropped {
            fn drop(&mut self) {
                let _ = self.0.take().unwrap().send(());
            }
        }

        tauri::async_runtime::block_on(async {
            let (started, ready) = tokio::sync::oneshot::channel();
            let (notify, dropped) = tokio::sync::oneshot::channel();
            let mut data = runtime(PathBuf::new());
            data.task = Some(tauri::async_runtime::spawn(async move {
                let _signal = Dropped(Some(notify));
                let _ = started.send(());
                std::future::pending::<()>().await;
            }));
            ready.await.unwrap();
            data.cancel_pending();
            tokio::time::timeout(Duration::from_secs(1), dropped)
                .await
                .expect("取消須中止背景任務")
                .unwrap();
        });
    }

    #[test]
    fn conflicting_replacement_does_not_change_registered_original() {
        let original = "Ctrl+Alt+Space".parse::<Shortcut>().unwrap();
        let candidate = "Ctrl+Alt+KeyQ".parse::<Shortcut>().unwrap();
        let mut active = [original]
            .into_iter()
            .collect::<std::collections::HashSet<_>>();
        let result = register_replacement(active.contains(&candidate), || Err::<(), _>("conflict"));
        assert_eq!(result, Err(Msg::ShortcutRegister));
        assert_eq!(active.iter().copied().collect::<Vec<_>>(), [original]);
        let result = register_replacement(active.contains(&candidate), || {
            active.insert(candidate);
            Ok::<_, ()>(())
        });
        assert_eq!(result, Ok(true));
        assert!(active.contains(&original));
        assert!(active.contains(&candidate));
    }

    #[test]
    fn saved_language_and_existing_status_localize_without_changing_recognition() {
        let dir = tempfile::tempdir().unwrap();
        let mut data = runtime(dir.path().join("settings.json"));
        data.status.phase = "error".into();
        data.status.message = Msg::FillFocus.into();
        data.status.text = "合成辨識結果".into();
        let english = data.snapshot();
        data.stored.settings.language = Language::TraditionalChinese;
        storage::save(&data.path, &data.stored).unwrap();
        data.stored = storage::load(&data.path).unwrap();
        data.locale = data.stored.settings.language.resolve("en-US");
        let chinese = data.snapshot();
        assert_eq!(english.locale, Locale::En);
        assert_eq!(chinese.locale, Locale::ZhTw);
        assert_eq!(english.status.message, Msg::FillFocus.text(Locale::En));
        assert_eq!(chinese.status.message, Msg::FillFocus.text(Locale::ZhTw));
        assert_eq!(english.status.text, chinese.status.text);
        assert_eq!(english.settings.model, chinese.settings.model);
        assert_eq!(chinese.settings.language, Language::TraditionalChinese);
    }
}
