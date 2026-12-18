# Murmur 0.1.5 發行驗證

## 套件

npm、npm lockfile、Cargo、Cargo lockfile 與 Tauri 均為 0.1.5。Apple Silicon App 使用既有 ad-hoc 簽署，未公證。Bundle ID 為 `com.colosscious.murmur`，CDHash 為 `ef7114b4f0f108d006e55898757bdd6a16f9174a`。

| 產物（相對於 `src-tauri/target/release/bundle`） | SHA-256 |
| --- | --- |
| `macos/Murmur.app/Contents/MacOS/murmur` | `0fdd83f0e0dec6c6c457a6686c448dfb7880b4e58eb1fdc0cffb1ca93517b295` |
| `dmg/Murmur_0.1.5_aarch64.dmg` | `8bee86a6cb93b6c63c299ef453c6a4f2b9aaa1ee184ae377f05d14ad31e4686e` |

`cargo fmt`、`cargo check --locked`、`cargo test --locked`（35 項）、`cargo clippy --all-targets -- -D warnings`、`npm run check` 和 Tauri 完整打包均 exit 0。原生回歸使用 `-Wall -Wextra -Werror` 編譯，執行 exit 0。獨立 App 與 DMG 內 App 各通過 `codesign --verify --deep --strict`。`hdiutil verify` 通過，唯讀掛載後以 `diff -qr` 比對映像內外 App 的六個檔案，內容一致。正式執行檔沒有測試入口或如 `watch-ax-focus` 的測試階段輸出。

## 已裝版回報與證據

使用者在已裝 0.1.4 的 Orca 聊天框聽寫後，HUD 顯示「Could not watch the field for changes. The result is on the clipboard.」。這是原生送前 `FillWatch`（6），表示結果已經寫入剪貼簿，但沒有派送貼上。舊版在派送後遇到監看中斷或失焦時，回的是「Could not confirm the text was inserted」，因此這次與上輪貼上已發生的案例可以區分。[0.1.4 的隔離焦點修正與舊真貼上證據](release-0.1.4.md)

協調者的唯讀系統紀錄顯示，已裝程序 PID 99017 最初的 Accessibility 查詢因舊簽章條件不符而被拒絕，後續同程序三次查詢均為允許。沒有找到可歸屬同一程序的 ListenEvent 或 PostEvent 決定，也沒有當次 AX 觀察器註冊回傳值。0.1.4 把下列多個條件合併為同一訊息，所以現有證據不能判定是 AX 訂閱、輸入監看還是前景監看失敗。測試程序的允許狀態不代表已裝程序的狀態。

## 新版的非內容診斷

| 階段 | 0.1.5 的拒絕理由 |
| --- | --- |
| AX 觀察器建立 | 無法建立輔助使用觀察器。 |
| 必要的 AX 焦點訂閱 | 分開顯示應用程式不提供焦點通知，或無法註冊焦點通知。 |
| 選區與值的 AX 訂閱 | 分開顯示無法註冊選區或文字變動通知。 |
| 前景應用程式監看 | 無法監看前景 App。 |
| 被動輸入監看 | 分開顯示監看權限不可用、無法建立事件 tap、無法連接 run loop、tap 未啟用或中途失效。 |
| 派送後確認 | 失焦或監看中斷時保留「先查看欄位」提示。狀態明示事件已派送，仍未確認實際寫入。 |

必要的焦點通知仍須成功。選區或值通知明確回覆 `NotificationUnsupported` 時，沿用舊守衛允許繼續，但前景監看、輸入監看和原欄位值與選區驗證仍必須通過。對 `NotificationAlreadyRegistered`、`CannotComplete` 或其他非成功結果維持拒絕。測試會分別注入回傳碼，這些注入結果不代表已裝程序遇到相同錯誤。[Apple AX 通知註冊的回傳值](https://developer.apple.com/documentation/applicationservices/1462089-axobserveraddnotification?changes=l_4)

0.1.4 和 0.1.5 的正式路徑都在 `CGPreflightListenEventAccess()` 通過後才嘗試建立被動 event tap。AX 允許不能代替監聽鍵盤的預檢，預檢也不能證明事件 tap 成功建立、接上 run loop 或保持啟用。新版保留各守衛與現行的權限檢查，不新增自動權限請求、私有 entitlement 或系統日誌。[Apple 輸入監看的權限說明](https://developer.apple.com/videos/play/wwdc2019/701/) · [Apple `CGEventTapCreate`](https://developer.apple.com/documentation/coregraphics/cgevent/tapcreate%28tap%3Aplace%3Aoptions%3Aeventsofinterest%3Acallback%3Auserinfo%3A%29?changes=l_7&language=objc) · [Apple 事件 tap 停用通知](https://developer.apple.com/documentation/coregraphics/cgevent/tapenable%28tap%3Aenable%3A%29?language=objc)

新訊息包含失敗階段，沒有欄位內容、應用程式名稱、輸入事件內容、剪貼簿資料或私密識別資訊。正式版只經現有 status 顯示，臨時 Release 副本額外輸出 AX 註冊數字結果。修正版依然驗證派送後的實際焦點和原欄位，不因相同外觀或派送回傳就回報成功，不會再次貼上。[原生監看與確認](../src-tauri/native/macos.m) · [狀態翻譯](../src-tauri/src/i18n.rs)

## 隔離回歸

原生 fixture 以命名剪貼簿、合成事件及 AX 測試對端跑正式原生流程。必要焦點通知不支援或已註冊、AX 訊息失敗、選區與值訂閱失敗、前景監看不可用、聽取權限不足、事件 tap 或 run-loop source 建立失敗和 tap 不可用均為零派送，各有獨立結果。只有選區及值通知不支援時，必要的焦點、前景與輸入監看仍健全，成功確認一次合成寫入。停用 tap 會在送前拒絕，在送後則回監看中斷。相同欄位通知、不同欄位、實際失焦與無寫入的測試都不重送。[原生 fixture](../src-tauri/native/tests/fill-confirmation-fixture.m)

0.1.4 的監看判斷另由原始碼對照，新版在同一失敗條件仍會安全拒絕。先前 0.1.4 焦點修正版的隔離 Electron 測試在同欄位通知後確認成功。修前重現用注音，修正版成功用 ABC，因此不是控制相同輸入來源的 A/B 實測。本輪 0.1.5 的獨立 Electron named 流程停在 AX 前景預檢（fixture exit 90），沒有派送或取得監看註冊條件。0.1.5 的監看分支結果以原生合成測試為準。整輪沒有再次讀寫 general pasteboard、發送真 Cmd+V、錄音、呼叫 OpenAI、安裝或更改權限。[版本 0.1.4 的隔離結果](release-0.1.4.md#修正版隔離回歸)

## 後續有界驗證

另完成監看執行緒、run loop 與生命週期源碼對照，以及非啟用原生守衛重放、實際 Rust 狀態映射和 24 個雙語 HUD mock IPC 案例。碼 6 仍沒有當次子條件可供回推；碼 7 的同事件守衛對照是確定性重放，不是重跑舊版二進位或真實貼上。本輪只增加測試與文件，沒有重建此處記載的 App/DMG。方法與一次實機回報的精度限制見 [有界驗證報告](bounded-monitor-validation.md)。
