<p align="center"><img src="docs/logo.png" width="128" alt="Tape's icon: a reel of tape"></p>

# Tape

Records meetings and calls on a Mac: the screen, the other people and you, with or without headphones. Afterwards it writes a transcript that knows who spoke. Everything stays on your Mac.

<p align="center"><img src="docs/panel.png" width="300" alt="The panel: what to record, quality, voice, transcript and a Record button"></p>

- **Screen, one window, or sound only.**
- **Both sides of the call.** The call's sound is taken from macOS before it reaches the speakers or headphones, and your microphone is recorded beside it. Meters show that both are heard, and a warning appears if one stays silent.
- **Transcript** with "You" and "Others", made on the Mac with Apple's speech engine.
- **A star on the screen** marks important moments. The transcript starts with them, quoting about 30 seconds before and 10 seconds after. Drag it anywhere, or switch it off.
- **Three quality levels**, from about 1.4 GB down to about 270 MB an hour. Sound is recorded the same in all of them.
- **Hard to lose.** The recording is written to disk as it happens. After a crash, Tape saves what was there the next time it opens. The transcript is made afterwards by a separate process, so it cannot harm a recording.

Shortcuts: ⌃⌥⌘R records or stops, ⌃⌥⌘M marks a moment. Recordings are in `Movies/Tape`, one folder per meeting. Tape never deletes them.

**Tell people when you record them.** In many places the law requires it.

## Install

Requires an Apple silicon Mac with macOS 26 or later, and Xcode 26 or later.

```sh
./build.sh            # builds build/Tape.app and runs the self-tests
./build.sh install    # also copies it to ~/Applications and opens it
```

On first use, allow **Microphone** and **Screen & System Audio Recording**, then open Tape again.

`build.sh` signs with your "Apple Development" certificate if you have one, otherwise ad hoc. A certificate puts your name or email in the built app, so don't share an app built that way.

## Privacy

Tape has no server and sends nothing anywhere. The only download is Apple's own language model, the first time you make a transcript in a new language. Available languages are the ones Apple's engine supports.

## How it works

| File | What it does |
|---|---|
| `Capture.swift` | Screen, call sound and microphone from ScreenCaptureKit |
| `Recording.swift` | Writes them to disk in step, filling gaps when a device changes |
| `Finishing.swift` | Mixes both voices into one file, and makes the transcript |
| `Recorder.swift` | Start, stop, saving and recovery |
| `Panel.swift`, `Popup.swift`, `Star.swift` | The menu bar panel, how it opens and closes, and the floating star |
| `SelfTest.swift` | Tests with made-up sound and pictures; nothing is captured |

## License

MIT
