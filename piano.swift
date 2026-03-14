#!/usr/bin/env swift

// Piano — Turn your Bluetooth keyboard into a piano
// Usage: sudo swift piano.swift
//
// This app seizes the Logitech K380 Bluetooth keyboard so its keystrokes
// are consumed exclusively by this process (no text is typed into macOS).
// Audio is routed explicitly to the ZEB-ASTRA 20 Bluetooth speaker.

import Foundation
import IOKit
import IOKit.hid
import AudioToolbox
import CoreAudio
import CoreMIDI

// ─── Configuration ───────────────────────────────────────────────────────────

// Logitech Keyboard K380
let targetVendorID  = 0x046D
let targetProductID = 0xB342

// ZEB-ASTRA 20 Bluetooth Speaker UID
let targetAudioOutputUID = "78-0A-DD-B7-86-B7:output"

// ─── Audio Engine ────────────────────────────────────────────────────────────

class PianoAudioEngine {
    var audioUnit: AudioUnit?
    var graph: AUGraph?

    // Currently active notes (to allow key-up → note-off)
    var activeNotes: [UInt8: UInt8] = [:]  // keyCode → midiNote

    init() {
        setupAudioGraph()
    }

    func setupAudioGraph() {
        // Create AUGraph
        var graphRef: AUGraph?
        NewAUGraph(&graphRef)
        guard let g = graphRef else {
            print("❌ Failed to create AUGraph")
            exit(1)
        }
        graph = g

        // Add a MIDI synth node
        var synthDesc = AudioComponentDescription(
            componentType: kAudioUnitType_MusicDevice,
            componentSubType: kAudioUnitSubType_DLSSynth,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        var synthNode = AUNode()
        AUGraphAddNode(g, &synthDesc, &synthNode)

        // Add an output node
        var outputDesc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        var outputNode = AUNode()
        AUGraphAddNode(g, &outputDesc, &outputNode)

        // Connect synth → output
        AUGraphConnectNodeInput(g, synthNode, 0, outputNode, 0)

        // Open graph (instantiates Audio Units)
        AUGraphOpen(g)

        // Get the output AudioUnit so we can set its device
        var outputUnit: AudioUnit?
        AUGraphNodeInfo(g, outputNode, nil, &outputUnit)

        // Route output to the Bluetooth speaker
        if let unit = outputUnit {
            setOutputDevice(unit: unit, uid: targetAudioOutputUID)
        }

        // Get the synth AudioUnit
        var synthUnit: AudioUnit?
        AUGraphNodeInfo(g, synthNode, nil, &synthUnit)
        audioUnit = synthUnit

        // Set to Grand Piano (Program 0 on Channel 0)
        if let synth = synthUnit {
            MusicDeviceMIDIEvent(synth, 0xC0, 0, 0, 0)  // Program Change → Acoustic Grand Piano
        }

        // Initialise and start
        AUGraphInitialize(g)
        AUGraphStart(g)

        print("🎹 Audio engine started (output → \(targetAudioOutputUID))")
    }

    func setOutputDevice(unit: AudioUnit, uid: String) {
        // Find the AudioDeviceID that matches the given UID
        var propertySize: UInt32 = 0
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &propertySize
        )
        let count = Int(propertySize) / MemoryLayout<AudioDeviceID>.size
        var devices = [AudioDeviceID](repeating: 0, count: count)
        AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &propertySize, &devices
        )

        for deviceID in devices {
            var uidSize: UInt32 = UInt32(MemoryLayout<CFString>.size)
            var uidAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceUID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var cfUID: CFString = "" as CFString
            AudioObjectGetPropertyData(deviceID, &uidAddr, 0, nil, &uidSize, &cfUID)

            if (cfUID as String) == uid {
                var devID = deviceID
                let status = AudioUnitSetProperty(
                    unit,
                    kAudioOutputUnitProperty_CurrentDevice,
                    kAudioUnitScope_Global,
                    0,
                    &devID,
                    UInt32(MemoryLayout<AudioDeviceID>.size)
                )
                if status == noErr {
                    print("🔊 Audio output routed to device: \(uid) (ID: \(deviceID))")
                } else {
                    print("⚠️  Failed to set output device (status: \(status)). Falling back to default.")
                }
                return
            }
        }
        print("⚠️  Bluetooth speaker '\(uid)' not found. Using default audio output.")
    }

    func noteOn(midiNote: UInt8, velocity: UInt8 = 100) {
        guard let synth = audioUnit else { return }
        MusicDeviceMIDIEvent(synth, 0x90, UInt32(midiNote), UInt32(velocity), 0)
    }

    func noteOff(midiNote: UInt8) {
        guard let synth = audioUnit else { return }
        MusicDeviceMIDIEvent(synth, 0x80, UInt32(midiNote), 0, 0)
    }

    func cleanup() {
        if let g = graph {
            AUGraphStop(g)
            AUGraphUninitialize(g)
            AUGraphClose(g)
            DisposeAUGraph(g)
        }
    }
}

