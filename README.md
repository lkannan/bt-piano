# 🎹 BT Piano

Turn any Bluetooth keyboard into a musical instrument on macOS — while your built-in keyboard keeps working normally for typing.

## Features

- **Exclusive keyboard capture** — Your Bluetooth keyboard becomes a piano. No keystrokes leak to macOS.
- **Targeted audio routing** — Send sound to a specific Bluetooth speaker while your Mac speakers stay silent.
- **16 instruments** — Piano, Electric Piano, Organ, Guitar, Violin, Trumpet, Flute, Synths, and more.
- **Octave shifting** — Use arrow keys to reach the full MIDI range (C0–C9).
- **Polyphonic** — Play chords! Multiple simultaneous notes are supported.
- **Auto-discovery** — Interactive device picker on first run. No source editing needed.
- **Config persistence** — Saves your device choices to `~/.config/bt-piano/config.json`.
- **Zero dependencies** — Pure Swift, uses only macOS system frameworks.

## Prerequisites

- macOS 12+ (Monterey or later)
- Swift compiler (included with [Xcode Command Line Tools](https://developer.apple.com/xcode/resources/))
- A Bluetooth keyboard paired to your Mac
- (Optional) A Bluetooth speaker paired to your Mac

```bash
# Install Xcode Command Line Tools if you don't have Swift
xcode-select --install
```

## Quick Start

```bash
# Clone
git clone https://github.com/user/bt-piano.git
cd bt-piano

# Build
make build

# Run (sudo required to seize the keyboard hardware)
sudo make run
```

On first run, you'll see an interactive picker to choose your keyboard and speaker.

## Usage

```bash
# Interactive mode (picks devices, saves config)
sudo ./piano

# List available keyboards
./piano --list-keyboards

# List available speakers
./piano --list-speakers

# Specify devices directly
sudo ./piano --keyboard 046D:B342 --speaker 78-0A-DD-B7-86-B7:output

# Use system default audio output
sudo ./piano --keyboard 046D:B342 --speaker default
```

## Finding Your Device IDs

**Keyboard** — Run `./piano --list-keyboards` or use System Information:
```bash
system_profiler SPBluetoothDataType | grep -A5 "Keyboard"
```

**Speaker** — Run `./piano --list-speakers` to see all audio output devices with their UIDs.

## Keyboard Layout

The app maps your keyboard chromatically (every key is a semitone):

```
┌───┬───┬───┬───┬───┬───┬───┬───┬───┬───┬───┬───┐
│ 1 │ 2 │ 3 │ 4 │ 5 │ 6 │ 7 │ 8 │ 9 │ 0 │ - │ = │  Octave 6
├───┼───┼───┼───┼───┼───┼───┼───┼───┼───┼───┼───┤
│ Q │ W │ E │ R │ T │ Y │ U │ I │ O │ P │ [ │ ] │  Octave 5
├───┼───┼───┼───┼───┼───┼───┼───┼───┼───┼───┼───┤
│ A │ S │ D │ F │ G │ H │ J │ K │ L │ ; │ ' │   │  Octave 4 ← Middle C
├───┼───┼───┼───┼───┼───┼───┼───┼───┼───┼───┼───┤
│ Z │ X │ C │ V │ B │ N │ M │ , │ . │ / │   │   │  Octave 3
└───┴───┴───┴───┴───┴───┴───┴───┴───┴───┴───┴───┘
```

## Controls

| Key | Action |
|-----|--------|
| `← →` | Change instrument |
| `↑ ↓` | Shift octave up/down |
| `F1–F8` | Quick instrument select |
| `Space` | All notes off (damper pedal) |
| `Esc` | Show help |
| `Ctrl+C` | Quit (press on your **Mac keyboard**) |

## How It Works

1. **IOKit HID** — Opens the Bluetooth keyboard with `kIOHIDOptionsTypeSeizeDevice`, giving exclusive access. The OS no longer receives its keystrokes.
2. **CoreAudio AUGraph** — Creates a `DLSSynth → HALOutput` audio graph. The output AudioUnit is explicitly pointed at your chosen speaker's device ID.
3. **MIDI Synthesis** — Key presses are translated to MIDI note-on/note-off events sent to Apple's built-in DLS Synthesizer.

## Troubleshooting

| Problem | Solution |
|---------|----------|
| `Failed to seize keyboard` | Run with `sudo`. The app needs root to capture hardware exclusively. |
| `Keyboard not found` | Make sure it's connected via Bluetooth. Check with `system_profiler SPBluetoothDataType`. |
| `Speaker not found` | Check the speaker is connected and paired. Run `./piano --list-speakers`. Falls back to default output. |
| Keys still type text | The wrong keyboard may be selected. Re-run and pick the correct one from the interactive list. |
| No sound | Check your Bluetooth speaker volume. Try `--speaker default` to test with built-in speakers. |

## License

MIT — see [LICENSE](LICENSE).
