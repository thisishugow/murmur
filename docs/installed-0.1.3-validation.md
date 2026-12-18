# 已安裝 0.1.3 的授權後驗收

CLI 查證時間：2026-12-18 17:29，Asia/Taipei。

## 直接觀測與證據範圍

- PID 38906 的執行路徑為 `/Applications/Murmur.app/Contents/MacOS/murmur`，版本 0.1.3、bundle ID `com.colosscious.murmur`。
- 執行檔 SHA-256 為 `80f77fe1191ad136ff7a6b65ca27cfd3d3c4aa3ab18c78f02076ca506960548a`，與已驗收交付包一致。
- App 設定點 Check again 後，Microphone 與 Accessibility 均為 Allowed。
- 聽寫頁僅讀取固定狀態的存在與否：有 Copy result、無進行中的取消控制，固定原因包含 `Could not confirm the text was inserted.`，沒有輸出轉錄內容。使用者另外回報兩個實際聊天框均未自動輸入；本輪未讀取這些聊天框的值。
- 這不能算通過。`FillUnconfirmed` 會合併寫入後讀回失敗、逾時、事件排入後的焦點／監視中斷等結果；既有 0.1.3 不能從此提示倒推出唯一原因。

正式 App 的 IPC 命令沒有合成轉錄或任意插入測試入口。retry 會處理既有工作資料、可能發 API 且不自動回填；copy_result 會改剪貼簿，均不適合用私人結果做本輪測試。沒有為驗收對已授權程序注入程式、重簽或替換。

## 新的調查方向

依使用者最新指示，原 Sol high 正對照正式呼叫流程與原先 fixture，包含快捷鍵釋放、HUD、非同步延遲、輸入來源、placeholder、焦點與建議文字。比較事先選定的一次 Unicode 或一次原生 Cmd+V，不在結果不明時追加第二種方式，也不增加使用者策略開關。

Handy 的 issue #692 記錄 macOS 直接輸入在終端重複／破壞文字，而 Clipboard 模式可工作；維護者建議使用 Cmd+V。這是相關相容性線索，不能當作 Murmur 本次根因已證實。[Handy issue #692](https://github.com/cjpais/Handy/issues/692) · [Handy clipboard 實作](https://github.com/cjpais/Handy/blob/main/src-tauri/src/clipboard.rs)

## 剪貼簿需求與測試界線

使用者已明確要求：正常聽寫有最終文字時，以最終文字取代剪貼簿，確認原安全目標後只貼一次；即使回填未確認仍保留供手動 ⌘V。取消或失敗且沒有結果時不更動剪貼簿。不讀取、備份或還原舊內容，不增加設定；寫入後偵測到新複製時停止貼上，不覆蓋新資料。

只唯讀查過 general pasteboard 是否為空，結果為非空，沒有讀取其資料 bytes。這個產品需求不授權測試覆寫目前 general pasteboard，因此真實 Cmd+V 不執行；先以自建 named pasteboard 及合成資料驗證結果保留和 changeCount 失效。先前備份還原策略與要求本人準備 marker 的流程均已取消。

工作區已改為最終結果先寫入剪貼簿，再驗證目標及派送一次 Cmd+V；已安裝 0.1.3 未替換。前端新提示通過 npm run check 與 npm run build，零錯誤零警告。核心及隔離 Release 證據如下；不將合成派送或 named pasteboard 當成真 general Cmd+V 成功。

## 本輪交付與驗收結果

- 工作區已完成最終結果保留、單次 Cmd+V、較新複製失效、焦點與敏感欄位防護，以及不含內容的分階段結果提示；沒有正式 OS 診斷日誌。
- SOL high 回報 Cargo fmt、check、35 項測試、Clippy，以及 named pasteboard、合成原生回歸全通過。前端正式建置另通過。
- 隔離 Electron 45.6.1 的 Release 副本使用同一快捷鍵 handler、HUD、pipeline、epoch 與完成收尾，假錄音／辨識不碰麥克風或 API。named 情境用 Electron 輸入 API 模擬對端延遲取用，確認 DOM、AX 真值一致、各一次 beforeinput/input、零 Return、Tab 或表單送出。取消、換焦、密碼欄位和對端不變更的情境也通過。
- 實際 Unicode 鍵盤事件對照在保留正式事件標記後也成功，並未重現私人聊天框的失敗。不能宣稱已找到兩個聊天框的唯一根因。
- 成功派送當下的輸入來源為 ABC；真 general Cmd+V、注音組字及兩個實際聊天框仍未驗證。剪貼簿最後檢查與目標取用存在非原子競態，無法保證撤回排隊後的事件。
- 收尾唯讀驗證已安裝 App 的執行檔 SHA-256 仍與本文件開頭一致，codesign --verify --deep --strict 通過。沒有打包或安裝新版本，也未變更授權、輸入法或目前系統剪貼簿。

