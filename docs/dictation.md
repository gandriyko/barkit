# Dictation

By default Dictation runs everything on this Mac, offline. BarKit records the microphone itself (AVAudioEngine) and turns speech into text with whisper.cpp. Only the optional [Cloud model](#cloud-model-openai) sends recordings to OpenAI, and only the optional [translation](#translation-claude-code) sends text to Anthropic.

## Usage

- Tap the dictation key to start recording and tap it again to stop. Or hold it while you speak (push-to-talk): the release stops the recording. A press shorter than 0.4 s is a tap.
- Start speaking after the tick: the microphone needs about 0.2 s to start (a Bluetooth headset longer).
- The key is <kbd>F5</kbd> by default; **Dictation → Key** changes it to <kbd>Right ⌥</kbd> or <kbd>⌥</kbd> <kbd>Space</kbd>. Right Option with another key types as usual: the recording that its press started is dropped without a sound.
- With **Dictation → Show Text While Speaking** on (off by default), a panel at the bottom of the screen shows the text recognized so far while you speak. It starts after about 1 s of audio and refreshes every 1–2 s (**Accurate** is slower than **Fast**). It is a preview of the last 20 s: words at its end can change. A pause of 0.7 s refreshes it at once. BarKit types only the final text, recognized from the whole recording. When you stop after a pause and the recording is under 20 s, that is the text already in the panel, so it comes without a second recognition. Without the panel the GPU works only after the recording.
- BarKit types the text into the frontmost app as key events about a second after the recording stops: the model loads while you speak. The clipboard stays untouched. Screen Sharing is the exception: it sends the remote Mac key codes, so each key event would type "a". There BarKit pastes the text with <kbd>⌘</kbd> <kbd>V</kbd> and puts the old clipboard back 2 seconds later. Screen Sharing sends the remote Mac a new clipboard only when its window becomes active, so before the paste the window loses the focus for a moment and gets it back. BarKit drops the final period that Whisper adds.
- A forgotten recording is dropped without typing anything: after 5 seconds with no speech from the start, or after 10 seconds of silence after speech. Recording stops by itself after 5 minutes.
- While another Mac watches this one through Screen Sharing (`screensharingd` runs), the dictation key does nothing here: the BarKit on the other Mac records and types the text through Screen Sharing. **Dictation → Off During macOS Screen Sharing** (on by default) turns this off.
- Problems (no speech, missing tools) show next to the menu item. While Dictation is on and Microphone or Accessibility is not allowed, the item shows a yellow warning icon and names the missing permission, and an item under **Enabled** in its submenu opens that permission's settings.

## Setup

Dictation with a local model needs three things (the [Cloud model](#cloud-model-openai) needs none of them, only an API key):

| What | Where BarKit looks | Size |
|---|---|---|
| `whisper-server` and `whisper-cli` from `whisper-cpp` (speech to text) | `PATH`, `/opt/homebrew/bin`, `/usr/local/bin` | Homebrew |
| Whisper model: `ggml-large-v3-turbo.bin` (**Fast**, the default) or `ggml-large-v3.bin` (**Accurate**). BarKit downloads the chosen one from Hugging Face when it is missing | `~/.local/share/whisper-cpp/` (any other `ggml-*.bin` there also works) | 1.6 GB / 3.1 GB |
| [Silero VAD](https://github.com/snakers4/silero-vad) model `ggml-silero-v6.2.0.bin` (voice activity detection: cuts silence and pauses before Whisper, so a recording without speech types nothing) | `~/.local/share/whisper-cpp/vad/` | under 1 MB |

### Install (an AI agent can run these steps as is)

Every step is safe to run again: it skips what is already in place.

1. Install whisper.cpp. No `brew`? Install Homebrew first from https://brew.sh

   ```zsh
   brew list whisper-cpp >/dev/null 2>&1 || brew install whisper-cpp
   ```

2. Download the Whisper model (1.6 GB, a few minutes). BarKit also does this by itself when Dictation is on, and shows the progress in **Dictation → Model**:

   ```zsh
   test -s ~/.local/share/whisper-cpp/ggml-large-v3-turbo.bin || curl -fL --create-dirs \
     -o ~/.local/share/whisper-cpp/ggml-large-v3-turbo.bin \
     https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo.bin
   ```

3. Download the speech detection model:

   ```zsh
   test -s ~/.local/share/whisper-cpp/vad/ggml-silero-v6.2.0.bin || curl -fL --create-dirs \
     -o ~/.local/share/whisper-cpp/vad/ggml-silero-v6.2.0.bin \
     https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v6.2.0.bin
   ```

4. Check the whole pipeline without a microphone. macOS `say` makes a test phrase:

   ```zsh
   t=$(mktemp -d) && say -o "$t/check.aiff" "Testing BarKit dictation" \
     && afconvert -f WAVE -d LEI16@16000 -c 1 "$t/check.aiff" "$t/check.wav" \
     && whisper-cli --vad --vad-model ~/.local/share/whisper-cpp/vad/ggml-silero-v6.2.0.bin \
          -m ~/.local/share/whisper-cpp/ggml-large-v3-turbo.bin -l en -nt -np -f "$t/check.wav" 2>/dev/null
   ```

   Expected output: ` Testing bar kit dictation.` (spelling may differ). Empty output or an error means a step above failed.

5. Build and install BarKit: `./Scripts/install.sh`

### Steps only a person can do

An agent can't click through these macOS dialogs. Ask the user to:

1. Create a signing certificate once (no Apple ID needed). It keeps the permissions below across rebuilds:
   1. Open Keychain Access. In the menu bar, choose **Keychain Access → Certificate Assistant → Create a Certificate…**
   2. Keep the suggested Name (the account name), keep Identity Type **Self Signed Root**, set Certificate Type **Code Signing**.
   3. Click **Create**, then **Continue**, then **Done**.
   4. Rebuild: `./Scripts/install.sh`
2. Open the BarKit menu and choose **Dictation (F5) → Enabled**.
3. Allow microphone access in the dialog.
4. Turn BarKit on in **System Settings → Privacy & Security → Accessibility**. BarKit needs it to type the text. Without it, BarKit copies the text to the clipboard instead.

To check the certificate from a terminal: `security find-identity -p codesigning` lists it (the `CSSMERR_TP_NOT_TRUSTED` note is expected and harmless). `Scripts/build.sh` signs with the certificate named after the account (`$USER`) and prints a warning when it is missing. Set `BARKIT_SIGN_IDENTITY` to use another name. Without the certificate the build is signed ad-hoc, its signature changes on every build, and macOS resets both permissions.

## Language and model

- By default (**Dictation → Language → Detect from Speech**) Whisper detects the language from the speech (`-l auto`), whatever the keyboard layout, in one pass. It always goes with the Ukrainian prompt: Whisper often hears Ukrainian as Russian, and the prompt keeps the text Ukrainian, while English and Russian speech stay English and Russian. Short phrases often come out in the wrong language: about half of the live "Привіт, як справи" tries were heard as Russian ("Прави так справжі"). **Language** shows the language Whisper detected last. `whisper-server` runs with `-nlp`: the probabilities of all languages cost 0.7 s per recording.
- With **From Keyboard Layout**, the layout at the first press of the dictation key sets the language: a Ukrainian layout gives Ukrainian (`-l uk`), a Russian layout gives Russian (`-l ru`), any other layout gives English (`-l en`). Ukrainian speech with an English layout also comes out as English text: Whisper translates it, with rougher wording. `large-v3-turbo` ignores Whisper's `-tr` translate flag. Ukrainian and Russian use a prompt that keeps English technical terms; English goes without it. The prompt is a constant in `BarKit/Vocabulary.swift`; [Dictation config](#dictation-config) extends it.
- **Ukrainian**, **English** or **Russian** fixes the language: no detection, so it is the fastest, and short phrases don't go to the wrong language. Speech in another language comes out garbled or translated: with Ukrainian, English speech gives "Чеки гид статус".
- **Dictation → Model**: **Fast** (large-v3-turbo) takes about 0.8 s for a short phrase and 1.9 GB of memory while a recording is in work. **Accurate** (large-v3) writes technical terms better ("git status" instead of "дзецтейтіс"), takes 1.1–1.3 s (2.3 s for a 12 s phrase) and 3.5 GB. The memory is used only from the key press until the text is typed: `whisper-server` stops after each recording. A missing model downloads in the background (`curl -C -` resumes a broken download); dictation goes on with the model already there until it is done.

## Dictation config

**Dictation → Edit Config…** opens `~/Library/Application Support/BarKit/dictation.conf` in your default text editor (`open -t`). BarKit creates it the first time, with a description of every line type and the limit in comments. BarKit reads the file at the start of each recording, so a change works from the next recording without a restart.

```
# A term on its own line: the model spells it as written
Kubernetes

# A replacement: what the model hears => what BarKit types
дзецтейтіс => git status

# Several forms of a word on one line
пуш, пуша, запуш => push
```

- **Terms** go to the model in every language: at the end of the Whisper prompt, and to the Cloud model as `keywords[]` after the built-in terms. A term helps the model but doesn't force it.
- **Limit:** terms together take at most 300 characters. What doesn't fit is left out, with a warning in the log. Whisper keeps the last 224 tokens of a prompt and drops its start, the built-in sentences, which take about half.
- **Replacements** change the recognized text before BarKit types it, in the preview panel too: whole words only, the left side ignores case. Commas separate several forms on the left side. An empty right side removes the word.
- No rules such as "write numbers as digits": Whisper takes its prompt as the text spoken before the recording, not as instructions, and ignores them. In a test with a synthetic voice, such rules changed nothing, while sentences in the wanted style did.
- **Numbers** come out as digits ("5 хвилин", "8080", "25%") because the built-in sentences write them that way. This is a strong hint, not a guarantee: "один брат і дві сестри" and ordinals such as "перший" stay words.
- To check the parser after a change: `cat BarKit/Vocabulary.swift Scripts/check-vocabulary.swift | swift -`

## Cloud model (OpenAI)

**Dictation → Model → Cloud** sends each finished recording to OpenAI's `gpt-transcribe`. It needs an internet connection and your own OpenAI API key, and OpenAI bills that key's account ($0.0045 per minute of audio in December 2026).

1. Create a key at https://platform.openai.com/api-keys. Don't use another person's key: OpenAI's terms forbid sharing keys.
2. Choose **Dictation → Model → Cloud** and paste the key. **Model → OpenAI API Key…** replaces or removes it later.

- The key is stored in the macOS login Keychain (`com.barkit.app.openai`), not in a file.
- The text panel doesn't show while you speak: every preview would be a paid upload.
- BarKit doesn't send a recording without sound. When a request fails, the problem shows in the menu and the recording is lost; BarKit doesn't fall back to a local model.
- **Detect from Speech** gives OpenAI Ukrainian, English and Russian as hints. The other language modes give one.

## Translation (Claude Code)

With **Dictation → Translate to English → Claude Code** chosen (**Off** by default), a dictation that starts with "Англійською" or "English" is typed in English: "Англійською, привіт, як справи" types "Hi, how are you". Any other dictation is typed as before.

- It needs [Claude Code](https://claude.com/claude-code) installed and logged in. BarKit runs `claude -p` with the Haiku model and your login there, so translations count toward that account's limits.
- The recognized text goes to Anthropic. The recording stays on this Mac (with a local model).
- The model also fixes recognition errors, and gets the terms from [Dictation config](#dictation-config).
- A translation adds 2–3 s. The preview panel shows the text as spoken.
- When the translation fails or takes over 20 s, BarKit types the text as spoken, without the first word, and shows the problem in the menu.
- The dictation key does not start a recording during a translation. A press of it stops the translation: BarKit types the text as spoken at once.
- "Англійською" is the safer word in Ukrainian or Russian speech. After "English" Whisper may write the next words in Latin letters by their sound ("Per virka" for "перевірка"), and the translation of those is wrong.
- The first word must come out as written here, or as "Англійської" or "Enlish", two forms Whisper also writes for them. Whisper may spell "English" in Cyrillic inside Ukrainian or Russian speech, and with **Language → English** it writes "Англійською" in English: BarKit then types the text as it is, untranslated.
- The words name the language and are not "Переклади" or "Переведи": those also mean "move" ("Переведи задачу в статус QA").
- The text is typed into the app that is frontmost when the translation arrives, so stay in it while you wait.
- The words and the target language are constants in `BarKit/Vocabulary.swift`. A sentence that starts with one of the words is always taken as a request to translate.

## Troubleshooting

- On Apple keyboards, F5 reaches apps only with `fn` or with **Use F1, F2, etc. keys as standard function keys** turned on. Right Option and Option-Space work without it. Right Option needs Accessibility permission.
- After a USB microphone or webcam reconnects, macOS can leave BarKit with an old list of audio devices: the key beeps and nothing is recorded. BarKit then restarts by itself (at most once in 10 minutes). Press the key again after the restart.
- Dictation does nothing: open the BarKit menu. The problem shows next to **Dictation (F5)**. Logs: `/usr/bin/log show --last 10m --predicate 'subsystem == "com.barkit.app" AND category == "Dictation"'`
