# 正式回填流程與剪貼簿診斷

## 正式 0.1.3 的證據

使用者已在 Orca 和另一個實際聊天欄位確認輔助使用已允許，回填均顯示無法確認。0.1.3 的 HUD 會將事件送出後的焦點中斷、AX 讀回失敗、欄位沒有更新和文字不符等情形合併成一個訊息。兩個實際欄位的 DOM、輸入事件與 AX 真值都沒在本次取用，這些回報不足以判定事件是否到達、是否被編輯器攔截或只是 AX 讀回失敗。調整權限或再跑一次同樣的私人欄位測試無法補足此證據。

0.1.3 早期原生探針會直接抓取測試欄位，等約 100 ms 就呼叫回填。正式路徑從全域快捷鍵啟動與釋放，經 `ShortcutPress`、錄音狀態、非啟用式 HUD、非同步 `pipeline`、主執行緒的 epoch 檢查及最後的回填確認。延長焦點、選區、原值與外部輸入監視的時間，是正式路徑和探針的重要差異。相同 Electron 版本與合成欄位可以證明傳輸的基本能力，不能單憑這項證據認定 Orca 的客製編輯器具有相同行為。[正式 Rust 流程](../src-tauri/src/lib.rs) · [原生橋接](../src-tauri/native/macos.m)

Handy 的維護者在 issue #692 建議 macOS 改用 Cmd+V，因為直接輸入可能在終端機重複或打亂文字。其 `paste_via_clipboard` 會暫存可讀的舊純文字、寫入新文字、發送貼上鍵並按延遲還原。這是選擇相容傳輸的參考。Murmur 此次依產品需求直接保留新的完整結果，也因此消除了等待目標取用之前就還原舊資料的問題。[Handy issue #692](https://github.com/cjpais/Handy/issues/692) · [Handy 剪貼簿原始碼](https://github.com/cjpais/Handy/blob/main/src-tauri/src/clipboard.rs)

## 工作區行為

