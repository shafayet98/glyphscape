import AppKit
import CoreGraphics

@MainActor
final class DesktopHost {
    static let iconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
    static let wallpaperLevel = iconLevel - 1

    private let makeView: (NSRect) -> NSView
    private var windows: [UInt32: NSWindow] = [:]

    init(makeView: @escaping (NSRect) -> NSView) {
        self.makeView = makeView
    }

    var views: [NSView] { windows.values.compactMap(\.contentView) }
    var windowNumbers: [Int] { windows.values.map(\.windowNumber) }

    func updateScreens() {
        var displayIDs: Set<UInt32> = []
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else {
                continue
            }
            displayIDs.insert(id)
            if let window = windows[id] {
                window.setFrame(screen.frame, display: true)
                continue
            }

            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.level = NSWindow.Level(rawValue: Self.wallpaperLevel)
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            window.ignoresMouseEvents = true
            window.isExcludedFromWindowsMenu = true
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.contentView = makeView(NSRect(origin: .zero, size: screen.frame.size))
            window.setFrame(screen.frame, display: true)
            windows[id] = window
            window.orderFrontRegardless()
        }

        for id in Set(windows.keys).subtracting(displayIDs) {
            let window = windows.removeValue(forKey: id)
            window?.contentView = nil
            window?.close()
        }
    }
}
