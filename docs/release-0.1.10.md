# Murmur 0.1.10 發行驗證

驗證日期：2026-12-19（Asia/Taipei）。

## 變更

錄音提示（HUD）視窗為透明視窗，但 Tauri 預設開啟 macOS 原生視窗陰影；原生陰影沿網頁不透明邊緣描一圈，與 `.hud-pill` 自己的 `box-shadow` 疊成一圈灰框。`tauri.conf.json` 只對 `hud` 視窗設 `"shadow": false`（主視窗不動）。`.hud-pill` 陰影由 `0 3px 10px` 縮為 `0 1px 4px`，使其在 350×90 視窗與現有留白（左右 8 px、上下 5 px）內不會被視窗邊緣切成直線；視窗尺寸不變。

## 測試

- Rust 51 項通過（1 項實機專用 `#[ignore]`）、fmt、Clippy `-D warnings`、`npm run check` 0 錯誤、合成貼上守衛 143 項 0 失敗。
- 以無頭 Chrome 渲染 `.hud-pill`（350×90、3x）確認陰影落在留白內。

## 未驗證

- 實機畫面（原生陰影關閉後是否仍有灰框）由使用者驗收；未對已安裝 App 做任何介面操作。
- 其餘四個位置只依 CSS 留白推算（陰影最大延伸 5 px，等於或小於留白），未逐一渲染。

## 授權影響

同一 Bundle ID 與 ad-hoc 簽署，cdhash 改變後 macOS 可能不再承認先前的輔助使用授權，需由本人檢查並重新授權。
