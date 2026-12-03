import SwiftUI

// MARK: Display metadata

extension NoiseControlMode {
    var symbol: String {
        switch self {
        case .off: return "circle.slash"
        case .anc: return "waveform.badge.minus"
        case .ambient: return "ear.badge.waveform"
        }
    }

    var shortLabel: String {
        switch self {
        case .off: return "Off"
        case .anc: return "Noise Canceling"
        case .ambient: return "Ambient"
        }
    }
}

extension TouchAction {
    var symbol: String {
        switch self {
        case .voiceAssistant: return "mic.fill"
        case .noiseControl: return "ear.badge.waveform"
        case .volume: return "speaker.wave.3.fill"
        case .spotify: return "music.note"
        }
    }
}

// MARK: Liquid Glass

/// Glass is composited by the window server, so offscreen snapshots (ImageRenderer) turn it off.
@MainActor
enum GlassSupport {
    static var enabled = true
}

extension View {
    /// Liquid Glass on macOS 26+, a flat translucent fill before that.
    @ViewBuilder
    func glassSurface<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false,
                                fallbackOpacity: Double = 0.08) -> some View {
        if #available(macOS 26, *), GlassSupport.enabled {
            // Untinted glass on top of the glass menu panel has almost no contrast,
            // so give it a faint fill to keep its shape visible.
            background(shape.fill(tint == nil ? Color.primary.opacity(0.08) : .clear))
                .glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            background(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.primary.opacity(fallbackOpacity)), in: shape)
        }
    }

    /// Glass button style on macOS 26+, bordered styles before that.
    @ViewBuilder
    func glassButtonStyle(prominent: Bool = false) -> some View {
        if #available(macOS 26, *), GlassSupport.enabled {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }
}

/// Groups glass shapes so they render together and can morph into each other.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        if #available(macOS 26, *), GlassSupport.enabled {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

// MARK: Card

/// Rounded section container in the style of Control Center modules.
struct Card<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.02)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.5
                )
        )
    }
}

// MARK: Battery

struct BatteryRing: View {
    let symbol: String
    let title: String
    let level: Int?
    let detail: String?
    let charging: Bool

    private var known: Bool { (level ?? 0) > 0 }

    private var tint: Color {
        guard let level, known else { return .secondary }
        if charging { return .green }
        if level <= 10 { return .red }
        if level <= 20 { return .orange }
        return .green
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(.primary.opacity(0.1), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: known ? CGFloat(level ?? 0) / 100 : 0)
                    .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(known ? .primary : .tertiary)
                if charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(3)
                        .background(.green, in: Circle())
                        .offset(x: 17, y: -17)
                }
            }
            .frame(width: 48, height: 48)

            Text(known ? "\(level ?? 0)%" : "—")
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .contentTransition(.numericText())
            VStack(spacing: 1) {
                Text(title).font(.system(size: 11, weight: .medium))
                Text(detail ?? " ")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) battery \(known ? "\(level ?? 0) percent" : "unknown")\(charging ? ", charging" : "")")
    }
}

// MARK: Mode button

/// Large circular toggle, like the Control Center listening mode buttons.
struct ModeButton: View {
    let symbol: String
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 46, height: 46)
                    .foregroundStyle(selected ? .white : .primary)
                    .glassSurface(in: Circle(), tint: selected ? .accentColor : nil, interactive: true,
                                  fallbackOpacity: hovering ? 0.14 : 0.08)
                    .scaleEffect(hovering && !selected ? 1.04 : 1)
                Text(title)
                    .font(.system(size: 10, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: Chip

struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .padding(.vertical, 1)
                .foregroundStyle(selected ? .white : .primary)
                .glassSurface(in: Capsule(), tint: selected ? .accentColor : nil, interactive: true,
                              fallbackOpacity: hovering ? 0.12 : 0.06)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: Rows

/// Leading icon + title/subtitle + trailing accessory.
struct SettingRow<Accessory: View>: View {
    let symbol: String
    let title: String
    var subtitle: String?
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .glassSurface(in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .medium))
                if let subtitle {
                    Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            accessory
        }
    }
}

// MARK: Pop-up menu

/// Shows a native menu at the mouse pointer, for buttons whose label a SwiftUI Menu would flatten.
@MainActor
enum PopUpMenu {
    struct Item {
        let title: String
        var symbol: String?
        var checked = false
        let action: () -> Void
    }

    private final class Target: NSObject {
        let action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }
        @objc func fire() { action() }
    }

    static func show(_ items: [Item]) {
        let menu = NSMenu()
        var targets: [Target] = []  // NSMenuItem holds its target weakly
        for item in items {
            let target = Target(item.action)
            targets.append(target)
            let menuItem = NSMenuItem(title: item.title, action: #selector(Target.fire), keyEquivalent: "")
            menuItem.target = target
            menuItem.state = item.checked ? .on : .off
            if let symbol = item.symbol {
                menuItem.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            }
            menu.addItem(menuItem)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        withExtendedLifetime(targets) {}
    }
}
