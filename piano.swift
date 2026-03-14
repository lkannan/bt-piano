#!/usr/bin/env swift

// ╔══════════════════════════════════════════════════════════════════════════╗
// ║  BT Piano — Turn any Bluetooth keyboard into a musical instrument      ║
// ║  https://github.com/user/bt-piano                                      ║
// ║                                                                        ║
// ║  Usage:                                                                ║
// ║    sudo ./piano                       Interactive device picker        ║
// ║    sudo ./piano --list-keyboards      List HID keyboards               ║
// ║    sudo ./piano --list-speakers       List audio output devices        ║
// ║    sudo ./piano --keyboard 046D:B342 --speaker <uid>                   ║
// ╚══════════════════════════════════════════════════════════════════════════╝

import Foundation
import IOKit
import IOKit.hid
import AudioToolbox
import CoreAudio
import CoreMIDI
import Network

// ─── MIDI Instrument Names (General MIDI Program Numbers) ────────────────────

let instruments: [(UInt8, String)] = [
    (0,   "🎹 Acoustic Grand Piano"),
    (4,   "🎹 Electric Piano"),
    (6,   "🎹 Harpsichord"),
    (16,  "🎵 Drawbar Organ"),
    (19,  "🎵 Church Organ"),
    (24,  "🎸 Nylon Guitar"),
    (25,  "🎸 Steel Guitar"),
    (33,  "🎸 Electric Bass"),
    (40,  "🎻 Violin"),
    (46,  "🎻 Orchestral Harp"),
    (48,  "🎺 String Ensemble"),
    (56,  "🎺 Trumpet"),
    (73,  "🎶 Flute"),
    (80,  "🎶 Synth Lead (Square)"),
    (88,  "🎶 Synth Pad (Fantasia)"),
    (11,  "🎶 Vibraphone"),
]

// ─── Config Persistence ──────────────────────────────────────────────────────

struct AppConfig: Codable {
    var vendorID: Int?
    var productID: Int?
    var speakerUID: String?
    var instrumentIndex: Int?
    var octaveShift: Int?
}

let configDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".config/bt-piano")
let configFile = configDir.appendingPathComponent("config.json")

func loadConfig() -> AppConfig? {
    guard let data = try? Data(contentsOf: configFile),
          let config = try? JSONDecoder().decode(AppConfig.self, from: data) else {
        return nil
    }
    return config
}

func saveConfig(_ config: AppConfig) {
    try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    if let data = try? JSONEncoder().encode(config) {
        try? data.write(to: configFile)
    }
}

// ─── Device Discovery ────────────────────────────────────────────────────────

struct KeyboardInfo {
    let vendorID: Int
    let productID: Int
    let name: String
    let transport: String
}

struct AudioOutputInfo {
    let deviceID: AudioDeviceID
    let uid: String
    let name: String
}

func discoverKeyboards() -> [KeyboardInfo] {
    let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

    // Match all keyboards
    let matchDict: [String: Any] = [
        kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop,
        kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Keyboard,
    ]
    IOHIDManagerSetDeviceMatching(manager, matchDict as CFDictionary)
    IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
    IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))

    // Give HID manager a moment to discover
    CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0.5, false)

    guard let deviceSet = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else {
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        return []
    }

    var keyboards: [KeyboardInfo] = []
    for device in deviceSet {
        let vid  = IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? Int ?? 0
        let pid  = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int ?? 0
        let name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Unknown"
        let transport = IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String ?? "Unknown"
        keyboards.append(KeyboardInfo(vendorID: vid, productID: pid, name: name, transport: transport))
    }

    IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    return keyboards.sorted { $0.name < $1.name }
}