// ─── Key Mapping (QWERTY → Piano Notes) ─────────────────────────────────────
//
// We map two rows of the keyboard to roughly two octaves of a piano.
// Bottom row (Z–M)  = C3–B3  (lower octave)
// Middle row (A–L)  = C4–B4  (middle C octave)
// Top row    (Q–P)  = C5–B5  (upper octave)
// Number row (1–0)  = C6–A6  (highest octave)
//
// HID Usage IDs for standard keys:
//   a=0x04, b=0x05, c=0x06, ... z=0x1D
//   1=0x1E, 2=0x1F, ... 0=0x27
//   comma=0x36, period=0x37, slash=0x38
//   semicolon=0x33, apostrophe=0x34
//   leftbracket=0x2F, rightbracket=0x30
//   minus=0x2D, equal=0x2E

let keyToMIDI: [UInt32: UInt8] = [
    // ── Bottom row: Z X C V B N M , . / → C3 to A3 (white keys) ──
    0x1D: 48,   // Z  → C3
    0x1B: 49,   // X  → C#3
    0x06: 50,   // C  → D3
    0x19: 51,   // V  → D#3
    0x05: 52,   // B  → E3
    0x11: 53,   // N  → F3
    0x10: 54,   // M  → F#3
    0x36: 55,   // ,  → G3
    0x37: 56,   // .  → G#3
    0x38: 57,   // /  → A3

    // ── Middle row: A S D F G H J K L ; ' → C4 to B4 ──
    0x04: 60,   // A  → C4  (Middle C)
    0x16: 61,   // S  → C#4
    0x07: 62,   // D  → D4
    0x09: 63,   // F  → D#4
    0x0A: 64,   // G  → E4
    0x0B: 65,   // H  → F4
    0x0D: 66,   // J  → F#4
    0x0E: 67,   // K  → G4
    0x0F: 68,   // L  → G#4
    0x33: 69,   // ;  → A4
    0x34: 70,   // '  → A#4

    // ── Top row: Q W E R T Y U I O P [ ] → C5 to B5 ──
    0x14: 72,   // Q  → C5
    0x1A: 73,   // W  → C#5
    0x08: 74,   // E  → D5
    0x15: 75,   // R  → D#5
    0x17: 76,   // T  → E5
    0x1C: 77,   // Y  → F5
    0x18: 78,   // U  → F#5
    0x0C: 79,   // I  → G5
    0x12: 80,   // O  → G#5
    0x13: 81,   // P  → A5
    0x2F: 82,   // [  → A#5
    0x30: 83,   // ]  → B5

    // ── Number row: 1 2 3 4 5 6 7 8 9 0 - = → C6 to B6 ──
    0x1E: 84,   // 1  → C6
    0x1F: 85,   // 2  → C#6
    0x20: 86,   // 3  → D6
    0x21: 87,   // 4  → D#6
    0x22: 88,   // 5  → E6
    0x23: 89,   // 6  → F6
    0x24: 90,   // 7  → F#6
    0x25: 91,   // 8  → G6
    0x26: 92,   // 9  → G#6
    0x27: 93,   // 0  → A6
    0x2D: 94,   // -  → A#6
    0x2E: 95,   // =  → B6
]

// Friendly names for display
let midiNoteNames: [UInt8: String] = [
    48: "C3", 49: "C#3", 50: "D3", 51: "D#3", 52: "E3", 53: "F3",
    54: "F#3", 55: "G3", 56: "G#3", 57: "A3",
    60: "C4", 61: "C#4", 62: "D4", 63: "D#4", 64: "E4", 65: "F4",
    66: "F#4", 67: "G4", 68: "G#4", 69: "A4", 70: "A#4",
    72: "C5", 73: "C#5", 74: "D5", 75: "D#5", 76: "E5", 77: "F5",
    78: "F#5", 79: "G5", 80: "G#5", 81: "A5", 82: "A#5", 83: "B5",
    84: "C6", 85: "C#6", 86: "D6", 87: "D#6", 88: "E6", 89: "F6",
    90: "F#6", 91: "G6", 92: "G#6", 93: "A6", 94: "A#6", 95: "B6",
]

