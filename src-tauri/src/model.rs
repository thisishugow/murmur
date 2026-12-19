use crate::hud::HudPosition;
use crate::i18n::{Language, Locale, Message as Msg, Messages};
use serde::{Deserialize, Serialize};
use tauri_plugin_global_shortcut::{Code, Shortcut};

#[derive(Clone, Serialize, Deserialize)]
#[serde(default, deny_unknown_fields)]
pub struct Settings {
    pub mode: String,
    pub shortcut: String,
    pub activation: String,
    pub microphone: String,
    pub model: String,
    pub dictionary: Vec<String>,
    pub history_enabled: bool,
    pub autostart: bool,
    pub mute_while_recording: bool,
    pub hud_position: HudPosition,
    pub language: Language,
}
impl Default for Settings {
    fn default() -> Self {
        Self {
            mode: "raw".into(),
            shortcut: "Ctrl+Alt+Space".into(),
            activation: "hold".into(),
            microphone: String::new(),
            model: "whisper-1".into(),
            dictionary: vec![],
            history_enabled: false,
            autostart: false,
            mute_while_recording: true,
            hud_position: HudPosition::default(),
            language: Language::default(),
        }
    }
}
impl Settings {
    pub fn activation_shortcut(&self) -> Result<Shortcut, Msg> {
        let shortcut: Shortcut = self.shortcut.parse().map_err(|_| Msg::InvalidShortcut)?;
        if self.shortcut.len() > 80 || shortcut.mods.is_empty() || shortcut.key == Code::Escape {
            return Err(Msg::ShortcutModifiers);
        }
        Ok(shortcut)
    }

    pub fn validate(&self) -> Result<(), Msg> {
        if !["raw", "smart", "command"].contains(&self.mode.as_str()) {
            return Err(Msg::InvalidMode);
        }
        if !["hold", "toggle"].contains(&self.activation.as_str()) {
            return Err(Msg::InvalidActivation);
        }
        if !["whisper-1", "gpt-transcribe"].contains(&self.model.as_str()) {
            return Err(Msg::InvalidModel);
        }
        self.activation_shortcut()?;
        if self.microphone.len() > 512
            || self.dictionary.len() > 100
            || self
                .dictionary
                .iter()
                .any(|s| s.len() > 100 || s.contains(['\n', '\r', '<', '>']))
            || self.dictionary.join(", ").len() > 800
        {
            return Err(Msg::InvalidDictionary);
        }
        Ok(())
    }
}
#[derive(Clone, Serialize, Default)]
pub struct Status<M = Messages> {
    pub phase: String,
    pub message: M,
    pub text: String,
    pub app: String,
    pub can_retry: bool,
    pub seconds: f64,
}
impl Status {
    pub fn localized(&self, locale: Locale) -> Status<String> {
        Status {
            phase: self.phase.clone(),
            message: self.message.render(locale),
            text: self.text.clone(),
            app: self.app.clone(),
            can_retry: self.can_retry,
            seconds: self.seconds,
        }
    }

    pub fn idle() -> Self {
        Self {
            phase: "idle".into(),
            message: Msg::Idle.into(),
            ..Default::default()
        }
    }
    pub fn busy(&self) -> bool {
        ["recording", "transcribing", "rewriting"].contains(&self.phase.as_str())
    }
}
#[derive(Clone, Serialize, Deserialize)]
pub struct History {
    pub id: u64,
    pub text: String,
    pub mode: String,
    pub app: String,
    pub seconds: f64,
}
#[derive(Clone, Serialize, Deserialize, Default)]
pub struct Usage {
    pub requests: u64,
    pub seconds: f64,
    pub characters: u64,
}
#[derive(Clone, Serialize, Deserialize, Default)]
pub struct Stored {
    pub settings: Settings,
    pub history: Vec<History>,
    pub usage: Usage,
}
#[derive(Clone, Serialize)]
pub struct Permissions {
    pub microphone: i32,
    pub accessibility: bool,
}
#[derive(Clone, Serialize)]
pub struct Snapshot {
    pub settings: Settings,
    pub status: Status<String>,
    pub locale: Locale,
    pub has_key: bool,
    pub permissions: Permissions,
    pub history: Vec<History>,
    pub usage: Usage,
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn default_is_private_and_usable() {
        let s = Settings::default();
        assert!(!s.history_enabled);
        assert!(!s.autostart);
        assert_eq!(s.model, "whisper-1");
        assert!(s.validate().is_ok());
    }
    #[test]
    fn mute_defaults_on_and_old_settings_files_without_the_field_keep_it_on() {
        assert!(Settings::default().mute_while_recording);
        let old: Settings = serde_json::from_str(r#"{"mode":"raw","autostart":false}"#).unwrap();
        assert!(old.mute_while_recording);
        let off: Settings = serde_json::from_str(r#"{"mute_while_recording":false}"#).unwrap();
        assert!(!off.mute_while_recording);
    }
    #[test]
    fn rejects_invalid_settings_and_oversized_dictionary() {
        let mut s = Settings {
            mode: "other".into(),
            ..Default::default()
        };
        assert!(s.validate().is_err());
        s.mode = "raw".into();
        s.dictionary = vec!["字".repeat(100)];
        assert!(s.validate().is_err());
        s.dictionary = vec!["hello\nworld".into()];
        assert!(s.validate().is_err());
        s.dictionary.clear();
        s.shortcut = "Escape".into();
        assert!(s.validate().is_err());
    }
}
