# Murmur 已授權後的回填確認診斷

最新交付：0.1.3 已完成精確 Electron 45.6.1 與多行修正驗收及打包，尚未安裝；以下較早紀錄保留其當時限制，最新結果以 [0.1.3 交付紀錄](release-0.1.3.md) 為準。

CLI 查證：2026-12-18，Asia/Taipei。本次保留已授權的 `/Applications/Murmur.app` 0.1.2 與使用者聽寫結果；不重啟、替換或重簽主 App，不操作使用者聊天框、私人內容、剪貼簿或 TCC 資料庫，不錄音、不呼叫 API。

## 已直接確認

- 現在執行的是 PID 19276，`/Applications/Murmur.app/Contents/MacOS/murmur`。
- 版本 0.1.2，bundle ID `com.colosscious.murmur`，執行檔 SHA-256 仍為 `6ca405054e0d0e32a659aedf3a1dfcef4e0c1d290bccd6016a427828a451a740`。
- Security.framework 的動態簽章驗證回傳 0，cdhash 仍為 `e5dea2871c4a3935d82a71c405c82763fd5cdb1d`，沒有把新版工作區程式誤當成已裝副本。
- TCC 統一日誌以 `msgID` 關聯同一 PID 的 `kTCCServiceAccessibility` 請求：15:50:38 的 `19276.7`、`19276.8` 為 `authValue=0, authReason=5`；15:51:32 的 `19276.9` 與 15:51:36 的 `19276.10` 已為 `authValue=2, authReason=4`，與使用者最新 Allowed 回報一致。這次問題不能沿用先前 Denied 原因解釋。
- 使用者回報 HUD 為 `Could not confirm the text was inserted. Check the field before pasting.`。這代表未確認成功，不代表確定未寫入，也不能由灰字、游標或 Tab 提示宣稱已寫入。

## 測試程序權限與隔離方式

新建的獨立原生 helper 僅執行 `AXIsProcessTrusted()`、`CGPreflightListenEventAccess()`、`CGPreflightPostEventAccess()`；三者實測均為 true，沒有呼叫權限申請 API。這是測試程序自己的證據，與正式 App 的授權分開。

因此本輪可以在既有授權範圍內，用只接受指定合成 fixture PID 的 probe 驗證跨程序行為。測試只能讀寫已知合成常數，不能從使用者欄位取樣，也不能以其他 App 的私有內容重現。原生與瀏覽器層的結果須分開記錄，不能用 CDP 輸入成功代替 macOS AX 成功。

## 保留現有授權的驗收與發版方式

目前主 App 不變，先由獨立 fixture 與 probe 驗收工作區修正。既有 helper 授權已足夠時，不需要求使用者重新授權主 App，也不需要為測試上傳錄音。

修正若改動正式執行檔，ad-hoc cdhash 就會不同，無法保證沿用目前綁定單一 cdhash 的授權。不要靠複製同名檔、偽造版號、放寬指定要求或修改 TCC 來假裝保留。正式換版應等必要修正整合完畢，再採穩定 Developer ID Application 簽署、保留 bundle ID 並核對跨版本 DR；從現有 ad-hoc 遷移時仍可能需要一次明確重新授權。[Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)

本次沒有使用發行憑證或修改已裝簽章。若後續仍以 ad-hoc 測試版交付，必須先說明需要重新授權，不能承諾不失效；在此之前保留目前可用的授權版本與備份。

## 首輪真正跨程序結果

Sol high 在有既有 AX 授權的工作程序中，用正式原生橋接操作隔離欄位：

| 欄位／路徑 | 實際結果 |
| --- | --- |
| AppKit `NSTextView`／正式 AX 橋接 | `FillOK`，只插入一次 |
| 獨立 Chrome 159 的 ARIA textbox／正式 AX 橋接 | `FillUnconfirmed`，AX 與 DOM 值、游標皆不變，beforeinput/input 都沒有事件 |
| 同 profile 的 textarea／正式 AX 橋接 | 同樣未寫入，並非已寫入卻被選區讀回誤判 |
| 普通 contenteditable／AX 與 DOM 座標不符 | 被測試守衛拒絕，沒有寫入 |
| 獨立 CDP 對照 | 三種欄位的實際值改變，beforeinput/input 各一次；這只是瀏覽器輸入對照，不是 AX 路徑成功 |

這些是指定測試程序與合成欄位的結果。已安裝 Orca 的 plist 顯示版本 1.4.313，Electron Framework `CFBundleVersion` 為 45.6.1；沒有讀取或操作它的聊天框，不能宣稱已測到該編輯器自己的值。

## 完成的工作區修正與驗收

已為辨識到的 Chrome／Electron 網頁欄位，在寫入前選定單組 PID 定向 Unicode 鍵盤事件；其他原生欄位維持 AX setter。沒有先送 AX 再補送文字的回退路徑，不使用剪貼簿，不送 Return／Tab。網頁路徑確認完整 AX 真值與預期完全相同，並保留焦點及外部操作監視，避免以不一致的多行 AX 游標座標誤報失敗。

真正跨程序 Chrome 159 測試結果：

- 短句、emoji、單行選區替換與新結果含換行：AX 與 DOM 完整相符，零 Return。
- 單行與選區替換各一筆可信 beforeinput、input；多行由一組原生事件產生一筆 beforeinput、三筆 input，並非重送三次。
- 4096 UTF-16 單位含 emoji 邊界，以及整欄 9996 UTF-8 bytes 邊界：完整寫入並確認。
- 超界、Tab、不支援控制字元與原欄位已有換行：送出前拒絕，沒有寫入；這些是明確產品限制。
- 同窗換欄位、游標移動、切換至獨立 AppKit：維持原值，零編輯事件。
- 編輯器 beforeinput 攔截：一筆 beforeinput、零 input、原值不變、FillUnconfirmed，沒有第二次寫入。
- 部分測試重跑因測試窗失焦而被防護阻止，未把這些中止視為成功；相關案例另分批完成。

35 支 Rust 測試、Cargo fmt/check/Clippy 及原生回歸均通過。精確 Electron 45.6.1 與 Orca 個別編輯器仍未驗，不能把 Chrome 合成欄位通過寫成 Orca 實測成功。正常程式碼與 fixture 細節、重跑指令、錯誤訊息對照及殘餘跨程序競態見 [原生診斷報告](insertion-diagnosis-native.md)。

Chrome 的測試過程曾觸發其自身背景更新排程，後續已加入 Chromium 官方測試使用的停用參數，並停用測試瀏覽器 Crashpad；沒有把自行排程描述為已確認完成更新。測試使用新 profile 與合成頁面，不使用使用者瀏覽資料。

**修正只在工作區，沒有重新打包、重簽或替換已授權的 0.1.2。** 目前 App 不會自動獲得這項修正。本輪隔離驗收不需要使用者提供錄音、金鑰或新增權限；正式換版仍需另行決定簽署方案與授權遷移，之後才能在新版上驗收實際 Orca 編輯器。
