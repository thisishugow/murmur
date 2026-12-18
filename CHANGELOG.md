# Changelog

Local package history, not historical Git release commits. Git was first committed after 0.1.6 with unreleased changes already present. No retroactive release tags are claimed.

## Unreleased

- Split text/selection failures into non-content AX range, value, multiline marker, coordinate, selected-text and placeholder diagnostics.
- Clarify bilingual HUD states: confirmed insertion, no paste dispatched and dispatched but unconfirmed. Preserve safety checks; never retry insertion blindly.
- Add same-field native replay and hidden Electron comparisons. Each native comparison produced 6 confirmations, 8 pre-dispatch refusals and 1 unconfirmed dispatch in 15 rounds; these are synthetic results, not an Orca reliability fix.
- Record one successful user-confirmed Orca insertion without submission, followed by intermittent validation failures.
- Save development progress and English documentation. Work toward 0.1.7 stopped before project changes; no 0.1.7 package exists and work will not resume automatically.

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