func discoverAudioOutputs() -> [AudioOutputInfo] {
    var propertySize: UInt32 = 0
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &propertySize)
    let count = Int(propertySize) / MemoryLayout<AudioDeviceID>.size
    var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &propertySize, &deviceIDs)

    var outputs: [AudioOutputInfo] = []
    for deviceID in deviceIDs {
        // Check if it has output streams
        var outputSize: UInt32 = 0
        var outputAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectGetPropertyDataSize(deviceID, &outputAddr, 0, nil, &outputSize)
        guard outputSize > 0 else { continue }

        // Get name
        var nameSize: UInt32 = UInt32(MemoryLayout<CFString>.size)
        var nameAddr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfName: CFString = "" as CFString
        AudioObjectGetPropertyData(deviceID, &nameAddr, 0, nil, &nameSize, &cfName)

        // Get UID
        var uidSize: UInt32 = UInt32(MemoryLayout<CFString>.size)
        var uidAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfUID: CFString = "" as CFString
        AudioObjectGetPropertyData(deviceID, &uidAddr, 0, nil, &uidSize, &cfUID)

        outputs.append(AudioOutputInfo(deviceID: deviceID, uid: cfUID as String, name: cfName as String))
    }
    return outputs
}

// ─── Audio Engine ────────────────────────────────────────────────────────────

class PianoAudioEngine {
    var synthUnit: AudioUnit?
    var graph: AUGraph?
    var activeNotes: [UInt8: UInt8] = [:]
    var currentInstrumentIndex: Int = 0
    let speakerUID: String?

    init(speakerUID: String?) {
        self.speakerUID = speakerUID
        setupAudioGraph()
    }

    func setupAudioGraph() {
        var graphRef: AUGraph?
        NewAUGraph(&graphRef)
        guard let g = graphRef else {
            print("❌ Failed to create AUGraph")
            exit(1)
        }
        graph = g

        // MIDI synth node
        var synthDesc = AudioComponentDescription(
            componentType: kAudioUnitType_MusicDevice,
            componentSubType: kAudioUnitSubType_DLSSynth,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0, componentFlagsMask: 0
        )
        var synthNode = AUNode()
        AUGraphAddNode(g, &synthDesc, &synthNode)

        // HAL output node (allows explicit device routing)
        var outputDesc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0, componentFlagsMask: 0
        )
        var outputNode = AUNode()
        AUGraphAddNode(g, &outputDesc, &outputNode)

        AUGraphConnectNodeInput(g, synthNode, 0, outputNode, 0)
        AUGraphOpen(g)

        // Route output to specific speaker if requested
        var outputUnit: AudioUnit?
        AUGraphNodeInfo(g, outputNode, nil, &outputUnit)
        if let unit = outputUnit, let uid = speakerUID, uid != "default" {
            routeToDevice(unit: unit, uid: uid)
        } else {
            print("🔊 Using system default audio output")
        }

        // Get synth unit
        AUGraphNodeInfo(g, synthNode, nil, &synthUnit)

        // Set initial instrument
        setInstrument(index: 0)

        AUGraphInitialize(g)
        AUGraphStart(g)
    }

    func routeToDevice(unit: AudioUnit, uid: String) {
        let outputs = discoverAudioOutputs()
        for output in outputs {
            if output.uid == uid {
                var devID = output.deviceID
                let status = AudioUnitSetProperty(
                    unit, kAudioOutputUnitProperty_CurrentDevice,
                    kAudioUnitScope_Global, 0,
                    &devID, UInt32(MemoryLayout<AudioDeviceID>.size)
                )
                if status == noErr {
                    print("🔊 Audio routed to: \(output.name) (\(uid))")
                } else {
                    print("⚠️  Failed to route audio (error \(status)). Using default.")
                }
                return
            }
        }
        print("⚠️  Speaker '\(uid)' not found. Using default audio output.")
    }

    func setInstrument(index: Int) {
        guard let synth = synthUnit else { return }
        let clamped = ((index % instruments.count) + instruments.count) % instruments.count
        currentInstrumentIndex = clamped
        let program = instruments[clamped].0
        MusicDeviceMIDIEvent(synth, 0xC0, UInt32(program), 0, 0)
        print("🎵 Instrument: \(instruments[clamped].1)")
    }

    func nextInstrument() { setInstrument(index: currentInstrumentIndex + 1) }
    func prevInstrument() { setInstrument(index: currentInstrumentIndex - 1) }

    func noteOn(midiNote: UInt8, velocity: UInt8 = 100) {
        guard let synth = synthUnit else { return }
        MusicDeviceMIDIEvent(synth, 0x90, UInt32(midiNote), UInt32(velocity), 0)
    }

    func noteOff(midiNote: UInt8) {
        guard let synth = synthUnit else { return }
        MusicDeviceMIDIEvent(synth, 0x80, UInt32(midiNote), 0, 0)
    }

    func allNotesOff() {
        for (_, note) in activeNotes { noteOff(midiNote: note) }
        activeNotes.removeAll()
    }

    func cleanup() {
        allNotesOff()
        if let g = graph {
            AUGraphStop(g)
            AUGraphUninitialize(g)
            AUGraphClose(g)
            DisposeAUGraph(g)
        }
    }
}

