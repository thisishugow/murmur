# Murmur 網頁欄位回填診斷

## 已安裝 0.1.2 的提示

輔助使用恢復為 Allowed 後，使用者在 Orca 看到 `Could not confirm the text was inserted. Check the field before pasting.`。畫面的灰字與 `Tab` 可能是編輯器建議，不能據此判定欄位真值。這條訊息對應 `FillUnconfirmed`。舊版在 `AXSelectedText` setter 回傳成功後，最多等一秒讀取 `AXValue` 和 `AXSelectedTextRange`。整欄文字須等於預期的新值，且游標須在插入末端或選取新文字。setter 成功卻沒有寫入、讀回缺失或讀回與預期不同，都可能得到相同提示。舊版的 HUD 無法再細分這些情形。[原生橋接](../src-tauri/native/macos.m) · [Rust 訊息映射](../src-tauri/src/native.rs)

## 已分開重現的問題

- **AX setter 接受後沒有輸入。** Chrome 159.0.8154.112 的獨立 profile 使用新的合成頁面和真正的跨程序 macOS AX。ARIA `textbox` 與 `textarea` 的 setter 之後，原生橋接回 `FillUnconfirmed`。`AXValue`、DOM 真值與游標都維持原樣，`beforeinput` 和 `input` 均為零。同一原生 setter 在獨立 AppKit 程序的 `NSTextView` 確認寫入一次。[跨程序 fixture](../src-tauri/native/tests/cross-process-probe.m)
- **多行的游標座標與完整值可能不同。** 單次 PID 定向的 Unicode 鍵盤輸入在三類合成網頁欄位皆插入 `前🙂\n後é`。兩類 `contenteditable` 的完整 AX 與 DOM 值都有換行，UTF-16 長度為 22，游標卻回報 21。`textarea` 的完整值與游標均為 22。舊版的回填後選區條件會拒絕前兩種已驗證的結果。[Chromium fixture](../src-tauri/native/tests/contenteditable-fixture.mjs)
- **長內容的 AX 值可能截斷。** 早期測試曾送出 4096 個 CJK 字元，Chrome 的 DOM 收到完整文字，但 AX 值不足以驗證。Chromium 原始碼對一般 AX 字串屬性有 10,000 UTF-8 bytes 的上限。工作區版本在送出前就檢查整欄預期值的上限。[Chromium AX 字串上限](https://chromium.googlesource.com/chromium/src/+/main/third_party/blink/renderer/modules/accessibility/ax_object.cc)

另有獨立的 CDP `Input.insertText` 對照。三類合成欄位都收到實際 DOM 文字與可信編輯事件，也可重現命令回覆成功時，頁面取消輸入或稍後才更新 DOM。上述跨程序結果的輸入由 macOS AX 或 Core Graphics 傳送，CDP 只在這組測試準備合成欄位、觸發指定的焦點變化與讀回 DOM。[CDP 對照測試](../src-tauri/native/tests/contenteditable-fixture.mjs)

## 0.1.3 修正

- 在擷取時辨識 Chrome 或含有 Electron Framework 的 App，並確認焦點欄位位於同一 PID 的 `AXWebArea` 之下。符合條件時使用單組定向到該 PID 的 Unicode 鍵盤事件。其他原生路徑繼續使用 `AXSelectedText`。兩條路徑都只嘗試一次，自動回填不使用剪貼簿，也不送出 Return 或 Tab。Apple 說明框架可能忽略 Unicode 鍵盤事件的字串，因此仍須讀回確認。[Apple Core Graphics Unicode 文件](https://developer.apple.com/documentation/coregraphics/cgevent/keyboardsetunicodestring%28stringlength%3Aunicodestring%3A%29?language=objc)
- 送出前重新檢查輔助使用、焦點、欄位角色、原始完整值和選區。網頁鍵盤路徑另需 macOS 允許監看和發送鍵盤事件。非空選區須能獨立讀回 `AXSelectedText`，並與原值中預計替換的片段一致。有既有換行時，擷取和寫入前都用 AX 文字標記讀取選區前、選區中和選區後三段，只在三段重組等於整欄原值、前段與選取段的 UTF-16 長度也符合數字選區時寫入。缺少文字標記、範圍不符或無法重組就拒絕。新結果可以含 LF。原生 AX 路徑繼續驗證寫入後的選區。[原生橋接](../src-tauri/native/macos.m) · [Apple AX 參數化屬性](https://developer.apple.com/documentation/applicationservices/1461203-axuielementcopyparameterizedattr)
- Electron 45.6.1 可能把空白 `contenteditable` 的 placeholder 同時暴露成 `AXValue`、整欄文字標記內容與字數。在確認游標位於欄位起點且 `AXValue` 等於已公開的 `AXPlaceholderValue` 時，為「欄位是空的」及「真實內容剛好等於提示」各計算一個**讀回**候選。事件只送一次。讀回值須符合候選之一、不同於原提示，且提示屬性須維持原值。要插入的文字恰等於原提示時，直接在送出前拒絕。無法區分提示和實際值時，保留未確認結果供複製。合成測試中的灰色建議字串為獨立提示，沒有被串進編輯器真值，也沒有送 Tab 接受建議。[原生橋接](../src-tauri/native/macos.m) · [跨程序測試](../src-tauri/native/tests/contenteditable-fixture.mjs)
- 鍵盤事件內文最多 4096 UTF-16 單位。整欄原始值及預期值各限 9996 UTF-8 bytes，為 Chromium 的截斷行為留出最多一個 UTF-8 字元的差距。過長、內含 Tab 或其他不支援的控制字元，以及 Core Graphics 無法完整保留該事件內容，都在送出前拒絕。[原生輸入邊界](../src-tauri/native/macos.m)

| 結果 | 使用者訊息 |
| --- | --- |
| 超過文字上限、含不支援的控制字元 | 此網頁欄位無法透過單次安全輸入接收這份結果。 |
| 既有多行的原選區與真值無法相互證明，或輸入等於有歧義的提示文字 | 無法驗證欄位文字或選區。 |
| macOS 禁止發送，或無法監看目標變更 | macOS 未允許 Murmur 傳送鍵盤輸入。／無法監看欄位是否變動。 |
| 前景 App、焦點欄位、游標或內容已變 | 顯示對應的 App／欄位、選區、內容或輸入活動變更原因。 |
| 已嘗試，但未能確認整欄符合預期 | 無法確認文字已回填。手動貼上前請先查看欄位。 |

上述拒絕都保留聽寫結果供複製。Quartz 指定的是 PID，最終 AX 檢查與作業系統送達仍是兩步，無法保證兩步之間同一程序內不會切換焦點。已排入佇列的事件也無法撤回。讀回失敗時不重送。[原生橋接](../src-tauri/native/macos.m)

## 實機驗證範圍

合成 AppKit、Chrome 和 Electron 的有視窗測試使用已有權限的獨立測試程序。Electron 從官方 macOS arm64 發佈取得，ZIP 的 SHA-256 與官方 npm 套件的 `checksums.json` 相符，獨立 runtime 回報 Electron **45.6.1**、Chromium **156.0.8078.129**。測試不需向專案加依賴。沒有回填真實 Orca 聊天框，也沒有改動或重新啟動正式 Murmur，Orca 的個別編輯器仍須另行驗收。[Electron 45.6.1 發佈](https://github.com/electron/electron/releases/tag/v45.6.1) · [Electron 45.6.1 npm 套件](https://www.npmjs.com/package/electron/v/45.6.1)

- 三類合成欄位的單行結果與 emoji 都確實插入一次，各收到一筆可信 `beforeinput` 與 `input`。新結果含 LF 時，三類欄位都得到正確全文，單組鍵盤事件產生一筆 `beforeinput`、三筆 `input`，零 Return 或 Tab。
- Electron 的 ARIA `contenteditable` 與 `textarea` 已驗證在既有換行後接續寫入，`textarea` 也驗證跨越既有換行的選區替換。以獨立區塊表示換行、導致標記與數字選區不一致的 ARIA 欄位，在擷取時拒絕，原值與游標不變且零輸入事件。單行的 ARIA `textbox` 與 `textarea` 選區替換、同窗換欄位與跨 App 換焦都通過。
- 空白有提示、真實值剛好等於提示的案例均得到正確 DOM。頁面攔截其他文字時，僅一筆 `beforeinput`、零筆 `input`，原值保持不變，回報未確認。欲插入文字等於提示時零事件，回報無法驗證選區。
- Electron 實測單次 4096 UTF-16 單位與整欄 9996 UTF-8 bytes 的邊界可完整讀回。4097 UTF-16 單位、整欄 9997 UTF-8 bytes 與含 Tab 的結果均在寫入前拒絕，DOM 零編輯事件。

`sh src-tauri/native/tests/build-fixtures.sh` 會列出已建立的 AppKit fixture 與探針絕對路徑。執行 `node --experimental-websocket src-tauri/native/tests/contenteditable-fixture.mjs --native-probe "$probe_path"` 可重跑有視窗的跨程序 Chrome 回填。令 `MURMUR_FIXTURE_ELECTRON` 指向獨立官方 Electron 執行檔即可在相同的合成欄位重跑 Electron。腳本會關閉自己啟動的程序並移除臨時 profile。`MURMUR_FIXTURE_AX_BASELINE=1` 可比對舊的 AX setter，`MURMUR_FIXTURE_CASES` 可用逗號指定要重跑的案例。[fixture 建置腳本](../src-tauri/native/tests/build-fixtures.sh) · [Electron fixture](../src-tauri/native/tests/electron-fixture.cjs) · [Chromium 測試腳本](../src-tauri/native/tests/contenteditable-fixture.mjs)

第一次長時間測試觸發本機 Chrome 自己的更新排程。後續 fixture 加上 Chromium 測試採用的 `--disable-updater-scheduler`，並停用測試瀏覽器的 Crashpad。測試使用新建 profile、`about:blank` 與合成 DOM。[Chromium 測試更新排程設定](https://chromium.googlesource.com/chromium/src/+/265a116bd81903c23429c86ecc5840b73e834ca7)

## 套件驗證

0.1.3 僅建置在專案的 `src-tauri/target/release/bundle`。App 為 arm64，維持 ad-hoc 簽署，未公證。`codesign --verify --deep --strict` 與 `hdiutil verify` 通過。以唯讀方式掛載 DMG，映像內的 App 與建置的 App 檔案內容一致，映像內的 App 也通過簽章檢查。

| 產物 | SHA-256 |
| --- | --- |
| `macos/Murmur.app/Contents/MacOS/murmur` | `80f77fe1191ad136ff7a6b65ca27cfd3d3c4aa3ab18c78f02076ca506960548a` |
| `dmg/Murmur_0.1.3_aarch64.dmg` | `7bd961819a37460d98323a2c0d0971c18424bbe9225ac138483092ae7863d730` |

執行檔 CDHash 為 `8411abd8501770a411e1528eea375e5cc2d04ddb`。已安裝的 0.1.2 和現有授權未更動。
