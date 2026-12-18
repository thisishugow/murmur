# Murmur 0.1.3 交付與安裝選項

## 已授權的本機安裝結果

2026-12-18 17:26，使用者明確同意安裝並接受必要時重新授權後，已核對最終 App／DMG 雜湊及簽章。安裝前沒有 Murmur 程序，因此未發出退出或強制終止。原 0.1.2 保存在 `backups/Murmur-0.1.2-before-0.1.3-20261218-172615.app`，已安裝原封不動的驗證成品至 `/Applications/Murmur.app`，沒有重建或重簽。

實際程序 PID 38906、路徑 `/Applications/Murmur.app/Contents/MacOS/murmur`，側欄顯示 0.1.3。設定檔在替換及啟動後均與安裝前雜湊一致；未更動 Keychain、歷史或系統授權。

App 點 Check again 後：**Microphone = Not requested、Accessibility = Denied**。需本人在 Murmur 點 Request microphone access 並允許；在系統輔助使用列表移除舊 Murmur 項目，再用 `+` 加入 `/Applications/Murmur.app` 並允許，回 App 點 Check again。沒有代點授權、錄音、呼叫 API 或操作私人聊天框。本輪停在授權界線；此前 Electron 隔離測試通過不代表實際 Orca 聊天驗收完成。

安裝與備份詳見 [update-0.1.3.json](update-0.1.3.json)。以下保留安裝前的交付報告與選項。

CLI 查證日期：2026-12-18。這次只製作修正版，不安裝、不重啟已授權的 0.1.2，不變更使用者設定、Keychain 或系統授權。

## Electron 驗收環境

原 Sol high 從官方 Electron GitHub release 取得獨立 macOS arm64 45.6.1，SHA-256 與官方 npm 套件的 `checksums.json` 相符。實際 runtime 回報 Electron 45.6.1／Chromium 156.0.8078.129；未使用或啟動 Orca 的執行檔、profile 或聊天框。首輪真正跨程序短句、新結果多行、單行選區替換、同窗與跨 App 換焦均 exit 0。最終結果如下。

## 發行簽署查證

唯讀執行 `security find-identity -v -p codesigning`，成功完成查詢。目前可見的有效程式碼簽署身分中，沒有可用的 Developer ID Application，也沒有明確屬於 Colosscious 的該類身分。這個結果限於本次查詢可見的鑰匙圈，不能推論其他未匯入或不可見的憑證是否存在。未輸出其他身分資訊、未匯出私鑰、未建立或使用新憑證。

依指示，0.1.3 沿用既有 ad-hoc 簽署。此方式綁定單一版本的 cdhash，不能承諾新執行檔會沿用 0.1.2 的輔助使用授權。[Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)

## 最少重授權的安裝選項

建議先完成全部隔離驗收與最終打包，再只替換一次：

1. 由使用者確認接受這次更新可能需要重新授權，並確認目前聽寫結果已保存或不需要。
2. 確認沒有新錄音、處理或未存設定後，備份當前 0.1.2、正常退出，確認程序消失，再安裝唯一的最終 0.1.3 至 `/Applications/Murmur.app`。保留設定、歷史與 Keychain；失敗回復原 App。
3. 在最終安裝路徑檢查版本與 App 自身權限。如果輔助使用拒絕，由本人移除舊 Murmur 授權項目，再明確加入 `/Applications/Murmur.app`，避免反覆只切換舊項目的開關。
4. 先用隔離空白欄位驗收，再由使用者決定是否測試實際聊天欄位。若系統要求重啟，先保存結果後正常重啟；不強殺、不重設全部權限或操作 TCC 資料庫。

目前也可以繼續保留 0.1.2，只保存 0.1.3 產物，等待取得明確授權的穩定發行身分後，再一次遷移；此選項不會讓目前 App 自動取得回填修正。不能藉由相同檔名或版號承諾跨 ad-hoc 版本保留授權。

本輪驗收使用獨立合成欄位，不需要使用者提供錄音、API key、聊天內容或剪貼簿資料。正式換版前仍需確認授權影響，這份文件不是已執行安裝的紀錄。

## 最終交付與實測

- App：`src-tauri/target/release/bundle/macos/Murmur.app`。
- DMG：`src-tauri/target/release/bundle/dmg/Murmur_0.1.3_aarch64.dmg`。
- 執行檔 SHA-256：`80f77fe1191ad136ff7a6b65ca27cfd3d3c4aa3ab18c78f02076ca506960548a`。
- DMG SHA-256：`7bd961819a37460d98323a2c0d0971c18424bbe9225ac138483092ae7863d730`。
- CDHash：`8411abd8501770a411e1528eea375e5cc2d04ddb`。

35 支 Rust 測試、fmt/check/Clippy、原生 fixture、Tauri 打包、codesign 與 hdiutil verify 均通過。唯讀掛載後，DMG 內 App 與 repo App 檔案相符，包版本均為 0.1.3。首次打包遇到 PATH 中非系統 xattr 不支援所需參數，使用系統工具後最終打包成功。

Electron 45.6.1 真正跨程序測試已通過：短句、emoji、新多行、已有換行的 ARIA／textarea 末端插入、textarea 跨行選區替換、placeholder／建議文字、同窗與跨 App 換焦。文字只送出一次，不送 Return／Tab，不操作剪貼簿。提示可能同時出現在 AXValue 中，因此兩種解釋只作讀回候選，不會各寫一次；輸入恰等於有歧義提示時送前拒絕，攔截輸入時不假報成功。

保留限制：文字最多 4096 UTF-16 單位、整欄最多 9996 UTF-8 bytes；超界和不支援控制字元零寫入。已有多行須以文字標記的前／中／後段重組整欄並吻合數字選區；以獨立區塊表示換行而座標不一致時仍拒絕。實際 Orca 編輯器未被操作，不能把同版本 Electron 合成案例說成 Orca 真實聊天已驗。詳細案例、原生判定與重跑指令見 [原生回填報告](insertion-diagnosis-native.md)。

已對最終新包測試 0.1.2 的舊 DR，codesign 回傳 exit 3、`code failed to satisfy specified code requirement(s)`；這是新包不符合舊身分條件的直接證據。最終核對 `/Applications` 的 0.1.2 執行檔及設定雜湊與本輪開始一致，未執行安裝或退出。最後程序查詢結果保存在 [交付狀態](release-0.1.3-state.json)；無論程序是否由使用者關閉，都不等同取得本輪安裝同意。
