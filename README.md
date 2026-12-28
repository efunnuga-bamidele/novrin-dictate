# Novrin Dictate

Hold a key, speak, let go. The text appears where your cursor is.

- **One key**: Right ⌥, Right ⌘ or a shortcut of your own. A small panel shows that it listens and what it hears. Esc drops it.
- **Clean text**: no "um" and "uh", capitals, and spoken commands such as "new line", "new paragraph", "full stop" and "question mark".
- **Your words**: names spelled your way, and short words that become longer text.
- **Private**: your voice becomes text on this Mac. No sound is sent or saved.

## What it will not do

- Listen when you do not hold the key. Letting go switches the microphone off at once.
- Type into password fields.
- Type into another app or window than the one you started in. When you switch while speaking, the text waits for you with a Copy button.
- Read your clipboard. It writes there only when you click Copy.
- Keep texts, unless you switch the history on.

All rules are in [docs/design.md](docs/design.md).

## Permissions

Give them in System Settings, Privacy & Security. Dictate has a button for each.

| Permission | What for |
|---|---|
| Microphone | to hear you while you hold the key |
| Accessibility | to notice the key in every app, to see whether you are still in the same window and not in a password field, and to type |
| Speech Recognition | only on macOS 14 and 15 |

After an update macOS may ask for these again, because the app is not signed with a paid Apple account.

## Languages

Dictate offers the languages that are already on your Mac and downloads nothing. To add one, choose it in System Settings, Keyboard, Dictation; macOS then installs it. When a language cannot be done on the Mac, Dictate says so and does not listen.

Spoken commands work in English, German, French, Spanish and Italian.

## Limits

- Some apps, such as remote screens, may not take typed text. Use **Copy Last Text** in the menu bar then.
- In fields with one line, in terminals and in code editors with a terminal inside, "new line" gives a space. Dictate knows these apps by a list. In a terminal that is not on it, "new line" may run what you typed, so leave it out there.
- One dictation ends after five minutes.
- It has been tried on one Mac with Apple silicon and macOS 27. The download is for Apple silicon only.

## Install

Needs macOS 14 or later and Apple silicon. The app is not signed with a paid Apple account, so macOS blocks it the first time. Try to open it once, then choose **Open Anyway** in System Settings, Privacy & Security.

## Build

- `macos/Sources/DictateCore`: listening, recognising, cleaning and typing, without the window.
- `macos/Sources/NovrinDictate`: the app. It uses `novrin-kit`, which must be in the folder next to this one.

```bash
cd macos && swift test
```

```bash
macos/package.sh
```

The app and the disk image are then in `macos/dist`. The tests never use the microphone, other apps or the clipboard. One of them lets the Mac's own `say` speak into a file and recognises that.

For trying things out, in a debug build only. In the last three, the microphone, the recogniser, the other apps, the permissions and the clipboard are invented:

| Setting | Does |
|---|---|
| `NOVRIN_DATA=<folder>` | keeps settings and history there |
| `NOVRIN_DEMO=1` | plays one invented dictation after another |
| `NOVRIN_SNAPSHOT=<file.png>` | draws a window into a file and quits; `NOVRIN_SCENE` is `home`, `allow`, `words`, `texts`, `settings`, `listening`, `working`, `kept`, `password` or `needs`, `NOVRIN_SIZE` is `1200x900` or `smallest` |
| `NOVRIN_SELFTEST=<empty folder>` | drives the app with invented results and ends with code 0 when all was right |
