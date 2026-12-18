use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, Default, Deserialize, PartialEq, Eq, Serialize)]
pub enum Language {
    #[default]
    #[serde(rename = "system")]
    System,
    #[serde(rename = "en")]
    English,
    #[serde(rename = "zh-TW")]
    TraditionalChinese,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize)]
pub enum Locale {
    #[default]
    #[serde(rename = "en")]
    En,
    #[serde(rename = "zh-TW")]
    ZhTw,
}

impl Language {
    pub fn resolve(self, preferred: &str) -> Locale {
        match self {
            Self::English => Locale::En,
            Self::TraditionalChinese => Locale::ZhTw,
            Self::System => preferred.lines().find_map(match_locale).unwrap_or_default(),
        }
    }
}

fn match_locale(identifier: &str) -> Option<Locale> {
    let mut parts = identifier.trim().split(['-', '_']);
    let language = parts.next()?;
    if language.eq_ignore_ascii_case("en") {
        return Some(Locale::En);
    }
    if !language.eq_ignore_ascii_case("zh") {
        return None;
    }
    for part in parts {
        if part.eq_ignore_ascii_case("Hans") {
            return None;
        }
        if ["Hant", "TW", "HK", "MO"]
            .iter()
            .any(|tag| part.eq_ignore_ascii_case(tag))
        {
            return Some(Locale::ZhTw);
        }
    }
    None
}

macro_rules! messages {
    ($($id:ident => ($en:literal, $zh:literal),)*) => {
        #[derive(Clone, Copy, Debug, PartialEq, Eq)]
        pub enum Message { $($id,)* }

        impl Message {
            pub fn text(self, locale: Locale) -> &'static str {
                match (self, locale) {
                    $((Self::$id, Locale::En) => $en, (Self::$id, Locale::ZhTw) => $zh,)*
                }
            }

            #[cfg(test)]
            const ALL: &'static [Self] = &[$(Self::$id,)*];
        }
    };
}

