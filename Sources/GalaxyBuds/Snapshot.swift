import SwiftUI

/// `GalaxyBuds --snapshot <dir>` renders the menu with sample data to PNGs and exits.
/// Used to check the layout without the buds connected.
@MainActor
enum Snapshot {
    static let isRequested = CommandLine.arguments.contains { $0 == "--snapshot" || $0 == "--live-snapshot" }

    static func runIfRequested() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--live-snapshot"), i + 1 < args.count {
            let dark = args.contains("--dark")
            // Wait until launch finishes; building a hosting view during SwiftUI's launch update aborts.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { liveSnapshot(to: URL(fileURLWithPath: args[i + 1]), dark: dark) }
            return
        }
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        GlassSupport.enabled = false

        let sample = sampleStatus

        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            render(MenuView(buds: BudsConnection(preview: sample)), scheme: scheme,
                   to: dir.appendingPathComponent("menu-\(name).png"))
        }
        render(MenuView(buds: BudsConnection(previewState: .searching)), scheme: .dark,
               to: dir.appendingPathComponent("menu-disconnected.png"))
        exit(0)
    }

    /// Shows the menu with sample data in a real window and captures it with `screencapture`,
    /// so effects the window server composites (Liquid Glass) are included.
    /// Needs Screen Recording permission for the launching terminal.
    private static var sampleStatus: BudsStatus {
        var sample = BudsStatus()
        sample.batteryLeft = 72
        sample.batteryRight = 18
        sample.batteryCase = 91
        sample.placementLeft = .wearing
        sample.placementRight = .wearing
        sample.chargingCase = true
        sample.noiseControl = .ambient
        sample.ambientLevel = 1
        sample.equalizer = .dynamic
        sample.voiceDetect = true
        sample.touchActionLeft = .noiseControl
        sample.touchActionRight = .volume
        return sample
    }

    private static var liveWindow: NSWindow?

    private static func liveSnapshot(to url: URL, dark: Bool) {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let hosting = NSHostingView(rootView: MenuView(buds: BudsConnection(preview: sampleStatus)))
        let size = hosting.fittingSize
        let container: NSView
        if #available(macOS 26, *) {
            // Same glass the menu bar panel uses, so glass-on-glass contrast matches reality.
            let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
            glass.cornerRadius = 24
            hosting.frame = glass.bounds
            hosting.autoresizingMask = [.width, .height]
            glass.contentView = hosting
            container = glass
        } else {
            let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
            effect.material = .popover
            effect.blendingMode = .behindWindow
            effect.state = .active
            hosting.frame = effect.bounds
            hosting.autoresizingMask = [.width, .height]
            effect.addSubview(hosting)
            container = effect
        }

        let window = KeyableWindow(contentRect: NSRect(x: 240, y: 140, width: size.width, height: size.height),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.contentView = container
        window.level = .floating
        liveWindow = window

        // Key and active, like the real menu panel, so accent tints render.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        liveWindow = window

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            task.arguments = ["-x", "-o", "-l\(window.windowNumber)", url.path]
            // waitUntilExit() spins a nested run loop that SwiftUI layout can't run inside.
            task.terminationHandler = { task in
                let status = task.terminationStatus
                DispatchQueue.main.async {
                    FileHandle.standardError.write("screencapture exited \(status)\n".data(using: .utf8)!)
                    exit(status)
                }
            }
            try? task.run()
        }
    }

    private static func render(_ view: MenuView, scheme: ColorScheme, to url: URL) {
        let content = view
            .background(scheme == .dark ? Color(white: 0.16) : Color(white: 0.95))
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
    }
}

/// Borderless windows can't become key by default; key is needed for accent tints to render.
private final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}
