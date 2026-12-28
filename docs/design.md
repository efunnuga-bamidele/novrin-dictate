# Novrin Dictate for Mac: first version

Hold a key, speak, let go: clean text appears where the cursor is. For somebody who is not technical: one key, one small panel, plain words when something is missing.

Not in this version: hands-free listening, voice commands that control the Mac, editing by voice, translation, downloading languages, Windows, Linux and Android.

## Safety rules

These come before every feature. When a rule and a feature disagree, the feature goes.

1. **It listens only while the key is held.** The microphone starts when the key goes down and stops at the moment it goes up, before anything else is done. While it is on, the panel and the menu bar say so.
2. **It cannot be left on by accident.** Letting go can get lost (another app takes the keyboard, the Mac sleeps). So the app also asks the keyboard ten times a second whether the key is still down, and stops when it is not. It stops when the Mac sleeps, the screen locks or the user is switched, and always after five minutes. When the keyboard never says that the key is down, it stops after 30 seconds. What was heard in the last cases is kept for the user, not typed.
3. **No sound leaves the Mac, and none is saved.** Only Apple's recognisers that work on the Mac are used. When a language cannot be done here, the app says so and does not listen. There is no other way in the code.
4. **It downloads nothing.** Only languages that are already installed can be chosen. The app says where in System Settings macOS can add one.
5. **Never into a password field.** macOS's secure typing is checked before listening. The field itself is asked at the same moment; its app may take a moment to answer, and a password field then drops everything, even when the key is already up. Both are checked again before typing and before every piece of it.
6. **Never into the wrong place.** The app and window in front are remembered when the key goes down. When either is another one at the end, when the keyboard is in a panel of another app, or when the app does not answer these questions, nothing is typed. What was true when the key went down counts too, even when it is over at the end. Two limits: an app that reports no window at the start is not checked for windows, and when macOS itself does not say where the keyboard is, only the app's own answer counts. The keys go to that one app, not to whatever is in front, so a switch at the last moment cannot misdirect them either.
7. **What is not typed is kept.** The panel shows the text, why it was not typed, and Copy. It waits in the app until it is copied or deleted, or the app quits.
8. **The clipboard is never read, and written only by a Copy button.** See below.
9. **Nothing about the text is stored** unless the history is switched on. It is off at first. The last text stays in memory until the app quits, so it can be copied once more.
10. **A missing permission is explained**, with a button to the right place. It never fails without a word.
11. **Escape drops everything**, while listening and while the text is being made. Another key in the first second means a normal shortcut and does the same; later it only stops the listening, and the text is kept.

## Speech

| macOS | Recogniser | Why |
|---|---|---|
| 26 and newer | `SpeechTranscriber` | Apple: its modules do not send the voice to Apple. No speech permission needed |
| 26 and newer, when that one lacks the language or the Mac | `DictationTranscriber` | the same promise, older models |
| 14 and 15 | `SFSpeechRecognizer` | only with `requiresOnDeviceRecognition`, and only when `supportsOnDeviceRecognition` is true, since macOS ignores the first without the second. Needs the speech permission |

`AssetInventory` can download models. It is not used. The word list is given to the recogniser as a hint.

## How the text gets into the other app

Three ways were looked at.

- **Clipboard and ⌘V**: works almost everywhere, but the user's clipboard has to be read to bring it back. macOS asks the user about that, passwords may be on it, and nobody can tell when the other app has finished reading.
- **Setting the text through Accessibility**: many apps built on web pages say yes and do nothing.
- **Typing**: key presses that carry the text itself, sent to one app by its process number. **This one.** The clipboard is not involved at all.

Text goes in pieces of at most 20 UTF-16 units, never cutting a character in two. Between the pieces the rules 5 and 6 are checked again; when one fails, typing stops and the whole text is kept.

A line break is ⇧↩, because a plain ↩ would send the message in many chat apps. In fields with one line, in terminals and in editors that have one inside, where any ↩ would run a command, a line break becomes a space. Terminals and editors are known by a list of names, so one that is not on it, or a terminal inside a web page, still gets ⇧↩.

When the key goes down again while the text is still being made, listening starts as soon as that text is typed.

The app cannot see whether the other app took the keys. **Copy Last Text** in the menu is there for that.

## Clean text

In this order, all in `Cleaner`, without the recogniser:

1. Filler sounds go ("um", "uh" and what other languages say), with their commas. Can be switched off.
2. Spoken commands: new line, new paragraph, full stop, question mark, exclamation mark. In English, German, French, Spanish and Italian. "A new line of products" stays: after words like *a* or *the* it is not a command. Can be switched off.
3. The user's words get their own spelling, and the user's replacements are made: whole words, long ones first, in one pass, so no replacement changes another one.
4. Capitals at the start and after a sentence. Names such as iPhone, addresses and the user's own words keep their form.
5. A space at the end, so the next text does not stick to it. Can be switched off.

## Permissions

| Permission | For | When asked |
|---|---|---|
| Microphone | hearing, while the key is held | by the user's click |
| Accessibility | noticing Right ⌥ or Right ⌘ in other apps, seeing which window and what kind of field is in front, typing | by the user's click |
| Speech Recognition | only on macOS 14 and 15 | by the user's click |

While Right ⌥ or Right ⌘ is held, the app is told that another key was pressed, so that it can give way to a normal shortcut. It does not look at which one and keeps nothing. At other times it asks only for changes of ⌥, ⌘, ⌃ and ⇧. A shortcut of the user's own, such as ⌃⌥Space, needs no such look.

## Parts

`DictateCore` (no window, tested) and `NovrinDictate` (the app, on NovrinKit and NovrinUI).

| In Core | Does |
|---|---|
| `Dictation` | the one state machine: idle, listening, working, telling. All rules above are kept here |
| `SoundSource`, `Recogniser`, `Destination` | what it needs from the Mac, as protocols, so tests use invented ones |
| `Microphone`, `LocalRecogniser`, `Typist` | the real ones |
| `Cleaner` | the text rules |
| `Typing` | text to pieces and line breaks |
| `DictateStore` | settings, words, history |

`HoldKey` watches the key. `novrin-kit` only knows when a shortcut goes down, so Dictate registers its own to know when it goes up.

## Window

The family's backdrop and emblems. **Dictate**: what it does, the permissions that are missing, a field to try it in. **Words**: own words and replacements. **Texts**: texts that are waiting, and the history. **Settings**: key, language, clean-up, open at login.

The panel sits at the bottom of the screen, takes neither the keyboard nor, while listening, the mouse, and never makes Dictate the active app.

## Must hold

VoiceOver names, reduced motion, smallest window without cut-off buttons.

`NOVRIN_DATA`, `NOVRIN_DEMO=1`, `NOVRIN_SNAPSHOT` and `NOVRIN_SELFTEST` work in debug builds. Demo, pictures and self-test use an invented microphone, recogniser, destination and clipboard. The real ones are not even made.