messages! {
    InvalidShortcut => ("Enter a valid shortcut, such as Ctrl+Alt+Space.", "快捷鍵格式錯誤，例如 Ctrl+Alt+Space。"),
    ShortcutModifiers => ("Include at least one modifier, such as Ctrl+Alt+Space. Esc is reserved for cancel.", "請使用含修飾鍵的組合，例如 Ctrl+Alt+Space。Esc 保留給取消。"),
    InvalidMode => ("Unsupported input mode.", "不支援的輸入模式"),
    InvalidActivation => ("Unsupported recording behavior.", "不支援的錄音操作方式"),
    InvalidModel => ("Unsupported transcription model.", "不支援的辨識模型"),
    InvalidDictionary => ("The dictionary supports 100 terms and 800 bytes total. Terms cannot contain line breaks or angle brackets.", "字典最多 100 個詞、共 800 bytes，每個詞不可換行或包含角括號。"),
    Idle => ("Place the cursor in an input field and hold the shortcut to speak.", "將游標放到輸入欄位，按住快捷鍵開始說話。"),
    CancelledData => ("Cancelled and cleared the pending recording and text.", "已取消並清除待處理的錄音及文字。"),
    Cancelled => ("Cancelled.", "已取消"),
    EscapeRegister => ("Could not register Esc to cancel. Close any conflicting shortcut apps.", "無法註冊 Esc 取消鍵，請關閉衝突的快捷鍵程式。"),
    EscapeRelease => ("Could not release the Esc shortcut. Restart Murmur.", "無法釋放 Esc 快捷鍵，請重啟 Murmur。"),
    NeedKey => ("Save an OpenAI API key in Settings first.", "請先在設定儲存 OpenAI API key。"),
    NeedMic => ("Allow microphone access in Settings before using the recording shortcut.", "請先在設定授權麥克風，允許後再按快捷鍵錄音。"),
    NeedSelection => ("Select text before starting voice commands.", "語音指令模式需要先選取文字。"),
    Listening => ("Listening · Esc to cancel", "正在聆聽 · Esc 取消"),
    Stopping => ("Finishing recording · Esc to cancel", "正在結束錄音 · Esc 取消"),
    Rewriting => ("Editing text · Esc to cancel", "正在整理文字 · Esc 取消"),
    Transcribing => ("Transcribing · Esc to cancel", "正在辨識 · Esc 取消"),
    ReadKey => ("Could not read the API key from Keychain.", "無法從 Keychain 讀取 API key。"),
    ConfirmingInsert => ("Checking whether text was inserted…", "正在確認文字是否已回填…"),
    Inserted => ("Text inserted.", "文字已回填。"),
    CopyResult => ("Copy the result on the Dictation page.", "請在聽寫頁複製結果。"),
    ResultOnClipboard => ("The result is on the clipboard.", "結果已放在剪貼簿。"),
    Retried => ("Retry complete. No automatic insertion was attempted.", "重試完成，未自動回填到原欄位。"),
    InvalidPermission => ("Unknown permission type.", "未知權限類型"),
    Processing => ("Processing is in progress. Please wait.", "正在處理，請稍候。"),
    CaptureInProgress => ("Finish or cancel shortcut capture first.", "請先完成或取消快捷鍵錄製。"),
    NoRetry => ("There is nothing to retry. Start a new recording.", "沒有可重試的結果，請重新錄音。"),
    AutostartWrite => ("Could not change the launch at login setting.", "無法變更登入啟動設定。"),
    AutostartRead => ("Could not check the launch at login setting.", "無法查詢登入啟動設定。"),
    AutostartRollback => ("Could not restore the previous launch at login setting.", "無法還原登入啟動設定。"),
    BusySettings => ("Finish or cancel the recording before changing Settings.", "請先完成或取消錄音，再變更設定。"),
    ShortcutRegister => ("Could not register this shortcut. Check whether another app is using it.", "無法註冊此快捷鍵，請確認是否與其他程式衝突。"),
    ShortcutUnregister => ("Could not release the previous shortcut.", "無法解除原本的快捷鍵。"),
    ShortcutRollbackNew => ("Could not release the new shortcut. Restart Murmur.", "無法撤銷新快捷鍵，請重啟 Murmur。"),
    ShortcutRollbackOld => ("Could not restore the previous dictation shortcut. Save a shortcut again in Settings.", "原本的聽寫快捷鍵無法恢復，請在設定重新儲存快捷鍵。"),
    StartupShortcut => ("Could not register the dictation shortcut. Save a shortcut again in Settings.", "無法註冊錄音快捷鍵，請在設定重新儲存快捷鍵。"),
    KeychainStatus => ("Could not check the login Keychain. Make sure it is unlocked.", "無法查詢登入鑰匙圈，請確認鑰匙圈已解鎖。"),
    OpenMenu => ("Open Murmur", "開啟 Murmur"),
    CancelMenu => ("Cancel Recording or Processing", "取消錄音／處理"),
    QuitMenu => ("Quit Murmur", "結束 Murmur"),
    TrayTooltip => ("Murmur · Dictation", "Murmur · 語音輸入"),
    HudTitle => ("Murmur Status", "Murmur 狀態"),
    SecureField => ("Voice input is disabled in secure fields.", "密碼欄位不支援語音輸入。"),
    SelectionPermission => ("Voice commands need Accessibility access to read the selection.", "語音指令模式需要輔助使用權限才能讀取選取文字。"),
    SelectionUnverified => ("Voice commands need a verifiable text selection up to 20,000 bytes.", "語音指令模式需要可安全驗證的選取文字（最多 20,000 bytes）。"),
    ClipboardWrite => ("Could not write to the clipboard. Please try again.", "無法寫入剪貼簿，請再試一次。"),
    KeyUnavailable => ("Save an API key in Settings and allow Murmur to access Keychain.", "請在設定儲存 API key，並允許 Murmur 存取 Keychain。"),
    InvalidKey => ("Enter a valid API key.", "請輸入有效的 API key。"),
    KeyWrite => ("Could not save to Keychain. Make sure the login Keychain is unlocked.", "無法儲存至 Keychain，請確認登入鑰匙圈已解鎖。"),
    KeyDelete => ("Could not remove the Keychain item.", "無法移除 Keychain 項目。"),
    FillPermission => ("Accessibility access is unavailable.", "輔助使用權限目前無法使用。"),
    FillTarget => ("No eligible text field had focus when recording began.", "開始錄音時未找到可驗證的焦點欄位。"),
    FillSecure => ("Secure input prevented automatic insertion.", "安全輸入阻止了自動回填。"),
    FillSelection => ("Could not verify the field text or selection. No paste was sent.", "無法驗證欄位文字或選區，未派送貼上。"),
    FillAXRangeUnverified => ("Could not verify the cursor or selection range. No paste was sent.", "無法驗證游標或選區範圍，未派送貼上。"),
    FillAXValueUnavailable => ("Could not read the field text. No paste was sent.", "無法讀取欄位文字，未派送貼上。"),
    FillWebPositionUnverified => ("The field reported inconsistent text positions. No paste was sent.", "欄位回報的文字座標不一致，未派送貼上。"),
    FillSelectedTextMismatch => ("The selection range did not match the selected text. No paste was sent.", "選區範圍與選取文字不符，未派送貼上。"),
    FillPlaceholderConflict => ("Could not distinguish the field text from its placeholder. No paste was sent.", "無法區分欄位文字與提示字，未派送貼上。"),
    FillWebMarkersUnavailable => ("The multiline field's text positions are unavailable. No paste was sent.", "無法取得多行欄位的文字座標，未派送貼上。"),
    FillRole => ("Automatic insertion needs a supported text field. Place the cursor in the editor before dictating.", "自動回填需要支援的文字欄位。聽寫前請先將游標放進文字輸入框。"),
    FillRoleUnavailable => ("The focused control's type is unavailable. No paste was sent.", "無法讀取焦點控制項的類型，未送出貼上。"),
    FillSubroleUnavailable => ("Could not verify the focused control's field type. No paste was sent.", "無法確認焦點控制項的欄位類型，未送出貼上。"),
    FillEditableUnverified => ("Could not verify an editable text area. Click inside the editor before dictating.", "無法驗證可編輯文字區。聽寫前請先將游標放進編輯區。"),
    FillRoleChanged => ("The original text field's type changed. No paste was sent.", "原文字欄位的類型已改變，未送出貼上。"),
    FillWatch => ("Could not monitor which app is active. No paste was sent.", "無法監看前景 App，未送出貼上。"),
    FillAXFocusUnsupported => ("This app does not provide focus notifications. No paste was sent.", "此 App 不提供焦點通知，未送出貼上。"),
    FillAXFocusWatch => ("Could not subscribe to focus changes. No paste was sent.", "無法註冊焦點變動通知，未送出貼上。"),
    FillAXSelectionWatch => ("Could not subscribe to selection changes. No paste was sent.", "無法註冊選區變動通知，未送出貼上。"),
    FillListenPermission => ("macOS did not allow keyboard and mouse monitoring. No paste was sent.", "macOS 未允許監看鍵盤和滑鼠，未送出貼上。"),
    FillInputWatch => ("Keyboard and mouse monitoring was unavailable. No paste was sent.", "鍵盤和滑鼠監看無法運作，未送出貼上。"),
    FillAXObserver => ("Could not start an Accessibility observer. No paste was sent.", "無法建立輔助使用觀察器，未送出貼上。"),
    FillAXValueWatch => ("Could not subscribe to text changes. No paste was sent.", "無法註冊文字變動通知，未送出貼上。"),
    FillTapCreate => ("Could not start keyboard and mouse monitoring. No paste was sent.", "無法啟動鍵盤和滑鼠監看，未送出貼上。"),
    FillTapSource => ("Could not connect keyboard and mouse monitoring. No paste was sent.", "無法連接鍵盤和滑鼠監看，未送出貼上。"),
    FillWatchUnconfirmed => ("Monitoring stopped after paste was sent. Check the field.", "已派送貼上，監看隨後中斷。請查看欄位。"),
    FillFocusUnconfirmed => ("Paste was sent. Focus could not be verified. Check the field.", "已派送貼上，無法確認焦點。請查看欄位。"),
    FillTargetWindow => ("Could not verify the original window. No paste was sent.", "無法驗證原視窗，未送出貼上。"),
    FillAXWindowWatch => ("Could not subscribe to window changes. No paste was sent.", "無法註冊視窗變動通知，未送出貼上。"),
    FillFocus => ("The focused app or field changed.", "前景 App 或焦點欄位已變動。"),
    FillRange => ("The text selection or cursor changed.", "文字選區或游標位置已變動。"),
    FillValue => ("The field content changed.", "欄位內容已變動。"),
    FillReadOnly => ("The field does not expose a writable text selection.", "欄位未提供可寫入的文字選區。"),
    FillUnconfirmed => ("Paste outcome unconfirmed. Check the field.", "貼上結果未確認。請查看欄位。"),
    FillRejected => ("The app did not confirm insertion. Check the field.", "目標 App 未確認文字回填。請查看欄位。"),
    FillInput => ("Keyboard or mouse activity invalidated the original target.", "鍵盤或滑鼠操作使原回填目標失效。"),
    FillInvalid => ("Could not prepare the text for insertion. No paste was sent.", "無法準備回填文字，未派送貼上。"),
    FillKeyboardText => ("The web field cannot accept this result in one safe text event.", "此網頁欄位無法透過單次安全輸入接收這份結果。"),
    FillKeyboardPermission => ("macOS did not allow Murmur to send keyboard input.", "macOS 未允許 Murmur 傳送鍵盤輸入。"),
    FillClipboard => ("Murmur could not safely prepare the clipboard. No paste was sent.", "無法安全準備剪貼簿，尚未送出貼上。"),
    FillUnchanged => ("Paste was sent. The field reported no change. Check the field.", "已派送貼上，欄位未回報變更。請查看欄位。"),
    FillUnreadable => ("Paste was sent. The field could not be read back. Check the field.", "已派送貼上，無法讀回欄位。請查看欄位。"),
    FillDifferent => ("Paste was sent. The field text did not match. Check the field.", "已派送貼上，欄位內容與預期不符。請查看欄位。"),
    FillClipboardChanged => ("The clipboard changed before paste. No paste was sent.", "送出貼上前剪貼簿已更新，因此未貼上。"),
    FillComposition => ("The input method is composing text. No paste was sent.", "輸入法仍在組字，因此未貼上。"),
    StorageInvalid => ("The settings file is damaged. Save Settings again to replace it.", "設定檔格式損壞，請重新儲存設定；原檔尚未變更。"),
    StorageRead => ("Could not read local Settings. Check the folder permissions.", "無法讀取本機設定檔，請檢查資料夾權限。"),
    StoragePath => ("Invalid settings path.", "設定路徑錯誤"),
    StorageDirectory => ("Could not create the settings folder.", "無法建立設定資料夾"),
    StorageEncode => ("Could not encode the settings.", "無法編碼設定"),
    StorageWrite => ("Could not write the settings.", "無法寫入設定"),
    StorageCommit => ("Could not finish saving the settings.", "無法完成設定儲存"),
    MicList => ("Could not list microphones.", "無法列出麥克風"),
    MicName => ("Could not read the microphone name.", "無法讀取麥克風名稱"),
    MicThread => ("Could not start the microphone worker.", "無法啟動麥克風執行緒。"),
    MicTimeout => ("The microphone took too long to start.", "麥克風啟動逾時"),
    AudioInterrupted => ("Recording was interrupted.", "錄音已中斷"),
    AudioShort => ("The recording was too short. Try speaking for longer.", "錄音太短，請再說久一點。"),
    MicStart => ("Could not start the microphone.", "無法啟動麥克風。"),
    MicDisconnected => ("The microphone disconnected. Start a new recording.", "麥克風連線中斷，請重新錄音。"),
    MicRead => ("Could not read the microphone.", "無法讀取麥克風"),
    MicNotFound => ("The selected microphone was not found. Choose it again.", "找不到選定的麥克風，請重新選擇。"),
    MicConfig => ("Could not read the microphone configuration.", "麥克風設定無法讀取"),
    MicChannels => ("The microphone reports an invalid sample rate or channel count.", "麥克風的取樣率或聲道數無效。"),
    MicFormat => ("The microphone uses an unsupported audio format.", "此麥克風的音訊格式不支援。"),
    MicAccess => ("Could not access the microphone. Check system permissions.", "無法存取麥克風，請檢查系統權限。"),
    AudioSize => ("The audio is too large or has an invalid sample rate.", "音訊超過大小限制或取樣率無效。"),
    AudioSilent => ("No sound was detected. Check the microphone and record again.", "沒有偵測到聲音，請檢查麥克風再錄一次。"),
    AudioEncode => ("Could not encode audio.", "音訊編碼失敗"),
    AudioApiSize => ("The recording exceeds the API size limit. Try a shorter recording.", "錄音超過 API 大小限制，請縮短錄音。"),
    Connect => ("Could not establish a secure connection.", "無法建立安全連線"),
    ConnectTimeout => ("The connection timed out. You can retry from memory.", "連線逾時，可使用記憶體內的資料重試。"),
    OpenAiNetwork => ("Could not reach OpenAI. Check your network and try again.", "無法連線 OpenAI，請檢查網路後重試。"),
    OpenAiAuth => ("The API key is invalid or lacks model access. Check the key in Settings.", "API key 無效或無模型權限，請更新 Keychain 中的 key。"),
    OpenAiQuota => ("The API quota is exhausted or the request rate is too high. Check your OpenAI account before retrying.", "API 額度不足或請求過於頻繁，請稍後重試並檢查 OpenAI 帳戶。"),
    OpenAiTooLarge => ("The recording exceeds the service size limit. Try a shorter recording.", "錄音超過服務大小限制，請縮短錄音。"),
    OpenAiModel => ("Your account may not support this model or request. Check the model settings.", "此模型或請求目前不受帳戶支援，請更換辨識模型後重新錄音。"),
    OpenAiUnavailable => ("OpenAI is temporarily unavailable. Try again later.", "OpenAI 服務暫時無法使用，請稍後重試。"),
    OpenAiRejected => ("OpenAI rejected the request. Check your account and model settings.", "OpenAI 拒絕此請求，請確認帳戶及模型設定。"),
    AudioFormat => ("Invalid audio format.", "音訊格式錯誤"),
    TranscriptStreamLost => ("The transcript stream was interrupted. Please retry.", "文字串流中斷，請重試。"),
    TranscriptEmpty => ("No text was recognized. Try recording again.", "沒有辨識到文字，請重新錄音。"),
    TranscriptOversize => ("The result is too large. Try a shorter recording.", "辨識結果過大，請縮短錄音。"),
    TextEncode => ("Could not encode the text request.", "文字編碼失敗"),
    ResponseInterrupted => ("The service response was interrupted. Please retry.", "服務回應中斷，請重試。"),
    ResponseTooLarge => ("The service response exceeded the size limit.", "服務回應超過大小限制。"),
    InvalidResponse => ("The service returned an invalid response.", "服務回傳無效內容。"),
    RewriteIncomplete => ("Text editing did not finish. Retry or use the original transcript.", "文字處理未完成；請重試或使用原始辨識結果。"),
    InvalidEvent => ("Could not parse the transcription event.", "無法解析語音轉錄事件。"),
    TranscriptApiError => ("The transcription service reported an error.", "語音轉錄服務回報錯誤。"),
    IncompleteStream => ("The transcription stream ended before completion.", "語音轉錄串流未完整結束。"),
    StreamBufferLimit => ("A transcription event exceeded the size limit.", "語音轉錄事件超出大小限制。"),
    StreamPreviewLimit => ("The transcription preview exceeded the size limit.", "語音轉錄預覽超出大小限制。"),
    EventAfterDone => ("The service sent more transcription events after completion.", "語音轉錄完成後仍收到轉錄事件。"),
    CapturePrompt => ("Press at least one modifier and a regular key. Press Esc to cancel.", "請按下至少一個修飾鍵加一個一般按鍵。按 Esc 取消。"),
    CaptureRelease => ("Release all keys to finish capturing this shortcut.", "放開所有按鍵後即可完成快捷鍵錄製。"),
    CaptureCancelled => ("Shortcut capture cancelled.", "已取消快捷鍵錄製。"),
    CaptureModifier => ("Hold at least one modifier while pressing a key.", "請同時按下至少一個修飾鍵。"),
    CaptureUnsupported => ("This key cannot be used for dictation. Try another combination.", "這個按鍵無法用於聽寫快捷鍵，請試另一組。"),
    CaptureWindow => ("Could not find the shortcut Settings window.", "找不到快捷鍵設定視窗。"),
    CaptureNative => ("Could not start shortcut capture.", "無法啟用快捷鍵錄製。"),
    CaptureBusy => ("Finish or cancel the current dictation first.", "請先完成或取消目前的聽寫。"),
    CaptureActive => ("Shortcut capture is already active. Release the keys or press Esc.", "快捷鍵錄製進行中，請先放開按鍵或取消。"),
    CaptureHeld => ("Release the previous dictation shortcut first.", "請先放開原本的聽寫快捷鍵。"),
    CaptureFocus => ("Bring Murmur Settings to the foreground before capturing a shortcut.", "請讓 Murmur 設定視窗保持在前景，再開始快捷鍵錄製。"),
    CapturePause => ("Could not pause the previous dictation shortcut.", "無法暫停原本的聽寫快捷鍵。"),
    CaptureCandidate => ("Save Settings to apply the new shortcut.", "按儲存設定才會套用新快捷鍵。"),
}

