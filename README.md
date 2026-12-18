# Murmur

A macOS menu-bar dictation app by **Colosscious**, built with Rust, Tauri 2, Svelte and TypeScript. Dictate into the original text field without automatically sending the message.

## Status

The latest local package is **0.1.6**. A user confirmed one Orca dictation inserted exactly once without submission, followed by intermittent text/selection validation failures. Reliability is **not fully validated**.

This snapshot includes **unreleased** selection diagnostics. Manifests still say 0.1.6; this is not an exact release-source reconstruction. Work toward 0.1.7 is paused, with no 0.1.7 package. See [CHANGELOG](CHANGELOG.md) and [acceptance scope](docs/first-delivery-acceptance.md).

## Install and use

Open the locally built `Murmur.app` or Apple Silicon DMG. Add your OpenAI API key in Settings; it is stored in macOS Keychain, not the settings file or frontend. Allow Microphone and Accessibility, then click **Check again**.

Local packages are ad-hoc signed and not notarized. Updates can invalidate Accessibility grants: if the app reports Denied, remove its old system entry and add the installed app again. A same-named system toggle does not prove the running app has permission. Ordinary dictation does not require ListenEvent monitoring; voice-command mode retains its monitoring requirement.

Put the cursor in an editable field, hold **Control + Option + Space**, speak, and release to transcribe. Settings also supports press-to-toggle, microphone selection and direct shortcut recording. For a new shortcut, press a modifier plus a main key and release all keys; Esc or focus loss cancels recording. Press **Esc** to cancel dictation. Audio is limited to 120 seconds.

Final text replaces the clipboard and remains available for manual paste. Murmur attempts **one native paste** only after verifying the original app, window, field, content and selection. It never presses Return to submit. If insertion is unconfirmed, inspect the field before pasting manually to avoid duplication.

## Features

- Verbatim transcription, smart editing and voice commands for selected text.
- Personal dictionary prompts and app-name context for editing and commands.
- English, Traditional Chinese and system-following UI.
- Non-activating status overlay, optional text history, local usage counts, explicit retry and optional launch at login.
- Default transcription: `whisper-1`; optional `gpt-transcribe` preview streams after recording ends, not live microphone streaming.
- Smart editing and commands use `gpt-6-luna` through Responses with `store: false`. Account access and optional model quality have not all been verified end to end.

## Privacy

Recordings remain in memory. Failed audio may remain for explicit retry; cancellation, a new recording or exit clears it. Cancellation cannot retract data already received by the API. Only user-triggered dictation makes API requests; there is no background recording or telemetry.

Clipboard contents are not read, backed up or restored. Cancellation or failure without final text leaves the clipboard unchanged. A newer copy operation prevents pending insertion without overwriting the new data. Retry success updates the clipboard but never automatically inserts into an old target.

Editing sends the transcript, dictionary and app name; commands additionally send explicitly selected text. Field comparisons remain local. History is off by default, retains at most 100 entries when enabled, and is removed when disabled. Settings and history use a `0600` file in the app's Application Support directory. Usage counts API attempts, audio seconds and output characters, not billing amounts.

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
npm run tauri build
```

Outputs: `src-tauri/target/release/bundle/macos/Murmur.app` and DMGs under `src-tauri/target/release/bundle/dmg/`. Generated artifacts and local installation records are excluded from Git. Native fixtures may require foreground access and permissions; do not run them unattended against private fields.

## Limitations and evidence

AX support differs across editors. Multiline, attachment and suggestion representations may disagree with numeric selection coordinates. Unverifiable or protected fields are refused. Web insertion retains a 4096 UTF-16-unit result limit and a 9996 UTF-8-byte field limit. Cross-process checks and event delivery are not atomic.

The 0.1.6 package passed 36 Rust tests, build checks, signature verification and DMG comparison. Unreleased diagnostics passed 37 Rust tests and 24 bilingual HUD mock cases. These do not prove real API or general cross-app reliability. Login-on-boot, all devices, optional model quality and editor compatibility remain incompletely verified. Developer ID signing, notarization and cross-Mac distribution are unfinished.

See [release evidence](docs/release-0.1.6.md), [selection diagnosis](docs/selection-diagnosis.md) and [security review](docs/security-review.md).

## License

[MIT](LICENSE). Copyright © 2026 Colosscious.
