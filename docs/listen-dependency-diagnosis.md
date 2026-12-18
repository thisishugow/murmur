# 一般聽寫的 ListenEvent 依賴與回填守衛

## 已裝 0.1.5 的兩條回報

「macOS did not allow keyboard and mouse monitoring. No paste was sent. The result is on the clipboard.」對應 `FillListenPermission`（26）。已裝版只會在 `CGPreflightListenEventAccess()` 回傳 `false` 時回這個碼。若是擷取時的第一個預檢，程式尚未呼叫 `CGEventTapCreate`。若是其後的監看健康檢查，tap 可能已建立。HUD 無法分辨是哪次預檢，但可區分 tap 建立失敗（30）、run-loop source 建立失敗（31）與 tap 未啟用（27）。當次流程沒有派送貼上，也無法從這句推斷 PostEvent 權限。協調者取得的同程序 Accessibility 查詢為允許，這與被動監聽的預檢是不同結果。[0.1.5 已發布的診斷對照](release-0.1.5.md#新版的非內容診斷) · [Apple 的監聽與派送權限說明](https://developer.apple.com/videos/play/wwdc2019/701/)

「Could not verify that the focused element is a supported text field.」對應 `FillRole`（5），是另一條守衛。讀取角色失敗、子角色空白或查詢異常、不支援的角色、`AXGroup` 無法證明自身是可編輯根，以及擷取後角色或子角色不一致，都可觸發此碼。安全文字欄位、受保護內容與安全輸入分別由安全守衛拒絕。派送後才發現角色不符時，畫面回報結果未確認。空白欄位本身不是拒絕條件。本輪的合成 AX 空白可編輯群組在聚焦時通過，失去焦點時回碼 2，無可編輯根證據時回碼 5，受保護時回碼 3。既有隔離 Electron 45.6.1 報告另記錄過聚焦空白欄位的合成成功。使用者截圖沒有當下的 AX 焦點、角色或可編輯根證據，因此無法判定 Orca 欄位為何觸發碼 5，沒有放寬角色守衛。[角色檢查與回填守衛](../src-tauri/native/macos.m) · [先前隔離 Electron 結果](release-0.1.4.md#修正版隔離回歸)

## 工作區修正

- 一般聽寫不查詢 ListenEvent，也不建立全域鍵鼠 tap。保留 Accessibility、PostEvent、前景程序監看、必要 AX 通知與瞬時修飾鍵檢查。未加入其他輸入監聽。指令模式維持原本的監聽路徑。
- 擷取與送前重驗前景 PID、原欄位的 AX 身分、原 App 的 `AXFocusedWindow` 與原欄位的 `AXWindow`。兩個視窗身分都須符合擷取時的同一 AX 視窗。視窗不可驗證或訂閱失敗時輸出各自的雙語原因。[Apple 的焦點視窗屬性](https://developer.apple.com/documentation/applicationservices/kaxfocusedwindowattribute) · [Apple 的欄位所屬視窗屬性](https://developer.apple.com/documentation/applicationservices/kaxwindowattribute?changes=_7)
- 一般聽寫要求焦點欄位、焦點視窗、選區、值的 AX 通知成功註冊。無法訂閱時保留剪貼簿結果並拒絕自動貼上。擷取後收到視窗、選區或值變更會使工作階段失效，即使值或選區後來恢復也不重新採用。既有定期檢查仍在，送前再核對原始選區、完整值、可編輯性、安全欄位及組字狀態。[Apple 的 AX 視窗變更通知](https://developer.apple.com/documentation/applicationservices/kaxfocusedwindowchangednotification?changes=_4)
- 派送後只讀回原欄位，核對原視窗、原焦點與實際值後才確認成功。未確認仍會提示先查看欄位，且不重送。AX 通知、瞬時核對及事件派送在不同程序執行，沒有原子保證。換成 AX 守衛後，無法觀測目標未產生 AX 通知、也未留下可驗證狀態變化的鍵鼠操作。

## 同條件隔離對照

用同一個禁止啟用的原生 fixture、同樣的合成空白可編輯群組、同名義前景 PID 與同一個假 AX 視窗，讓 ListenEvent 預檢固定回覆拒絕。對照以修正前保存的原生源碼和工作區原生源碼分別編譯，沒有啟動兩版正式 App。兩組都只使用獨立命名剪貼簿及模擬鍵盤派送。

| 版本 | 擷取與結果碼 | 合成派送次數 | ListenEvent 預檢次數 |
| --- | --- | --- | --- |
| 修正前原生源碼 | 26，送前拒絕 | 0 | 1 |
| 修正後工作區源碼 | 0，同一 AX 目標讀回確認 | 1 | 0 |

修正後另驗證 PostEvent 拒絕、切換前景 App、切換視窗、視窗通知、換到相同外觀但不同身分的欄位、失去焦點、敏感欄位、非編輯群組、視窗身分無法驗證、必要通知缺失、游標移動或內容改變，全部零派送。即使即時值已恢復，先收到的選區或內容通知也會使該次工作階段維持失效。不同欄位測試沒有讀取新欄位的值。指令模式原有監視重放仍通過。[非啟用原生 fixture](../src-tauri/native/tests/fill-confirmation-fixture.m)

兩組原生 fixture 都以 `-Wall -Wextra -Werror` 編譯。Rust 格式檢查、36 項測試及 Clippy 均 exit 0。本輪沒有實際 Cmd+V、讀寫 general pasteboard、錄音、呼叫 API 或操作使用者焦點。沒有變更已裝 0.1.5、系統權限或發行產物。真實 App 能否提供所有必要 AX 通知，仍須個別實機確認。
