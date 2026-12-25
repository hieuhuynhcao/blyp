# Blyp — Agent Guide

System-wide **AI translation + inline rewrite** for macOS 26+ on Apple Silicon, forked from TypeTide.

- `macos/` — the app (Swift, SwiftUI and AppKit, no external packages). The project, scheme and module keep the name `TypeTide`; the product is `Blyp.app`.
- `windows/` — TypeTide's Windows app, unmodified and not built or released here. Don't change it.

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
- `Views/` — `SettingsView/*` (General, Behavior, Appearance, LLMs, Usage, Prompts, Language, Shortcuts, Skip Apps, Diagnostics, About, and the first-run guide).

### Conventions & gotchas

- **No sandbox** (`TypeTide.entitlements` empty) — needs Accessibility + CGEvent posting. `LSUIElement = true`, but the app shows itself in the Dock at launch unless `showsInDock` is off.
- **Sign dev builds** (Apple Development team is configured) so the Accessibility grant persists across rebuilds; an unsigned/ad-hoc build’s grant won’t stick.
- Release builds use the Hardened Runtime without exceptions; Debug doesn't, because the test bundles are injected.
- Carbon hotkeys fire without Accessibility, but capture/replace are guarded by `AccessibilityPermission.isGranted`.
- Read direction: detected → `LanguageConfig.sourceLanguage` (native). Write: native → `targetLanguage`.
- Settings via `@AppStorage(AppSettings.Keys.*)`; behavior changes call `TriggerController.shared.applyEnabledState()`.

### Build

```bash
cd macos
xcodebuild -scheme TypeTide -configuration Debug build   # signed
```

CI (`.github/workflows/ci.yml`) runs the tests, the analyzer and an unsigned Release build on pushes to `blyp` and on pull requests.

## Windows (`windows/`, inherited from TypeTide)

Pure Win32 + WinHTTP + UI Automation, C++20, CMake + Ninja, zero third-party
dependencies (tiny JSON parser included in `src/Json.h`).

- `src/App.*` — orchestrator (TriggerController equivalent), owns the message-only window that receives hotkeys and worker notifications.
- `src/SelectionCapture.*` — UI Automation TextPattern selection + synthetic Ctrl+C clipboard fallback (clipboard always restored); also returns the selection's screen rect for popup anchoring.
- `src/TextReplacer.*` — synthetic Ctrl+V paste (undo-safe), clipboard restored after.
- `src/Translator.*` — provider interface; Ollama NDJSON + OpenAI SSE streaming over WinHTTP; in-memory LRU cache. Ollama requests send `"think": false` (retry without on 400) — thinking models (qwen3 family) otherwise stall for minutes on hidden reasoning.
- `src/OllamaModels.*` — `/api/tags` model list (settings dropdown) + auto-replace an uninstalled configured model at startup.
- `src/Language.*` — 11 languages, prompts, detection (script ranges + Latin stopword scoring).
- `src/PopupWindow.*` — streaming translation popup (Copy / Replace, Esc / click-outside dismiss).
- `src/SelectionIcon.*` / `src/SelectionMonitor.*` — floating icon & auto-translate triggers (WH_MOUSE_LL).
- `src/SettingsWindow.*` — native settings dialog (tabs: General, Backend, Language, Shortcuts, Behavior, About).
- `src/Settings.*` — JSON settings at `%APPDATA%\TypeTide\settings.json`.
- `src/TrayIcon.*`, `src/Hotkeys.*`, `src/LaunchAtLogin.*` (HKCU Run key), `src/UpdateChecker.*`.

### Conventions & gotchas

- All UI on the main thread, and the main thread NEVER sleeps (a stalled message loop gets WH_*_LL hooks silently removed). Waiting work (clipboard-fallback capture, paste replace, HTTP) lives on worker threads posting `WM_APP_*` messages with heap payloads (receiver frees).
- Workers must not read `Settings::shared()` — snapshot config on the main thread and pass it in (see `BackendConfig` in Translator.cpp, `FetchInstalledAsync`).
- Paste replace uses clipboard delayed rendering (WM_RENDERFORMAT = "target consumed the paste"); settings saves are atomic (tmp+rename); crashes dump minidumps to `%APPDATA%\TypeTide\crashes`.
- `RegisterHotKey` fails if another app owns the combo — surface it, don't crash.
- Keep feature parity with macOS where it makes sense; follow Windows conventions where they differ (tray vs menu bar, Alt vs ⌥, registry Run key vs SMAppService).

### Build

```powershell
cd windows
cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release && cmake --build build
```

## Releases (Blyp, macOS only)

- Write the notes under `## X.Y.Z` in `CHANGELOG.md`, commit, run `scripts/release.sh X.Y.Z`, try the DMG, then `scripts/release.sh publish`. Never publish without the owner's approval.
- The version lives in `project.pbxproj` only. The root `VERSION` file and `scripts/release-windows.ps1` belong to the unmodified Windows app.
- Releases are signed with the self-signed "Blyp Release" certificate, pinned in `scripts/release-certificate.sha1`; `release.sh` stops on anything else. Its private key lives only in the owner's keychain and `.p12` backup: never ask for it, print it or commit it. Never upload a build signed with an Apple Development certificate: its signature contains the owner's email. See `docs/signing.md`.
- The certificate keeps the designated requirement stable, which Accessibility relies on. The Keychain doesn't: without an Apple team ID it asks again after each update.
- `UpdateChecker` reads `releases/latest` of `hieuhuynhcao/blyp` at most once a day, never right at launch, and only shows a link.

## Current Product Priorities

- Use **Blyp** in the UI, documentation and releases; credit TypeTide as the origin.
- Track selection-capture success, replacement success, time to first translated token, total latency, cancellation, and provider failure locally during development without collecting user text.
- Keep Ollama as a first-class offline path and make network-provider use obvious before selected text leaves the device.
- Maintain parity tests for language direction, smart detection, prompt construction, streaming assembly, and clipboard restoration.
