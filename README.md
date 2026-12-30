# GlossPop

**English** | [简体中文](README.zh-Hans.md)

**Swipe-to-translate for macOS.** Select text anywhere, press one hotkey, and get an **LLM translation that's also a dictionary and a grammar tutor** — streamed into a near-cursor panel that **leaves your clipboard untouched by default** and **never steals focus**.

![macOS 15+](https://img.shields.io/badge/macOS-15%2B-black?logo=apple) ![Universal](https://img.shields.io/badge/Universal-Apple%20Silicon%20%2B%20Intel-blue) ![License: AGPL-3.0](https://img.shields.io/badge/License-AGPL--3.0-green) [![Latest release](https://img.shields.io/github/v/release/Goldenmonstew/GlossPop)](https://github.com/Goldenmonstew/GlossPop/releases/latest) ![Downloads](https://img.shields.io/github/downloads/Goldenmonstew/GlossPop/total)

<p align="center">
  <a href="https://github.com/Goldenmonstew/GlossPop/releases/latest"><b>⬇️&nbsp;&nbsp;Download GlossPop</b></a> — free, notarised by Apple, auto-updates
</p>

<p align="center">
  <img src="docs/card.png" width="440" alt="GlossPop near-cursor card: an instant bilingual dictionary entry for 会议, with bold senses and dimmed example sentences">
</p>

The UI follows your system language — English, 简体中文, 繁體中文, 日本語, 한국어, Français, Deutsch, Español, Русский.

## What makes it different

Most swipe-translators are fragile (resident event taps that lag the system, clipboard pollution) and just dump a flat translation. GlossPop is **input-aware** and reliable:

- 🧠 **It adapts to what you select.** A word or phrase → a full **dictionary** entry (pronunciation, part-of-speech senses, examples, synonyms, idioms). A sentence → **translation + analysis**: subject/predicate/object, grammar points, and notes on idioms or tricky terms — all explained in *your* language, not the source's. A whole paragraph keeps the translation and notes but skips the per-sentence breakdown. Plain phrases → a clean streamed translation.
- 🔑 **Your model.** Translation runs on the LLM you choose — **bring your own key** to an OpenAI- or Anthropic-compatible endpoint (cloud, a relay, or a local **Ollama** / **LM Studio**), or use on-device **Apple Foundation Models** where available. Sentences can also be translated **entirely on your Mac**, instantly, before or instead of the model.
- 🔊 **It reads aloud.** British and American pronunciations for words, whole sentences from the card, and any word in a sentence with a tap — offline, with the voices already on your Mac.
- 🔒 **Zero side-effects.** Accessibility-first capture — no `CGEventTap`, no simulated key presses, the clipboard is never touched by default, focus never leaves your app. A provenance badge tells you exactly where your text went.

<p align="center">
  <img src="docs/sentence-card.png" width="440" alt="GlossPop sentence card: a Chinese translation, the subject/predicate/object kept in the original English, grammar points, and a note explaining the idiom 'call it a day' — the whole analysis written in the reader's own language">
</p>

## Install

1. Download the latest **`GlossPop-x.y.z.dmg`** from the [**Releases**](https://github.com/Goldenmonstew/GlossPop/releases/latest) page (notarized by Apple).
2. Open the DMG and drag **GlossPop** to **Applications**.
3. Launch it — its window opens and a 💬 icon appears in the menu bar. To read the text you select, GlossPop needs a permission in System Settings ▸ Privacy & Security; the card you get on your first translation takes you there:
   - macOS 27.3 and later: **System & App Protection Override**. Click **+**, add GlossPop and click **Choose Apps** to allow only the apps you read in. Set them to **Always**, or macOS asks again every day. There is no need for **Override System Protections**, which allows every app at once.
   - macOS 27.0 to 27.2: turn on GlossPop under **Device Control and Data Access**.
   - macOS 15 and 26: turn on GlossPop under **Accessibility**.

   With this permission GlossPop reads the text you select and, if you turn on the copy fallback, chooses **Copy** in that app's menu. It presses no keys and does not watch the keyboard.

   macOS has no permission for the selection or the clipboard alone. To use GlossPop without granting any, copy the text (⌘C) and then press the shortcut: it reads what you have just copied, only at that moment, and leaves the clipboard as it is.

Updates are delivered automatically via [Sparkle](https://sparkle-project.org) (or menu ▸ Check for Updates…).

## Use

- Select text in any app → press **⌃⌘T** → the panel pops up near your cursor.
- Press **⌃⌘L**, or choose **Look Up…** in the menu-bar menu, to type a word or sentence instead of selecting one. It works in both directions: a word gives its dictionary entry, and a sentence in your own language gives a translation plus, with a model configured, two or three other ways to say it, each with its tone and when to use it. **Return** looks it up; **Esc** or a click elsewhere closes it.
- On the card of a word in your own language, **Compare Words** asks your model which translation fits: what each one describes, how they differ, and an example of each. The word is sent only when you click it.
- As you type, the look-up field completes words and phrases and corrects misspelt ones from the dictionaries and spelling checkers already on your Mac, so nothing you type is sent anywhere. **↑** and **↓** move through the list. An empty field, or **↓** at the end of the text, lists recent look-ups: those since launch, kept in memory only, and your Translation History if you turned it on.
- When the system dictionary has no entry for a word that looks misspelt, the card asks **Did you mean** and lists likely spellings; click one to look it up.
- Selected, copied and typed text is tidied before it is looked up: a word broken across two lines is joined again, and quotation marks or brackets around a word are dropped. A sentence that mixes Chinese and English is treated as the language its grammar belongs to, so “my flight 晚点了” is translated into English.
- Press **⌃⌘X**, or choose **Read Text from Screen…** in the menu, and drag over an image, a scanned PDF or anything else that cannot be selected. The text appears in the look-up field, where you can correct it, with its translation. Recognition runs on your Mac and the screenshot is deleted at once. macOS asks for **Screen Recording** permission the first time; nothing else in GlossPop needs it.
- **Esc** or click away to dismiss. The selection in the source app stays intact.
- Open **Settings…** from the menu-bar icon to change the shortcuts and choose the target language, output mode, and translation engine.
- On a card for an English word or phrase (including phrasal verbs such as *give up*, and words the system dictionary does not have), the ↗ button looks it up in the Cambridge Dictionary in your browser.
- When the system dictionary files a word under another form (*ordering* under *order*, *colors* under *colour*), the card keeps the word you selected, reads it aloud as written and shows the entry as “→ order”. With *Offline first, AI for missing words*, the AI dictionary also explains the exact form.

## The window (v1.5)

The shortcuts bring up a small card and then get out of the way. For longer reading there is also an ordinary window:

- Open GlossPop from the Dock, Launchpad or Spotlight, or choose **Open GlossPop** in the menu-bar menu. Type or paste a word or sentence at the top, read the result as a page, and pick up earlier look-ups in the sidebar. Closing the window leaves GlossPop running in the menu bar, and it does not open when GlossPop starts at login.
- The window and the card work side by side: a look-up on one never interrupts the other. Text you select in the window works with the translation shortcut too.
- **Look up copied text** (off by default): tick *Look up copied text when I switch to this window* on the window's first page, or in Settings ▸ *Capture*. Then copy something in any app and switch to GlossPop, and the result is already on its way. Text you are still typing is never replaced.

## Personal vocabulary (v1.1)

- Use the result card actions to **copy the result** or save a word or phrase to your vocabulary.
- Open **Vocabulary** from the menu bar to search saved entries, filter them by language pair, and remove individual entries or clear the library.
- Export the whole library as CSV or as Anki-compatible UTF-8 text. The CSV uses UTF-8 with a byte-order mark so spreadsheet apps open it correctly. CSV is intended for external use, not as a lossless backup, and GlossPop cannot currently import it.

## Pronunciation (v1.3)

- **Word cards** show the British and American transcriptions with a speaker button for each, or only the accent you choose. Words that change pronunciation with their part of speech (*record*, *present*, *content*…) list every reading separately. Transcriptions come from the macOS system dictionary, printed in the notation learner's dictionaries use (/hedʒ/, /ˈwɔːtər/). A regular form the dictionary files under another word (*hedging* under *hedge*) shows its own transcription when it can be worked out reliably. The speaker buttons pronounce the headword from the dictionary's transcriptions, so loanwords and names such as *Ibiza* or *Nehru* follow the dictionary rather than a guess from the spelling. Dish names, brands and personal names met in English text (*paella*, *Merriam*, *biryani*) are read and translated as English.
- **Sentence cards** read the original text aloud from the footer speaker as soon as the card appears, without waiting for the translation, and highlight each word as it is spoken. Tap any word of the original to hear it on its own (for text of up to 240 words). English words with more than one reading are pronounced according to their role in the sentence wherever the context settles it. Symbols, units, ranges and dates are read as words in English and Chinese: “≤ 5 µm”, “Mon–Fri”, “每次1–2片”. An original longer than three lines shows its first two above the translation; the chevron at its end shows the rest.
- Settings ▸ *Pronunciation* chooses which accents word cards show (British, American or both) and the speaking speed, and can read words or sentences aloud automatically. With one accent shown, all English is read in it; with both, *English accent* chooses the one used for reading aloud.
- Speech uses the voices already installed on your Mac, so it works offline and for any language that has a system voice. Better-sounding voices can be downloaded in System Settings.

## Translate sentences without a cloud model (v1.3)

Settings ▸ *Sentences* ▸ **Sentence translation** decides who translates a sentence:

- **Instant first** (default) — an on-device translation appears at once, then your model's translation replaces it once it has caught up, and adds the analysis.
- **Model only** — sentences go straight to your model, as before.
- **Offline only** — sentences are translated on your Mac and never sent anywhere, unless you click **Other Wordings** on a sentence you looked up in the look-up field or the window, which sends that one to your model.

**Instant engine** chooses the on-device translator:

- **macOS** — Apple's built-in translation (macOS 26 or later). Download the languages you need in System Settings ▸ General ▸ Language & Region ▸ Translation Languages.
- **Local model** — Tencent's [Hy-MT2 1.8B](https://huggingface.co/tencent/Hy-MT2-1.8B-GGUF) translation model (Apache-2.0), run through [llama.cpp](https://github.com/ggml-org/llama.cpp) and noticeably better with idioms. On Apple silicon, click **Download (1.13 GB)** in Settings: GlossPop fetches the official GGUF from Hugging Face, or from ModelScope if that fails, resumes an interrupted download, checks its SHA-256 before use and keeps it in its Application Support folder (**Delete…** removes it). A pinned, Metal-accelerated `llama-server` ships inside the app, so there is nothing else to install. On Intel Macs, or to use another GGUF or server, install llama.cpp (`brew install llama.cpp`) and pick the files with **Choose…**. GlossPop starts `llama-server` only when a sentence needs it, lets it unload the model after ten idle minutes, and stops it when you quit. It uses about 1.5 GB of memory while loaded and translates a sentence in about a second on Apple silicon. It covers 30-odd languages and needs no language downloads.

Sentence analysis (subject/predicate/object, grammar points) still needs a general model; on-device translation gives the translation only. **Syntax analysis** turns it on or off and is hidden when sentences are offline only, as are custom prompts.

## Bring your own model (BYOK)

<p align="center">
  <img src="docs/settings.png" width="420" alt="GlossPop settings: provider, model, reasoning effort and model compatibility assessment">
</p>

Settings ▸ *Translation model* (the line at the top says what currently uses the model: sentence translation, the AI dictionary, or only **Explain with AI**):

1. **Provider / Endpoint** — choose an OpenAI or Anthropic Messages provider, or configure a custom relay/local endpoint. Alibaba Cloud Model Studio has separate built-in **OpenAI-compatible** and **Anthropic-compatible** presets; to use a workspace-specific API Host, select **Custom / relay** and enter that host with the matching API format and path.
2. **API key** — stored in your macOS **Keychain**, never anywhere else, separately for each endpoint (scheme, host and port, so `http://` and `https://` on the same host never share a key): a key is only ever sent to the endpoint it was entered for, and switching provider shows that provider's own key. Custom relays support Bearer, `x-api-key`, or no authentication; provider-specific OAuth and request-signing schemes are not supported. **Automatic** uses Bearer for OpenAI, `x-api-key` for Anthropic, and no API key for localhost.
3. **Model** — type its ID, or fetch the list when the endpoint exposes `/v1/models`. Alibaba Cloud Model Studio's Anthropic endpoint does not provide a model list, so enter its model ID manually. **Check compatibility** uses GlossPop's built-in sample text and prompts to exercise the real streamed-translation, AI-dictionary and sentence-analysis paths, check output language, and report each stage's latency. Custom prompts are neither sent nor assessed.
4. Changes apply immediately — the first check on a new cloud host sends only the disclosed built-in sample text and prompts, and doubles as your one-time consent for future selected text. Every confirmed host is remembered, so switching back to one needs no new check. Until a host is confirmed, none of your selected text is sent to it; fetching the model list contacts the endpoint with the API key entered for it and sends no text.

When the endpoint is a cloud/relay host, the panel's footer is badged **“cloud”** so you always know your text left the machine; loopback (`localhost`) is badged **“on-device”**. The UI is localised into English, 简体中文, 繁體中文, 日本語, 한국어, Français, Deutsch, Español and Русский, following your system language.

## Privacy

- **Zero clipboard by default**, and the word/phrase path can run fully offline (macOS system dictionary). None of your selected text is ever sent to a cloud host until you configure one and confirm it once via **Check compatibility**; that check reads no selection, clipboard, history or vocabulary, sends only its disclosed built-in sample text and prompts, and never sends or assesses your custom prompts. Fetching the model list contacts the endpoint with the API key entered for that endpoint and sends no text. If an endpoint redirects to a different address (another host, port or scheme), GlossPop refuses to follow it, so neither your key nor your text reaches that address.
- **On-device features stay on your Mac.** Pronunciation, the macOS instant engine and the local translation model send nothing over the network. The local model's `llama-server` listens on the loopback interface only and is protected by a random key created for each launch. GlossPop downloads the translation model only when you click **Download**, from Hugging Face or ModelScope; the request carries none of your text or settings. It never downloads executable code: `llama-server` ships inside the signed app.
- **Cambridge Dictionary links.** The ↗ button opens the word or phrase on dictionary.cambridge.org in your browser, and only when you click it; GlossPop itself never contacts the site.
- **Copied text** is looked up only if you turn that on, or if you press the translation shortcut while macOS does not let GlossPop read your selection. The shortcut takes only text copied since you switched to the app in front, and the card says so. GlossPop reads the clipboard only at the moment you switch to its window or press the shortcut, never in the background, and never changes it; when you switch apps, it only notes whether something new has been copied, not what. Copied text is treated like a selection, so depending on your settings it may be sent to your model. Items that password managers mark as private are not read at all, and addresses, file names, lone passwords and text that seems to hold a password or an access key are not looked up. That last check is a best effort: if you often copy secrets as plain text, leave the option off.
- Selections are read directly in most apps, web browsers and Pages included. The optional copy fallback for apps that keep their selection to themselves, such as WeChat, is **off by default**; when on, it restores your clipboard immediately.
- By default, your selection isn't stored or logged. If you enable **Translation History**, selections and their available results are kept locally in plain text; explicitly saving a word or phrase also stores that selected term and its dictionary results in the local vocabulary.
- Active vocabulary entries are kept locally in plain text and can be deleted individually, cleared together, or exported at any time. If GlossPop preserves a damaged vocabulary file during recovery, it shows the backup location so you can review or delete it in Finder.

## Build from source

Requires Xcode 26+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
make llama-server   # optional: build the pinned llama.cpp server bundled for Apple silicon (needs cmake)
make build          # xcodegen generate + xcodebuild
make run            # build + launch
make test           # unit tests
```

Without `make llama-server`, the app builds without the bundled server and the local engine falls back to a Homebrew `llama-server`.

Maintainer release pipeline (Developer ID sign → notarize → DMG → Sparkle appcast) lives in [`scripts/release.sh`](scripts/release.sh).

## Contributing

Issues and PRs welcome — see [CONTRIBUTING.md](CONTRIBUTING.md). macOS 15+, Universal (Apple Silicon + Intel), Swift 6 (strict concurrency).

## License

[AGPL-3.0-or-later](LICENSE). © 2026 wanruncong. The app bundles llama.cpp's `llama-server` (MIT); its licence notices are in `GlossPop.app/Contents/Resources/Licenses/llama.cpp`.
