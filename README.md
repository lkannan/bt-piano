# 🎹 Bluetooth Keyboard Piano

Turn your Bluetooth keyboard into a piano on macOS — while your built-in keyboard keeps working normally.

## How It Works

- **Input**: Seizes a specific Bluetooth keyboard (Logitech K380) via IOKit's `kIOHIDOptionsTypeSeizeDevice`, so keystrokes are consumed exclusively by this app — no text is typed into macOS.
- **Output**: Routes audio to a specific Bluetooth speaker (ZEB-ASTRA 20) via CoreAudio, leaving your MacBook's built-in speakers unaffected.
- **Synthesis**: Uses Apple's built-in DLS Synthesizer (Grand Piano) for zero-dependency audio generation.

## Keyboard Layout

| Row | Keys | Piano Octave |
|---|---|---|
| Number row | `1 2 3 4 5 6 7 8 9 0 - =` | Octave 6 (highest) |
| Top row | `Q W E R T Y U I O P [ ]` | Octave 5 |
| Middle row | `A S D F G H J K L ; '` | Octave 4 (Middle C) |
| Bottom row | `Z X C V B N M , . /` | Octave 3 (lowest) |

Adjacent keys are semitones apart — sharps/flats included. You can press multiple keys for chords!

## Prerequisites

- macOS 12+
- Swift (comes with Xcode or Xcode Command Line Tools)
- A Bluetooth keyboard and speaker paired to your Mac

## Build & Run

```bash
# Compile
swiftc -o piano piano.swift -framework IOKit -framework AudioToolbox -framework CoreAudio -framework CoreMIDI -framework CoreFoundation

# Run (sudo required to seize the keyboard hardware)
sudo ./piano
```

Press `Ctrl+C` on your Mac's built-in keyboard to quit.

## Configuration

Edit the top of `piano.swift` to match your devices:

```swift
// Your Bluetooth keyboard's Vendor/Product ID (find via system_profiler SPBluetoothDataType)
let targetVendorID  = 0x046D
let targetProductID = 0xB342

// Your Bluetooth speaker's UID (find via CoreAudio device enumeration)
let targetAudioOutputUID = "78-0A-DD-B7-86-B7:output"
```
