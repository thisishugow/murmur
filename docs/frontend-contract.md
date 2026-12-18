# 前後端契約

invoke 參數 camelCase，資料欄位 snake_case。get_snapshot、save_settings 回傳 Snapshot；murmur-state event 傳送完整 Snapshot。不在 localStorage 保存 key 或 transcript。

Settings: { mode: 'raw'|'smart'|'command', shortcut: string, activation: 'hold'|'toggle', microphone: string (空字串為系統預設), model: 'whisper-1'|'gpt-transcribe', dictionary: string[], history_enabled: boolean, autostart: boolean }
Status: { phase: 'idle'|'recording'|'transcribing'|'rewriting'|'ready'|'error', message: string, text: string, app: string, can_retry: boolean, seconds: number }
Snapshot: { settings: Settings, status: Status, has_key: boolean, permissions: { microphone: number (AVAuthorizationStatus 0未詢問 1限制 2拒絕 3允許), accessibility: boolean }, history: Array<{id:number,text:string,mode:string,app:string,seconds:number}>, usage: {requests:number,seconds:number,characters:number} }

commands:
- get_snapshot(): Snapshot
- save_settings({settings: Settings}): Snapshot
- save_api_key({key: string}): void
- delete_api_key(): void
- list_microphones(): string[]
- open_permission({kind: 'microphone'|'accessibility'}): void
- cancel(): void
- retry(): void
- copy_result({text:string}): void（明確使用者點擊才改剪貼簿）
- clear_history(): void
- hide_window(): void

UI 不提供開始錄音按鈕，需保留前景輸入位置。快捷鍵預設 Ctrl+Alt+Space，Esc 取消。按住/切換由 settings.activation 控制，最長120秒自動停止。重試只處理記憶體錄音，不自動貼回。
?hud 頁面是透明不取焦點浮動狀態，顯示錄音、處理、預覽文字和錯誤；不要求鍵盤互動。

三模式：raw 忠實原文；smart 去贅詞修標點、保留中英詞彙；command 先在目標 App 選取文字再以語音說編輯指令，會上傳該選取文字與語音（UI 說明）。smart/command 使用額外文字模型。情境只傳 App 名稱，不讀文件內容（command 除外）。
歷史預設不寫磁碟；啟用後保存最近100筆文字，可清空。錄音永不落地。失敗錄音僅留記憶體供重試，取消/新錄音/結束清除。
模型：Whisper 完成後顯示全文，gpt-transcribe 支援完成錄音後的文字串流預覽（不是邊說邊傳）。Whisper 官方預計2027-02-26停用。API endpoint 固定 OpenAI，key 僅存 Keychain。

## 快捷鍵直接錄製

全域快捷鍵設定改為錄製控制項，不使用手打字串。

- `begin_shortcut_capture(): void`：暫停舊熱鍵並啟動原生錄製；忙碌中拒絕。
- `cancel_shortcut_capture(): void`：取消錄製並恢復原熱鍵。
- `murmur-shortcut-capture` event：`{ phase: 'listening'|'candidate'|'cancelled'|'error', shortcut: string, message: string }`。
- `listening` 可帶當前修飾鍵字串顯示預覽；`candidate` 必須是可解析的完整快捷鍵，相關按鍵放開後才送出。
- 原生錄製攔截 App 內快捷動作；Esc、失焦、關窗均取消。前端取消時保留原 draft。
- 候選只更新 draft；`save_settings` 才註冊新鍵。註冊失敗保留舊鍵並顯示簡短錯誤。

## 介面國際化

- `Settings.language: 'system' | 'en' | 'zh-TW'`，預設 `system`。
- `Snapshot.locale: 'en' | 'zh-TW'`，由後端解析實際介面語言。
- 系統模式依 macOS 偏好語言順序選擇支援語系：`zh-TW`、`zh-Hant` 及繁體中文地區映射 `zh-TW`；`en` 與其地區映射 `en`；沒有匹配則 `en`。
- 儲存語言後，所有視窗與原生選單立即更新；若目前保留狀態訊息，也須以新語言呈現。
- 介面翻譯不得改寫使用者字典、App 名稱、轉錄文字或選取內容，也不得改變辨識與潤稿的語言行為。
- 後端原生訊息、命令錯誤、權限用途字串由後端翻譯；前端固定介面、無障礙名稱與數字日期格式由集中式翻譯管理。
