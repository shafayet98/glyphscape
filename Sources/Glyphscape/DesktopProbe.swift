import AppKit
import CoreGraphics

@MainActor
final class DesktopProbe: NSObject, NSApplicationDelegate {
    private let host = DesktopHost { ProbeView(frame: $0) }
    private var ticks = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        host.updateScreens()
        guard !host.windowNumbers.isEmpty else {
            print("Probe failed. Launch from a terminal in a logged-in macOS desktop session.")
            exit(1)
        }
        Timer.scheduledTimer(timeInterval: 0.15, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
    }

    @objc private func tick(_ timer: Timer) {
        ticks += 1
        for case let view as ProbeView in host.views {
            view.phase = ticks
            view.needsDisplay = true
        }
        guard ticks == 32 else { return }
        timer.invalidate()
        let drewAnimation = host.views.compactMap { $0 as? ProbeView }.allSatisfy { $0.drawnPhases.count > 1 }
        let placed = reportWindowOrder()
        print("ASCII animation drew multiple phases on every display: \(drewAnimation ? "yes" : "no")")
        exit(drewAnimation && placed ? 0 : 1)
    }

    private func reportWindowOrder() -> Bool {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let ids = Set(host.windowNumbers)
        let probeIndices = windows.indices.filter { index in
            guard let number = windows[index][kCGWindowNumber as String] as? Int else { return false }
            return ids.contains(number)
        }
        let iconIndices = windows.indices.filter { index in
            windows[index][kCGWindowOwnerName as String] as? String == "Finder" &&
                windows[index][kCGWindowLayer as String] as? Int == DesktopHost.iconLevel
        }
        let desktopLevel = Int(CGWindowLevelForKey(.desktopWindow))
        let level = DesktopHost.wallpaperLevel
        let placed = probeIndices.count == ids.count && probeIndices.allSatisfy {
            windows[$0][kCGWindowLayer as String] as? Int == level
        } && desktopLevel < level && level < DesktopHost.iconLevel
        print("WindowServer registered \(probeIndices.count)/\(ids.count) wallpaper window(s).")
        print("Window levels — desktop \(desktopLevel), Glyphscape \(level), desktop icons \(DesktopHost.iconLevel).")
        if let backmostIcon = iconIndices.last, let frontmostProbe = probeIndices.first {
            let ordered = backmostIcon < frontmostProbe
            print("Finder desktop layer is in front of Glyphscape: \(ordered ? "yes" : "no")")
            return placed && ordered
        }
        print("Finder's icon layer was unavailable for direct comparison.")
        return placed
    }
}

@MainActor
private final class ProbeView: NSView {
    var phase = 0
    private(set) var drawnPhases: Set<Int> = []

    override func draw(_ dirtyRect: NSRect) {
        drawnPhases.insert(phase)
        NSColor(srgbRed: 0.02, green: 0.04, blue: 0.07, alpha: 1).setFill()
        dirtyRect.fill()

        let alphabet = Array("..:-=+*#")
        let line = String((0..<38).map { alphabet[($0 + phase) % alphabet.count] })
        let font = NSFont.monospacedSystemFont(ofSize: 22, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.systemTeal]
        let text = NSAttributedString(string: line, attributes: attributes)
        text.draw(at: NSPoint(x: max(16, (bounds.width - text.size().width) / 2), y: bounds.midY))
    }
}
