# Blyp — Agent Guide

System-wide **AI translation + inline rewrite** for macOS 26+ on Apple Silicon, forked from TypeTide.

- `macos/` — the app (Swift, SwiftUI and AppKit, no external packages). The project, scheme and module keep the name `TypeTide`; the product is `Blyp.app`.
- `contracts/` — language detection and routing cases, checked by `SharedContractTests`.

The app does two things:

- **Read**: select text → shortcut / floating icon / auto → translation popup.
- **Write**: type in native language → shortcut → translated & replaced in place.

## Shared architecture

```
Shortcut / SelectionMonitor ─► SelectionCapture ─► TranslationService ─► provider
                                      │                                     │
                              Popup / TextReplacer  ◄──────────── streamed result
```

Backends: Apple's on-device Translation framework by default, Ollama (`http://127.0.0.1:11434`), or any OpenAI-compatible
endpoint (`/chat/completions`, SSE streaming). 11 languages, native/foreign
pair, per-shortcut direction (auto-detect or fixed), 4 rewrite styles.

## macOS (`macos/`)

- `Core/` — `SelectionCapture` (AX `kAXSelectedText` + synthetic-⌘C fallback, restores clipboard), `TextReplacer` (synthetic paste, undo-safe; asks `hasFocus` before each key), `RewriteTarget` (app and field where ⌥R was pressed: direct replacement happens only while both still have the focus, otherwise the result opens in the popup), `TriggerController` (orchestrates read/write), `SelectionMonitor` (global mouse-up → AX selection; `SelectionSignal` decides when to show the icon), `PopupPositioner`, `Keyboard`, `Pasteboard`, `AccessibilityPermission`, `LaunchAtLogin`.
- `Translation/` — `TranslationProvider` protocol; `AppleTranslationProvider` (Apple Translation framework, faithful only, no prompt), `OllamaProvider`, `OpenAIProvider` (SSE); `TranslationService` (routing + cache + style); `TranslationCache`; `OllamaModelResolver` (installed models + recommendation).
- `UI/` — `TranslationPopupView` + `PopupController`, `SelectionIconWindow`.
- `Config/` — `AppSettings` (single source of truth, UserDefaults-backed), `LLMProfileStore` (LLM profiles; keys in the Keychain by profile id), `PromptStore`, `AppLanguage` (`tr("English text")`; Vietnamese text in `Vietnamese.swift`, required by `InterfaceTextTests`), `LanguageConfig`.
- `Services/` — `GlobalShortcutCenter` (Carbon, multi-hotkey), `SystemServiceProvider`.
- `Views/` — `SettingsView/*` (General, Behavior, Appearance, LLMs, Usage, Prompts, Language, Shortcuts, Skip Apps, Diagnostics, About, and the first-run guide). `SettingsRoute` holds where the window is; `LaunchScreen.atLaunch` decides what opens at launch (guide, permission screen or nothing).

### Conventions & gotchas

- **No sandbox** (`TypeTide.entitlements` empty) — needs Accessibility + CGEvent posting. `LSUIElement = true`, but the app shows itself in the Dock at launch unless `showsInDock` is off.
- **Sign dev builds** (Apple Development team is configured) so the Accessibility grant persists across rebuilds; an unsigned/ad-hoc build’s grant won’t stick.
- Release builds use the Hardened Runtime without exceptions; Debug doesn't, because the test bundles are injected.
- Carbon hotkeys fire without Accessibility, but capture/replace are guarded by `AccessibilityPermission.isGranted`.
- Read direction: detected → `LanguageConfig.sourceLanguage` (native). Write: native → `targetLanguage`.
- Settings via `@AppStorage(AppSettings.Keys.*)`; behavior changes call `TriggerController.shared.applyEnabledState()`.

### Build and test

Needs Xcode 27.

```bash
# All tests, unsigned
xcodebuild -project macos/TypeTide.xcodeproj -scheme TypeTide \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY= test

# Signed Debug build
xcodebuild -project macos/TypeTide.xcodeproj -scheme TypeTide -configuration Debug build
```

CI (`.github/workflows/ci.yml`) runs the tests, the analyzer and an unsigned Release build on pushes to `blyp` and on pull requests. A second job opens that Release build on macOS 26 and checks that it stays open.

## Releases (Blyp, macOS only)

- `README.md` is for users and written by the owner: don't reword it unasked. `docs/install.md` is its short version, appended to every GitHub release; keep the two consistent.
- Write the notes under `## X.Y.Z` in `CHANGELOG.md`, commit, run `scripts/release.sh X.Y.Z`, try the DMG, then `scripts/release.sh publish`. Never publish without the owner's approval.
- The version lives in `project.pbxproj` only.
- Releases are signed with the self-signed "Blyp Release" certificate, pinned in `scripts/release-certificate.sha1`; `release.sh` stops on anything else. Its private key lives only in the owner's keychain and `.p12` backup: never ask for it, print it or commit it. Never upload a build signed with an Apple Development certificate: its signature contains the owner's email. See [docs/signing.md](docs/signing.md).
- The certificate keeps the designated requirement stable, which Accessibility relies on. The Keychain doesn't: without an Apple team ID it asks again after each update.
- `UpdateChecker` reads `releases/latest` of `hieuhuynhcao/blyp` at most once a day, never right at launch, and only reports it. `Updater` installs a version only after a click; `UpdatePackage` builds the address itself and pins the signature. Don't loosen either.

## Current Product Priorities

- Use **Blyp** in the UI, documentation and releases; credit TypeTide as the origin.
- Track selection-capture success, replacement success, time to first translated token, total latency, cancellation, and provider failure locally during development without collecting user text.
- Keep Ollama as a first-class offline path and make network-provider use obvious before selected text leaves the device.
- Maintain parity tests for language direction, smart detection, prompt construction, streaming assembly, and clipboard restoration.