// ─── Web Visualizer Server ───────────────────────────────────────────────────

class WebVisualizerServer {
    let port: UInt16
    var listener: NWListener?
    var sseClients: [NWConnection] = []
    let queue = DispatchQueue(label: "web-server", qos: .userInteractive)
    let webDir: String

    init(port: UInt16 = 8888) {
        self.port = port
        // Resolve web directory relative to the binary's location
        let binaryPath = CommandLine.arguments[0]
        let binaryDir = (binaryPath as NSString).deletingLastPathComponent
        self.webDir = binaryDir + "/web"
    }

    func start() {
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
        } catch {
            print("⚠️  Web visualizer failed to start: \(error)")
            return
        }

        listener?.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(connection)
        }

        listener?.stateUpdateHandler = { state in
            switch state {
            case .ready:
                print("🌐 Web visualizer: http://localhost:\(self.port)")
            case .failed(let error):
                print("⚠️  Web server error: \(error)")
            default:
                break
            }
        }

        listener?.start(queue: queue)
    }

    func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)

        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, error in
            guard let self = self, let data = data, error == nil else { return }
            let request = String(data: data, encoding: .utf8) ?? ""
            self.routeRequest(request, connection: connection)
        }
    }

    func routeRequest(_ request: String, connection: NWConnection) {
        let lines = request.split(separator: "\r\n")
        guard let requestLine = lines.first else { return }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return }
        let path = String(parts[1])

        if path == "/events" {
            handleSSE(connection: connection)
        } else {
            handleHTTP(path: path, connection: connection)
        }
    }

    func handleHTTP(path: String, connection: NWConnection) {
        var filePath = path == "/" ? "/index.html" : path
        let fullPath = webDir + filePath

        guard FileManager.default.fileExists(atPath: fullPath),
              let fileData = try? Data(contentsOf: URL(fileURLWithPath: fullPath)) else {
            let body = "404 Not Found"
            let response = "HTTP/1.1 404 Not Found\r\nContent-Length: \(body.count)\r\n\r\n\(body)"
            sendAndClose(response, connection: connection)
            return
        }

        let contentType: String
        if fullPath.hasSuffix(".html") { contentType = "text/html; charset=utf-8" }
        else if fullPath.hasSuffix(".css") { contentType = "text/css" }
        else if fullPath.hasSuffix(".js") { contentType = "application/javascript" }
        else { contentType = "application/octet-stream" }

        let header = "HTTP/1.1 200 OK\r\nContent-Type: \(contentType)\r\nContent-Length: \(fileData.count)\r\nCache-Control: no-cache\r\n\r\n"
        var responseData = header.data(using: .utf8)!
        responseData.append(fileData)

        connection.send(content: responseData, completion: .contentProcessed({ _ in
            connection.cancel()
        }))
    }

    func handleSSE(connection: NWConnection) {
        let header = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: keep-alive\r\nAccess-Control-Allow-Origin: *\r\n\r\n"
        connection.send(content: header.data(using: .utf8), completion: .contentProcessed({ [weak self] error in
            guard error == nil else { return }
            self?.queue.async {
                self?.sseClients.append(connection)
            }
        }))

        connection.stateUpdateHandler = { [weak self] state in
            if case .cancelled = state {
                self?.queue.async {
                    self?.sseClients.removeAll { $0 === connection }
                }
            } else if case .failed = state {
                self?.queue.async {
                    self?.sseClients.removeAll { $0 === connection }
                }
            }
        }
    }

    func sendAndClose(_ text: String, connection: NWConnection) {
        connection.send(content: text.data(using: .utf8), completion: .contentProcessed({ _ in
            connection.cancel()
        }))
    }

    func broadcast(event: String, data: String) {
        let message = "event: \(event)\ndata: \(data)\n\n"
        guard let messageData = message.data(using: .utf8) else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            for client in self.sseClients {
                client.send(content: messageData, completion: .contentProcessed({ _ in }))
            }
        }
    }

    func broadcastNoteOn(note: UInt8, name: String) {
        broadcast(event: "note_on", data: "{\"note\":\(note),\"name\":\"\(name)\"}")
    }

    func broadcastNoteOff(note: UInt8) {
        broadcast(event: "note_off", data: "{\"note\":\(note)}")
    }

    func broadcastInstrument(name: String) {
        broadcast(event: "instrument", data: "{\"name\":\"\(name)\"}")
    }

    func broadcastOctave(base: Int) {
        broadcast(event: "octave", data: "{\"base\":\(base)}")
    }

    func broadcastAllNotesOff() {
        broadcast(event: "all_notes_off", data: "{}")
    }
}

