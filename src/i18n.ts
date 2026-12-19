import type { Locale } from './types';

const zhTW = {
  shell: {
    listening: '聽寫', settings: '設定', activity: '歷史與用量', navigation: '主選單',
    hide: '隱藏視窗', preview: '開發預覽', previewHelp: '請在 Murmur 桌面程式中使用聽寫與儲存設定。',
    reconnect: '重新連線', closeNotice: '關閉通知', brand: 'Murmur，由 Colosscious 開發',
    appVersion: '應用程式版本', versionUnavailable: '無法取得應用程式版本', versionPreview: '預覽',
  },
  common: { cancel: '取消', close: '關閉', copied: '已複製', goToSettings: '前往設定', language: '介面語言', system: '跟隨系統' },
  phase: { idle: '等待聽寫', recording: '錄音中', transcribing: '轉錄中', rewriting: '整理中', ready: '轉錄完成', error: '聽寫遇到問題' },
  mode: {
    raw: { label: '原文', description: '忠實轉寫你說的話' },
    smart: { label: '智慧整理', description: '修標點、去贅詞，保留中英詞彙' },
    command: { label: '編輯指令', description: '用語音修改 App 裡選取的文字' },
  },
  listening: {
    intro: '在要輸入的 App 裡按下快捷鍵，說完就能接著工作。', setup: '使用前設定',
    setupPermissions: '完成 macOS 權限設定', setupKey: '先加入 OpenAI API Key',
    permissionsHelp: '開啟麥克風與輔助使用權限，即可從其他 App 聽寫。', keyHelp: '金鑰會存入 macOS 鑰匙圈。',
    status: '目前的聽寫狀態', loading: '正在載入聽寫狀態', preview: '聽寫狀態預覽', target: '目標 App',
    finishSetup: '完成設定後即可開始。', cursor: '將游標放在要輸入的位置。', shortcut: '聽寫快捷鍵',
    hold: '按住開始錄音，放開開始辨識。', toggle: '按一下開始錄音，再按一下結束錄音並辨識。',
    noSend: '完成文字會寫入剪貼簿並嘗試回填，Murmur 不會自動送出訊息。', escapeHint: '取消，單次最長 120 秒。',
    recording: '正在錄音，單次最長 120 秒。', transcribing: '正在將錄音轉成文字。', rewriting: '正在處理文字。',
    failed: '目前無法完成聽寫。', result: '聽寫結果', original: '保留的原文', textPreview: '文字預覽',
    copyOriginal: '複製原文', copyResult: '複製結果', retry: '重試處理', cancel: '取消聽寫', discard: '捨棄錄音',
    retryHelp: '重試會重新處理上次未完成的階段，不會自動回填原位置。', waiting: '等待桌面程式回傳狀態。',
    previewHelp: '從桌面程式開始聽寫後，會在這裡顯示進度與結果。', mode: '輸入模式',
    commandPrivacy: '先在目標 App 選取文字，再用快捷鍵說出編輯指令。Murmur 會將選取的文字與錄音傳給 OpenAI，並使用文字模型處理。',
    smartPrivacy: '智慧整理會使用文字模型與目前的 App 名稱。編輯指令也會將選取的文字傳給 OpenAI。',
  },
  settings: {
    intro: '加入金鑰並授權後，就能用快捷鍵開始聽寫。', languageHelp: '變更 Murmur 的介面語言。',
    keyHelp: '金鑰儲存在 macOS 鑰匙圈。聽寫會將錄音傳給 OpenAI 處理。', keyStored: '已儲存', keyMissing: '尚未設定',
    keyNew: '貼上新的 API Key', keyPaste: '貼上 OpenAI API Key', keyUpdate: '更新金鑰', keySave: '儲存金鑰',
    keyRemove: '移除金鑰', keyRemoveConfirm: '確認移除金鑰', keyRemoveHelp: '移除後須重新加入金鑰才能聽寫。',
    permissions: 'macOS 權限', permissionHelp: '在系統設定允許 Murmur 後，回到這裡確認權限。', recheck: '重新檢查',
    microphone: '麥克風', microphoneHelp: '錄製快捷鍵觸發的語音。', requestMicrophone: '要求麥克風權限', openMicrophone: '開啟麥克風設定',
    accessibility: '輔助使用', accessibilityHelp: '將聽寫文字輸入到前景 App。', openAccessibility: '開啟輔助使用設定',
    notAsked: '尚未詢問', restricted: '系統限制', denied: '未允許', granted: '已允許', input: '語音輸入',
    shortcut: '全域快捷鍵', shortcutHelp: '選擇更換，按下至少一個修飾鍵和一個主鍵，再放開所有按鍵。', captureHelp: '按下至少一個修飾鍵和一個主鍵，全部放開後完成。按 Esc 取消。',
    captureLabel: '更換全域快捷鍵', cancelCaptureLabel: '取消更換全域快捷鍵', waitingKeys: '等待按鍵…', cancelling: '正在取消', capture: '更換',
    activation: '啟動方式', hold: '按住錄音', toggle: '按鍵切換', device: '輸入裝置', deviceHelp: '選擇聽寫使用的麥克風。',
    defaultDevice: '系統預設', missingDevice: '未在清單中', scan: '重新掃描', advanced: '模型、字典與其他設定', model: '轉錄模型',
    streaming: '錄音結束後，逐步顯示轉錄預覽。', whisper: '錄音結束並完成轉錄後，顯示全文。',
    dictionary: '自訂字典', dictionaryHelp: '加入人名、產品名或專業詞彙，每行一個。', dictionaryPlaceholder: '例如 Murmur',
    history: '保留聽寫歷史', historyHelp: '在本機儲存最近 100 筆聽寫文字。關閉時會清除紀錄。',
    hudPosition: '錄音提示位置', hudPositionHelp: '錄音、轉錄與完成提示顯示的位置；選擇後立即套用並預覽，可避開輸入框。', hudPositions: { top_left: '左上', top_right: '右上', bottom_left: '左下', bottom_right: '右下', bottom_center: '下方中間' },
    muteWhileRecording: '錄音時將電腦靜音', muteWhileRecordingHelp: '錄音期間暫時將電腦播放的聲音靜音，錄音結束立刻恢復；不支援靜音的輸出裝置不受影響。', autostart: '登入時啟動', autostartHelp: '登入 macOS 後自動開啟 Murmur。', discard: '捨棄變更', save: '儲存設定',
  },
  activity: {
    intro: '查看聽寫用量與選擇保留的文字。', usage: '用量', billing: '此處統計 Murmur 的使用量，帳單請以 OpenAI 為準。',
    requests: 'API 嘗試次數', recordingTime: '錄音時間', characters: '文字字元', usagePreview: '用量會在桌面程式中顯示。',
    history: '聽寫歷史', historyHelp: '開啟後會在本機保留最近 100 筆聽寫文字。錄音不會儲存到磁碟。',
    clear: '清空歷史', confirmLabel: '確認清空聽寫歷史', confirmHelp: '要刪除所有已儲存的聽寫文字嗎？', confirm: '確認清空',
    copy: '複製文字', historyPreview: '歷史會在桌面程式中顯示。', empty: '尚無聽寫紀錄。', disabled: '聽寫歷史目前關閉。',
  },
  hud: { unavailable: '無法讀取聽寫狀態', previewHelp: '請從 Murmur 桌面程式查看即時狀態。' },
  notice: {
    snapshot: '無法讀取 Murmur 狀態，請重新連線。', listen: '無法接收即時聽寫狀態，請重新連線。', hiddenKey: '［已隱藏金鑰］',
    listDevices: '無法取得麥克風清單。', scanAgain: '請重新掃描。', captureBegin: '無法開始快捷鍵錄製。',
    captureEnd: '無法取消快捷鍵錄製。', captureInvalid: '無法辨識快捷鍵，請再試一次。',
    saveFailed: '無法儲存設定。', saved: '已儲存設定。', languageFailed: '無法切換介面語言。', modeFailed: '無法切換輸入模式。', hudPositionFailed: '無法變更錄音提示位置。',
    pasteKey: '請貼上 OpenAI API Key。', keySaveFailed: '無法將金鑰存入鑰匙圈。請確認金鑰格式及鑰匙圈的存取權限。',
    keySaved: '已將金鑰存入 macOS 鑰匙圈。', keyDeleteFailed: '無法移除金鑰。請檢查鑰匙圈的存取權限。', keyDeleted: '已移除金鑰。',
    permissionFailed: '無法開啟 macOS 權限設定。', copyFailed: '無法複製文字到剪貼簿。', copied: '文字已複製到剪貼簿。',
    historyFailed: '無法清空聽寫歷史。', historyCleared: '已清空聽寫歷史。', retryFailed: '無法重試聽寫。',
    cancelFailed: '無法取消聽寫。', hideFailed: '無法隱藏視窗。',
  },
};

