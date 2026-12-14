<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/app-icon-dark.png">
    <img src="docs/screenshots/app-icon-light.png" width="128" alt="Alex app icon">
  </picture>
</p>

<h1 align="center">Alex</h1>

<p align="center">A lightweight, 100% local AI chat app for Apple Silicon Macs.<br>
Connects silently to <a href="https://ollama.com">Ollama</a> with zero terminal windows, zero accounts, and zero cloud calls.</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/alex-window-light.png">
    <img src="docs/screenshots/alex-window-dark.png" width="640" alt="Alex local AI chat window running gemma4:12b">
  </picture>
</p>

> ## ⚠️ Disclaimer
>
> This app is:
> - **Vibecoded** — built with AI assistance. I don't write code by hand and don't know every line the AI wrote.
> - **Open source** — free to read, use, and modify under the MIT License.
> - **Zero data collection** — 100% local and offline. Alex only talks to Ollama on `127.0.0.1:11434` and never sends your data anywhere.
> - **Experimental** — it may have bugs, rough edges, or break without notice, and local AI models can make mistakes.
>
> **Use at your own risk.** There is no warranty of any kind. When in doubt, review the code yourself (or have your own AI check it) before running.
>
> **Found a bug or privacy concern?** Open an issue or send a PR and I will fix it right away.

---

## What it does

- **Native Apple Silicon & Liquid Glass.** Pure Swift and SwiftUI—no Electron or web wrappers. Supports Automatic, Light, and Dark themes with a synced Light/Dark Liquid Glass app icon.
- **Silent Ollama integration.** Checks `http://127.0.0.1:11434` on launch, starts `ollama serve` silently in the background if needed, shows a green/red status light, and cleans up its background process when you quit.
- **Model badges & mid-chat switching.** Detects **Text**, **Vision**, **Tools**, **Reasoning**, and **Parameter Size** via `/api/show`. Switch models mid-chat without losing history—each reply shows which model wrote it.
- **Custom Instructions.** Write how you want Alex to reply in **Settings → Instructions** (saved locally to `~/Alex/instructions.md`), or override/disable instructions per chat from the toolbar.
- **Fast 120 Hz streaming & attachments.** Smooth streaming Markdown with one-click copy on code blocks, non-hijacking scroll when opening **Reasoning**, drag-and-drop or `+` for text files, PDFs, and images, vision mismatch warnings, edit/retry for your last message, and a **Temporary Chat** mode that never touches disk.
- **True chat sleep & local files.** Inactive chats stay asleep on disk and wake only when opened. Active background chats finish cleanly if you switch chats and show a subtle breathing indicator light. Saved chats live in `~/Alex/chats/` as plain JSON you own.
- **Contained by default.** The AI can only interact inside the chat window—no filesystem, terminal, or system access.

---

## Install

### With [Homebrew](https://brew.sh)

```bash
brew tap printmoney/tap
```

```bash
brew trust printmoney/tap
```

```bash
brew install --cask alex
```

Homebrew asks you to trust third-party taps once before installing from them.

Update with `brew upgrade --cask alex`. Uninstall with `brew uninstall --cask alex` (add `--zap` to also remove app preferences; your chats and instructions in `~/Alex/` stay untouched).

### Manual download

1. Download `Alex-1.0.0-arm64.zip` from the [Releases page](https://github.com/printMoney/alex/releases).
2. Double-click the zip file and drag **Alex** into your **Applications** folder.

### Let macOS open it

Alex is **not notarized** by Apple (that requires a paid developer account), so macOS blocks it the first time, however you installed it:

1. Open **Alex** and click **Done** in the warning dialog.
2. Open **System Settings ▸ Privacy & Security**, scroll down to **Security**, and click **Open Anyway** next to Alex.
3. Confirm with your password or Touch ID. From then on it opens normally (macOS may ask again after an update).

---

## Requirements

- **Apple Silicon Mac** (M1 or newer) running **macOS 15+** (native Liquid Glass activates automatically on **macOS 26+**)
- **[Ollama](https://ollama.com/download/mac)** with at least one local model pulled:
  ```bash
  brew install ollama
  ollama pull gemma4
  ```
  *(If Ollama isn't installed yet, Alex shows a friendly one-click setup guide instead of crashing.)*
- **Swift 6 / Xcode** (only needed if building from source)

---

## Keyboard shortcuts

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

## Build from source

```bash
# Build a native Alex.app bundle
./scripts/build-app.sh
open build/Alex.app

# Or run directly via Swift Package Manager
swift run Alex

# Run unit tests
swift test
```

---

## Roadmap (v2)

- **Optional Chat Encryption** — Encrypt local `~/Alex/chats/` files at rest using Apple Keychain / CryptoKit.
- **Offline Voice Input** — Local on-device speech-to-text dictation with zero cloud audio uploads.
- **In-App Model Downloader** — Pull and manage Ollama models directly inside Alex.
- **Opt-In Local Mac Integrations** — Activate the permission-gated Reminders, user-selected folder access, Calendar, and Shortcuts toggles (always OFF by default).

---

## License

MIT — see [LICENSE](LICENSE).