// ─── Key Mapping ─────────────────────────────────────────────────────────────

// Base mapping: QWERTY → chromatic semitones relative to C of the octave
// Bottom row  (Z–/)       → C3–A3   (octave 3)
// Middle row  (A–')       → C4–A#4  (octave 4, Middle C)
// Top row     (Q–])       → C5–B5   (octave 5)
// Number row  (1–=)       → C6–B6   (octave 6)

let baseKeyToSemitone: [UInt32: (Int, Int)] = [  // (octave offset from base, semitone)
    // Bottom row: octave 0
    0x1D: (0, 0),   // Z  → C
    0x1B: (0, 1),   // X  → C#
    0x06: (0, 2),   // C  → D
    0x19: (0, 3),   // V  → D#
    0x05: (0, 4),   // B  → E
    0x11: (0, 5),   // N  → F
    0x10: (0, 6),   // M  → F#
    0x36: (0, 7),   // ,  → G
    0x37: (0, 8),   // .  → G#
    0x38: (0, 9),   // /  → A

    // Middle row: octave 1
    0x04: (1, 0),   // A  → C
    0x16: (1, 1),   // S  → C#
    0x07: (1, 2),   // D  → D
    0x09: (1, 3),   // F  → D#
    0x0A: (1, 4),   // G  → E
    0x0B: (1, 5),   // H  → F
    0x0D: (1, 6),   // J  → F#
    0x0E: (1, 7),   // K  → G
    0x0F: (1, 8),   // L  → G#
    0x33: (1, 9),   // ;  → A
    0x34: (1, 10),  // '  → A#

    // Top row: octave 2
    0x14: (2, 0),   // Q  → C
    0x1A: (2, 1),   // W  → C#
    0x08: (2, 2),   // E  → D
    0x15: (2, 3),   // R  → D#
    0x17: (2, 4),   // T  → E
    0x1C: (2, 5),   // Y  → F
    0x18: (2, 6),   // U  → F#
    0x0C: (2, 7),   // I  → G
    0x12: (2, 8),   // O  → G#
    0x13: (2, 9),   // P  → A
    0x2F: (2, 10),  // [  → A#
    0x30: (2, 11),  // ]  → B

    // Number row: octave 3
    0x1E: (3, 0),   // 1  → C
    0x1F: (3, 1),   // 2  → C#
    0x20: (3, 2),   // 3  → D
    0x21: (3, 3),   // 4  → D#
    0x22: (3, 4),   // 5  → E
    0x23: (3, 5),   // 6  → F
    0x24: (3, 6),   // 7  → F#
    0x25: (3, 7),   // 8  → G
    0x26: (3, 8),   // 9  → G#
    0x27: (3, 9),   // 0  → A
    0x2D: (3, 10),  // -  → A#
    0x2E: (3, 11),  // =  → B
]

