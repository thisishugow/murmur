# Murmur 監看有界驗證

## 已裝版能確定的事

使用者回報的 0.1.4 狀態「Could not watch the field for changes. The result is on the clipboard.」屬於派送前的 `FillWatch`（6）。成功轉錄後，程式保留結果，再因原目標的監看條件不足而中止自動貼上。派送後才中斷的讀回走未確認狀態，因此這條訊息可確認當次未派送貼上。[0.1.5 發行資料與已裝版對照](release-0.1.5.md#已裝版回報與證據)

協調者取得的同程序紀錄顯示，該版曾出現 Accessibility 拒絕，後續同程序查詢已允許。現有紀錄缺少當次的 `AXObserverCreate`、AX 註冊、ListenEvent 與 tap 狀態，無法從碼 6 唯一判定是哪個層級失敗。Accessibility 的允許結果只能回答該項權限。[Apple 對輸入監看與合成輸入權限的說明](https://developer.apple.com/videos/play/wwdc2019/701/)

## 正式版與隔離副本對照

| 項目 | 比對結果 |
| --- | --- |
| 建立執行緒 | 正式版的全域快捷鍵與暫存 Release 副本各自以 `run_on_main_thread` 呼叫同一 `shortcut`。擷取目標與建立監看都從主執行緒進入，原生擷取也會檢查主執行緒。副本由測試排程觸發按下與釋放，沒有依賴正式的全域快捷鍵事件來源。 |
| Run loop | 兩版的被動 tap 與 AX observer 來源都加到 `CFRunLoopGetMain()` 的 common modes。前景通知若從背景送達，會排回主佇列。背景佇列處理派送後的 AX 讀回，回到主佇列後核對 generation 與前景再提交結果。 |
| 權限與啟動前置 | 正式版使用已裝程式自己的身分與當下權限。暫存 Release 副本是獨立程序及 bundle ID，替換錄音與 API，另有 Electron 前景及測試視窗檢查。先前 0.1.5 副本的 exit 90 停在這道測試前置，尚未觸及正式的 `observe_target`。被動監聽預檢、tap 建立、run-loop source 建立、啟用與派送權限均是各自的判斷。 |
| 生命週期 | 兩版從成功擷取監看到派送及限時讀回。取消、失效或完成會增加 generation，移除 run-loop source、工作區觀察器與計時器，舊回呼不影響下一個工作階段。原生確定性測試以替身提供事件與 AX 元素，不測使用者程序的 run-loop 時序或權限。 |

源碼沒有顯示兩版有足以解釋本次碼 6 的監看執行緒或生命週期差異。兩種程序的實際權限、前景以及對端通知回傳結果仍須獨立看待。[正式入口與狀態收尾](../src-tauri/src/lib.rs) · [原生監看及釋放](../src-tauri/native/macos.m) · [暫存 Release 副本](../src-tauri/native/tests/prepare-release-fixture.py) · [Apple event tap 的 run-loop 說明](https://developer.apple.com/documentation/coregraphics/cgevent/tapcreate%28tap%3Aplace%3Aoptions%3Aeventsofinterest%3Acallback%3Auserinfo%3A%29?changes=l_7&language=objc)

## 確定性重放與 HUD 實際顯示

非啟用的原生 fixture 固定修飾鍵讀值、使用合成文字及 AX 對端，將寫入限制在獨立命名剪貼簿，並以函式替身攔截鍵盤傳輸。它只重放已知階段，沒有指定或切換 macOS 輸入來源。原生橋接回呼碼餵給實際的 Rust `insert_finished`，以 `Status::localized` 產出序列化 payload。測試以固定剪貼簿持有狀態模擬 `finish_text` 的訊息組合。Headless Chromium 用 mock IPC 把同一 payload 發成 `murmur-state`，實際掛載 `App.svelte` 與 `Hud.svelte`。這一段驗證 Svelte 渲染與事件消費，不測 Tauri 的原生視窗、正式 IPC 傳輸或 macOS 渲染引擎。[原生重放](../src-tauri/native/tests/fill-confirmation-fixture.m) · [Rust 本地化與回呼測試](../src-tauri/src/native.rs) · [HUD mock IPC](../src/tests/monitor-hud.playwright.mjs)

| 時點 | 原生回呼碼及實例 |
| --- | --- |
| 送前 AX | `28` 建立觀察器失敗，`23` 不支援焦點通知，`24` 焦點訂閱回覆 `AlreadyRegistered` 或 `CannotComplete`，`25` 選區訂閱失敗，`29` 文字訂閱失敗。只有可選的選區及文字通知不支援，且其他守衛都正常時，才獲得一次合成寫入及 `0`。 |
| 送前前景及輸入 | `6` 前景監看未建立，`26` 監聽預檢拒絕，`30` 無法建立 tap，`31` 無法建立 tap 的 run-loop source，`27` tap 未啟用。這些失敗皆零派送。 |
| 派送後 | `32` 監看中斷，`33` 焦點不能驗證，仍提醒使用者先查看欄位。 |

原生重放與 Rust 目標測試均 exit 0。HUD 共 12 種狀態、兩種語系，24/24 通過，核對完整原因與剪貼簿提示、標題與 350 × 90 邊界，且完成時沒有顯示合成轉錄預覽。這輪只跑新增的 Rust 目標測試，另外 35 項沒有重跑。

**碼 7 是另一個已定位的分支。** 固定同一 AX 元素、同一合成文字與同一通知順序，套用修正前無條件拒絕焦點通知的守衛，會以內部原因 7 中止。本次用現行橋接收尾，所以守衛重放的輸出是現行 `33`，舊版實際映射為未確認。套用現行守衛重放相同事件，原元素真值讀回後回 `0`。兩個對照都僅有一次合成派送。這是守衛重放，沒有重新執行舊版二進位。先前隔離 Electron 的舊版重現使用注音，修正版成功樣本使用 ABC。早先一次實際 Cmd+V 只有碼 7，無法據此判定是同一個子分支。[0.1.4 的隔離與真貼上紀錄](release-0.1.4.md)

## 最短的實機判別方式

確認測試的是 0.1.5 後，在同一 App 的獨立空白測試輸入欄，用固定合成短句操作一次。只記 HUD 的固定狀態句與版本。該句可分辨派送前後與失敗階段。例如「無法註冊焦點變動通知」仍可能涵蓋 `AlreadyRegistered`、`CannotComplete` 等底層 AX 錯誤。若狀態未再出現，仍無法回溯舊版那一回的子原因。

本輪沒有啟動會切換前景的 fixture，沒有操作已裝 App、使用者焦點、輸入法、系統權限或 general pasteboard，也沒有重建發行套件。變更限於測試與文件。
