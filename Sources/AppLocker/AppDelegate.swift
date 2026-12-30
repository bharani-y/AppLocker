import AppKit
import Darwin
import Foundation
import SwiftUI

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    static func main() {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--check-password") {
            let pw = idx + 1 < args.count ? args[idx + 1] : ""
            print(LockManager.verifyPassword(pw))
            Darwin.exit(0)
        }
        let app = NSApplication.shared
        // NSApp.delegate is weak; a local delegate would be released early
        // in release builds, leaving a dangling pointer. Keep one for life.
        app.delegate = sharedDelegate
        // Accessory = menu-bar only: no Dock icon, no Cmd-Tab entry.
        app.setActivationPolicy(.accessory)
        app.run()
    }

    private static let sharedDelegate = AppDelegate()

    let manager = LockManager.shared
    private let overlay = OverlayController()
    private var mainWindow: NSWindow?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ note: Notification) {
        overlay.manager = manager
        manager.onPromptChange = { [weak overlay] app in
            if app == nil { overlay?.hide() } else { overlay?.show() }
        }
        manager.onTouchIDFinished = { [weak overlay] in
            overlay?.refocusPasswordField()
        }
        manager.onMenuBarIconChange = { [weak self] visible in
            self?.statusItem?.isVisible = visible
        }
        manager.onShowMain = { [weak self] in self?.showMainWindow() }
        buildMainWindow()
        buildStatusItem()
        showMainWindow()
    }

    func applicationShouldTerminateAfterLastWindowClosed(
        _ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(
        _ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    private func buildMainWindow() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 560),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "AppLocker"
        // Code-created windows are released on close by default; we reuse
        // this one on every reopen, so keep it alive.
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 640, height: 500)
        window.center()
        window.contentViewController = NSHostingController(
            rootView: ContentView().environmentObject(manager))
        mainWindow = window
    }

    private func showMainWindow() {
        guard let window = mainWindow else { return }
        // Every opening re-locks the settings window; ContentView shows
        // its lock screen until verified (a no-op before a password is set).
        manager.mainWindowVerified = false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "lock.shield.fill",
                                     accessibilityDescription: "AppLocker")
        let menu = NSMenu()
        let open = NSMenuItem(title: "Open AppLocker", action: #selector(openMain),
                              keyEquivalent: "")
        open.target = self
        let lock = NSMenuItem(title: "Lock All Now", action: #selector(lockAllNow),
                              keyEquivalent: "")
        lock.target = self
        menu.addItem(open)
        menu.addItem(lock)
        item.menu = menu
        item.isVisible = manager.showMenuBarIcon
        statusItem = item
    }

    @objc private func openMain() { showMainWindow() }

    @objc private func lockAllNow() { manager.lockAll(showPrompt: true) }
}
