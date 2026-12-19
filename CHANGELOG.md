# Changelog

Local package history. Git was first committed after 0.1.6; 0.1.7 is the first tagged release (`v0.1.7`).

## 0.1.10 — 2026-12-19

- Fix the extra gray outline around the recording indicator. The indicator window is transparent but had the native macOS window shadow enabled, which traced the pill's edge and stacked on the pill's own shadow. The native shadow is now off for the indicator window only (the main window is unchanged).
- The pill's own shadow is reduced to `0 1px 4px` so it fits inside the 350×90 window margins at all five positions and is not cut into a straight line at the window edge.
- No other appearance or behavior changes.

## 0.1.9 — 2026-12-19

- New setting **Recording indicator position** (Settings, below the microphone): top left, top right, bottom left, bottom right or bottom center (default; older settings files without the field also mean bottom center). It lets you move the indicator away from input boxes and buttons in apps such as Orca.
- Choosing a position applies and is saved immediately, without the Save button or a restart, and briefly shows the indicator in the new place as a preview.
- All states (recording, transcribing, rewriting, done, error) share the position, and the indicator stays pinned to the chosen corner when its content changes size.
- The position is computed from the visible area of the primary screen (the existing screen rule), so it avoids the menu bar, notch and Dock, with a 16 pt margin. The bottom-center default now sits 16 pt above the Dock or screen edge instead of the previous fixed 70 px.
- The indicator still never takes focus; the 0.1.7 paste and 0.1.8 mute behavior are unchanged.

## 0.1.8 — 2026-12-19

- Mute the computer's sound while recording and restore it the moment recording ends (not after transcription). New setting **Mute computer audio while recording** (on by default, also for older settings files without the field).
- Uses the public CoreAudio output mute property of the current default output device. Devices without a settable mute (for example DisplayPort monitor speakers) are skipped and recording proceeds normally; volume is never changed.
- Already-muted output is left muted. If you unmute during recording, Murmur does not touch it again. If the default output device changes during recording, only the device Murmur muted is restored; the new device is not muted.
- Crash recovery: the muted device UID is written to `muted-output` in the app data directory before muting and removed after restoring; the next launch restores that device if it is still muted. A missing device is never substituted, and the record is cleared after one attempt.
- Turning the setting off during a recording takes effect from the next recording.

## 0.1.7 — 2026-12-19

- Fix intermittent "Could not verify the field text or selection" refusals in Electron/Chromium apps such as Orca. Before pasting, Murmur no longer requires AX text, selection, role, placeholder or coordinate checks to succeed or agree; Chromium reports these unreliably, so ordinary fields were refused. Real Electron runs of the 0.1.6 source with AX forced on refused every multi-line field (text-marker coordinates), any field edited during recording, and any window blur and refocus.
- Paste is now gated only by: Accessibility and keyboard-posting permission, the same frontmost app and focused field as when recording began, not a password field, and the staged result still owning the clipboard. Paste is sent exactly once, never resent, and never followed by Return.
- Read-back after paste only chooses the message: confirmed, or "Paste sent, but could not confirm it landed" with the result kept on the clipboard.
- Wake Chromium's accessibility tree with `AXManualAccessibility` when the focused element cannot be found, and keep resolving the field in the background while recording. A cold Electron app needs about 2 seconds before its focused element appears; 0.1.6 never woke it and refused every dictation until something else enabled accessibility.
- Remove the AX observers, 80 ms focus timer, keyboard and mouse event tap, ListenEvent requirement, text/selection/coordinate guards, 4096-character result limit and error codes 5–45. Voice commands now read the selected text once at the start and refuse to paste only if the selection is readable and different.
- User report (2026-12-19): about five consecutive real dictations in the Orca input box with real recording all inserted normally on the installed 0.1.7; exact count unknown, not an instrumented test, and not evidence of long-term stability or other editors.
- Replace the synthetic fixtures with `paste-guard-fixture.m` (143 checks) and a real Electron harness that drives the production native code with real Cmd+V.

## 0.1.6 — 2026-12-18

- Remove ordinary dictation's global ListenEvent dependency while retaining required AX notifications and target/content/selection checks.
- Add bilingual role and editability diagnostics without relaxing guards.
- Package and install the Apple Silicon app; verify signatures and DMG contents.

## 0.1.5 — 2026-12-18

- Separate AX subscription, ListenEvent preflight, event-tap and readback failure messages.
- Preserve same-field focus handling and distinguish refusal from unconfirmed insertion.

## 0.1.4 — 2026-12-18

- Select a single native Cmd+V path and retain final text on the clipboard instead of restoring old contents.
- Add clipboard ownership checks, phase diagnostics and same-field focus handling. Isolated true-paste and synthetic evidence are recorded separately.

## 0.1.3 — 2026-12-18

- Improve Electron multiline, placeholder and suggestion handling with bounded coordinate validation.
- Verify isolated Electron 45.6.1 cases and package Apple Silicon artifacts; those fixtures did not establish reliable Orca insertion.

## 0.1.2 — 2026-12-18

- Show runtime version and refresh permissions explicitly and on window return.
- Consolidate startup, shortcut-release and insertion-readback corrections.

## 0.1.1 — 2026-12-18

- Add direct shortcut recording, English/Traditional Chinese UI and improved native-field compatibility.
- Correct Command-key release, startup/reopen behavior and readback confirmation.

## 0.1.0 — 2026-12-18

- Initial Rust/Tauri 2 and Svelte app: menu-bar operation, memory-only audio, Keychain, transcription modes, dictionary, HUD, retries, optional history and login launch.
- Produce initial local Apple Silicon app and DMG; subsequent versions address permission and insertion failures.

MIT License · Colosscious.