// Special keys (HID usage IDs)
let KEY_ESC: UInt32        = 0x29
let KEY_F1: UInt32         = 0x3A
let KEY_F2: UInt32         = 0x3B
let KEY_F3: UInt32         = 0x3C
let KEY_F4: UInt32         = 0x3D
let KEY_F5: UInt32         = 0x3E
let KEY_F6: UInt32         = 0x3F
let KEY_F7: UInt32         = 0x40
let KEY_F8: UInt32         = 0x41
let KEY_ARROW_RIGHT: UInt32 = 0x4F
let KEY_ARROW_LEFT: UInt32  = 0x50
let KEY_ARROW_DOWN: UInt32  = 0x51
let KEY_ARROW_UP: UInt32    = 0x52
let KEY_SPACE: UInt32       = 0x2C

let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

func midiNoteToName(_ note: UInt8) -> String {
    let octave = Int(note) / 12 - 1
    let semitone = Int(note) % 12
    return "\(noteNames[semitone])\(octave)"
}

// ─── Controller ──────────────────────────────────────────────────────────────

class KeyboardPianoController {
    let engine: PianoAudioEngine
    let manager: IOHIDManager
    let keyboardName: String
    let speakerName: String
    var pressedKeys: Set<UInt32> = []
    var baseOctave: Int = 3    // Bottom row starts at C3 by default
    var isRunning = true
    let webServer = WebVisualizerServer()

    init(vendorID: Int, productID: Int, speakerUID: String?, keyboardName: String, speakerName: String) {
        self.keyboardName = keyboardName
        self.speakerName = speakerName
        engine = PianoAudioEngine(speakerUID: speakerUID)
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

        let matchDict: [String: Any] = [
            kIOHIDVendorIDKey as String: vendorID,
            kIOHIDProductIDKey as String: productID,
        ]
        IOHIDManagerSetDeviceMatching(manager, matchDict as CFDictionary)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)

        let openResult = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        if openResult != kIOReturnSuccess {
            print("")
            print("❌ Failed to seize keyboard (error: \(openResult))")
            print("")
            if openResult == IOReturn(bitPattern: 0xE00002C1) { // kIOReturnNotPrivileged
                print("   This app needs root access to exclusively capture the keyboard.")
                print("   Please run with:  sudo ./piano")
            } else {
                print("   The keyboard may not be connected or may be in use by another app.")
                print("   Try disconnecting and reconnecting the keyboard, then run again.")
            }
            print("")
            exit(1)
        }

        print("⌨️  Keyboard seized: \(keyboardName)")

