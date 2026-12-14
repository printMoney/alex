# Alex

**Alex** is a lightweight, 100% local, open-source macOS desktop chat app for Apple Silicon Macs built in native Swift and SwiftUI. It connects silently to [Ollama](https://ollama.com) with zero terminal windows, zero cloud accounts, and zero telemetry.

> **Experimental AI App Disclaimer**
>
> Alex is an experimental open-source v1 project. Local AI models can make mistakes, invent facts, or misread attachments. Always verify important answers yourself, and keep backups of important files. Alex runs strictly offline and contained by default, but is provided "as is" under the MIT License without warranty.

---

## Key Features (v1.0)

- **Native Apple Silicon & Liquid Glass UI** — Pure Swift + SwiftUI with macOS Liquid Glass materials (`GlassEffectContainer`), Automatic / Light / Dark themes with a synced Dieter Rams concentric-ring Liquid Glass app icon, 120 Hz frame-coalesced streaming, and native keyboard shortcuts. Zero Electron or web wrappers.
- **Silent Ollama Integration** — Automatically checks `http://127.0.0.1:11434` on launch, starts `ollama serve` silently in the background with no terminal window if needed, shows a green/red status indicator, and cleanly shuts down any background process Alex started on quit.
- **Model Capability Badges & Mid-Chat Switching** — Lists all local models (`/api/tags`), inspects `/api/show` for **Text**, **Vision**, **Tools**, **Reasoning**, and **Parameter Size** badges, and lets you switch models mid-conversation while tagging each AI reply with the model that wrote it.
- **Custom Reply Instructions** — Claude-style global **Instructions** in Settings (saved locally to `~/Alex/instructions.md` with starter presets) plus per-chat overrides or quick off toggles from the toolbar.
- **Streaming Markdown Chat & Attachments** — Token-by-token streaming with cached Markdown rendering, non-hijacking scroll (expanding **Reasoning** keeps your exact reading position), code block cards with one-click copy, `+` button & drag-and-drop for text files, PDFs, and images, automatic vision compatibility warnings, edit/retry for the last message, and a **Temporary Chat** mode that never touches disk.
- **True Chat Sleep & Local-First Storage (`~/Alex/chats/`)** — Inactive chats stay asleep on disk with zero CPU/GPU wakeups and lazy-load only when opened; active background chats display a subtle breathing indicator light and finish cleanly if you switch chats. Saves every non-temporary conversation as human-readable JSON in `~/Alex/chats/` (changeable in Settings), with sidebar search, rename, pin, delete, JSON import, Markdown export, and "Open Folder in Finder".
- **Contained by Default** — 100% offline (`127.0.0.1` loopback enforced in code). The AI can only interact inside the chat window and has no access to your filesystem, terminal, or system actions. Future capabilities appear in **Settings → Security & Permissions** as opt-in-only switches (all OFF by default).

---

## Install via Homebrew

```bash
brew tap printmoney/tap
brew trust printmoney/tap
brew install --cask alex
```

Update with `brew upgrade --cask alex`. Uninstall with `brew uninstall --cask alex` (add `--zap` to remove app preferences while keeping your local chats in `~/Alex/`).

> **First launch (Gatekeeper):** Releases aren't notarized by Apple yet. The first time you open Alex, macOS may ask whether to open it: open **System Settings → Privacy & Security**, scroll to **Security**, and click **Open Anyway**.

---

## Requirements

- **Apple Silicon Mac** (M1 / M2 / M3 / M4 or newer) running **macOS 15+** (native Liquid Glass materials activate automatically on **macOS 26+**)
- **[Ollama](https://ollama.com/download/mac)** with at least one local model pulled, e.g.:
  ```bash
  brew install ollama
  ollama pull gemma4
  ```
  *(If Ollama isn't installed yet, Alex opens a friendly one-click setup guide instead of crashing.)*
- **Swift 6 / Xcode** (only needed if building from source)

---

## Build from Source

### Option 1: Build a native `Alex.app` bundle (Recommended)

```bash
./scripts/build-app.sh
open build/Alex.app
```

### Option 2: Run directly via Swift Package Manager

```bash
swift run Alex
```

### Run Unit Tests

```bash
swift test
```

---

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘N` | New Chat |
| `⇧⌘N` | New Temporary Chat |
| `⌘U` | Attach text file, PDF, or image |
| `⌘E` | Edit last message |
| `⌘R` | Retry last reply |
| `⌘.` | Stop generating |
| `⇧⌘R` | Refresh local Ollama models |
| `⇧⌘O` | Open `~/Alex/chats/` in Finder |
| `⇧⌘E` | Export current chat as Markdown |
| `⇧⌘I` | Import chat JSON |
| `⌘,` | Open Settings |

---

## Roadmap (v2)

- **Optional Chat Encryption** — Encrypt local `~/Alex/chats/` files at rest using Apple Keychain / CryptoKit.
- **Offline Voice Input** — Local on-device speech-to-text dictation with zero cloud audio uploads.
- **In-App Model Downloader** — Pull, inspect, and manage Ollama models directly inside Alex without touching Terminal.
- **Opt-In Local Mac Integrations** — Activate the permission-gated Apple Reminders, user-selected folder access, Calendar read, and Shortcuts toggles (always OFF by default).

---

## License

MIT — see [LICENSE](LICENSE).
