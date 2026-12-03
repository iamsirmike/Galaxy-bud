// Galaxy Buds2 Pro probe: open the Samsung RFCOMM channel and read battery status.
// Protocol details ported from GalaxyBudsClient (github.com/timschneeb/GalaxyBudsClient).
//
// Usage: swift probe.swift <bluetooth-address>   e.g. swift probe.swift AA-BB-CC-DD-EE-FF

import Foundation
import IOBluetooth

guard let address = CommandLine.arguments.dropFirst().first else {
    print("Usage: swift probe.swift <bluetooth-address>")
    print("Find the address in System Settings > Bluetooth > the buds' info panel.")
    exit(1)
}

// Buds+ and later expose the control protocol under this SPP service UUID.
let sppUUID: [UInt8] = [0x2e, 0x73, 0xa4, 0xad, 0x33, 0x2d, 0x41, 0xfc,
                        0x90, 0xe2, 0x16, 0xbe, 0xf0, 0x65, 0x23, 0xf2]

enum MsgId: UInt8 {
    case statusUpdated = 0x60          // STATUS_UPDATED (96)
    case extendedStatusUpdated = 0x61  // EXTENDED_STATUS_UPDATED (97)
    case managerInfo = 0x88            // MANAGER_INFO (136)
}

let som: UInt8 = 0xFD
let eom: UInt8 = 0xDD

// CRC-16/CCITT (poly 0x1021, init 0), table-driven like the reference implementation.
let crcTable: [UInt16] = (0..<256).map { i in
    var crc = UInt16(i) << 8
    for _ in 0..<8 { crc = (crc & 0x8000) != 0 ? (crc << 1) ^ 0x1021 : crc << 1 }
    return crc
}

func crc16(_ bytes: [UInt8]) -> UInt16 {
    bytes.reduce(UInt16(0)) { crc, b in crcTable[Int((crc >> 8) ^ UInt16(b)) & 0xFF] ^ (crc << 8) }
}

// Frame: SOM | size (u16 LE, = id + payload + crc) | id | payload | crc16 (LE) | EOM
func encode(_ id: UInt8, _ payload: [UInt8]) -> [UInt8] {
    let size = UInt16(1 + payload.count + 2)
    let crc = crc16([id] + payload)
    return [som, UInt8(size & 0xFF), UInt8(size >> 8), id] + payload
        + [UInt8(crc & 0xFF), UInt8(crc >> 8), eom]
}

struct Message {
    let id: UInt8
    let payload: [UInt8]
}

// Pulls complete messages off the front of the buffer, skipping garbage.
func decode(_ buffer: inout [UInt8]) -> [Message] {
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
            print("! dropped malformed packet")
            buffer.removeFirst()
            continue
        }
        buffer.removeFirst(total)

        if header & 0x2000 != 0 { print("! fragmented message 0x\(String(body[0], radix: 16)) ignored") ; continue }
        messages.append(Message(id: body[0], payload: Array(body.dropFirst())))
    }
    return messages
}

func placement(_ nibble: UInt8) -> String {
    switch nibble {
    case 0: return "disconnected"
    case 1: return "in ear"
    case 2: return "out of ear"
    case 3: return "in case"
    default: return "unknown (\(nibble))"
    }
}

func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02X", $0) }.joined(separator: " ") }

final class Probe: NSObject, IOBluetoothRFCOMMChannelDelegate {
    var buffer: [UInt8] = []
    var done = false

    func rfcommChannelData(_ channel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        buffer += Array(UnsafeRawBufferPointer(start: dataPointer, count: dataLength))
        for msg in decode(&buffer) { handle(msg) }
    }

    func rfcommChannelClosed(_ channel: IOBluetoothRFCOMMChannel!) {
        print("Channel closed by the buds.")
        done = true
    }

    func handle(_ msg: Message) {
        let p = msg.payload
        switch MsgId(rawValue: msg.id) {
        case .extendedStatusUpdated where p.count >= 8:
            print("""

            Extended status (revision \(p[0]))
              Left bud:  \(p[2])%  (\(placement(p[6] >> 4)))
              Right bud: \(p[3])%  (\(placement(p[6] & 0x0F)))
              Case:      \(p[7])%
              Both buds connected: \(p[4] != 0)
            """)
            done = true
        case .statusUpdated where p.count >= 8:
            print("""

            Status update
              Left bud:  \(p[1])%  (\(placement(p[5] >> 4)))\(p[7] & 0x10 != 0 ? " charging" : "")
              Right bud: \(p[2])%  (\(placement(p[5] & 0x0F)))\(p[7] & 0x04 != 0 ? " charging" : "")
              Case:      \(p[6])%\(p[7] & 0x01 != 0 ? " charging" : "")
            """)
            done = true
        default:
            print("< 0x\(String(msg.id, radix: 16)) [\(p.count) bytes] \(hex(p.prefix(24).map { $0 }))")
        }
    }
}

func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    return condition()
}

func fail(_ message: String) -> Never {
    print("Error: \(message)")
    exit(1)
}

guard let device = IOBluetoothDevice(addressString: address) else { fail("bad address \(address)") }
print("Device: \(device.name ?? "?") [\(address)], connected: \(device.isConnected())")

if !device.isConnected() {
    let status = device.openConnection()
    guard status == kIOReturnSuccess else { fail("openConnection returned \(status)") }
}

var sdpDone = false
final class SDPWaiter: NSObject {
    @objc func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) { sdpDone = true }
}
let waiter = SDPWaiter()
device.performSDPQuery(waiter)
_ = pump(until: { sdpDone }, timeout: 10)

let uuid = IOBluetoothSDPUUID(bytes: sppUUID, length: sppUUID.count)
guard let record = device.getServiceRecord(for: uuid) else {
    fail("the buds don't advertise the Samsung SPP service (SDP found \(device.services?.count ?? 0) services)")
}

var channelId: BluetoothRFCOMMChannelID = 0
guard record.getRFCOMMChannelID(&channelId) == kIOReturnSuccess else { fail("no RFCOMM channel in service record") }
print("Service '\(record.getServiceName() ?? "?")' on RFCOMM channel \(channelId)")

let probe = Probe()
var channel: IOBluetoothRFCOMMChannel?
let openStatus = device.openRFCOMMChannelSync(&channel, withChannelID: channelId, delegate: probe)
guard let channel, pump(until: { channel.isOpen() }, timeout: 3) else {
    fail("couldn't open RFCOMM channel (status \(openStatus))")
}
print("Channel open. Saying hello...")

// Same handshake GalaxyBudsClient sends: version 1, client type Samsung, Android SDK 34.
var hello = encode(MsgId.managerInfo.rawValue, [1, 1, 34])
let writeStatus = channel.writeSync(&hello, length: UInt16(hello.count))
if writeStatus != kIOReturnSuccess { print("! write returned \(writeStatus)") }

if !pump(until: { probe.done }, timeout: 10) {
    print("\nNo status message within 10s. Try taking a bud out of the case or putting one in to trigger an update.")
}
channel.close()
