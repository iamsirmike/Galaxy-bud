// Protocol test tool: sends raw commands to the buds and prints every reply.
// Build: swiftc -O -o build/budscmd Tools/budscmd/main.swift Sources/GalaxyBuds/Protocol.swift -framework IOBluetooth
// Usage: build/budscmd --address AA-BB-CC-DD-EE-FF [-q] <id>[:<hex payload>] ...   e.g. 87:01 7a:00
// Prints the extended status before and after so changed bytes can be compared.

import Foundation
import IOBluetooth

var args = Array(CommandLine.arguments.dropFirst())
let quiet = args.contains("-q"); args.removeAll { $0 == "-q" }
guard args.first == "--address", args.count > 1 else {
    print("Usage: budscmd --address AA-BB-CC-DD-EE-FF [-q] <id>[:<hex payload>] ...")
    print("Find the address in System Settings > Bluetooth > the buds' info panel.")
    exit(1)
}
let address = args[1]
args.removeFirst(2)

func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02X", $0) }.joined(separator: " ") }

func pump(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
    let deadline = Date().addingTimeInterval(seconds)
    while !done() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
}

final class Listener: NSObject, IOBluetoothRFCOMMChannelDelegate {
    var buffer: [UInt8] = []
    var lastStatus: [UInt8]?

    func rfcommChannelData(_ channel: IOBluetoothRFCOMMChannel!, data: UnsafeMutableRawPointer!, length: Int) {
        buffer += Array(UnsafeRawBufferPointer(start: data, count: length))
        for msg in Frame.decode(&buffer) {
            if msg.id == MsgId.extendedStatusUpdated.rawValue { lastStatus = msg.payload }
            if !quiet { print(String(format: "  < %02X [%d] ", msg.id, msg.payload.count) + hex(msg.payload)) }
        }
    }
}

guard let device = IOBluetoothDevice(addressString: address), device.isConnected() else {
    print("Buds \(address) not connected"); exit(1)
}
let uuid = IOBluetoothSDPUUID(bytes: budsServiceUUID, length: budsServiceUUID.count)
if device.getServiceRecord(for: uuid) == nil { device.performSDPQuery(nil); pump(5) { device.getServiceRecord(for: uuid) != nil } }
var channelId: BluetoothRFCOMMChannelID = 0
guard let record = device.getServiceRecord(for: uuid), record.getRFCOMMChannelID(&channelId) == kIOReturnSuccess else {
    print("No control service"); exit(1)
}

let listener = Listener()
var channel: IOBluetoothRFCOMMChannel!

/// Opens the channel and says hello; the buds answer with a fresh extended status each time.
func open() -> [UInt8]? {
    // The buds push their status as soon as the channel opens, so reset before opening.
    listener.lastStatus = nil
    listener.buffer.removeAll()
    var newChannel: IOBluetoothRFCOMMChannel?
    _ = device.openRFCOMMChannelSync(&newChannel, withChannelID: channelId, delegate: listener)
    guard let newChannel else { return nil }
    channel = newChannel
    pump(3) { newChannel.isOpen() }
    send(MsgId.managerInfo.rawValue, [1, 1, 34])
    pump(3) { listener.lastStatus != nil }
    return listener.lastStatus
}

func send(_ id: UInt8, _ payload: [UInt8]) {
    var bytes = Frame.encode(.managerInfo, payload)
    bytes[3] = id  // allow ids MsgId doesn't name
    let crc = Frame.crc16([id] + payload)
    bytes[bytes.count - 3] = UInt8(crc & 0xFF); bytes[bytes.count - 2] = UInt8(crc >> 8)
    print(String(format: "> %02X ", id) + hex(payload))
    channel.writeSync(&bytes, length: UInt16(bytes.count))
}

guard let before = open() else { print("Couldn't open channel"); exit(1) }

for arg in args {
    let parts = arg.split(separator: ":", maxSplits: 1)
    guard let id = UInt8(parts[0], radix: 16) else { print("bad id \(arg)"); continue }
    let payloadHex = parts.count > 1 ? String(parts[1]) : ""
    let payload = stride(from: 0, to: payloadHex.count, by: 2).compactMap { i -> UInt8? in
        let s = payloadHex.index(payloadHex.startIndex, offsetBy: i)
        return UInt8(payloadHex[s ..< payloadHex.index(s, offsetBy: 2)], radix: 16)
    }
    send(id, payload)
    pump(1.5)
}

// Reconnect to get a fresh status and diff it against the first one.
channel.close()
pump(4)
if let after = open() {
    let changed = zip(before, after).enumerated().filter { $0.element.0 != $0.element.1 }
    print(changed.isEmpty ? "Status unchanged" :
          "Status changed: " + changed.map { String(format: "[%d] %02X→%02X", $0.offset, $0.element.0, $0.element.1) }.joined(separator: ", "))
} else {
    print("No fresh status after commands")
}
channel.close()
