# Murmur 0.1.2 輔助使用授權診斷

CLI 查證時間：2026-12-18，Asia/Taipei。全程保留 PID 99332、已裝 App 與本次聽寫；未重啟、重簽、改權限、操作 TCC 資料庫、讀金鑰或轉錄內容。

## 結論

**已由 TCC 系統日誌直接證實：輔助使用的既有 code requirement 仍是 0.1.0 的 cdhash，與執行中的 0.1.2 不相符。** App 顯示 Denied 有系統端依據，並非僅根據 ad-hoc 簽章做推測。系統同名項目的開關開啟，不代表該項目保存的簽章條件已更新成目前版本。

## 當前程序與身分

- 唯一查到的 Murmur 程序為 PID 99332，PPID 1，實際路徑 `/Applications/Murmur.app/Contents/MacOS/murmur`。
- 版本 0.1.2，bundle ID 與 signing identifier 皆 `com.colosscious.murmur`。
- 執行檔 SHA-256：`6ca405054e0d0e32a659aedf3a1dfcef4e0c1d290bccd6016a427828a451a740`。
- ad-hoc 簽署，沒有 TeamIdentifier；完整 bundle 簽章驗證通過。
- 唯讀 `Security.framework` 以 PID 取得動態 code object：`SecCodeCheckValidity` 回傳 0，cdhash 為 `e5dea2871c4a3935d82a71c405c82763fd5cdb1d`。這不是只檢查磁碟上的另一個副本。
- CUA 僅輸出固定狀態的布林值：畫面版本 0.1.2、Settings、Accessibility Denied；未輸出使用者內容。此前同一程序按 Check again 後仍 Denied。

| 版本 | designated requirement 的 cdhash | 當前 PID 是否符合 |
| --- | --- | --- |
| 0.1.0 備份 | `65fa6d9a2d9187ec5764973d8af56037bcd5248b` | 否，`-67050` |
| 首份 0.1.1 備份 | `869939381951036bc913817e1ec51ee6dd94f3ca` | 否，`-67050` |
| 目前 0.1.2 | `e5dea2871c4a3935d82a71c405c82763fd5cdb1d` | 是，`0` |

可重跑的唯讀程式：[murmur-signature-readonly.m](diagnostics/murmur-signature-readonly.m)。它只接受路徑正確的既有 PID，不啟動 App、不呼叫授權提示或改簽章。

Spotlight 的 bundle ID 搜尋，以及 `/Applications`、`~/Applications`、`~/Downloads`、`/Volumes` 的有限層級檢查，另發現專案 bundle、備份和 `/Applications/.Murmur-final-staging-20261218-152958.app` 0.1.1。它們未執行；此次不是誤把備份的程序當成已裝 App。搜尋結果不保證涵蓋未索引或其他深層目錄，也不能由系統設定的同名標籤單獨判斷其身分條件。

## 系統日誌直接證據

使用 `/usr/bin/log show` 唯讀查詢 `com.apple.TCC` 子系統，限定時間與 Murmur bundle ID／PID；先輸出白名單訊號，再針對簽章與 Accessibility 事件取回固定診斷。沒有讀取 TCC 資料庫或保存完整系統日誌。

2026-12-18 15:36:49.952577：

```text
Failed to match existing code requirement for subject com.colosscious.murmur and service kTCCServiceAccessibility
    cdhash H"65fa6d9a2d9187ec5764973d8af56037bcd5248b"
    cdhash H"e5dea2871c4a3935d82a71c405c82763fd5cdb1d"
```

15:37:06.468505、15:37:14.197600 等事件重複相同失敗。TCC 的相鄰 preflight 事件明確列出 PID 99332、`/Applications/Murmur.app/Contents/MacOS/murmur` 與 `kTCCServiceAccessibility`，與動態簽章查證吻合。

15:37:08 有兩筆該 bundle ID 的 Accessibility `Modify` 事件，之後仍比對上述舊條件失敗。**這不能用來斷言使用者已移除重加，或推定是誰執行了哪項操作。** 它只證明那些變更事件之後，實際授權檢查仍未接受新版身分。

麥克風的日誌也曾出現從 0.1.1 cdhash 到 0.1.2 的條件差異，但 App 當下顯示 Microphone Allowed；不將麥克風結果混同為輔助使用結果。日誌另有缺少 `com.apple.private.tcc.manager.check-by-audit-token` 的診斷提示，不能據此替一般 App 加入 Apple 私有 entitlement，亦不取代已明確記錄的 code requirement 拒絕原因。

## 原始碼核對與工作區修正

Sol high 確認設定初值、手動刷新、回焦、擷取與寫入都在同一個 Murmur 程序即時查詢 AX API，未發現應用程式層快取、布林反向映射或執行緒短路。另發現可寫性查詢與 setter 回傳 `kAXErrorAPIDisabled` 時，原本可能錯分為唯讀或未確認寫入；已在工作區修正為權限不可用，並加入隔離原生回歸。這是邊界錯誤分類修正，不是上述 TCC 舊身分拒絕的來源。

原生 fixture、Cargo fmt/check、35 支測試與 Clippy 均通過。只修改 `src-tauri/native/macos.m` 與 `src-tauri/native/tests/fill-confirmation-fixture.m`，沒有重打包或改動已裝 0.1.2，因此目前 App 尚未包含這個額外分類修正。

## 最小本人操作

不再只反覆切開關。請本人在「系統設定 → 隱私權與安全性 → 輔助使用」選取舊 Murmur 項目，按 `−` 移除，按 `+` 並明確選 `/Applications/Murmur.app`，再允許。回到仍在執行的 Murmur 按 Check again，確認變成 Allowed 後才測試回填。

這只重建 Murmur 這一項的授權，不需清除全部權限或操作 TCC 資料庫。沒有證據顯示使用者已做過移除重加，因此這是尚未驗證的最小修復步驟，不能預先保證結果。如果系統要求退出或重啟，先由本人保留本次結果，再正常退出；本次診斷沒有替使用者執行任何一步。

## 長期修正方向

本機 ad-hoc 簽章的 designated requirement 綁定單一版本，程式變更後 cdhash 也改變。只升 patch 版號、保留 bundle ID 或反覆重簽 ad-hoc，都不能提供跨更新的穩定身分。[Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)

正式發行應以同一個受管理的 Developer ID Application 簽署身分與 `com.colosscious.murmur` 建立所有更新，維持可互相符合的 designated requirements，並將「下一版符合上一版 DR」加入發行驗證。Apple 也說明系統以 DR 追蹤隱私資源存取；公證屬發行信任流程，不能單獨修復不相容 DR。[Apple macOS 發行簽署](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac)

改用穩定簽署身分需要發行憑證與授權決策，這次沒有更換身分、建立憑證或讀取私鑰。由現有 ad-hoc 轉到正式身分時，既有單版 cdhash 授權仍可能需要一次重新授權；應先完成固定身分的最終包，再由使用者授權，避免連續更換測試包。

不要以僅有 bundle ID 的寬鬆自訂 requirement 規避身分驗證，也不要加入私有 entitlement、停用安全機制或把 Denied 改成 Allowed。原生呼叫路徑的專項核對另見 [原生診斷](ax-permission-diagnosis-native.md)。
