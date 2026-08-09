# AGENTS.md — TeroGlasses

Voice assistant for Ray-Ban Meta glasses. Wake word → on-device STT → LLM (self-hosted or
on-device) → on-device TTS, spoken back through the glasses' speaker. Built fresh (not a fork) —
OpenVision was used as a reference for what works with Meta's SDK, not as a source dependency.

## Setup

```bash
cp Config.xcconfig.example Config.xcconfig   # fill in real values, see comments in the file
xcodegen generate                             # project.yml -> TeroGlasses.xcodeproj
```

`Config.xcconfig` is gitignored (holds `DEVELOPMENT_TEAM`, `META_APP_ID`, `CLIENT_TOKEN` from
developer.meta.com). The app won't build without it — a preBuildScript in `project.yml` checks for
it and fails fast with a clear message if it's missing.

**Never edit `TeroGlasses.xcodeproj` by hand.** It's generated. Change `project.yml` (or add/remove
files under `TeroGlasses/`) and run `xcodegen generate` again.

## Build/test

The owner builds and runs on their own physical iPhone via Xcode — don't run `xcodebuild build` or
try to launch the app yourself. Safe to run without asking:

```bash
xcodegen generate
xcodebuild -resolvePackageDependencies -project TeroGlasses.xcodeproj -scheme TeroGlasses
plutil -lint TeroGlasses/Resources/Info.plist
```

For a quick sanity check on an edited `.swift` file before handing it back, brace-balance is a
cheap smoke test (not a substitute for actually building):

```bash
python3 -c "s=open('PATH').read(); print(s.count('{'), s.count('}'))"
```

## Architecture

```
Ray-Ban Meta (mic/speaker, BT HFP)
  -> GlassesManager           Meta Wearables DAT: pairing, registration, camera stream
  -> ConversationEngine       wake word (Apple Speech) -> VAD -> command recording
  -> ParakeetSTT               on-device transcription (CoreML)
  -> LLMClient (protocol)      OllamaClient (self-hosted, HTTP) or AppleIntelligenceClient
                                (FoundationModels, iOS 26+, fully on-device)
  -> KokoroTTSService          on-device synthesis (MLX) -> spoken back through the glasses
```

`SettingsStore.makeLLMClient()` resolves whichever `LLMProvider` is active — `ConversationEngine`
never talks to Ollama directly. Adding a new backend means writing one more `LLMClient` conformance
and a `LLMProvider` case + settings screen; nothing else changes.

## File map

- `TeroGlasses/Managers/GlassesManager.swift` — DAT pairing/registration/camera.
- `TeroGlasses/Managers/AudioSessionManager.swift` — shared `AVAudioSession` config (glasses vs
  phone mic).
- `TeroGlasses/Managers/SettingsStore.swift` — UserDefaults-backed settings, `LLMClient` factory.
- `TeroGlasses/Managers/LLMConnectivityMonitor.swift` — polls the active provider every 20s for the
  home screen's status icon.
- `TeroGlasses/Voice/ConversationEngine.swift` — the whole voice state machine (`idle` ->
  `listening` -> `recordingCommand` -> `transcribing` -> `responding` -> `speaking` -> `listening`).
  Most subtle logic in the app lives here; read the inline comments before changing it.
- `TeroGlasses/Voice/ParakeetSTT.swift` — Parakeet TDT wrapper (actor).
- `TeroGlasses/Voice/ChimeTone.swift` — synthesized wake-word confirmation tone.
- `TeroGlasses/LLM/*.swift` — `LLMClient` protocol + `OllamaClient` + `AppleIntelligenceClient` +
  `LLMProvider` enum.
- `TeroGlasses/TTS/KokoroTTSService.swift` — Kokoro model/voice download + per-sentence synthesis
  and playback.
- `TeroGlasses/Views/ContentView.swift` — home screen (background art + live Voice card only).
- `TeroGlasses/Views/SettingsView.swift` + `Views/Settings/*.swift` — everything configured once
  (AI provider, TTS model, glasses pairing, camera).
- `Vendor/parakeet-coreml-swift`, `Vendor/kokoro-ios` — vendored SPM packages (see below).

## Known gotchas (read before touching packages/build settings)

- **iOS 18.0 minimum.** Bumped from 17.0 specifically for Kokoro's MLX dependency chain. Don't
  lower it without checking whether Kokoro still needs it.
- **`parakeet-coreml-swift` is vendored, not remote**, because it uses `unsafeFlags` (`-O` for
  real-time inference) and SPM refuses to let an app target depend on a *remote* package that uses
  unsafe flags. Local `path:` dependencies are exempt.
- **`kokoro-ios` is vendored** for reproducibility (source frozen in-repo). Its own `Package.swift`
  pulls MisakiSwift/MLXUtilsLibrary/mlx-swift as ordinary remote packages — don't re-vendor those,
  they're not needed locally.
- **`KokoroSwift` builds as a *dynamic* framework** (`type: .dynamic` in its own manifest). Its
  `project.yml` dependency entry has `embed: true` — without it, the app compiles and links fine
  but crashes at launch (`Library not loaded: @rpath/KokoroSwift.framework/KokoroSwift`). If Xcode
  ever regenerates that dependency block without `embed: true`, put it back.
- **Kokoro's `generateAudio()` was patched** (in the vendored copy, not upstream) to add
  `MLX.eval()` checkpoints between pipeline stages and a final `GPU.clearCache()`. Without these,
  MLX's lazy graph balloons across the whole synthesis pass — measured enough to get the app killed
  by iOS for memory pressure. If you re-vendor `kokoro-ios` from upstream, re-apply this patch.
- **`meta-wearables-dat-ios` is pinned to `exactVersion: "0.4.0"`.** `0.6.0+` makes `StreamSession`'s
  init inaccessible; `0.7.0+` renames it to `Stream`/`DeviceSession`. Bumping this is a real API
  migration, not a routine update.
- **`AppleIntelligenceClient` and `AppleIntelligenceSettingsView` are `@available(iOS 26.0, *)`.**
  The rest of the app targets iOS 18 — always gate new FoundationModels usage the same way, and
  check call sites use `if #available(iOS 26.0, *)` rather than assuming it's present.
- **No LED/notification-light API exists in the public DAT SDK** (verified by inspecting its
  swiftinterface). Wake-word feedback is an audio chime + in-app pulse instead — don't re-attempt
  LED control without new evidence the API exists.
- **Wake word is pinned to English ("Hey Jarvis", `en-US`).** Spanish ("Hey Tero") tested badly —
  "tero" was consistently misheard as "cero". Revisit only with a plan to validate recognition
  quality, not just a locale swap.

## Conventions

- Comments explain *why*, not *what* — the existing code leans heavily on this; match it.
- No dead code, no speculative abstractions for hypothetical future providers/backends beyond the
  `LLMClient` protocol that already exists for that purpose.
- Prefer fixing root causes over adding fallbacks/timeouts to paper over a bug (see
  `ConversationEngine`'s silence-detection history for what NOT to do: several iterations before
  landing on the adaptive-threshold + trailing-silence-trim approach that's there now).