        // Register callbacks
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(manager, { context, result, sender, value in
            guard let ctx = context else { return }
            let ctrl = Unmanaged<KeyboardPianoController>.fromOpaque(ctx).takeUnretainedValue()
            ctrl.handleInput(value: value)
        }, context)

        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, result, sender, device in
            let product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Unknown"
            print("\n🔌 Keyboard disconnected: \(product)")
            print("   Reconnect the keyboard or press Ctrl+C to quit.")
        }, context)

        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, result, sender, device in
            let product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Unknown"
            print("✅ Keyboard reconnected: \(product)")
        }, context)
    }

    func handleInput(value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let usagePage = IOHIDElementGetUsagePage(element)
        let usage = IOHIDElementGetUsage(element)
        let pressed = IOHIDValueGetIntegerValue(value)

        guard usagePage == 0x07, usage > 0, usage < 256 else { return }
        let keyCode = UInt32(usage)

        if pressed != 0 {
            guard !pressedKeys.contains(keyCode) else { return }
            pressedKeys.insert(keyCode)
            handleKeyDown(keyCode)
        } else {
            pressedKeys.remove(keyCode)
            handleKeyUp(keyCode)
        }
    }

    func handleKeyDown(_ keyCode: UInt32) {
        // ─── Special keys ───
        switch keyCode {
        case KEY_ARROW_UP:
            if baseOctave < 6 {
                engine.allNotesOff()
                baseOctave += 1
                print("⬆️  Octave shift: base = C\(baseOctave)")
                webServer.broadcastAllNotesOff()
                webServer.broadcastOctave(base: baseOctave)
            }
            return
        case KEY_ARROW_DOWN:
            if baseOctave > 0 {
                engine.allNotesOff()
                baseOctave -= 1
                print("⬇️  Octave shift: base = C\(baseOctave)")
                webServer.broadcastAllNotesOff()
                webServer.broadcastOctave(base: baseOctave)
            }
            return
        case KEY_ARROW_RIGHT:
            engine.nextInstrument()
            webServer.broadcastInstrument(name: instruments[engine.currentInstrumentIndex].1)
            return
        case KEY_ARROW_LEFT:
            engine.prevInstrument()
            webServer.broadcastInstrument(name: instruments[engine.currentInstrumentIndex].1)
            return
        case KEY_SPACE:
            engine.allNotesOff()
            webServer.broadcastAllNotesOff()
            print("🔇 All notes off (damper)")
            return
        case KEY_ESC:
            printHelp()
            return
        case KEY_F1...KEY_F8:
            let idx = Int(keyCode - KEY_F1)
            if idx < instruments.count {
                engine.setInstrument(index: idx)
                webServer.broadcastInstrument(name: instruments[engine.currentInstrumentIndex].1)
            }
            return
        default:
            break
        }

        // ─── Musical keys ───
        if let (octaveOffset, semitone) = baseKeyToSemitone[keyCode] {
            let midiNote = UInt8(clamping: (baseOctave + octaveOffset) * 12 + semitone + 12)
            guard midiNote <= 127 else { return }
            let name = midiNoteToName(midiNote)
            print("🎵 \(name) (MIDI \(midiNote))")
            engine.noteOn(midiNote: midiNote)
            engine.activeNotes[UInt8(keyCode)] = midiNote
            webServer.broadcastNoteOn(note: midiNote, name: name)
        }
    }

    func handleKeyUp(_ keyCode: UInt32) {
        if let midiNote = engine.activeNotes.removeValue(forKey: UInt8(keyCode)) {
            engine.noteOff(midiNote: midiNote)
            webServer.broadcastNoteOff(note: midiNote)
        }
    }

    func printHelp() {
        print("")
        print("┌─────────────── Help ───────────────┐")
        print("│  ← →     Change instrument         │")
        print("│  ↑ ↓     Shift octave up/down       │")
        print("│  F1–F8   Quick instrument select     │")
        print("│  Space   All notes off (damper)      │")
        print("│  Esc     Show this help              │")
        print("│  Ctrl+C  Quit (on Mac keyboard)      │")
        print("└─────────────────────────────────────┘")
        print("")
    }

    func run() {
        let instName = instruments[engine.currentInstrumentIndex].1
        print("")
        print("╔══════════════════════════════════════════════════════════════╗")
        print("║              🎹  BLUETOOTH KEYBOARD PIANO  🎹              ║")
        print("╠══════════════════════════════════════════════════════════════╣")
        print("║                                                            ║")
        print("║  Keyboard : \(pad(keyboardName, 44))║")
        print("║  Speaker  : \(pad(speakerName, 44))║")
        print("║  Sound    : \(pad(instName, 44))║")
        print("║  Octave   : C\(baseOctave) (use ↑↓ to shift)                      ║")
        print("║                                                            ║")
        print("║  ── Key Layout ──────────────────────────────────────────  ║")
        print("║  Number row (1–=)    Octave \(baseOctave+3)                           ║")
        print("║  Top row    (Q–])    Octave \(baseOctave+2)                           ║")
        print("║  Middle row (A–')    Octave \(baseOctave+1)  ← Middle C               ║")
        print("║  Bottom row (Z–/)    Octave \(baseOctave)                             ║")
        print("║                                                            ║")
        print("║  ← → Change instrument  │  ↑ ↓ Shift octave              ║")
        print("║  Space = Damper (mute)   │  Esc = Help                    ║")
        print("║  Ctrl+C on Mac keyboard to quit                           ║")
        print("║                                                            ║")
        print("╚══════════════════════════════════════════════════════════════╝")
        print("")

        // Start web visualizer server
        webServer.start()

        // Graceful shutdown
        signal(SIGINT) { [/* capture nothing, static context */] _ in
            print("\n👋 Releasing keyboard and stopping audio... Bye!")
            // Note: we can't reference `self` in a C signal handler,
            // but exit() will trigger cleanup via atexit or OS resource reclaim.
            exit(0)
        }

        CFRunLoopRun()
    }
}