export type Copy = typeof zhTW;

const en: Copy = {
  shell: {
    listening: 'Dictation', settings: 'Settings', activity: 'History & Usage', navigation: 'Main navigation',
    hide: 'Hide window', preview: 'Development preview', previewHelp: 'Open the Murmur desktop app to dictate or save settings.',
    reconnect: 'Reconnect', closeNotice: 'Dismiss notification', brand: 'Murmur by Colosscious',
    appVersion: 'App version', versionUnavailable: 'App version unavailable', versionPreview: 'Preview',
  },
  common: { cancel: 'Cancel', close: 'Close', copied: 'Copied', goToSettings: 'Open Settings', language: 'App language', system: 'System' },
  phase: { idle: 'Ready to dictate', recording: 'Recording', transcribing: 'Transcribing', rewriting: 'Editing text', ready: 'Transcription ready', error: 'Dictation error' },
  mode: {
    raw: { label: 'Verbatim', description: 'Transcribe what you say as spoken' },
    smart: { label: 'Smart edit', description: 'Fix punctuation and remove filler' },
    command: { label: 'Voice command', description: 'Edit selected text with your voice' },
  },
  listening: {
    intro: 'Use your shortcut in the app where you want to type.', setup: 'Getting started',
    setupPermissions: 'Allow macOS permissions', setupKey: 'Add an OpenAI API key',
    permissionsHelp: 'Allow Microphone and Accessibility access to dictate in other apps.', keyHelp: 'Murmur stores your key in macOS Keychain.',
    status: 'Current dictation status', loading: 'Loading dictation status', preview: 'Dictation status preview', target: 'Target app',
    finishSetup: 'Finish setup to start dictating.', cursor: 'Place the cursor where you want the text.', shortcut: 'Dictation shortcut',
    hold: 'Hold to record. Release to transcribe.', toggle: 'Press to record. Press again to stop and transcribe.',
    noSend: 'Finished text goes to the clipboard for insertion. Murmur never sends your message.', escapeHint: 'to cancel. Recordings are limited to 120 seconds.',
    recording: 'Recording for up to 120 seconds.', transcribing: 'Turning your recording into text.', rewriting: 'Editing your text.',
    failed: 'Murmur could not finish dictation.', result: 'Dictation result', original: 'Original text', textPreview: 'Text preview',
    copyOriginal: 'Copy original', copyResult: 'Copy result', retry: 'Retry processing', cancel: 'Cancel dictation', discard: 'Discard recording',
    retryHelp: 'Retry processes the unfinished step again without inserting into the previous field.', waiting: 'Waiting for the desktop app to respond.',
    previewHelp: 'Start dictation in the desktop app to see progress and results here.', mode: 'Input mode',
    commandPrivacy: 'Select text in the target app, use the shortcut, and say how you want to edit it. Murmur sends the selection and recording to OpenAI and uses a text model to edit it.',
    smartPrivacy: 'Smart edit uses a text model and the active app name. Voice command also sends the selected text to OpenAI.',
  },
  settings: {
    intro: 'Add your key and grant permissions to start dictating with your shortcut.', languageHelp: 'Choose the language for the Murmur interface.',
    keyHelp: 'Murmur stores your key in macOS Keychain and sends recordings to OpenAI for transcription.', keyStored: 'Saved', keyMissing: 'Not set',
    keyNew: 'Paste a new API key', keyPaste: 'Paste your OpenAI API key', keyUpdate: 'Update key', keySave: 'Save key',
    keyRemove: 'Remove key', keyRemoveConfirm: 'Confirm key removal', keyRemoveHelp: 'Add a key again to resume dictation.',
    permissions: 'macOS permissions', permissionHelp: 'Allow Murmur in System Settings, then return here to check access.', recheck: 'Check again',
    microphone: 'Microphone', microphoneHelp: 'Record audio when you use the shortcut.', requestMicrophone: 'Request microphone access', openMicrophone: 'Open microphone settings',
    accessibility: 'Accessibility', accessibilityHelp: 'Insert dictated text into the active app.', openAccessibility: 'Open Accessibility settings',
    notAsked: 'Not requested', restricted: 'Restricted', denied: 'Denied', granted: 'Allowed', input: 'Voice input',
    shortcut: 'Global shortcut', shortcutHelp: 'Select Change, press at least one modifier and another key, then release all keys.', captureHelp: 'Press at least one modifier and another key, then release all keys. Press Esc to cancel.',
    captureLabel: 'Change global shortcut', cancelCaptureLabel: 'Cancel changing the global shortcut', waitingKeys: 'Waiting for keys…', cancelling: 'Cancelling', capture: 'Change',
    activation: 'Activation', hold: 'Hold to record', toggle: 'Press to toggle', device: 'Input device', deviceHelp: 'Choose a microphone for dictation.',
    defaultDevice: 'System default', missingDevice: 'Unavailable', scan: 'Scan again', advanced: 'Models, dictionary, and other settings', model: 'Transcription model',
    streaming: 'Preview text as it is transcribed after recording ends.', whisper: 'Show the full text when transcription finishes.',
    dictionary: 'Custom dictionary', dictionaryHelp: 'Add names, brands, or technical terms, one per line.', dictionaryPlaceholder: 'Example: Murmur',
    history: 'Keep dictation history', historyHelp: 'Keep the last 100 entries on this Mac. Turning this off clears them.',
    hudPosition: 'Recording indicator position', hudPositionHelp: 'Where the recording, transcribing and result indicator appears. Applies immediately with a preview, so you can keep it clear of input boxes.', hudPositions: { top_left: 'Top left', top_right: 'Top right', bottom_left: 'Bottom left', bottom_right: 'Bottom right', bottom_center: 'Bottom center' },
    muteWhileRecording: 'Mute computer audio while recording', muteWhileRecordingHelp: 'Temporarily mutes sound playing on this computer while recording and restores it as soon as recording ends. Outputs without mute support are unaffected.', autostart: 'Launch at login', autostartHelp: 'Open Murmur automatically when you sign in to macOS.', discard: 'Discard changes', save: 'Save settings',
  },
  activity: {
    intro: 'View dictation usage and the text you chose to keep.', usage: 'Usage', billing: 'These totals reflect use in Murmur. See OpenAI for billing.',
    requests: 'API attempts', recordingTime: 'Recording time', characters: 'Characters', usagePreview: 'Open the desktop app to see your usage.',
    history: 'Dictation history', historyHelp: 'When enabled, Murmur keeps the last 100 transcripts on this Mac. Recordings stay in memory.',
    clear: 'Clear history', confirmLabel: 'Confirm clearing dictation history', confirmHelp: 'Delete all saved transcripts?', confirm: 'Confirm deletion',
    copy: 'Copy text', historyPreview: 'Open the desktop app to see your history.', empty: 'No dictation history yet.', disabled: 'Dictation history is off.',
  },
  hud: { unavailable: 'Dictation status unavailable', previewHelp: 'Open the desktop app to see live status.' },
  notice: {
    snapshot: 'Could not read Murmur status. Reconnect to try again.', listen: 'Could not receive dictation updates. Reconnect to try again.', hiddenKey: '[key hidden]',
    listDevices: 'Could not list microphones.', scanAgain: 'Scan again to retry.', captureBegin: 'Could not start shortcut recording.',
    captureEnd: 'Could not cancel shortcut recording.', captureInvalid: 'That shortcut could not be recorded. Try again.',
    saveFailed: 'Could not save settings.', saved: 'Settings saved.', languageFailed: 'Could not change the app language.', modeFailed: 'Could not switch input modes.', hudPositionFailed: 'Could not change the recording indicator position.',
    pasteKey: 'Paste your OpenAI API key.', keySaveFailed: 'Could not save the key. Check its format and your Keychain permissions.',
    keySaved: 'Key saved in macOS Keychain.', keyDeleteFailed: 'Could not remove the key. Check your Keychain permissions.', keyDeleted: 'Key removed.',
    permissionFailed: 'Could not open macOS permissions.', copyFailed: 'Could not copy text to the clipboard.', copied: 'Text copied to the clipboard.',
    historyFailed: 'Could not clear dictation history.', historyCleared: 'Dictation history cleared.', retryFailed: 'Could not retry dictation.',
    cancelFailed: 'Could not cancel dictation.', hideFailed: 'Could not hide the window.',
  },
};

export const translations: Record<Locale, Copy> = { 'zh-TW': zhTW, en };

export function previewLocale(languages: readonly string[]): Locale {
  for (const language of languages) {
    if (/^zh-(?:hant|tw|hk|mo)(?:-|$)/i.test(language)) return 'zh-TW';
    if (/^en(?:-|$)/i.test(language)) return 'en';
  }
  return 'en';
}
