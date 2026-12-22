import AppKit
import SwiftUI
import WallpaperCore

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    private var model: AppModel!
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        LabelFont.registerBundled()
        do { model = try AppModel() } catch {
            let alert = NSAlert(); alert.messageText = "Art Wallpaper can’t start"
            alert.informativeText = "Its list of paintings is missing or damaged. Download the app again, or run scripts/build-app.sh if you built it yourself.\n\n\(error.localizedDescription)"
            alert.runModal(); NSApp.terminate(nil); return
        }
        if let folder = ProcessInfo.processInfo.environment["ART_WALLPAPER_SNAPSHOTS"] { Snapshots.take(model, into: URL(fileURLWithPath: folder)); return }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "photo.artframe", accessibilityDescription: "Art Wallpaper")
        item.button?.action = #selector(togglePopover); item.button?.target = self
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: MenuPanel(open: { [weak self] in self?.openWindow($0) }).environment(model))
        NSApp.mainMenu = Self.menu()
        model.start()
        if !model.preferences.started { openWindow(.collections) }
    }

    @objc private func togglePopover() {
        if popover.isShown { popover.performClose(nil) } else if let b = item.button {
            popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY); popover.contentViewController?.view.window?.makeKey()
        }
    }

    func openWindow(_ pane: Pane) {
        popover.performClose(nil)
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 680), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Art Wallpaper"; w.isReleasedWhenClosed = false; w.delegate = self; w.contentMinSize = NSSize(width: 820, height: 560); w.center(); window = w
        }
        window!.contentViewController = NSHostingController(rootView: MainWindow(pane: pane).environment(model))
        window!.setContentSize(NSSize(width: 980, height: 680))
        NSApp.setActivationPolicy(.regular)   // a Dock icon while the window is open, so it can be found again
        NSApp.activate(); window!.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { NSApp.setActivationPolicy(.accessory) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { openWindow(.collections); return false }

    /// Without these, ⌘W, ⌘Q and copy and paste don't work in the window.
    private static func menu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) { let m = NSMenu(title: title); items.forEach(m.addItem); let i = NSMenuItem(); i.submenu = m; main.addItem(i) }
        add("Art Wallpaper", [NSMenuItem(title: "Quit Art Wallpaper", action: #selector(NSApplication.terminate), keyEquivalent: "q")])
        add("Edit", [NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"), NSMenuItem(title: "Cut", action: #selector(NSText.cut), keyEquivalent: "x"),
                     NSMenuItem(title: "Copy", action: #selector(NSText.copy), keyEquivalent: "c"), NSMenuItem(title: "Paste", action: #selector(NSText.paste), keyEquivalent: "v"),
                     NSMenuItem(title: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")])
        add("Window", [NSMenuItem(title: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w"), NSMenuItem(title: "Minimise", action: #selector(NSWindow.performMiniaturize), keyEquivalent: "m")])
        return main
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
