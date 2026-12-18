# Murmur 輔助使用權限診斷

在回報的 0.1.2 畫面中，系統設定的 Murmur 開關為開啟，Murmur 設定卻顯示 `Accessibility Denied`，HUD 顯示 `Accessibility access is unavailable.`。設定標籤反映取得該份快照時，macOS 是否信任正在執行的 Murmur 程序。HUD 顯示當次作業的回填原因，重新檢查權限後，先前的 HUD 訊息仍代表當時的結果。[Apple 的 AXIsProcessTrusted 文件](https://developer.apple.com/documentation/applicationservices/1460720-axisprocesstrusted?language=objc)

## 原始碼查證

| 入口 | 實際行為 |
| --- | --- |
| 啟動、手動「重新檢查」、主視窗回焦或重新可見 | 前端呼叫 `get_snapshot`。`Runtime::snapshot` 每次呼叫同一程序中的 `murmur_ax_permission`，直接將 `AXIsProcessTrusted()` 轉成布林值。`murmur-state` 推送也重新建立快照。設定頁直接由 `permissions.accessibility` 決定 Allowed 或 Denied。前端的請求與事件序號會丟棄可能較舊的查詢回覆。 [App.svelte](../src/App.svelte#L76) · [Preferences.svelte](../src/components/Preferences.svelte#L124) · [lib.rs](../src-tauri/src/lib.rs#L116) · [native.rs](../src-tauri/src/native.rs#L121) |
| 擷取前景欄位 | 全域熱鍵把工作派到主執行緒，原生入口再次檢查主執行緒並呼叫 `AXIsProcessTrusted()`。若當時沒有權限，聽寫與整理仍可產生可複製文字，語音指令則無法讀取原選區。擷取失敗時沒有保留可寫入的目標，後續手動重新檢查權限也不會替先前的作業補抓目標。 [lib.rs](../src-tauri/src/lib.rs#L1104) · [macos.m](../src-tauri/native/macos.m#L310) · [native.rs](../src-tauri/src/native.rs#L52) |
| 嘗試回填與讀回 | Rust 把完成處理派到主執行緒，原生寫入入口確認執行緒。寫入前再次驗證信任、目標與欄位狀態。背景讀回與回到主執行緒處理結果時，都會在同一程序重新查詢信任狀態。HUD 顯示 Rust 回報的當次結果，失敗時仍可複製。 [lib.rs](../src-tauri/src/lib.rs#L530) · [macos.m](../src-tauri/native/macos.m#L407) · [Hud.svelte](../src/components/Hud.svelte#L28) |
| 「開啟輔助使用設定」 | IPC 只開啟 macOS 輔助使用設定頁面，授權由使用者在設定中操作。 [lib.rs](../src-tauri/src/lib.rs#L715) · [macos.m](../src-tauri/native/macos.m#L541) |

這條設定頁查詢路徑未發現應用程式層的權限快取、布林反向映射或執行緒短路。原生回填另有一項已重現的錯誤分類。欄位可寫性查詢或 setter 如果回傳 `kAXErrorAPIDisabled`，原本會分別顯示「欄位唯讀」或「未確認寫入」。工作區現已改為回報輔助使用權限不可用，保留真正唯讀與一般寫入失敗的診斷。這項修正適用於回填邊界，安裝中的 0.1.2 已在設定頁收到不受信任的布林值，足以走現有的手動複製路徑。隔離 fixture 以合成欄位測試權限與錯誤分類，未改動這台 Mac 的授權。[Apple 的 kAXErrorAPIDisabled 文件](https://developer.apple.com/documentation/applicationservices/axerror/kaxerrorapidisabled) · [原生回歸 fixture](../src-tauri/native/tests/fill-confirmation-fixture.m)

## 簽章能解釋的範圍

macOS 用簽章內的指定要求（designated requirement，DR）辨識程式身分。Apple 說明 ad-hoc DR 綁定特定版本，macOS 因此無法可靠地跨版本追蹤 ad-hoc 程式的身分。協調者以唯讀的 Security.framework 檢查確認執行中的 0.1.2 通過自己的 DR，對已比對的 0.1.0 與 0.1.1 DR 均回傳 `-67050`。三份 App 都使用 `com.colosscious.murmur`。[Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/)

協調者提供的 TCC 系統日誌直接記錄了 `com.colosscious.murmur` 的 `kTCCServiceAccessibility` 判定。系統在本機時間 2026-12-18 的 15:36:49、15:37:06 和 15:37:14 比對既有簽章條件失敗。日誌列出的舊 cdhash 是 `65fa6d9a2d9187ec5764973d8af56037bcd5248b`，執行中 0.1.2 的 cdhash 是 `e5dea2871c4a3935d82a71c405c82763fd5cdb1d`。這確認舊版簽章條件拒絕了這次新版的輔助使用請求。15:37:08 的設定修改事件之後，比對仍失敗。日誌無法辨識當時是誰執行了哪個介面操作，也未證實有人移除並重新加入現在的 App。

另一筆提及 `check-by-audit-token` 私有 entitlement 的訊息未指出上述簽章比對失敗的原因。Apple 的公開 `AXIsProcessTrusted()` 以呼叫程序為查詢對象，文件未要求該 entitlement。維持公開 API 與使用者授權流程即可，毋須加入 Apple 私有 entitlement。[Apple 的 AXIsProcessTrusted 文件](https://developer.apple.com/documentation/applicationservices/1460720-axisprocesstrusted?language=objc) · [Apple TN3125](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles)

## 由使用者重新授權

1. 到「系統設定 → 隱私權與安全性 → 輔助使用」。選取 Murmur，用 `−` 移除該列，再用 `+` 明確選取「應用程式」中的 `/Applications/Murmur.app`，並開啟新加入的項目。若列表裡已經沒有 Murmur，可直接加入。Apple 文件說明如何手動選取 App 加入列表。這裡先移除同名項目，是為了明確重選目前安裝的副本。[Apple 輔助使用授權說明](https://support.apple.com/zh-tw/guide/mac-help/mh43185/mac)
2. 回到 Murmur 設定按「重新檢查」。如果仍顯示 Denied，先保存尚需保留的結果，從選單列正常結束 Murmur，再從「應用程式」開啟同一份 App 並重新檢查。以 Murmur 裡的 Allowed 或 Denied 判定當前程序的授權。若仍是 Denied，記下這個結果即可繼續診斷。[Apple 的 AXIsProcessTrusted 文件](https://developer.apple.com/documentation/applicationservices/1460720-axisprocesstrusted?language=objc)

## 長期發佈身分

站外發佈可由同一 Apple Developer Team 使用 Developer ID Application 憑證簽署，保留 `com.colosscious.murmur`，並使用對應的 Apple 簽章信任鏈與 Team ID。發佈前比對兩版的有效 DR，確認正常更新滿足上一發佈版的 DR。從 ad-hoc 首次換成 Developer ID 屬於身分遷移，使用者可能需要再授權一次。Apple 公證是發佈與 Gatekeeper 驗證流程，輔助使用授權仍由使用者授予，應以兩個相鄰版本的實機更新確認是否保留。[Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/) · [Developer ID 憑證](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) · [macOS 公證文件](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
