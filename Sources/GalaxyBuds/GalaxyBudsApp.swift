import SwiftUI

@main
struct GalaxyBudsApp: App {
    @StateObject private var buds = BudsConnection()

    init() {
        Snapshot.runIfRequested()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(buds: buds)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "earbuds")
                if case .connected = buds.state, let level = buds.status.lowestBudBattery {
                    Text("\(level)%")
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuView: View {
    @ObservedObject var buds: BudsConnection

    private var isConnected: Bool {
        if case .connected = buds.state { return true }
        return false
    }

    var body: some View {
        VStack(spacing: 10) {
            header
            if isConnected {
                batteryCard
                noiseCard
                equalizerCard
                touchCard
                findCard
            } else {
                emptyState
            }
        }
        .padding(12)
        .frame(width: 320)
        .animation(.snappy(duration: 0.25), value: buds.status)
        .animation(.snappy(duration: 0.25), value: buds.state)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(deviceName).font(.system(size: 15, weight: .semibold))
                HStack(spacing: 5) {
                    Circle().fill(statusColor).frame(width: 6, height: 6)
                    Text(statusText).font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Menu {
                Button("Reconnect", systemImage: "arrow.clockwise") { buds.reconnect() }
                Divider()
                Button("Quit Galaxy Buds", systemImage: "power") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .glassSurface(in: Circle(), interactive: true)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }

    private var deviceName: String {
        switch buds.state {
        case .connecting(let name), .connected(let name): return name
        default: return "Galaxy Buds"
        }
    }

    private var statusText: String {
        switch buds.state {
        case .searching: return "Not connected"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .failed(let reason): return reason
        }
    }

    private var statusColor: Color {
        switch buds.state {
        case .searching: return .secondary
        case .connecting: return .orange
        case .connected: return .green
        case .failed: return .red
        }
    }

    // MARK: Disconnected

    private var emptyState: some View {
        Card {
            VStack(spacing: 10) {
                Image(systemName: "earbuds.case")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
                Text(buds.state == .searching ? "Your buds aren't connected" : statusText)
                    .font(.system(size: 13, weight: .semibold))
                Text("Open the case near your Mac, or connect the buds in Bluetooth settings.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 8) {
                    Button("Bluetooth Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!)
                    }
                    .glassButtonStyle()
                    Button("Try Again") { buds.reconnect() }
                        .keyboardShortcut(.defaultAction)
                        .glassButtonStyle(prominent: true)
                }
                .controlSize(.small)
                .padding(.bottom, 6)
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Battery

    private var batteryCard: some View {
        Card {
            HStack(alignment: .top, spacing: 0) {
                BatteryRing(symbol: "earbud.left", title: "Left", level: buds.status.batteryLeft,
                            detail: buds.status.placementLeft.label, charging: buds.status.chargingLeft)
                BatteryRing(symbol: "earbud.right", title: "Right", level: buds.status.batteryRight,
                            detail: buds.status.placementRight.label, charging: buds.status.chargingRight)
                BatteryRing(symbol: "earbuds.case.fill", title: "Case", level: buds.status.batteryCase,
                            detail: nil, charging: buds.status.chargingCase)
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: Noise control

    private var noiseCard: some View {
        Card(title: "Noise Control") {
            GlassGroup(spacing: 12) {
                HStack(alignment: .top, spacing: 4) {
                    ForEach(NoiseControlMode.allCases) { mode in
                        ModeButton(symbol: mode.symbol, title: mode.shortLabel,
                                   selected: buds.status.noiseControl == mode) {
                            buds.setNoiseControl(mode)
                        }
                    }
                }
            }

            if buds.status.noiseControl == .ambient {
                HStack(spacing: 8) {
                    Image(systemName: "speaker.fill").font(.system(size: 10)).foregroundStyle(.secondary)
                    Slider(value: Binding(
                        get: { Double(buds.status.ambientLevel) },
                        set: { buds.setAmbientLevel(UInt8($0.rounded())) }
                    ), in: Double(ambientLevelRange.lowerBound)...Double(ambientLevelRange.upperBound), step: 1)
                    .controlSize(.small)
                    Image(systemName: "speaker.wave.3.fill").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
                .transition(.opacity.combined(with: .move(edge: .top)))
                .accessibilityLabel("Ambient level")
            }

            Divider().padding(.vertical, 2)

            SettingRow(symbol: "bubble.left.and.text.bubble.right.fill", title: "Voice Detect",
                       subtitle: "Ambient on when you talk") {
                Toggle("", isOn: Binding(
                    get: { buds.status.voiceDetect },
                    set: { buds.setVoiceDetect($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
            }

            if buds.status.voiceDetect {
                HStack {
                    Text("Return to normal after")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { buds.status.voiceDetectTimeout },
                        set: { buds.setVoiceDetectTimeout($0) }
                    )) {
                        ForEach(VoiceDetectTimeout.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                }
                .padding(.leading, 36)
                .transition(.opacity)
            }
        }
    }

    // MARK: Equalizer

    private var equalizerCard: some View {
        Card(title: "Equalizer") {
            // Not in a GlassGroup: glass in a shared container reflects the selected chip's tint onto its neighbors.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(EqualizerPreset.allCases) { preset in
                    Chip(title: preset.label, selected: buds.status.equalizer == preset) {
                        buds.setEqualizer(preset)
                    }
                }
            }
        }
    }

    // MARK: Touch

    private var touchCard: some View {
        Card(title: "Touch Controls") {
            SettingRow(symbol: "hand.tap.fill", title: "Touch Controls",
                       subtitle: buds.status.touchLock.touchpadEnabled ? "Taps and holds are on" : "Touchpads are locked") {
                Toggle("", isOn: Binding(
                    get: { buds.status.touchLock.touchpadEnabled },
                    set: { buds.setTouchpadEnabled($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
            }

            HStack(spacing: 8) {
                touchActionMenu(side: "Left", selection: buds.status.touchActionLeft) {
                    buds.setTouchAction(left: $0, right: buds.status.touchActionRight)
                }
                touchActionMenu(side: "Right", selection: buds.status.touchActionRight) {
                    buds.setTouchAction(left: buds.status.touchActionLeft, right: $0)
                }
            }
            .disabled(!buds.status.touchLock.touchpadEnabled)
            .opacity(buds.status.touchLock.touchpadEnabled ? 1 : 0.5)
        }
    }

    /// A tile showing one bud's touch-and-hold action; clicking it opens the choices.
    private func touchActionMenu(side: String, selection: TouchAction?, set: @escaping (TouchAction) -> Void) -> some View {
        // A SwiftUI Menu flattens a custom label to icon + text on macOS, so pop up a native menu instead.
        Button {
            PopUpMenu.show(TouchAction.allCases.map { action in
                PopUpMenu.Item(title: action.label, symbol: action.symbol, checked: action == selection) { set(action) }
            })
        } label: {
            HStack(spacing: 6) {
                Image(systemName: selection?.symbol ?? "slider.horizontal.3")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 18, height: 22)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(side) hold").font(.system(size: 10)).foregroundStyle(.secondary)
                    Text(selection?.label ?? "Custom").font(.system(size: 11, weight: .medium))
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 8)
            .glassSurface(in: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(side) touch and hold: \(selection?.label ?? "Custom")")
    }

    // MARK: Find

    private var findCard: some View {
        Card {
            SettingRow(symbol: "bell.and.waves.left.and.right.fill", title: "Find My Earbuds",
                       subtitle: buds.isRinging ? "Ringing…" : "Take them out first") {
                Button { buds.setRinging(!buds.isRinging) } label: {
                    Text(buds.isRinging ? "Stop" : "Ring")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 5)
                        .glassSurface(in: Capsule(), tint: buds.isRinging ? .red : .accentColor, interactive: true)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