細節與可重跑入口見 [正式流程原生報告](release-pipeline-diagnosis-native.md)。目前不需要本人再切權限、準備 marker 或重做同一段聽寫；若接續真實 Cmd+V 驗收，仍需提供不含私人資料的 general pasteboard 測試環境，或另行明確授權一次合成覆寫。工作區修正尚未取代已授權 0.1.3，不可將此輪隔離結果視為已裝版修復成功。

## 後續 0.1.4 單次授權實測

後續任務已獲本人明確授權一次系統剪貼簿覆寫，唯一執行者 SOL high 已使用該次授權；這取代前述該輪「未獲 general 寫入授權」的現況。0.1.4 已打包，隔離 Electron 45.6.1 在注音來源下收到一次真正 Cmd+V，paste、beforeinput、input 各一次，DOM 精確相符且無送出，合成結果留在剪貼簿。原生確認仍因焦點驗證原因碼 7 回 FillUnconfirmed，整體測試 exit 1，不能視為整體回填驗收通過。沒有重跑或替換已授權 0.1.3，收尾再次核對其版本與 hash 未變。詳細內容見 [0.1.4 交付紀錄](release-0.1.4.md)。

## 後續執行中副本與監看分支

修正版 0.1.4 收尾時，唯讀發現 `/Applications/Murmur.app` 已是 0.1.4，PID 99017，執行檔 SHA-256 `dcfe33b3d5e641895fba6777300722b2263abffc8aaf6a45da9ed774168802e7`。這與先前「已裝 0.1.3 未變」的觀測是不同時間點。主工作者、SOL 與協調者均未執行安裝，來源未確認；依協調者指示保留現況，不回復或重啟。

以 PID 呼叫 Security API 的 `SecCodeCopyGuestWithAttributes`、`SecCodeCheckValidity`、`SecCodeCopyStaticCode` 與 `SecCodeCopySigningInformation` 均成功，identifier 為 `com.colosscious.murmur`、執行路徑為 `/Applications/Murmur.app/Contents/MacOS/murmur`、CDHash 為 `59dc4506f897866d233cb971046569d9147c2c8f`，與磁碟及 repo 內修正版包一致；這是程式身分證據，不代表已獲所有 TCC 權限。

使用者新回報為 `Could not watch the field for changes. The result is on the clipboard.`。前半句對應原生 `FillWatch` 碼 6；派送後的該錯誤會被轉成 `FillUnconfirmed`，因此這個完整提示符合送前拒絕、結果已寫入剪貼簿的分支，不是先前派送後焦點碼 7。監看註冊及 event tap 子條件交由原生隔離診斷釐清，不用工作程序的 AX 權限推論 App 權限。

唯讀 `tccd` 非內容日誌亦提供同程序證據：PID 99017 的 Accessibility preflight 在 18:11:32 因既有 code requirement 不符回 `authValue=0`，後續 18:11:43、18:12:18、18:12:24 的同程序查詢已回 `authValue=2`（msgID 99017.7、99017.9、99017.10）。不能再把啟動初期拒絕當成後續狀態，也不能把它推成 ListenEvent 或 PostEvent 已獲允許；本次篩選沒有這兩項的匹配結果。沒有讀寫 TCC 資料庫或變更授權。私有 entitlement 的系統警示不構成要求 App 加入該私有權限的依據。

## 0.1.5 待發診斷版收尾

原生監看分支已細分而未放寬守衛。35 項 Rust 測試、原生合成回歸、完整打包、驗簽與 DMG 比對通過；同欄位通知的修正版 Electron 成功發生於 ABC 來源，0.1.5 本身的 named 嘗試受前景預檢限制。沒有再次使用已耗盡的真貼上授權。0.1.5 App 執行檔 SHA-256 為 `0fdd83f0e0dec6c6c457a6686c448dfb7880b4e58eb1fdc0cffb1ca93517b295`，DMG 為 `8bee86a6cb93b6c63c299ef453c6a4f2b9aaa1ee184ae377f05d14ad31e4686e`。

收尾再次唯讀核對 `/Applications/Murmur.app` 仍是 0.1.4，執行檔 SHA-256 仍為 `dcfe33b3d5e641895fba6777300722b2263abffc8aaf6a45da9ed774168802e7`。沒有安裝、重簽、重啟或變更權限；使用者碼 6 的具體子原因仍待新細分訊息，不能把隔離測試當成此案例已修復。詳見 [0.1.5 發行驗證](release-0.1.5.md)。
