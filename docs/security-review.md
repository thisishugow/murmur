# macOS 原生橋接與音訊安全審閱

## 焦點與自動回填

0.1.0 的回填守衛會拒絕欠缺 subrole 的欄位。獨立 AppKit fixture 的標準 `NSTextView` 回報 `AXTextArea` 和空 subrole，直接呼叫原生選取文字 setter 確認合成文字只插入一次。測試的 `NSSecureTextField` 回報 `AXSecureTextField`。實際舊版 Murmur 顯示輔助使用已允許，錄音完成後進入手動複製狀態，但該版本的提示無法區分擷取、驗證或寫入失敗。[AppKit fixture](../src-tauri/native/tests/appkit-fixture.m)

0.1.1 接受明確未提供的 subrole 及 `AXUnknown`，並檢查安全輸入狀態、受保護的 AX 內容及安全欄位 subrole。網頁的 `AXGroup` 另須證明自身是可編輯根節點。介面的權限狀態、擷取及最終寫入都在同一個 Murmur 程序即時查詢輔助使用權限。HUD 透過 `orderFrontRegardless` 顯示於不可成為 key window 的原生視窗。[原生橋接](../src-tauri/native/macos.m)、[Rust 狀態機](../src-tauri/src/lib.rs)

回填須成功訂閱前景 App 與目標 App 的焦點通知。選區與值通知均訂閱成功時直接使用 AX 監視。若目標明確不支援其中一種通知，已獲授權的唯讀輸入監視可補足使用者操作的失效訊號。這條路徑只辨識原聽寫快捷鍵與會讓目標失效的其他按鍵或滑鼠事件，沒有保存或記錄這些事件。無法建立監視時保留結果供手動複製。失效時立即釋放欄位快照。80 ms 定時查詢補充通知，最終寫入前重新驗證前景 PID、焦點元素、role、subrole、選區及欄位值。[原生橋接](../src-tauri/native/macos.m)、[Apple AXObserverAddNotification](https://developer.apple.com/documentation/applicationservices/1462089-axobserveraddnotification)

語音指令模式還須在讀取選取文字前後完成重驗，並確認該文字吻合原始選區。已發行 0.1.3 會在寫入前選定唯一途徑：原生欄位對保留的 AX 元素送出一次 `AXSelectedText`；辨識到 Chrome／Electron 且位於同 PID 的 AXWebArea 時使用單組 PID 定向 Unicode 文字事件，不在失敗後切換路徑重送。網頁路徑要求完整欄位真值確認及外部操作監視，原有多行需文字標記分段重組與數字選區相符，無法驗證的選區先拒絕；指定 PID 仍不能使焦點檢查與事件送達成為原子交易，已排入佇列的事件無法撤回，詳見 [最新回填診斷](insertion-diagnosis-native.md)。送出後在背景讀回欄位值；原生 AX 路徑另核對選區。只有整欄值符合預期、確認到實際文字改變且仍通過該路徑的焦點與操作監視條件時，才回報完成寫入。讀回逾時、內容異常、取消或焦點變動時結束確認，沒有第二次寫入。目標 App 會自行提供 AX 屬性與通知，最後一次驗證與寫入之間仍可能改變焦點或選區，兩者沒有跨程序原子保證。未成功回填或無法確認時，介面顯示固定原因及可複製結果，原因不含欄位內容或轉錄。該版本剪貼簿僅在使用者手動複製時寫入，可能經由 macOS 通用剪貼簿同步。[Apple AX 屬性讀取](https://developer.apple.com/documentation/applicationservices/1462085-axuielementcopyattributevalue)、[Apple AX 屬性寫入](https://developer.apple.com/documentation/applicationservices/1460434-axuielementsetattributevalue)、[Apple NSPasteboard](https://developer.apple.com/documentation/appkit/nspasteboard)

## 剪貼簿與焦點確認修正

依最新產品要求，工作區改為最終結果寫入剪貼簿並保留，不讀取、備份或還原原有內容。取消或處理失敗且沒有最終結果時不寫入；重試成功也寫入結果，但不回填原位置。自動回填只派送一次 PID 定向 Cmd+V，派送前重新確認安全目標、選區、原值、組字及按鍵狀態，並確認剪貼簿 changeCount 與本次擁有權。偵測到新複製時停止，不能覆蓋新資料；讀回未確認時也不改走其他方法重送。

剪貼簿、焦點及目標 App 取用事件分屬不同程序；最後檢查與目標處理 Cmd+V 之間沒有原子交易。changeCount 可偵測已發生的變更，不能宣稱能撤回已排隊事件或完全排除派送後的競態。未驗證的跨程序行為須保留為限制，不以 named pasteboard 測試取代真系統貼上驗收。前一輪未讀寫使用者 general pasteboard；後續 0.1.4 任務在本人單次授權下，用合成字串覆寫一次並驗證真正貼上，未讀取或還原原內容。兩輪均不錄音、不發 API，不替換已授權 0.1.3。最新範圍見 [授權後驗收](installed-0.1.3-validation.md) 、[正式流程回歸](release-pipeline-diagnosis-native.md) 與 [單次真貼上結果](release-0.1.4.md)。

0.1.4 焦點修正版在派送後遇到原 AX 欄位的焦點通知時，會重新驗證前景與實際焦點，並使用通知版本排除在途的舊讀回。派送前守衛不變；不同 AX 身分、真失焦或沒有預期文字都不能回報成功。原生合成回歸涵蓋同外觀換欄位及舊通知，並確認不讀其他欄位、不重送。隔離 Electron 的修前注音與修後 ABC 成功不是完全相同條件的 A/B。

0.1.5 將先前統一的監看失敗分成 AX 建立、各通知訂閱、事件監看預檢、tap/source/啟用狀態及前景監看，保留原有拒絕條件，不自動要求權限。此案例能證實碼 6 發生於派送前，仍不能反推出哪個子條件；新版只是讓後續訊息可辨識。0.1.5 的原生分支回歸通過，但 Electron named 嘗試在前景預檢停止。本輪沒有再次讀寫系統剪貼簿或安裝；已裝副本另由唯讀觀測確認為 0.1.4，來源未確認且保持不動。[0.1.5 證據與限制](release-0.1.5.md)

## 快捷鍵錄製與雙語

快捷鍵錄製啟用時，Murmur 暫停原本的全域聽寫快捷鍵，在設定視窗本身攔截按鍵、放開及修飾鍵事件。原生 AppKit 攔截會阻止這些按鍵送進一般的應用程式選單及 WebView 事件流程。Tao 會直接送出仍帶 Command 的主鍵放開事件給焦點視窗。錄製期間原生橋接也在該視窗攔截這些事件，並在放鍵事件缺失時檢查已觀察到的按鍵狀態。候選只含可由全域快捷鍵解析的實體鍵碼。Esc、焦點離開或收起視窗會取消。候選完成和取消都等相關按鍵放開再恢復原快捷鍵。設定儲存時先註冊新組合，新組合註冊失敗時保留舊組合。AppKit 在巢狀選單或拖曳追蹤迴圈中處理的事件有自己的分派規則。[按鍵錄製橋接](../src-tauri/native/shortcut.m)、[Apple NSEvent 本機監視](https://developer.apple.com/documentation/appkit/nsevent/addlocalmonitorforevents%28matching%3Ahandler%3A%29)

介面語言預設依 macOS 偏好順序選擇繁中或英文，也可在設定固定選擇。後端以相同訊息識別碼重新呈現各視窗的進度、錯誤和選單列選單。辨識與潤稿的 API 提示維持既有語言策略。macOS 麥克風授權提示使用套件內的 `InfoPlist.strings`，由系統選擇其語系。[後端翻譯](../src-tauri/src/i18n.rs)、[狀態機](../src-tauri/src/lib.rs)

## 錄音、取消與重試

錄音執行緒持有 120 秒截止時間，每至多 100 ms 檢查裝置錯誤及取消訊號。麥克風初始化有五秒就緒期限。工作執行緒啟動串流前檢查期限和取消狀態，並在編碼或回報錯誤前釋放串流。裝置初始化與編碼在背景執行，主執行緒可繼續處理焦點及快捷鍵事件。[錄音實作](../src-tauri/src/audio.rs)

取消會中止待處理任務並撤銷工作階段。錄音、API 或回填結果即使已排入主執行緒也會檢查該階段是否仍有效。Esc 僅於錄音、辨識或潤稿期間作為全域快捷鍵註冊。取消可終止本機等待，已接收請求的服務仍可能繼續處理。API 嘗試次數與送辨識的音訊秒數在本機累計，失敗和取消時也會嘗試保存，寫入失敗會顯示於狀態並保留記憶體中的用量。[狀態機](../src-tauri/src/lib.rs)、[儲存實作](../src-tauri/src/storage.rs)

未完成的串流預覽會在錯誤時清除。辨識成功後釋放 WAV。潤稿失敗時保留完整轉錄供複製和重試，重試只送出仍待完成的階段，完成後由使用者複製。WAV 與樣本不寫磁碟，樣本數在擷取與編碼前皆有限制，與 HTTP 請求共用的 WAV 會在最後持有者釋放時清除。作業系統、音訊和網路框架內部副本的生命週期由各框架管理。[狀態機](../src-tauri/src/lib.rs)、[錄音實作](../src-tauri/src/audio.rs)、[API 實作](../src-tauri/src/api.rs)

## Keychain 與資料儲存

API key 存入 macOS 登入鑰匙圈並使用其預設存取控制。本機套件採 ad-hoc 簽署，這個版本未啟用資料保護 Keychain。原生橋接以明確長度移交 key bytes，並清除程式可控制的副本。Keychain、HTTP 與 TLS 框架管理其內部副本。請求送到固定的 OpenAI HTTPS 端點，停用轉址與代理，介面只顯示預先定義的 API 錯誤訊息。[原生橋接](../src-tauri/native/macos.m)、[API 實作](../src-tauri/src/api.rs)、[Apple TN3137](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains)

歷史預設不落地。啟用後最多保存最近 100 筆，設定及用量透過權限為 `0600` 的獨立暫存檔原子替換。讀取損壞的設定時保留原檔，後續用量寫入也保留原檔，直到使用者明確儲存設定。[儲存實作](../src-tauri/src/storage.rs)、[狀態機](../src-tauri/src/lib.rs)

## 先前版本的隔離驗證

以下為歷次原生橋接驗證，不代表新剪貼簿流程或已安裝 App 的完整回填已通過。

隔離 AppKit 合成事件驗證 ⌘J、⌘S、⌃J 的兩種放鍵順序，也驗證快捷鍵錄製停止後選單恢復。原生讀回 fixture 以合成 AX 傳輸驅動正式的確認程式，覆蓋回傳成功卻未修改、延遲寫入、單次寫入確認、非預期值、取消和焦點變動。獨立 Chromium fixture 也可重現 CDP 回傳成功但編輯器攔下輸入，及回覆後才更新 DOM。

獨立 Chromium profile 驗證一般 `contenteditable` 在瀏覽器 AX tree 為 editable generic，明確的 ARIA textbox 及 textarea 為 editable textbox。三個欄位均通過 CDP `Input.insertText` 的單次合成插入及無 Return 事件檢查。Chromium 原始碼的 macOS setter 會發出 `kReplaceSelectedText`。CDP 測試涵蓋瀏覽器的選區及插入語義，實際 Orca 的跨程序 AX setter 仍待驗收。[Chromium fixture](../src-tauri/native/tests/contenteditable-fixture.mjs)、[Chromium macOS AX setter](https://chromium.googlesource.com/chromium/src/+/HEAD/ui/accessibility/platform/ax_platform_node_cocoa.mm)

執行下列指令可建置獨立 AppKit fixture 與跨程序探針。探針使用與正式版相同的橋接程式，只允許寫入獨立 bundle ID 的已知合成欄位。早期執行時工作程序缺少輔助使用權限，跨程序探針曾以代碼 `77` 跳過；後續已獲授權環境的實測另見回填診斷，不能用探針權限推論已安裝 App 權限。現有授權允許執行探針時，可先開啟指令顯示的 fixture 並加上 `--window`，再從終端執行其探針，三秒內把焦點放回 fixture 的文字末端。加上 `--expect-change` 可於擷取後在 fixture 內改變選區，驗證寫入沒有發生。正式版不包含探針。[fixture 建置腳本](../src-tauri/native/tests/build-fixtures.sh)、[跨程序探針](../src-tauri/native/tests/cross-process-probe.m)

```sh
sh src-tauri/native/tests/build-fixtures.sh
node --experimental-websocket src-tauri/native/tests/contenteditable-fixture.mjs
```

35 支 Rust 測試使用合成樣本、事件、回應及暫存設定，全部通過。最終 Cargo 格式、編譯、Clippy 警告、Objective-C 檢查、Tauri 建置、`codesign` 及 `hdiutil verify` 均通過。macOS arm64 套件採 ad-hoc 簽署，未經 Apple 公證。套件內的兩份麥克風用途字串皆通過 plist 驗證，Foundation 把 zh-TW、zh-HK、zh-MO 配對為 zh-Hant，en-US 配對為 en。實機麥克風、Keychain、OpenAI 帳戶權限、原生快捷鍵錄製及跨 App 回填由整合驗收確認。[Tauri 的 ad-hoc 簽署說明](https://v2.tauri.app/distribute/sign/macos/#ad-hoc-signing)
