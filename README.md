# Suara 🎙

Hold-to-talk dictation for macOS, tuned for **English + Bahasa Indonesia**, including switching languages mid-sentence.

Hold **Right ⌥ (Option)**, speak, release. The text is pasted wherever your cursor is.

Written in Swift with no third-party dependencies.

## Features

- **Dictate**: hold Right ⌥. Transcribed with Groq `whisper-large-v3-turbo` or OpenAI `gpt-4o-transcribe`.
- **Structurize**: hold Right ⌘ instead. An LLM removes filler words and turns lists into bullets, without translating.
- **Screen assistant**: start with "Layar, …" or "Screen, …" to ask about the window in front of you, for example "Layar, draft a reply to this".
- **Replacement dictionary**: fix names and jargon that Whisper keeps misspelling.
- Pauses your music while you talk and restores your clipboard text afterwards.

### How language detection works

Whisper's own detector often labels short, accented English clips as Indonesian and then *translates* them. In auto mode with Groq, Suara transcribes each clip twice in parallel, once forced to English and once to Indonesian, and keeps the result with the higher confidence.

## Privacy

- Audio is sent to the provider you choose (Groq or OpenAI). There is no offline mode.
- With the screen assistant on (the default) and Screen Recording allowed, Suara captures the front window each time you hold the key. The image is only uploaded when your sentence starts with a trigger word, to Gemini, Groq or OpenAI depending on which keys you set. Turn this off under **Skills**.
- API keys are stored in plain text in `~/.suara/config.json`, readable only by your user account.
- Dictated text is not written to the log (`~/Library/Logs/Suara.log`).

## Build

Requires macOS 14+ and the Xcode command line tools.

```bash
./build-app.sh
open build/Suara.app
```

The app is ad-hoc signed, not notarized. On another Mac, macOS will ask for confirmation before opening it.

## Set up

1. Click 🎙 in the menu bar → **Set Groq API Key…** (or OpenAI, then switch **Engine**).
2. Allow these in System Settings → Privacy & Security:
   - **Microphone**: to record
   - **Accessibility** and **Input Monitoring**: for the hotkey and pasting
   - **Screen Recording**: only for the screen assistant
3. Restart Suara if the hotkey does not respond after granting access.

## Configuration

Most settings are in the menu. The rest live in `~/.suara/config.json`, created the first time you change a setting:

| Key | What it does |
|---|---|
| `prompt` | Sample text that biases Whisper towards your vocabulary |
| `replacements` | `{"what Whisper hears": "what you want typed"}` |
| `screen_trigger` | Words that start the screen assistant |

## License

[MIT](LICENSE)
