<p align="center">
  <img src="assets/icon.svg" alt="Murmur logo" width="128">
</p>

# Murmur

[English](README.md) | [繁體中文](README.zh-TW.md)

按住快捷鍵說話，放開，文字就出現在游標所在的位置。

Murmur 是 macOS 選單列上的語音輸入小工具，使用 OpenAI 的語音轉文字 API。原生 App 和 Electron App 都能用，以 Rust、Tauri 2 和 Svelte 開發。

## 功能

- **到處都能聽寫**：文字直接填進目前的輸入框，不會替你按 Return 送出。
- **三種模式**：「原文」照你說的打，「智慧整理」修正標點、去掉贅字，「編輯指令」依你的口頭要求改寫選取的文字。
- **個人字典**：讓人名和專有名詞更容易辨識正確。
- **錄音時自動靜音**：電腦正在播放的音樂和影片不會混進錄音。
- **錄音提示可移動**：可以放在螢幕四個角落或下方中間。
- **介面語言**：繁體中文與英文。

Murmur 還在早期階段，「智慧整理」和「編輯指令」屬於實驗功能。

## 安裝

需要 Apple Silicon 的 Mac，以及 macOS 12 以上。

1. 到[最新版本](https://github.com/thisishugow/murmur/releases/latest)下載 `.dmg`。
2. 打開後，把 **Murmur** 拖進 **Applications**。
3. 開啟 Murmur。App 還沒有經過 Apple 公證，第一次會被 macOS 擋下。到「系統設定 > 隱私權與安全性」按「**強制打開**」，再確認一次就可以了。

也可以[自行建置](#開發)。

## 開始使用

1. 從選單列開啟 Murmur，在設定中填入 [OpenAI API Key](https://platform.openai.com/api-keys)。
2. 依提示允許「麥克風」和「輔助使用」權限。
3. 點一下任何輸入框，按住 **Control + Option + Space** 說話，說完放開。

按 **Esc** 可以取消，單次錄音最長 120 秒。快捷鍵、按一下開始／再按一下停止的模式，以及麥克風，都可以在設定中更改。

## 常見問題

**更新後文字打不進去**：macOS 可能把新版本當成另一個 App。到「系統設定 > 隱私權與安全性 > 輔助使用」移除 Murmur 再重新加入，然後在 Murmur 按「重新檢查」。

**文字沒有出現在輸入框**：文字還在剪貼簿，按 Cmd + V 就能貼上。Murmur 不會貼進密碼欄位；如果你已經切到別的輸入框，也不會貼上。

**錄音時沒有靜音**：有些輸出裝置不支援靜音，例如許多 DisplayPort 螢幕的喇叭。

## 隱私

- 只有在你聽寫時，錄音和個人字典才會傳給 OpenAI。錄音不會寫入磁碟，也沒有遙測。
- 「智慧整理」和「編輯指令」會另外傳送目前 App 的名稱，「編輯指令」還會傳送選取的文字。
- API Key 存放在 macOS 鑰匙圈。
- 聽寫歷史預設關閉，開啟後只在你的 Mac 上保留最近 100 筆。
- 每次聽寫的結果都會取代剪貼簿的內容。

## 開發

需要 Xcode Command Line Tools、Rust（stable）和 Node.js 20.19 以上。

```sh
git clone https://github.com/thisishugow/murmur.git
cd murmur
npm ci
npm run tauri dev    # 執行 App
npm run check        # 檢查前端型別
cargo test --manifest-path src-tauri/Cargo.toml
cargo clippy --manifest-path src-tauri/Cargo.toml --all-targets -- -D warnings
```

建置 App 和 DMG，成品會放在 `src-tauri/target/release/bundle`：

```sh
APPLE_SIGNING_IDENTITY=- npm run tauri build
```

歡迎開 issue 或送 pull request。各版本的變更請見 [CHANGELOG](CHANGELOG.md)。

## 授權

[MIT](LICENSE) © 2026 Colosscious
