// Samsung Galaxy Buds RFCOMM protocol (Buds+ and later framing).
// Ported from GalaxyBudsClient (github.com/timschneeb/GalaxyBudsClient).

import Foundation

/// SPP service the buds expose for the control protocol.
let budsServiceUUID: [UInt8] = [0x2e, 0x73, 0xa4, 0xad, 0x33, 0x2d, 0x41, 0xfc,
                                0x90, 0xe2, 0x16, 0xbe, 0xf0, 0x65, 0x23, 0xf2]

enum MsgId: UInt8 {
    case acknowledgement = 0x42        // UNIVERSAL_MSG_ID_ACKNOWLEDGEMENT (66)
    case statusUpdated = 0x60          // STATUS_UPDATED (96)
    case extendedStatusUpdated = 0x61  // EXTENDED_STATUS_UPDATED (97)
    case noiseControlsUpdate = 0x77    // NOISE_CONTROLS_UPDATE (119)
    case noiseControls = 0x78          // NOISE_CONTROLS (120)
    case setVoiceDetect = 0x7A         // SET_DETECT_CONVERSATIONS (122)
    case setVoiceDetectTimeout = 0x7B  // SET_DETECT_CONVERSATIONS_DURATION (123)
    case ambientVolume = 0x84          // AMBIENT_VOLUME (132)
    case equalizer = 0x86              // EQUALIZER (134)
    case managerInfo = 0x88            // MANAGER_INFO (136)
    case lockTouchpad = 0x90           // LOCK_TOUCHPAD (144)
    case setTouchAction = 0x92         // SET_TOUCHPAD_OPTION (146)
    case findMyEarbudsStart = 0xA0     // FIND_MY_EARBUDS_START (160)
    case findMyEarbudsStop = 0xA1      // FIND_MY_EARBUDS_STOP (161)
}

struct Message {
    let id: UInt8
    let payload: [UInt8]
}

enum Frame {
    static let som: UInt8 = 0xFD
    static let eom: UInt8 = 0xDD

    private static let crcTable: [UInt16] = (0..<256).map { i in
        var crc = UInt16(i) << 8
        for _ in 0..<8 { crc = (crc & 0x8000) != 0 ? (crc << 1) ^ 0x1021 : crc << 1 }
        return crc
    }

    /// CRC-16/CCITT (poly 0x1021, init 0).
    static func crc16(_ bytes: [UInt8]) -> UInt16 {
        bytes.reduce(UInt16(0)) { crc, b in crcTable[Int((crc >> 8) ^ UInt16(b)) & 0xFF] ^ (crc << 8) }
    }

    /// SOM | size (u16 LE, = id + payload + crc) | id | payload | crc16 (LE) | EOM
    static func encode(_ id: MsgId, _ payload: [UInt8] = []) -> [UInt8] {
        let size = UInt16(1 + payload.count + 2)
        let crc = crc16([id.rawValue] + payload)
        return [som, UInt8(size & 0xFF), UInt8(size >> 8), id.rawValue] + payload
            + [UInt8(crc & 0xFF), UInt8(crc >> 8), eom]
    }

    /// Pulls complete messages off the front of the buffer, skipping malformed data.
    static func decode(_ buffer: inout [UInt8]) -> [Message] {
        var messages: [Message] = []
        while true {
            guard let start = buffer.firstIndex(of: som) else { buffer.removeAll(); break }
            buffer.removeFirst(start)
            guard buffer.count >= 3 else { break }

            let header = UInt16(buffer[1]) | UInt16(buffer[2]) << 8
            let size = Int(header & 0x3FF)
            let total = 1 + 2 + size + 1
            guard size >= 3 else { buffer.removeFirst(); continue }
            guard buffer.count >= total else { break }

            let body = Array(buffer[3 ..< 3 + size - 2])
            let crc = UInt16(buffer[3 + size - 2]) | UInt16(buffer[3 + size - 1]) << 8
            guard buffer[total - 1] == eom, crc16(body) == crc else {
                buffer.removeFirst()
                continue
            }
            buffer.removeFirst(total)

            // Fragmented messages (bit 13) are only used for firmware/debug data.
            if header & 0x2000 != 0 { continue }
            messages.append(Message(id: body[0], payload: Array(body.dropFirst())))
        }
        return messages
    }
}

enum NoiseControlMode: UInt8, CaseIterable, Identifiable {
    case off = 0
    case anc = 1
    case ambient = 2

    var id: UInt8 { rawValue }

    var label: String {
        switch self {
        case .off: return "Off"
        case .anc: return "Noise canceling"
        case .ambient: return "Ambient"
        }
    }
}

/// Wire value 0 means EQ off; presets are sent as index + 1.
enum EqualizerPreset: UInt8, CaseIterable, Identifiable {
    case off = 0
    case bassBoost = 1
    case soft = 2
    case dynamic = 3
    case clear = 4
    case trebleBoost = 5

    var id: UInt8 { rawValue }

    var label: String {
        switch self {
        case .off: return "Normal"
        case .bassBoost: return "Bass boost"
        case .soft: return "Soft"
        case .dynamic: return "Dynamic"
        case .clear: return "Clear"
        case .trebleBoost: return "Treble boost"
        }
    }
}

enum Placement: UInt8 {
    case disconnected = 0
    case wearing = 1
    case idle = 2
    case inCase = 3
    case unknown = 0xFF

    init(nibble: UInt8) { self = Placement(rawValue: nibble) ?? .unknown }

    var label: String {
        switch self {
        case .disconnected: return "Not connected"
        case .wearing: return "In ear"
        case .idle: return "Out of ear"
        case .inCase: return "In case"
        case .unknown: return "Unknown"
        }
    }
}

/// Per-gesture touch lock flags, as packed in the extended status (Buds2 and later).
struct TouchLock: Equatable {
    var touchpadEnabled = true
    var singleTap = true
    var doubleTap = true
    var tripleTap = true
    var touchHold = true
    var doubleTapForCall = true
    var touchHoldForCall = true

    init() {}

    init(statusByte b: UInt8) {
        touchHold = b & 0x01 != 0
        tripleTap = b & 0x02 != 0
        doubleTap = b & 0x04 != 0
        singleTap = b & 0x08 != 0
        doubleTapForCall = b & 0x10 != 0
        touchHoldForCall = b & 0x20 != 0
        touchpadEnabled = b & 0x80 != 0
    }

    var payload: [UInt8] {
        [touchpadEnabled, singleTap, doubleTap, tripleTap, touchHold, doubleTapForCall, touchHoldForCall]
            .map { $0 ? 1 : 0 }
    }
}

/// What touch and hold does on one bud. Values 5 and 6 are app-defined custom actions.
enum TouchAction: UInt8, CaseIterable, Identifiable {
    case voiceAssistant = 1
    case noiseControl = 2
    case volume = 3
    case spotify = 4

    var id: UInt8 { rawValue }

    var label: String {
        switch self {
        case .voiceAssistant: return "Voice assistant"
        case .noiseControl: return "Noise control"
        case .volume: return "Volume"
        case .spotify: return "Spotify"
        }
    }
}

/// How long ambient sound stays on after you stop talking.
enum VoiceDetectTimeout: UInt8, CaseIterable, Identifiable {
    case seconds5 = 0
    case seconds10 = 1
    case seconds15 = 2

    var id: UInt8 { rawValue }
    var label: String { "\(5 + Int(rawValue) * 5) seconds" }
}

/// Ambient sound levels the Buds2 Pro accept (0...2).
let ambientLevelRange: ClosedRange<UInt8> = 0...2