#[derive(Clone, Default)]
pub struct Messages(Vec<Message>);

impl Messages {
    pub fn push(&mut self, message: Message) {
        self.0.push(message);
    }

    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    pub fn render(&self, locale: Locale) -> String {
        self.0
            .iter()
            .map(|message| message.text(locale))
            .collect::<Vec<_>>()
            .join(" ")
    }
}

impl From<Message> for Messages {
    fn from(message: Message) -> Self {
        Self(vec![message])
    }
}

impl std::fmt::Display for Message {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str(self.text(Locale::En))
    }
}

impl std::error::Error for Message {}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn language_respects_preference_order_and_supported_tags() {
        assert_eq!(
            Language::System.resolve("fr-CA\nzh-Hant-HK\nen-US"),
            Locale::ZhTw
        );
        assert_eq!(Language::System.resolve("en-GB\nzh-TW"), Locale::En);
        for tag in ["zh-TW", "zh-hant", "zh_HK", "zh-MO"] {
            assert_eq!(Language::System.resolve(tag), Locale::ZhTw);
        }
        assert_eq!(Language::System.resolve("zh-Hans\nja-JP"), Locale::En);
        assert_eq!(Language::English.resolve("zh-TW"), Locale::En);
        assert_eq!(Language::TraditionalChinese.resolve("en-US"), Locale::ZhTw);
    }

    #[test]
    fn status_and_error_messages_have_both_translations() {
        for message in Message::ALL {
            let english = message.text(Locale::En);
            let chinese = message.text(Locale::ZhTw);
            assert!(!english.is_empty() && !chinese.is_empty());
            assert_ne!(english, chinese, "{message:?}");
        }
        let mut current = Messages::from(Message::CancelledData);
        current.push(Message::StorageWrite);
        assert!(current
            .render(Locale::En)
            .contains(Message::StorageWrite.text(Locale::En)));
        assert!(current
            .render(Locale::ZhTw)
            .contains(Message::StorageWrite.text(Locale::ZhTw)));
    }
}
