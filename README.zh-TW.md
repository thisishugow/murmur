# Murmur

[English](README.md) | [繁體中文](README.zh-TW.md)

Murmur 是 **Colosscious** 開發的 macOS 選單列聽寫 App，以 Rust、Tauri 2、Svelte 與 TypeScript 打造。聽寫的文字會回填到原本的輸入欄位，不會自動送出訊息。

> 本文件為繁體中文版，英文版 [README.md](README.md) 為主要版本；兩者內容若有出入，以英文版為準。

## 狀態

目前最新的本機安裝包為 **0.1.10**。它移除錄音提示外多出的一圈灰色框線（僅關閉該視窗的系統原生陰影；見 [0.1.10 驗證紀錄](docs/release-0.1.10.md)），在 0.1.9 之上；0.1.9 新增可選擇錄音提示出現的位置（見下），在 0.1.8 之上；0.1.8 新增錄音時將電腦靜音；0.1.7 以較精簡的安全檢查，取代 0.1.6 在貼上前對文字、選取範圍與座標的檢查；詳見 [CHANGELOG](CHANGELOG.md)、[0.1.9 驗證紀錄](docs/release-0.1.9.md)、[0.1.8 驗證紀錄](docs/release-0.1.8.md)與 [0.1.7 驗證紀錄](docs/release-0.1.7.md)。已在真實的 Electron 視窗中驗證；另有使用者回報，在 Orca 輸入框連續進行約五次真實聽寫，文字都正常插入（確切次數不明，屬使用者回報，並非儀器化測試）。長期穩定性與其他編輯器尚未確認。

## 安裝與使用

開啟本機建置的 `Murmur.app` 或 Apple Silicon 版 DMG。在「設定」中加入你的 OpenAI API Key；金鑰存放在 macOS 鑰匙圈（Keychain），不會寫進設定檔，也不會交給前端。請允許「麥克風」與「輔助使用」權限，再按「**重新檢查**」。

本機安裝包僅使用 ad-hoc 簽署，未經公證（notarization）。更新後，輔助使用的授權可能失效：若 App 顯示「未允許」，請先在系統設定中移除舊的項目，再重新加入已安裝的 App。系統設定裡同名的開關不代表正在執行的 App 真的有權限。聽寫與語音指令都不需要 ListenEvent 監控權限。

將游標放在可編輯的欄位，按住 **Control + Option + Space** 說話，放開後開始轉錄。「設定」也支援按鍵切換、選擇麥克風，以及直接錄製快捷鍵。更換快捷鍵時，請按下一個修飾鍵加一個主鍵，再放開所有按鍵；按 Esc 或切換到其他視窗會取消錄製。按 **Esc** 可取消聽寫。單次錄音最長 120 秒。

完成的文字會取代剪貼簿內容，並保留供你手動貼上。只有在輔助使用與鍵盤權限可用、仍在同一個 App 與同一個焦點欄位、該欄位不是密碼欄位，且剪貼簿仍是這次的結果時，Murmur 才會送出**一次原生貼上**。貼上不需要取得欄位文字、選取範圍或座標，因為 Chromium 與 Electron 回報這些資訊並不可靠。Murmur 絕不會按下 Return，也不會重複貼上。如果無法確認欄位已收到貼上，Murmur 會告知，並讓結果留在剪貼簿；手動貼上前請先檢查欄位內容，以免重複。

## 錄音提示位置

顯示錄音、轉錄與結果的提示，可放在左上、右上、左下、右下或下方中間（預設），不必擋住 Orca 這類 App 的輸入框。在設定頁麥克風下方的「錄音提示位置」選擇：選了立即套用並儲存（不需按儲存），並在新位置短暫顯示預覽。位置以主螢幕的可用區域計算，避開選單列、瀏海與 Dock，邊距 16 pt。提示不會搶走焦點。

## 錄音時靜音

預設在錄音期間將目前的預設輸出裝置靜音，錄音一結束立刻恢復（放開快捷鍵、切換停止、Esc、錯誤、太短或無聲、120 秒上限、結束 App），不等轉錄完成。只使用公開的 CoreAudio 靜音屬性，不改音量；原本就靜音的不會動，錄音中自己解除靜音也不會再被更動。不支援靜音的輸出（例如 DisplayPort 螢幕喇叭）會略過，錄音照常。錄音中切換預設輸出裝置時，只恢復原本被靜音的那一個。閃退後，下次啟動會依 App 資料目錄中的 `muted-output` 恢復該裝置。可在「設定」以「錄音時將電腦靜音」關閉；修改從下一次錄音起生效。

## 功能

