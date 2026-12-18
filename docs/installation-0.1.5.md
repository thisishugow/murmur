# 0.1.5 本機安裝與開發包清理

正常退出舊 PID 99017 並確認程序已結束後，以已驗證的既有成品替換 `/Applications/Murmur.app`，未重建、重簽或強制終止。新 PID 36427 路徑為 `/Applications/Murmur.app/Contents/MacOS/murmur`，側欄為 0.1.5；執行檔 SHA-256 為 `0fdd83f0e0dec6c6c457a6686c448dfb7880b4e58eb1fdc0cffb1ca93517b295`，CDHash 為 `ef7114b4f0f108d006e55898757bdd6a16f9174a`，驗簽通過。

安裝前確認設定無草稿、密碼框只有灰色固定提示、聽寫已完成且無重試工作。安裝時設定檔雜湊未變，金鑰仍顯示 Saved，未讀取金鑰、剪貼簿或聽寫內容。首次 Check again 顯示麥克風 Not requested／輔助使用 Denied；使用者後續操作後，再由 App 自身 Check again 確認兩者均為 Allowed，Agent 未更改系統授權。

依使用者新指示，開發期間只保留最新版，取消今後備份。已核對並清除六份舊 App 備份、repo 舊版封存 App、一份 Applications 舊暫存 App，以及一份舊打包 DMG，共八份 App 與一份 DMG；最新 0.1.5 App/DMG 雜湊未變。設定、Keychain、歷史、程式碼與 Git 均未刪改。精確清理清單記於 [安裝紀錄](update-0.1.5.json)。

安裝後使用者另回報監聽預檢與欄位辨識兩個分支，已接續原生隔離調查。這不影響安裝完成的判定，也不表示實際回填已驗收通過。

後續工作區已讓一般聽寫改用必要 AX 通知與原 App、視窗、欄位、選區、值及安全性核對，不再查詢 ListenEvent 或建立全域鍵鼠 tap；指令模式仍維持原路徑。同條件的原生隔離對照由碼 26、零派送，改為零次 ListenEvent 預檢、一次合成派送並確認，36 項 Rust 測試及 Clippy 通過。這次沒有真 Cmd+V、打包或安裝，因此已安裝與既有發行成品 0.1.5 尚不包含此修正。碼 5 未找到可證實的誤拒；實際 Orca 欄位的必要 AX 通知相容性仍未驗收。完整證據與限制見 [監聽依賴調查](listen-dependency-diagnosis.md)。
