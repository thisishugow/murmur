# 0.1.6 本機安裝驗收

已確認舊版 0.1.5 的設定沒有待存變更，聽寫狀態為 Transcription ready，沒有錄音或處理中的工作。透過正常 Quit 退出並確認程序消失後，將已驗證的 0.1.6 成品安裝至 `/Applications/Murmur.app`；沒有重建、重簽、強制終止或建立舊版備份，未操作設定資料目錄及 Keychain。

安裝前 App 與 DMG 雜湊符合 [發行報告](release-0.1.6.md)，複製的暫存新包及安裝完成的 App 都通過嚴格驗簽。安裝後執行檔 SHA-256 為 `102f57aaddd5d9ac6e2930b2360518f4f993f6c3a01456894636b075ec966ce2`，實際側欄版本為 0.1.6。金鑰顯示 Saved，既有快捷鍵、切換錄音設定及系統預設麥克風仍顯示原設定。

新版 App 自身按下 Check again 後，麥克風為 Not requested，輔助使用為 Denied。未改變系統權限、讀寫 general 剪貼簿、錄音或呼叫 API，也未操作私人聊天。正式版本沒有合成轉錄的測試入口；在上述限制和權限狀態下，無法以已安裝 App 執行完整自動貼上，沒有用舊隔離測試代替此驗收。

目前最少本人操作：在 Murmur 設定按 Request microphone access 並允許；在系統輔助使用中將舊 Murmur 項目移除、重新加入 `/Applications/Murmur.app` 並允許，回到 Murmur 按 Check again。這是新版即時權限檢查的實測結果，並非測試探針權限的推論。兩項允許後，正式流程的原欄位單次插入與不送出仍需驗收。

## 使用者後續回報

使用者確認在 Orca 實際聽寫插入一次、沒有自動送出；之後再次出現「Could not verify the field text or selection. The result is on the clipboard.」。故先前安裝時的權限結果只代表該時點，目前可確認單次端到端成功，不能將連續使用穩定性列為通過。新訊息對應送前 FillSelection（4），詳細功能驗收見 [第一版交付核對](first-delivery-acceptance.md)。本次未重新操作 App 或私人欄位。