func pad(_ str: String, _ width: Int) -> String {
    if str.count >= width { return String(str.prefix(width)) }
    return str + String(repeating: " ", count: width - str.count)
}

// ─── CLI Parsing & Interactive Picker ────────────────────────────────────────

func printUsage() {
    print("""
    
    Usage: sudo ./piano [options]

    Options:
      --list-keyboards        List all connected HID keyboards
      --list-speakers         List all audio output devices
      --keyboard <VID:PID>    Specify keyboard by Vendor:Product ID (hex)
      --speaker <UID>         Specify speaker by audio device UID
      --speaker default       Use the system default audio output
      --help                  Show this help message
    
    Examples:
      sudo ./piano                                    # Interactive picker
      sudo ./piano --keyboard 046D:B342               # Specific keyboard, default speaker
      sudo ./piano --keyboard 046D:B342 --speaker 78-0A-DD-B7-86-B7:output
    
    First run will save your choices to ~/.config/bt-piano/config.json
    Subsequent runs will reuse saved config (override with flags).
    """)
}

func interactivePickKeyboard(_ keyboards: [KeyboardInfo]) -> KeyboardInfo? {
    // Filter to likely external keyboards (not internal)
    let external = keyboards.filter {
        !$0.name.lowercased().contains("internal") &&
        !$0.name.lowercased().contains("trackpad") &&
        $0.transport.lowercased() != "fifo"
    }
    let list = external.isEmpty ? keyboards : external

    if list.isEmpty {
        print("❌ No keyboards found. Make sure your Bluetooth keyboard is connected.")
        return nil
    }

    if list.count == 1 {
        print("Found keyboard: \(list[0].name)")
        return list[0]
    }

    print("\n🔍 Available keyboards:\n")
    for (i, kb) in list.enumerated() {
        let vidStr = String(format: "%04X", kb.vendorID)
        let pidStr = String(format: "%04X", kb.productID)
        print("  [\(i + 1)] \(kb.name)  (VID:\(vidStr) PID:\(pidStr), \(kb.transport))")
    }
    print("")
    print("  Select keyboard (1–\(list.count)): ", terminator: "")

    if let input = readLine(), let choice = Int(input), choice >= 1, choice <= list.count {
        return list[choice - 1]
    }
    print("Invalid selection.")
    return nil
}

func interactivePickSpeaker(_ outputs: [AudioOutputInfo]) -> (String, String)? {
    if outputs.isEmpty {
        print("❌ No audio output devices found.")
        return nil
    }

    print("\n🔍 Available audio outputs:\n")
    print("  [0] System default output")
    for (i, out) in outputs.enumerated() {
        print("  [\(i + 1)] \(out.name)  (UID: \(out.uid))")
    }
    print("")
    print("  Select speaker (0–\(outputs.count)): ", terminator: "")

    if let input = readLine(), let choice = Int(input), choice >= 0, choice <= outputs.count {
        if choice == 0 {
            return ("default", "System Default")
        }
        let selected = outputs[choice - 1]
        return (selected.uid, selected.name)
    }
    print("Invalid selection.")
    return nil
}

// ─── Main ────────────────────────────────────────────────────────────────────

let args = CommandLine.arguments

// --help
if args.contains("--help") || args.contains("-h") {
    printUsage()
    exit(0)
}

// --list-keyboards
if args.contains("--list-keyboards") {
    let keyboards = discoverKeyboards()
    if keyboards.isEmpty {
        print("No HID keyboards found.")
    } else {
        print("\n🔍 Connected keyboards:\n")
        for kb in keyboards {
            let vidStr = String(format: "%04X", kb.vendorID)
            let pidStr = String(format: "%04X", kb.productID)
            print("  • \(kb.name)  VID:\(vidStr) PID:\(pidStr)  Transport:\(kb.transport)")
        }
        print("")
        print("Use:  sudo ./piano --keyboard \(String(format: "%04X:%04X", keyboards[0].vendorID, keyboards[0].productID))")
    }
    exit(0)
}

