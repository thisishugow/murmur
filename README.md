# Murmur

[English](README.md) | [繁體中文](README.zh-TW.md)

A macOS menu-bar dictation app by **Colosscious**, built with Rust, Tauri 2, Svelte and TypeScript. Dictate into the original text field without automatically sending the message.

## Status

The latest local package is **0.1.10**. It removes the extra gray outline around the recording indicator (native window shadow turned off for that window only; see [0.1.10 evidence](docs/release-0.1.10.md)), on top of 0.1.9, which adds a setting for where the recording indicator appears (see below) on top of 0.1.8, which added muting of computer audio while recording (see below) on top of 0.1.7, which replaced the 0.1.6 text, selection and coordinate checks before paste with a smaller safety gate; see [CHANGELOG](CHANGELOG.md), [0.1.9 evidence](docs/release-0.1.9.md), [0.1.8 evidence](docs/release-0.1.8.md) and [0.1.7 evidence](docs/release-0.1.7.md). Verified with a real Electron window, and a user reported about five consecutive real dictations in the Orca input box all inserting normally (exact count unknown, a user report rather than an instrumented test). Long-term stability and other editors are not confirmed.

## Install and use

Open the locally built `Murmur.app` or Apple Silicon DMG. Add your OpenAI API key in Settings; it is stored in macOS Keychain, not the settings file or frontend. Allow Microphone and Accessibility, then click **Check again**.

Local packages are ad-hoc signed and not notarized. Updates can invalidate Accessibility grants: if the app reports Denied, remove its old system entry and add the installed app again. A same-named system toggle does not prove the running app has permission. Neither dictation nor voice commands require ListenEvent monitoring.

Put the cursor in an editable field, hold **Control + Option + Space**, speak, and release to transcribe. Settings also supports press-to-toggle, microphone selection and direct shortcut recording. For a new shortcut, press a modifier plus a main key and release all keys; Esc or focus loss cancels recording. Press **Esc** to cancel dictation. Audio is limited to 120 seconds.

Final text replaces the clipboard and remains available for manual paste. Murmur sends **one native paste** only if Accessibility and keyboard permission are available, the same app and focused field are still active, the field is not a password field and the clipboard still holds the result. Field text, selection and coordinates are not required, because Chromium and Electron report them unreliably. It never presses Return and never resends. If the field cannot confirm the paste, Murmur says so and keeps the result on the clipboard; check the field before pasting manually to avoid duplication.

## Recording indicator position

The indicator that shows recording, transcribing and results can sit in the top left, top right, bottom left, bottom right or bottom center (default), so it need not cover the input box of apps such as Orca. Pick it under **Recording indicator position** in Settings, below the microphone: it applies and is saved immediately (no Save button), with a brief preview in the new place. The position uses the visible area of the primary screen, avoiding the menu bar, notch and Dock, with a 16 pt margin. The indicator never takes focus.

## Muting while recording

By default Murmur mutes the current default output device while you record and restores it as soon as recording ends (release, stop, Esc, error, too short or silent, the 120-second limit, or quitting), without waiting for transcription. It only uses the public CoreAudio mute property, never changes volume, leaves already-muted output alone, and does not touch it again if you unmute during recording. Outputs without a settable mute (for example DisplayPort monitor speakers) are skipped and recording continues. If the default output changes mid-recording, only the muted device is restored. After a crash, the next launch restores the device recorded in `muted-output` in the app data directory. Turn it off with **Mute computer audio while recording** in Settings; a change applies from the next recording.

## Features

- Verbatim transcription, smart editing and voice commands for selected text.
- Personal dictionary prompts and app-name context for editing and commands.
- English, Traditional Chinese and system-following UI.
- Non-activating status overlay, optional text history, local usage counts, explicit retry and optional launch at login.
- Default transcription: `whisper-1`; optional `gpt-transcribe` preview streams after recording ends, not live microphone streaming.
- Smart editing and commands use `gpt-6-luna` through Responses with `store: false`. Account access and optional model quality have not all been verified end to end.

## Privacy

Recordings remain in memory. Failed audio may remain for explicit retry; cancellation, a new recording or exit clears it. Cancellation cannot retract data already received by the API. Only user-triggered dictation makes API requests; there is no background recording or telemetry.

Clipboard contents are not read, backed up or restored. Cancellation or failure without final text leaves the clipboard unchanged. A newer copy operation prevents pending insertion without overwriting the new data. After a paste, Murmur reads the focused field's text locally only to decide the message; nothing is stored or sent. Retry success updates the clipboard but never automatically inserts into an old target.

Editing sends the transcript, dictionary and app name; commands additionally send explicitly selected text. History is off by default, retains at most 100 entries when enabled, and is removed when disabled. Settings and history use a `0600` file in the app's Application Support directory. Usage counts API attempts, audio seconds and output characters, not billing amounts.

## Development

Requires macOS, Xcode command-line tools, Rust stable and Node.js 20.19+. The verified local toolchain was Homebrew Rust/Cargo 1.100.1.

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

`APPLE_SIGNING_IDENTITY=-` ad-hoc signs the whole bundle; without it Tauri leaves only the linker's executable signature and `codesign --verify --deep --strict` fails.

Native paste guard (synthetic AX, no foreground use):

```sh
xcrun clang -fobjc-arc -fblocks -Wall -Wextra -Werror -framework AppKit -framework ApplicationServices \
  -framework Carbon -framework CoreGraphics -framework AVFoundation -framework Security \
  src-tauri/native/tests/paste-guard-fixture.m src-tauri/native/pasteboard.m -o /tmp/murmur-paste-guard && /tmp/murmur-paste-guard
```

`paste-probe.m` and `electron-paste-harness.cjs` drive the production native code with real Cmd+V in a test Electron window. They take the foreground and write the clipboard, so run them only while you are idle.

Outputs: `src-tauri/target/release/bundle/macos/Murmur.app` and DMGs under `src-tauri/target/release/bundle/dmg/`. Generated artifacts and local installation records are excluded from Git. Native fixtures may require foreground access and permissions; do not run them unattended against private fields.

## Limitations and evidence

Chromium and Electron build their accessibility tree on demand; Murmur wakes it with `AXManualAccessibility`, and a cold app can need about 2 seconds before its focused field is found. If the focus cannot be resolved, or the field is replaced during recording, nothing is pasted and the result stays on the clipboard. Switching away and back to the same field still pastes, and edits made during recording do not block the paste. Cross-process checks and event delivery are not atomic.

The 0.1.8 mute feature is covered by automated tests and was verified on the built-in speakers, including recovery after a forced kill; AirPods, other Bluetooth and external outputs were not verified (see [0.1.8 evidence](docs/release-0.1.8.md)). The 0.1.7 package passed 36 Rust tests, 143 synthetic guard checks and build checks, plus 114 rounds in a real Electron window. The Orca result is the user's report of about five real dictations (2026-12-19); it does not establish long-term stability. Smart editing, voice commands on selected text, IME composition and other editors remain untested. Login-on-boot, all devices, optional model quality and other editors remain incompletely verified. Developer ID signing, notarization and cross-Mac distribution are unfinished.

See [release evidence](docs/release-0.1.7.md) and [security review](docs/security-review.md).

## License

[MIT](LICENSE). Copyright © 2026 Colosscious.