// ─── HID Keyboard Seizing ────────────────────────────────────────────────────

class KeyboardPianoController {
    let engine: PianoAudioEngine
    let manager: IOHIDManager
    var pressedKeys: Set<UInt32> = []

    init() {
        engine = PianoAudioEngine()
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

        // Match only the Logitech K380 keyboard
        let matchDict: [String: Any] = [
            kIOHIDVendorIDKey as String: targetVendorID,
            kIOHIDProductIDKey as String: targetProductID,
        ]
        IOHIDManagerSetDeviceMatching(manager, matchDict as CFDictionary)

        // Schedule on the current run loop
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)

        // Open with exclusive (seize) access — requires sudo
        let openResult = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        if openResult != kIOReturnSuccess {
            print("❌ Failed to seize keyboard (code: \(openResult)).")
            print("   Make sure you run with: sudo swift piano.swift")
            exit(1)
        }

        print("⌨️  Keyboard K380 seized successfully!")

        // Register input callback
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(manager, { context, result, sender, value in
            guard let ctx = context else { return }
            let controller = Unmanaged<KeyboardPianoController>.fromOpaque(ctx).takeUnretainedValue()
            controller.handleInput(value: value)
        }, context)

        // Register device matched / removed callbacks for logging
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, result, sender, device in
            let product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Unknown"
            print("✅ Device connected: \(product)")
        }, context)

        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, result, sender, device in
            let product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Unknown"
            print("🔌 Device disconnected: \(product)")
        }, context)
    }

    func handleInput(value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let usagePage = IOHIDElementGetUsagePage(element)
        let usage = IOHIDElementGetUsage(element)
        let pressed = IOHIDValueGetIntegerValue(value)

        // Only handle keyboard keys (usage page 0x07)
        guard usagePage == 0x07 else { return }
        guard usage > 0 && usage < 256 else { return }

        let keyCode = UInt32(usage)

        if pressed != 0 {
            // Key down
            guard !pressedKeys.contains(keyCode) else { return }  // Ignore key repeat
            pressedKeys.insert(keyCode)

            if let midiNote = keyToMIDI[keyCode] {
                let noteName = midiNoteNames[midiNote] ?? "?"
                print("🎵 \(noteName) (MIDI \(midiNote))")
                engine.noteOn(midiNote: midiNote)
                engine.activeNotes[UInt8(keyCode)] = midiNote
            }
        } else {
            // Key up
            pressedKeys.remove(keyCode)

            if let midiNote = engine.activeNotes.removeValue(forKey: UInt8(keyCode)) {
                engine.noteOff(midiNote: midiNote)
            }
        }
    }

    func run() {
        print("")
        print("╔══════════════════════════════════════════════════════════════╗")
        print("║               🎹  BLUETOOTH KEYBOARD PIANO  🎹             ║")
        print("╠══════════════════════════════════════════════════════════════╣")
        print("║  Your Logitech K380 is now a piano!                        ║")
        print("║                                                            ║")
        print("║  Layout:                                                   ║")
        print("║    Number row (1-0, -, =) → Octave 6  (highest)            ║")
        print("║    Top row    (Q-P, [, ]) → Octave 5                       ║")
        print("║    Middle row (A-L, ;, ') → Octave 4  (middle C)           ║")
        print("║    Bottom row (Z-/)       → Octave 3  (lowest)             ║")
        print("║                                                            ║")
        print("║  Your Mac keyboard is unaffected — keep typing normally!    ║")
        print("║  Audio output → ZEB-ASTRA 20 (Bluetooth speaker)           ║")
        print("║                                                            ║")
        print("║  Press Ctrl+C (on your Mac keyboard) to quit.              ║")
        print("╚══════════════════════════════════════════════════════════════╝")
        print("")

        // Handle Ctrl+C gracefully
        signal(SIGINT) { _ in
            print("\n👋 Stopping piano... Bye!")
            exit(0)
        }

        // Run the event loop
        CFRunLoopRun()
    }
}

// ─── Main ────────────────────────────────────────────────────────────────────

let controller = KeyboardPianoController()
controller.run()
