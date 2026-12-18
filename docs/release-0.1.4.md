# Murmur 0.1.4 發行驗證

0.1.4 修正版的 npm、npm lockfile、Cargo、Cargo lockfile 與 Tauri 版本均為 0.1.4。Apple Silicon 套件沿用 ad-hoc 簽署，未公證。執行檔的 bundle ID 為 `com.colosscious.murmur`，CDHash 為 `59dc4506f897866d233cb971046569d9147c2c8f`。

`bundle/macos/Murmur.app` 是新版重建會沿用的路徑。0.1.5 建置也清除了通用 DMG 輸出目錄。下表保留 0.1.4 修正版當時的 DMG 雜湊與驗證結果，仍可取用的修正版產物是封存 App。[0.1.5 監看診斷與產物](release-0.1.5.md)

| 產物（相對於 `src-tauri/target/release/bundle`） | SHA-256 |
| --- | --- |
| `archive-0.1.4/Murmur.app/Contents/MacOS/murmur` | `dcfe33b3d5e641895fba6777300722b2263abffc8aaf6a45da9ed774168802e7` |
| `dmg/Murmur_0.1.4_aarch64.dmg`（歷史驗證） | `5a0fb5511ba7af8f677fba191933d8741aed0ee476bb37225a6d0cc635853fb7` |

Cargo fmt、check、35 項測試、Clippy、Svelte 檢查與 Tauri 完整打包均通過。`codesign --verify --deep --strict` 與 `hdiutil verify` 均通過。唯讀掛載 DMG 後，映像內的 App 與獨立 App 的六個檔案內容一致，兩份都通過簽章驗證。正式執行檔沒有獨立測試入口或一次性剪貼簿旗標。這輪包裝與驗證的寫入路徑限於 repo 和測試暫存目錄。協調者另發現 `/Applications` 中的執行檔已變成修正版 hash，安裝來源不在本輪驗證範圍。

0.1.4 保留最後成功結果於剪貼簿。送出前會檢查原欄位、安全輸入與剪貼簿擁有權，符合條件才派送一組 Cmd+V。沒有自動送出，也不會在結果不明時重試貼上。剪貼簿的最後一次擁有權檢查、系統事件派送與目標取用是分開的操作，無法合併為原子操作。[回填設計與先前回歸](release-pipeline-diagnosis-native.md)

## 修正版隔離回歸

獨立 Release 測試副本以固定字串取代錄音與 API，保留正式快捷鍵按下與釋放處理、HUD、epoch、結果收尾及原生回填路徑。`named` 只使用命名剪貼簿。驅動核對按鍵組合並以 Electron 文字輸入 API 模擬對端取用，使用跨程序 AX 讀回原欄位。這輪沒有建立新的單次授權記錄、讀寫 general pasteboard 或派送真 Cmd+V。[準備腳本](../src-tauri/native/tests/prepare-release-fixture.py) · [Electron 驅動](../src-tauri/native/tests/release-pipeline-fixture.cjs)

修正前在注音輸入來源重現 `ax-focus-notification 1` 後緊接原因碼 7。修正後，Electron 45.6.1 在 ABC 輸入來源測得同樣的原欄位通知，隨後確認成功。合成 DOM 值精確相符，`beforeinput` 與 `input` 各一筆，`paste`、Return、Tab 和表單送出均為零。派送前換欄位的案例也通過，留下 named 剪貼簿結果且零派送。原生 fixture 另驗證派送後確實失焦、外觀相同但 AX 身分不同且伴隨舊通知、沒有收到輸入等情境，皆沒有重送。[完整定位與測試界線](release-pipeline-diagnosis-native.md#014-原因碼-7-的定位與修正)

部分隔離嘗試在派送前因 AX 前景檢查（fixture exit 90）、無可用擷取目標（2）或外部輸入守衛（12）被拒絕。取消與密碼欄位案例通過。Electron 的未輸入案例被前景或外部輸入守衛提前擋下，未跑到事後逾時，該分支由原生合成 fixture 驗過。

```sh
python3 src-tauri/native/tests/prepare-release-fixture.py

# 使用前一指令輸出的 fixture-executable 與獨立 Electron 45.6.1 執行檔。
export MURMUR_FIXTURE_EXECUTABLE=/absolute/path/to/fixture/target/release/murmur
electron=/absolute/path/to/Electron.app/Contents/MacOS/Electron
MURMUR_FIXTURE_CASE=named "$electron" "$PWD/src-tauri/native/tests/release-pipeline-fixture.cjs"
```

## 上輪單次真貼上實測

上輪對應修正前 0.1.4。該版 App 執行檔 SHA-256 是 `ef404dcb7c7eaa499cc2c28e681e1eb0fb60962a392ac6af0ddf80a6971fd0c0`，DMG SHA-256 是 `cd89344a606f47b3254e61091d235bf6e75b965136fda6cbe3cca45c2e9ccab8`，CDHash 是 `dc69f8f87108a3a2059dcdca9d9df94ac7c5437f`。真貼上由當時的臨時 Release 測試副本執行。這筆結果不適用於本頁頂端的新產物。

隔離 Electron 45.6.1 的純前置檢查 exit 0，欄位為空，沒有寫入剪貼簿、消耗記錄或編輯事件。測試副本回報 AX、Event Listen 和 Event Post 均可用，這筆查詢只反映測試副本。真正派送當下的輸入來源是 `com.biggo.inputmethod.0c.Bopomofo`。

| 項目 | 實測結果 |
| --- | --- |
| 一次性授權 | 已消耗。開始寫入前以排他方式建立 `0600` 記錄，成功覆寫系統剪貼簿一次，沒有重跑。 |
| 原生事件與 DOM | 指定的 Electron PID 收到一組真正的 Cmd+V。一筆可信 `paste`、一筆 `beforeinput`、一筆 `input`，兩個編輯事件皆標示 `insertFromPaste`。DOM 精確等於 `Murmur 貼上測試`，零 Return、Tab 或表單送出，其他欄位與建議文字維持原樣。 |
| 剪貼簿 | 擁有權仍符合本次的版本及標記，僅讀取本次寫入的項目，確認合成結果仍保留。舊內容未讀取或還原。 |
| Murmur 原生確認 | 送出後回 `FillUnconfirmed`。原生階段原因碼 `7` 表示焦點驗證中止。現有階段訊號無法區分是前景、焦點元素的瞬間變化還是 AX 通知導致。電子測試的真值與事件檢查已通過，整體驗收仍因原生確認回報未確認而 exit 1。 |

同批 named smoke 也得到正確 DOM，但原生讀回同樣因焦點驗證中止。單次實測證實專用 Electron 欄位在注音輸入來源下接收了真貼上。修正版以隔離測試驗證同一原欄位的 AX 焦點通知，不把上輪的真貼上結果當成修正版驗收。私人聊天欄位與正式安裝版均未參與兩輪測試。
