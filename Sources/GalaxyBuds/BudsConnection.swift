import AppKit
@preconcurrency import IOBluetooth

struct BudsStatus: Equatable {
    var batteryLeft: Int?
    var batteryRight: Int?
    var batteryCase: Int?
    var placementLeft: Placement = .unknown
    var placementRight: Placement = .unknown
    var chargingLeft = false
    var chargingRight = false
    var chargingCase = false
    var noiseControl: NoiseControlMode = .off
    var equalizer: EqualizerPreset = .off
    var touchLock = TouchLock()
    var touchActionLeft: TouchAction?
    var touchActionRight: TouchAction?
    var ambientLevel: UInt8 = 0
    var voiceDetect = false
    var voiceDetectTimeout: VoiceDetectTimeout = .seconds10

    /// The lowest bud level, for the menu bar label.
    var lowestBudBattery: Int? {
        [batteryLeft, batteryRight].compactMap { $0 }.filter { $0 > 0 }.min()
    }
}

/// Owns the RFCOMM link to a pair of Galaxy Buds and keeps `status` up to date.
/// All IOBluetooth callbacks arrive on the main run loop.
@MainActor
final class BudsConnection: NSObject, ObservableObject {
    enum State: Equatable {
        case searching
        case connecting(String)
        case connected(String)
        case failed(String)
    }

    @Published private(set) var state: State = .searching {
        didSet { if state != oldValue { NSLog("GalaxyBuds state: \(state)") } }
    }
    @Published private(set) var status = BudsStatus()
    @Published private(set) var isRinging = false

    /// Buds macOS currently has connected, as reported by connect/disconnect notifications.
    /// (isConnected() on cached device objects can stay false even while connected, so we don't poll it.)
    private var device: IOBluetoothDevice?
    private var channel: IOBluetoothRFCOMMChannel?
    private var buffer: [UInt8] = []
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotification: IOBluetoothUserNotification?
    private var retryTimer: Timer?

