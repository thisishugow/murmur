# Murmur

[English](README.md) | [繁體中文](README.zh-TW.md)

Hold a shortcut, talk, release. Your words appear wherever the cursor is.

Murmur is a small macOS menu-bar app for voice typing, powered by the OpenAI transcription API. It works in native and Electron apps, and is built with Rust, Tauri 2 and Svelte.

## Features

- **Dictate anywhere.** Text goes straight into the focused field. Murmur never presses Return for you.
- **Three modes.** *Verbatim* types what you said, *Smart edit* cleans up punctuation and filler words, and *Voice command* rewrites the selected text the way you ask.
- **Personal dictionary** for names and jargon.
- **Mutes your Mac while recording**, so music and videos stay out of the transcript.
- **Movable recording indicator.** Put it in any corner or at the bottom center.
- **English and Traditional Chinese** interface.

Murmur is at an early stage. Smart edit and Voice command are experimental.

## Install

There are no prebuilt downloads yet, so you need to build it yourself. You will need macOS 12 or later, Xcode Command Line Tools, Rust (stable) and Node.js 20.19+.

```sh
git clone https://github.com/thisishugow/murmur.git
cd murmur
npm ci
APPLE_SIGNING_IDENTITY=- npm run tauri build
```

Then move `src-tauri/target/release/bundle/macos/Murmur.app` to `/Applications`.

## Getting started

1. Open Murmur from the menu bar and add your [OpenAI API key](https://platform.openai.com/api-keys) in Settings.
2. Allow **Microphone** and **Accessibility** access when asked.
3. Click into any text field, hold **Control + Option + Space**, speak, then release.

Press **Esc** to cancel. A recording can be up to 120 seconds long. You can change the shortcut, switch to press-to-toggle or pick another microphone in Settings.

## Troubleshooting

**Nothing is typed after an update.** macOS may treat a new build as a different app. Remove Murmur from System Settings > Privacy & Security > Accessibility, add it again, then click **Check again** in Murmur.

**The text did not land in the field.** It is still on your clipboard, so press Cmd + V. Murmur skips password fields, and does not paste if you have moved to another field.

**Sound is not muted while recording.** Some outputs, such as many DisplayPort monitors, do not support muting.

## Privacy

- Audio and your dictionary are sent to OpenAI only when you dictate. Recordings are never written to disk, and there is no telemetry.
- Smart edit and Voice command also send the name of the active app. Voice command sends the selected text as well.
- Your API key is stored in the macOS Keychain.
- Dictation history is off by default. When turned on, the last 100 entries are kept on your Mac.
- Each dictation replaces the contents of your clipboard.

## Development

```sh
npm run tauri dev    # run the app
npm run check        # type-check the frontend
cargo test --manifest-path src-tauri/Cargo.toml
cargo clippy --manifest-path src-tauri/Cargo.toml --all-targets -- -D warnings
```

Issues and pull requests are welcome. See the [changelog](CHANGELOG.md) for release history.

## License

[MIT](LICENSE) © 2026 Colosscious
