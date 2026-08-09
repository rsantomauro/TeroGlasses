*Leer esto en [Español](README.es.md).*

# TeroGlasses

A voice assistant for Ray-Ban Meta that runs almost entirely on-device: wake word, transcription,
and speech synthesis never leave the phone, and the language model can be either a self-hosted
server or Apple Intelligence, also on-device. No audio or text passes through Meta's servers or
any other third party.

It started from a concrete problem: Meta AI (the assistant that ships with the glasses) isn't
enabled in every region. TeroGlasses uses the [Meta Wearables Device Access Toolkit](https://github.com/facebook/meta-wearables-dat-ios)
— the public SDK that exposes the glasses' hardware to third-party apps — to build that
intelligence layer independently.

> Personal project, actively in development. Built from scratch (not a fork), though
> [OpenVision](https://github.com/rayl15/OpenVision) was used as a reference for understanding
> which parts of Meta's SDK work well and which don't.

## How it works

```
Say "Hey Jarvis" + your question, talking to the glasses
  -> wake word is detected (on-device)
  -> your command is recorded and transcribed (on-device)
  -> it's handed to an LLM (your Ollama server, or Apple Intelligence on-device)
  -> the reply is synthesized into speech (on-device)
  -> it plays back through the glasses' speaker
```

No step in the audio or transcription pipeline depends on a cloud API. The only point where text
leaves the phone is, optionally, to your own Ollama server — and that's swappable for a fully
local model (Apple Intelligence) without touching the rest of the app.

## Features

- **Wake word** ("Hey Jarvis") with feedback: a confirmation chime through the glasses' speaker
  and a pulsing visual indicator in the app.
- **On-device transcription** with Parakeet TDT (NVIDIA), tuned for low latency.
- **Swappable LLM backend**: your own self-hosted Ollama server (e.g. over WireGuard) or Apple
  Intelligence running entirely on the phone — chosen from Settings.
- **Replies designed to be spoken**: the model is instructed to answer in short sentences with no
  markdown/emoji/tables, since the reply is read aloud, not displayed.
- **On-device reply voice** with Kokoro-82M (via MLX), no cloud TTS service involved.
- **Glasses battery awareness**: option to use the phone's microphone instead of the glasses' while
  waiting for the wake word, so Bluetooth isn't streaming audio the whole time.
- **Camera** (registration and streaming via DAT) — wired up at the SDK level; using it together
  with the LLM to answer questions about what the glasses see isn't implemented yet.

## Requirements

- Ray-Ban Meta (or Ray-Ban Display) pairable with the Meta AI app.
- iPhone running iOS 18 or later (iOS 26+ if you want to use Apple Intelligence as the LLM
  provider).
- A Mac with Xcode 15+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) installed
  (`brew install xcodegen`).
- A [Meta Developer Center](https://developers.meta.com/) account with a Wearables project created
  (to get `META_APP_ID` and `CLIENT_TOKEN`).
- (Optional) A server running [Ollama](https://ollama.com/) with a model installed (e.g.
  `qwen3:4b`), reachable from the phone — over local network or VPN.

## Installation

```bash
git clone <this-repo>
cd TeroGlasses
cp Config.xcconfig.example Config.xcconfig
```

Edit `Config.xcconfig` with your own values (Apple Team ID, bundle identifier, and Meta Developer
Center credentials — the file has comments explaining each field). It's never committed: it's in
`.gitignore`.

```bash
xcodegen generate
open TeroGlasses.xcodeproj
```

Build and run on a physical iPhone (the simulator has no Bluetooth, so it can't pair with the
glasses). The first build will take longer than usual: Xcode needs to download the Swift Package
Manager dependencies, including MLX.

## Usage

1. **Pair the glasses**: Settings → Registration → "Register with Meta AI", follow the flow in the
   Meta AI app to authorize TeroGlasses.
2. **Pick an AI provider**: Settings → AI Provider → Ollama (enter your server URL and model, tap
   "Test connection") or Apple Intelligence (tap "Test availability").
3. **Download the voice model**: Settings → Voice reply (Kokoro) → "Download voice model" (~600MB,
   one-time; speech synthesis works fully offline afterward).
4. **Start listening**: on the home screen, the "Listening for Hey Jarvis" toggle. Also choose
   whether it should listen through the glasses' mic (hands-free, but uses more of the glasses'
   battery) or the phone's.
5. **Talk**: say "Hey Jarvis" followed by your question. The status dot on screen shows which step
   it's in (listening, recording, transcribing, thinking, speaking).

## Project structure

For the full technical detail — architecture, design decisions, and the build's known gotchas
(vendored dependencies, minimum iOS version, etc.) — see [`AGENTS.md`](AGENTS.md).

```
TeroGlasses/
  App/            App entry point
  Managers/        Glasses pairing, audio session, settings
  Voice/           Wake word, recording, transcription (ConversationEngine)
  LLM/             LLM client (swappable protocol: Ollama / Apple Intelligence)
  TTS/             On-device speech synthesis (Kokoro)
  Views/           Home screen and Settings
Vendor/            Vendored SPM dependencies (see AGENTS.md for why each one is vendored)
```

## Status and next steps

- Listening currently stops if the phone locks (iOS restricts background audio capture for
  third-party apps).
- The camera isn't wired up to the LLM yet for questions about what the glasses see.
- Next experiment: connecting to an internal work LLM for voice queries over private data (same
  mechanism as Ollama/Apple Intelligence — just one more `LLMClient`).

## Credits

- [Meta Wearables Device Access Toolkit](https://github.com/facebook/meta-wearables-dat-ios) —
  official SDK for accessing the glasses.
- [Parakeet TDT](https://github.com/mweinbach/parakeet-coreml-swift) — on-device transcription.
- [Kokoro TTS for Swift](https://github.com/mlalma/kokoro-ios) — on-device speech synthesis.
- [OpenVision](https://github.com/rayl15/OpenVision) — reference for Meta's SDK behavior during
  early research (not a dependency or a code base for this project).

## License

[GPL-3.0](LICENSE). Vendored dependencies keep their own licenses (Parakeet TDT: Apache 2.0,
Kokoro: MIT) — both compatible with GPLv3.