    override init() {
        super.init()
        // Also fires right away for devices that are already connected.
        // Snapshot runs exit without closing channels, which leaves the buds refusing new ones.
        guard !Snapshot.isRequested else { return }
        // Close the channel on quit for the same reason.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.channel?.close() }
        }
        // Registering fires deviceConnected synchronously for buds that are already connected.
        // Defer it so that doesn't happen while SwiftUI is still creating this object.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            connectNotification = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(deviceConnected(_:device:)))
        }
        // Retry opening the control channel if it failed while the buds stay connected.
        retryTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.device != nil, case .failed = self.state else { return }
                self.connect()
            }
        }
    }

    /// Static instances for snapshots: no Bluetooth activity.
    init(preview status: BudsStatus) {
        super.init()
        state = .connected("Galaxy Buds2 Pro")
        self.status = status
    }

    init(previewState: State) {
        super.init()
        state = previewState
    }

    // MARK: Commands

    func setNoiseControl(_ mode: NoiseControlMode) {
        status.noiseControl = mode
        send(.noiseControls, [mode.rawValue])
    }

    func setEqualizer(_ preset: EqualizerPreset) {
        status.equalizer = preset
        send(.equalizer, [preset.rawValue])
    }

    func setTouchpadEnabled(_ enabled: Bool) {
        status.touchLock.touchpadEnabled = enabled
        send(.lockTouchpad, status.touchLock.payload)
    }

    /// Applies to both buds; the protocol always sets left and right together.
    func setTouchAction(left: TouchAction?, right: TouchAction?) {
        status.touchActionLeft = left
        status.touchActionRight = right
        send(.setTouchAction, [(left ?? .noiseControl).rawValue, (right ?? .noiseControl).rawValue])
    }

    func setAmbientLevel(_ level: UInt8) {
        let level = min(max(level, ambientLevelRange.lowerBound), ambientLevelRange.upperBound)
        status.ambientLevel = level
        send(.ambientVolume, [level])
    }

    func setVoiceDetect(_ enabled: Bool) {
        status.voiceDetect = enabled
        send(.setVoiceDetect, [enabled ? 1 : 0])
    }

    func setVoiceDetectTimeout(_ timeout: VoiceDetectTimeout) {
        status.voiceDetectTimeout = timeout
        send(.setVoiceDetectTimeout, [timeout.rawValue])
    }

    /// Makes both buds ring loudly. Only useful when they're out of your ears.
    func setRinging(_ ringing: Bool) {
        isRinging = ringing
        send(ringing ? .findMyEarbudsStart : .findMyEarbudsStop)
    }

    func reconnect() {
        channel?.close()
        channel = nil
        connect()
    }

    // MARK: Connection

    @objc nonisolated func deviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        MainActor.assumeIsolated {
            guard (device.name ?? "").localizedCaseInsensitiveContains("Galaxy Buds") else { return }
            self.device = device
            disconnectNotification?.unregister()
            disconnectNotification = device.register(forDisconnectNotification: self, selector: #selector(deviceDisconnected(_:device:)))
            connect()
        }
    }

    @objc nonisolated func deviceDisconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        MainActor.assumeIsolated {
            guard device === self.device else { return }
            self.device = nil
            channel = nil
            state = .searching
            status = BudsStatus()
            isRinging = false
        }
    }

    /// Opens the control channel to the connected buds. We only ride on an existing
    /// audio connection: opening a channel to absent buds blocks for ~15s.
    private func connect() {
        guard let device else {
            state = .searching
            return
        }
        state = .connecting(device.name ?? "Galaxy Buds")

        if let record = device.getServiceRecord(for: IOBluetoothSDPUUID(bytes: budsServiceUUID, length: budsServiceUUID.count)) {
            openChannel(on: device, record: record)
        } else {
            // Service records aren't cached yet; ask the buds for them.
            device.performSDPQuery(self)
        }
    }

    @objc nonisolated func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        MainActor.assumeIsolated {
            guard device === self.device else { return }
            let uuid = IOBluetoothSDPUUID(bytes: budsServiceUUID, length: budsServiceUUID.count)
            guard status == kIOReturnSuccess, let record = device.getServiceRecord(for: uuid) else {
                state = device.isConnected()
                    ? .failed("Buds don't expose the control service")
                    : .searching
                return
            }
            openChannel(on: device, record: record)
        }
    }

    private func openChannel(on device: IOBluetoothDevice, record: IOBluetoothSDPServiceRecord) {
        var channelId: BluetoothRFCOMMChannelID = 0
        guard record.getRFCOMMChannelID(&channelId) == kIOReturnSuccess else {
            state = .failed("No RFCOMM channel in service record")
            return
        }
        // The buds push their status as soon as the channel opens, so reset first.
        buffer.removeAll()
        var newChannel: IOBluetoothRFCOMMChannel?
        // Async on purpose: the sync variant spins a nested run loop, and SwiftUI layout inside it aborts.
        let result = device.openRFCOMMChannelAsync(&newChannel, withChannelID: channelId, delegate: self)
        if result != kIOReturnSuccess || newChannel == nil {
            // Usually means the buds are out of range or in the closed case.
            state = .searching
            return
        }
        channel = newChannel

        // Also poll in case rfcommChannelOpenComplete doesn't arrive (GalaxyBudsClient
        // works around the same quirk); channelDidOpen ignores the second call.
        var attempts = 0
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self, let channel = newChannel, channel === self.channel else { timer.invalidate(); return }
                attempts += 1
                if channel.isOpen() {
                    timer.invalidate()
                    self.channelDidOpen(channel)
                } else if attempts >= 40 {
                    // Failed (not searching) so the retry timer tries again while the buds stay connected.
                    timer.invalidate()
                    self.channel = nil
                    self.state = .failed("Couldn't open the control channel")
                }
            }
        }
    }

    private func channelDidOpen(_ channel: IOBluetoothRFCOMMChannel) {
        if case .connected = state { return }
        self.channel = channel
        state = .connected(device?.name ?? "Galaxy Buds")
        // Handshake: version 1, client type Samsung, Android SDK 34. The buds reply with an extended status.
        send(.managerInfo, [1, 1, 34])
    }

    private func send(_ id: MsgId, _ payload: [UInt8] = []) {
        guard let channel, channel.isOpen() else { return }
        var bytes = Frame.encode(id, payload)
        channel.writeSync(&bytes, length: UInt16(bytes.count))
    }

    // MARK: Message handling

    private func handle(_ message: Message) {
        let p = message.payload
        // Apply each message as a single change so SwiftUI redraws once.
        var status = self.status
        defer { self.status = status }
        switch MsgId(rawValue: message.id) {
        case .extendedStatusUpdated where p.count >= 13:
            NSLog("GalaxyBuds: received status (revision \(p[0]))")
            // Layout for Buds Live and later (Buds2 Pro included).
            status.batteryLeft = Int(p[2])
            status.batteryRight = Int(p[3])
            status.placementLeft = Placement(nibble: p[6] >> 4)
            status.placementRight = Placement(nibble: p[6] & 0x0F)
            status.batteryCase = Int(p[7])
            status.equalizer = EqualizerPreset(rawValue: p[9]) ?? .off
            status.touchLock = TouchLock(statusByte: p[10])
            status.noiseControl = NoiseControlMode(rawValue: p[12]) ?? .off
            status.touchActionLeft = TouchAction(rawValue: p[11] >> 4)
            status.touchActionRight = TouchAction(rawValue: p[11] & 0x0F)
            if p.count >= 28 {
                // Buds2 Pro layout.
                status.ambientLevel = p[23]
                status.voiceDetect = p[26] == 1
                status.voiceDetectTimeout = VoiceDetectTimeout(rawValue: p[27]) ?? .seconds10
            }

        case .statusUpdated where p.count >= 8:
            status.batteryLeft = Int(p[1])
            status.batteryRight = Int(p[2])
            status.placementLeft = Placement(nibble: p[5] >> 4)
            status.placementRight = Placement(nibble: p[5] & 0x0F)
            status.batteryCase = Int(p[6])
            status.chargingLeft = p[7] & 0x10 != 0
            status.chargingRight = p[7] & 0x04 != 0
            status.chargingCase = p[7] & 0x01 != 0

        case .ambientVolume where p.count >= 1:
            status.ambientLevel = p[0]

        case .noiseControlsUpdate where p.count >= 1:
            // Sent when the mode is changed from the buds themselves (touch and hold).
            status.noiseControl = NoiseControlMode(rawValue: p[0]) ?? status.noiseControl

        default:
            break
        }
    }
}

extension BudsConnection: IOBluetoothRFCOMMChannelDelegate {
    nonisolated func rfcommChannelOpenComplete(_ channel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        MainActor.assumeIsolated {
            guard error == kIOReturnSuccess else {
                state = .failed("Couldn't open channel (\(error))")
                return
            }
            channelDidOpen(channel)
        }
    }

    nonisolated func rfcommChannelData(_ channel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        let bytes = Array(UnsafeRawBufferPointer(start: dataPointer, count: dataLength))
        MainActor.assumeIsolated {
            buffer += bytes
            for message in Frame.decode(&buffer) { handle(message) }
        }
    }

    nonisolated func rfcommChannelClosed(_ channel: IOBluetoothRFCOMMChannel!) {
        MainActor.assumeIsolated {
            guard channel === self.channel else { return }
            self.channel = nil
            state = .searching
            status = BudsStatus()
            isRinging = false
        }
    }
}