- 原文（忠實轉寫）、智慧整理，以及對選取文字下語音指令的編輯指令。
- 個人字典提示詞與 App 名稱，供智慧整理與編輯指令參考。
- 介面支援英文、繁體中文，或跟隨系統。
- 不搶焦點的狀態浮層、可選擇開啟的文字歷史、本機用量統計、明確的重試，以及可選擇開啟的登入時啟動。
- 預設轉錄模型為 `whisper-1`；可選的 `gpt-transcribe` 預覽會在錄音結束後才逐步顯示，並非即時串流麥克風音訊。
- 智慧整理與編輯指令透過 Responses 使用 `gpt-6-luna`，並設定 `store: false`。帳號權限與選用模型的品質，尚未全部端到端驗證。

## 隱私

錄音只保留在記憶體中。失敗的錄音可能保留下來，供你明確要求重試；取消、開始新錄音或結束 App 時會清除。取消無法收回 API 已經收到的資料。只有使用者觸發的聽寫才會發出 API 請求，沒有背景錄音，也沒有遙測。

Murmur 不會讀取、備份或還原剪貼簿內容。取消，或失敗而沒有最終文字時，剪貼簿維持不變。若之後有新的複製動作，待處理的插入會被取消，且不會覆蓋新資料。貼上之後，Murmur 會在本機讀取焦點欄位的文字，只用來判斷要顯示的訊息，不會儲存或傳送。重試成功時會更新剪貼簿，但絕不會自動插入舊的目標欄位。

智慧整理會傳送逐字稿、字典與 App 名稱；編輯指令另外會傳送你明確選取的文字。歷史預設關閉，開啟後最多保留 100 筆，關閉時會移除。設定與歷史存放在 App 的 Application Support 目錄中，檔案權限為 `0600`。用量統計的是 API 嘗試次數、錄音秒數與輸出字元數，不是帳單金額。

## 開發

需要 macOS、Xcode 命令列工具、Rust stable 與 Node.js 20.19+。已驗證的本機工具鏈為 Homebrew 安裝的 Rust/Cargo 1.100.1。

```sh
npm ci
npm run tauri dev
```

```sh
npm run check
cargo test --manifest-path src-tauri/Cargo.toml
cargo clippy --manifest-path src-tauri/Cargo.toml --all-targets -- -D warnings
PATH=/usr/bin:$PATH APPLE_SIGNING_IDENTITY=- npm run tauri build
```

`APPLE_SIGNING_IDENTITY=-` 會以 ad-hoc 方式簽署整個 bundle；沒有設定時，Tauri 只會留下連結器產生的可執行檔簽章，`codesign --verify --deep --strict` 會失敗。

原生貼上防護測試（使用合成的 AX，不需要在前景操作）：

```sh
xcrun clang -fobjc-arc -fblocks -Wall -Wextra -Werror -framework AppKit -framework ApplicationServices \
  -framework Carbon -framework CoreGraphics -framework AVFoundation -framework Security \
  src-tauri/native/tests/paste-guard-fixture.m src-tauri/native/pasteboard.m -o /tmp/murmur-paste-guard && /tmp/murmur-paste-guard
```

`paste-probe.m` 與 `electron-paste-harness.cjs` 會在測試用的 Electron 視窗中，以真實的 Cmd+V 驅動正式版的原生程式碼。它們會佔用前景並寫入剪貼簿，請在你閒置時才執行。

產出位置：`src-tauri/target/release/bundle/macos/Murmur.app`，以及 `src-tauri/target/release/bundle/dmg/` 下的 DMG。建置產物與本機安裝紀錄已排除在 Git 之外。原生測試可能需要前景存取與相關權限；請勿在無人看管時，對私人欄位執行。

## 限制與驗證依據

Chromium 與 Electron 會在需要時才建立無障礙樹；Murmur 以 `AXManualAccessibility` 喚醒它，冷啟動的 App 可能需要約 2 秒才找得到焦點欄位。如果無法判定焦點，或錄音期間欄位被替換，就不會貼上，結果會留在剪貼簿。切換到其他視窗再回到同一個欄位仍會貼上，錄音期間對文字的編輯也不會阻擋貼上。跨行程檢查與事件傳遞並非原子操作。

0.1.8 的錄音靜音有自動測試，並在內建喇叭實機驗證（含強制結束後重啟復原）；AirPods、其他藍牙與外接輸出未驗證（見 [0.1.8 驗證紀錄](docs/release-0.1.8.md)）。0.1.7 安裝包通過 36 項 Rust 測試、143 項合成防護檢查與建置檢查，並在真實的 Electron 視窗中完成 114 輪測試。Orca 的結果來自使用者回報的約五次真實聽寫（2026-12-19），不能證明長期穩定。智慧整理、對選取文字的語音指令、輸入法（IME）組字，以及其他編輯器仍未測試。開機登入、所有裝置、選用模型品質與其他編輯器的驗證仍不完整。Developer ID 簽署、公證與跨 Mac 發行尚未完成。

參見[發行驗證紀錄](docs/release-0.1.7.md)與[安全審查](docs/security-review.md)。

## 授權

[MIT](LICENSE)。Copyright © 2026 Colosscious。