// --list-speakers
if args.contains("--list-speakers") {
    let outputs = discoverAudioOutputs()
    if outputs.isEmpty {
        print("No audio output devices found.")
    } else {
        print("\n🔍 Audio output devices:\n")
        for out in outputs {
            print("  • \(out.name)  UID: \(out.uid)")
        }
        print("")
        print("Use:  sudo ./piano --speaker \(outputs[0].uid)")
    }
    exit(0)
}

// Parse --keyboard and --speaker flags
var cliVendorID: Int?
var cliProductID: Int?
var cliSpeakerUID: String?
var cliKeyboardName: String?
var cliSpeakerName: String?

for i in 0..<args.count {
    if args[i] == "--keyboard" && i + 1 < args.count {
        let parts = args[i + 1].split(separator: ":")
        if parts.count == 2, let vid = Int(parts[0], radix: 16), let pid = Int(parts[1], radix: 16) {
            cliVendorID = vid
            cliProductID = pid
        } else {
            print("❌ Invalid keyboard format. Use VID:PID in hex, e.g. 046D:B342")
            exit(1)
        }
    }
    if args[i] == "--speaker" && i + 1 < args.count {
        cliSpeakerUID = args[i + 1]
    }
}

// Load saved config as fallback
let savedConfig = loadConfig()

// Determine keyboard
var finalVendorID: Int
var finalProductID: Int
var finalKeyboardName: String

if let vid = cliVendorID, let pid = cliProductID {
    finalVendorID = vid
    finalProductID = pid
    // Look up name
    let keyboards = discoverKeyboards()
    finalKeyboardName = keyboards.first(where: { $0.vendorID == vid && $0.productID == pid })?.name ?? "Custom Keyboard"
} else if let vid = savedConfig?.vendorID, let pid = savedConfig?.productID {
    finalVendorID = vid
    finalProductID = pid
    let keyboards = discoverKeyboards()
    finalKeyboardName = keyboards.first(where: { $0.vendorID == vid && $0.productID == pid })?.name ?? "Saved Keyboard"
    print("📋 Using saved keyboard config: \(finalKeyboardName) (\(String(format: "%04X:%04X", vid, pid)))")
} else {
    // Interactive picker
    let keyboards = discoverKeyboards()
    guard let selected = interactivePickKeyboard(keyboards) else { exit(1) }
    finalVendorID = selected.vendorID
    finalProductID = selected.productID
    finalKeyboardName = selected.name
}

// Determine speaker
var finalSpeakerUID: String?
var finalSpeakerName: String

if let uid = cliSpeakerUID {
    finalSpeakerUID = uid
    if uid == "default" {
        finalSpeakerName = "System Default"
    } else {
        let outputs = discoverAudioOutputs()
        finalSpeakerName = outputs.first(where: { $0.uid == uid })?.name ?? uid
    }
} else if let uid = savedConfig?.speakerUID {
    finalSpeakerUID = uid
    if uid == "default" {
        finalSpeakerName = "System Default"
    } else {
        let outputs = discoverAudioOutputs()
        finalSpeakerName = outputs.first(where: { $0.uid == uid })?.name ?? uid
    }
    print("📋 Using saved speaker config: \(finalSpeakerName)")
} else {
    // Interactive picker
    let outputs = discoverAudioOutputs()
    guard let (uid, name) = interactivePickSpeaker(outputs) else { exit(1) }
    finalSpeakerUID = uid
    finalSpeakerName = name
}

// Save config for next time
let newConfig = AppConfig(
    vendorID: finalVendorID,
    productID: finalProductID,
    speakerUID: finalSpeakerUID,
    instrumentIndex: 0,
    octaveShift: 3
)
saveConfig(newConfig)

// Launch!
let controller = KeyboardPianoController(
    vendorID: finalVendorID,
    productID: finalProductID,
    speakerUID: finalSpeakerUID,
    keyboardName: finalKeyboardName,
    speakerName: finalSpeakerName
)
controller.run()