- 正常辨識或重試得到最後文字後，在主執行緒重新確認 epoch，再把最後結果寫成剪貼簿實值。剪貼簿原內容不用讀取、備份或還原。錄音取消或處理失敗而沒有結果時，剪貼簿維持原樣。重試可以更新結果剪貼簿，原欄位則不會被重試回填。
- 自動回填從一開始就採用單次 Cmd+V。在送出前重新驗證原 PID、欄位、選區、內容、安全輸入、已標示的輸入法組字、監看權限與剪貼簿擁有權。網頁欄位以正向的 `AXEditableAncestor` 檢查可編輯根，並拒絕已標為停用或唯讀的欄位。判斷不依賴網頁能否寫入 `AXSelectedText`。原生欄位仍保守使用可寫文字選區作為編輯能力的證據。多行座標、placeholder 兩種讀回候選、4096 UTF-16 單位及網頁整欄 9996 UTF-8 bytes 的限制仍適用。[Chromium 的編輯根屬性](https://chromium.googlesource.com/chromium/src/+/4b9d9012645997c159785c98a83a1dee29c48609/content/browser/accessibility/browser_accessibility_cocoa.mm)
- 發出一組指向原 PID 的 Cmd+V 按下及放開，不發送 Enter 或 Tab，沒有備援重送。剪貼簿保留最後結果直到有人再次複製。回填前若版本或所有權標記改變，禁止派送。系統無法把目標焦點、剪貼簿版本檢查、Quartz 派送與目標實際取用變成同一筆操作。若另一個程序剛好在派送後、目標取用前改了剪貼簿，已排隊的事件可能讀到新的資料。Murmur 停止確認且不會覆蓋較新的複製。維持 clipboard 不還原可避免我們的還原動作讓延遲讀取拿到舊資料。[Apple `NSPasteboard.changeCount`](https://developer.apple.com/documentation/appkit/nspasteboard/changecount)
- 結果狀態區分送前拒絕、送出後 AX 沒回報變更、AX 讀不回、讀回內容不符及成功。「已送出」表示 Quartz 呼叫完成，不能證明目標收到事件或讀了剪貼簿。只有同一受保護欄位的完整 AX 真值符合預期才回報成功。無法確認時保留文字，提醒先查看欄位再手動貼上。正式版不記錄這些階段到 OS 日誌。測試的純階段輸出只編譯進臨時副本。[原生結果映射](../src-tauri/src/native.rs)

## 0.1.4 原因碼 7 的定位與修正

上一輪的單次真 Cmd+V 有一筆可信 `paste`、一筆 `beforeinput`、一筆 `input`，且專用 Electron 欄位的 DOM 精確符合合成結果，原生仍回 `FillUnconfirmed`。該次只記下內部 `FillFocusChanged`（7），無法回溯是哪一個焦點守衛觸發。單次覆寫授權已消耗。[上輪實測與產物身分](release-0.1.4.md#上輪單次真貼上實測)

保留舊判斷、只加入測試階段訊號後，以 Electron 45.6.1 和同一注音輸入來源重現：named 剪貼簿的合成取用寫入預期 DOM，隨後 `ax-focus-notification 1` 顯示通知攜帶的 AX 元素與原欄位 `CFEqual`。舊版仍立即記錄 `readback-ended 7`。這次隔離重現的中止來自同一欄位的 AX 焦點通知，沒有觀察到 fixture 搶焦點。值與選區通知本來就只觸發讀回，重現也沒有落在前景 PID 或背景讀回的失焦分支。上輪真 Cmd+V 既沒有通知來源訊號，也沒有當下焦點身分紀錄，因此不能將隔離重現的分支當成上輪的已知原因。[Apple AX 觀察回呼](https://developer.apple.com/documentation/applicationservices/axobservercallback?changes=l_3&language=objc)

修正版維持送前焦點、欄位身分、值、選區與安全守衛。派送後收到原欄位的焦點通知時，作廢進行中的讀回，背景重新核對目前的 AX 焦點仍是原欄位，再讀取原欄位並重新核對焦點。提交讀回結果時仍須通過前景 PID、AX 授權、輸入監視及剪貼簿擁有權。其他元素的焦點通知、切換前景應用程式或目前焦點驗證失敗依舊中止確認。貼上事件只派送一次，沒有重貼或改查另一欄位。無法證明時仍提示先查看欄位。

## 測試界線

獨立命名剪貼簿測試驗證寫入最後結果、延遲取得相同實值、生命週期結束後保持結果，以及新複製使命名標記失效且原有新資料不被覆蓋。合成 AppKit 原生橋接測試使用同一回填狀態機，替換鍵盤傳輸與 AX 對端，驗證延遲消費、重複呼叫、取消、前景更換、較新複製，以及三種未確認原因。[命名剪貼簿 fixture](../src-tauri/native/tests/pasteboard-fixture.m) · [原生回填 fixture](../src-tauri/native/tests/fill-confirmation-fixture.m)

`prepare-release-fixture.py` 只在臨時副本替換錄音與 OpenAI 工作產生器，並直接驅動實際的 Pressed 和 Released 處理器。正式的 HUD、pipeline、epoch、焦點監視與結果收尾維持同一實作。Electron 端只使用合成空白富文字欄位、提示、建議、另一欄位和合成密碼欄位。其 named 情境只驗證 Cmd+V 形狀、指定的 fixture PID 與延遲取用命名剪貼簿，然後用 Electron 的文字輸入 API 模擬目標消費。Unicode 情境才實際向該合成 PID 發送舊版 Unicode 鍵盤事件作對照。兩個情境都不發真實 Cmd+V 到 general pasteboard，不觸發使用者的現有錄音快捷鍵，也不切換系統輸入法。[臨時 Release 編譯腳本](../src-tauri/native/tests/prepare-release-fixture.py) · [Release 驅動](../src-tauri/native/tests/release-pipeline-fixture.cjs)

### 隔離 Release 實測

使用獨立 Electron 45.6.1。合成頁面起初只有 DOM 焦點，macOS 系統與應用程式層都讀不到 AX 焦點，正式路徑正確在派送前拒絕。啟用**合成 Electron** 的原生輔助使用樹後重跑，無需變更 macOS 授權。[Electron 應用程式內的 AX 支援 API](https://www.electronjs.org/docs/latest/api/app#appsetaccessibilitysupportenabledenabled-macos-windows)

| 情境 | 觀察結果 |
| --- | --- |
| named 模擬取用 | 按下、放開、剪貼簿寫入、單一 Cmd+V 事件組的形狀都符合預期。測試對端延遲 680 ms 取用，合成欄位的 DOM 與 AX 真值一致，各一筆 `beforeinput`、`input`，零 Return、Tab 和表單送出。結果留在 named pasteboard。 |
| 對端取用後不修改欄位 | 有派送形狀與合成取用證據，DOM 零編輯。正式確認逾時回報「欄位未回報變更」，保留結果，沒有再送一次。 |
| 換焦、取消、密碼欄位 | 換焦發生在非同步結果回來前，有剪貼簿結果但零派送。取消與密碼欄位都沒有新的剪貼簿結果，也沒有派送。 |
| 真實 Unicode 事件作比較 | 第一輪在派送前被輸入守衛拒絕。保留事件標記後的對照實際送往合成 Electron，真值正確、各一筆 `beforeinput`、`input`，零 Return、Tab 和表單送出。這次對照沒有重現兩個私人聊天欄位的失敗。 |

上述初期對照的輸入來源為 `com.apple.keylayout.ABC`。後續上輪唯一的真 Cmd+V 使用 `com.biggo.inputmethod.0c.Bopomofo`，實測屬於修正前的測試副本。修正版只使用命名剪貼簿及合成傳輸驗證，不取用 general pasteboard。這輪的命令沒有安裝、重簽或啟動 `/Applications` 副本，也沒有改動系統授權。協調者另查到已安裝執行檔 hash 與修正版相同。

## 0.1.5 監看診斷

已裝 0.1.4 後續回報的監看錯誤發生在送前。由於舊結果碼把 AX 觀察、前景監看與被動輸入監看合併，現有證據無法定位是哪一項觸發。0.1.5 保留送前守衛，新增可區分的狀態與原生對照案例。[0.1.5 監看分支、證據與套件](release-0.1.5.md)
