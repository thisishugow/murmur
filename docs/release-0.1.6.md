# Murmur 0.1.6 發行驗證

## Apple Silicon 套件

npm、npm lockfile、Cargo、Cargo lockfile、Tauri 設定及實際 bundle 版本均為 0.1.6。App 使用 ad-hoc 簽署，未公證。Bundle ID 為 `com.colosscious.murmur`，CDHash 為 `ab9de7ae804fdff0ff75c780c918a2651dad4a2a`。

| 產物（相對於 `src-tauri/target/release/bundle`） | SHA-256 |
| --- | --- |
| `macos/Murmur.app/Contents/MacOS/murmur` | `102f57aaddd5d9ac6e2930b2360518f4f993f6c3a01456894636b075ec966ce2` |
| `dmg/Murmur_0.1.6_aarch64.dmg` | `70341a3012afbd68699a307726ccaebb0e00d93a7ca3d9c195b341ffc2552ab1` |

`cargo fmt`、`cargo check --locked`、36 項 Rust 測試、Clippy `-D warnings`、Svelte 檢查、原生回歸及完整 Tauri 打包均通過。打包使用 `/usr/bin/xattr`。獨立 App 與唯讀掛載的 DMG 內 App 均通過 `codesign --verify --deep --strict`，六個檔案內容一致，`hdiutil verify` 通過。Repo 的發行目錄只保留 0.1.6 `.app` 與 `.dmg`，沒有新作舊版備份。本輪沒有替換、重簽或重啟 `/Applications` 的 0.1.5，協調者唯讀確認其版本、執行檔及程序維持原狀。

## 變更及授權影響

一般聽寫不再查詢 ListenEvent 或建立全域鍵鼠監聽。自動貼上仍須通過 Accessibility 與 PostEvent 檢查。擷取與貼上前核對同一個前景 App、視窗及 AX 欄位，並要求焦點、視窗、選區及內容通知。若原欄位無法驗證、收到變更或已換焦點，辨識結果仍可留在剪貼簿，程式不派送。指令模式仍保留原有監聽路徑。[ListenEvent 診斷與安全邊界](listen-dependency-diagnosis.md)

舊版碼 5 將不同的欄位驗證失敗合併顯示。0.1.6 以雙語訊息分辨不受支援的控制項（5）、角色查詢失敗（36）、子角色無法驗證（37）、沒有可編輯根證據（38）及欄位類型已變更（39）。既有受保護欄位判定與貼上守衛保持相同。事件派送後若無法驗證欄位，維持「手動貼上前先查看欄位」的未確認提示。

沿用同一 bundle ID 和 ad-hoc 簽署方式。協調者以 `codesign` 套用 0.1.5 的指定需求 `cdhash ef7114b4f0f108d006e55898757bdd6a16f9174a` 驗證新 App，得到 exit 3，確認新版不符合舊指定需求。新版尚未安裝，實際 TCC 授權結果未測。若更新後設定顯示 Accessibility 未允許，可由本人將新版重新加入系統的「輔助使用」，再按 Murmur 設定中的 **Check again**。一般聽寫不再要求 ListenEvent，指令模式維持原路徑。[Apple TN3127 的簽章指定需求說明](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)

## Orca 與隔離 Electron 的證據

這次無法在禁止讀取私人文字、不切換焦點的條件下，確認某個真實 Orca AX 節點正是使用者截圖中的輸入框。沒有掃描實際 Orca 的欄位樹、讀值或嘗試註冊通知，也沒有從該款 App 的 Electron 版本反推實際欄位角色。因此沒有證實碼 5 誤拒，所做變更限於診斷及文字提示。

官方 Electron 45.6.1 以 macOS 的背景、隱藏模式啟動，使用獨立 profile，測試窗維持 `show: false` 和 `focusable: false`。同一個合成空白 contenteditable 在 DOM 未聚焦與 DOM 聚焦兩種情境，在 Chromium CDP 均呈現可編輯 `textbox`，CDP 焦點位符合 DOM 狀態。兩種情境都保留 placeholder 及建議字，App 與視窗均未取得系統焦點。僅限定隔離父程序的原生探針呼叫正式 `capture_target`，兩次均因該探針沒有 Accessibility 授權回碼 1，尚未取得 macOS AX 欄位或註冊通知。這不是跨程序貼上或通知相容性證明。使用者已裝程式的授權狀態須獨立看待。[隱藏 Electron fixture](../src-tauri/native/tests/nonactivating-electron-fixture.cjs) · [限定父程序的原生探針](../src-tauri/native/tests/nonactivating-electron-ax-probe.m) · [Electron 的隱藏視窗說明](https://www.electronjs.org/docs/latest/api/browser-window/#page-visibility)

非啟用原生 fixture 使用命名剪貼簿與合成 AX/鍵盤傳輸。在同一軟體替身回報 ListenEvent 拒絕時，0.1.6 不查詢 ListenEvent 即完成一筆合成派送，且讀回恰好一次寫入後回碼 0。前一階段以修正前源碼對照時，則做一次 ListenEvent 預檢，回碼 26、零派送。此次另查證切換 App、視窗或同外觀欄位、缺少通知、未聚焦、受保護控制項、拒絕 PostEvent、角色／子角色及選區／值變更，都沒有派送。沒有執行真 Cmd+V、使用 general pasteboard、錄音、對外 API 或修改系統權限。[原生回歸](../src-tauri/native/tests/fill-confirmation-fixture.m)
