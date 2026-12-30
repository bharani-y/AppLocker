import AppKit
import Carbon
import CryptoKit
import Darwin
import IOKit
import LocalAuthentication

struct LockedApp: Codable, Hashable {
    var name: String
    var bundleID: String
    var path: String?
}

final class LockManager: ObservableObject {
    static let shared = LockManager()
    static let selfBundleID = Bundle.main.bundleIdentifier ?? "com.personal.applocker"

    private enum Keys {
        static let apps = "lockedApps.v1"
        static let salt = "pwSalt"
        static let hash = "pwHash"
        static let aEnabled = "autoRelockEnabled"
        static let aMinutes = "autoRelockMinutes"
        static let iEnabled = "idleLockEnabled"
        static let iMinutes = "idleLockMinutes"
        static let sEnabled = "lockOnScreenLock"
        static let menuIcon = "showMenuBarIcon"
    }

    @Published private(set) var lockedApps: [LockedApp] = []
    @Published private(set) var unlocked: Set<String> = []
    @Published var promptApp: LockedApp? {
        didSet { onPromptChange?(promptApp) }
    }
    @Published private(set) var hasPassword = false
    /// True only while the settings window is past its lock screen.
    /// Reset on every opening; ignored until a password is set.
    @Published var mainWindowVerified = false
    @Published private(set) var touchIDAvailable = false

    @Published var autoRelockEnabled: Bool {
        didSet { UserDefaults.standard.set(autoRelockEnabled, forKey: Keys.aEnabled) }
    }
    @Published var autoRelockMinutes: Int {
        didSet { UserDefaults.standard.set(autoRelockMinutes, forKey: Keys.aMinutes) }
    }
    @Published var idleLockEnabled: Bool {
        didSet { UserDefaults.standard.set(idleLockEnabled, forKey: Keys.iEnabled) }
    }
    @Published var idleLockMinutes: Int {
        didSet { UserDefaults.standard.set(idleLockMinutes, forKey: Keys.iMinutes) }
    }
    @Published var lockOnScreenLock: Bool {
        didSet { UserDefaults.standard.set(lockOnScreenLock, forKey: Keys.sEnabled) }
    }
    @Published var showMenuBarIcon: Bool {
        didSet {
            UserDefaults.standard.set(showMenuBarIcon, forKey: Keys.menuIcon)
            onMenuBarIconChange?(showMenuBarIcon)
        }
    }

    var onPromptChange: ((LockedApp?) -> Void)?
    var onShowMain: (() -> Void)?
    var onTouchIDFinished: (() -> Void)?
    var onMenuBarIconChange: ((Bool) -> Void)?

    private var lastUsed: [String: Date] = [:]
    private var pollTimer: Timer?
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var activeAuthContext: LAContext?
    var isTouchIDPromptActive = false
    private let hidService: io_service_t =
        IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))

    private init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: Keys.apps),
           let apps = try? JSONDecoder().decode([LockedApp].self, from: data) {
            lockedApps = apps
        }
        hasPassword = d.string(forKey: Keys.hash) != nil
        autoRelockEnabled = d.object(forKey: Keys.aEnabled) as? Bool ?? true
        autoRelockMinutes = d.object(forKey: Keys.aMinutes) as? Int ?? 5
        idleLockEnabled = d.object(forKey: Keys.iEnabled) as? Bool ?? true
        idleLockMinutes = d.object(forKey: Keys.iMinutes) as? Int ?? 5
        lockOnScreenLock = d.object(forKey: Keys.sEnabled) as? Bool ?? true
        showMenuBarIcon = d.object(forKey: Keys.menuIcon) as? Bool ?? true

        refreshTouchID()
        observeWorkspace()
        observeScreenLock()
        pollTimer = Timer.scheduledTimer(timeInterval: 1, target: self,
                                         selector: #selector(poll), userInfo: nil, repeats: true)
        registerRevealHotKey()
    }

    // MARK: - App list

    /// Returns an error message, or nil on success.
    func addApp(at url: URL) -> String? {
        guard url.pathExtension.lowercased() == "app",
              let bundle = Bundle(url: url), let bid = bundle.bundleIdentifier else {
            return "Please choose an .app bundle."
        }
        if bid == "com.apple.finder" || bid == Self.selfBundleID {
            return "That app can't be locked (system-critical or AppLocker itself)."
        }
        let info = bundle.infoDictionary
        let name = (info?["CFBundleDisplayName"] as? String)
            ?? (info?["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        guard !lockedApps.contains(where: { $0.bundleID == bid }) else {
            return "\(name) is already in the list."
        }
        lockedApps.append(LockedApp(name: name, bundleID: bid, path: url.path))
        saveApps()
        return nil
    }

    func removeApp(_ app: LockedApp) {
        lockedApps.removeAll { $0.bundleID == app.bundleID }
        unlocked.remove(app.bundleID)
        lastUsed[app.bundleID] = nil
        saveApps()
        if promptApp?.bundleID == app.bundleID { promptApp = nil }
    }

    private func saveApps() {
        if let data = try? JSONEncoder().encode(lockedApps) {
            UserDefaults.standard.set(data, forKey: Keys.apps)
        }
    }

    func app(for bundleID: String) -> LockedApp? {
        lockedApps.first { $0.bundleID == bundleID }
    }

    func runningApp(_ bundleID: String) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    // MARK: - Lock / unlock

    func secure(_ app: LockedApp) {
        if promptApp?.bundleID == app.bundleID {
            if let run = runningApp(app.bundleID), !run.isHidden { _ = run.hide() }
            return
        }
        if let run = runningApp(app.bundleID) { _ = run.hide() }
        promptApp = app
    }

    func unlockCurrent() {
        guard let app = promptApp else { return }
        unlocked.insert(app.bundleID)
        lastUsed[app.bundleID] = Date()
        promptApp = nil
        if let run = runningApp(app.bundleID) {
            run.activate(options: [.activateAllWindows])
        } else if let path = app.path {
            // App quit while locked (crash/update) — relaunch it unlocked.
            NSWorkspace.shared.openApplication(
                at: URL(fileURLWithPath: path),
                configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
        }
    }

    /// Close from the overlay: app stays locked and hidden, overlay goes away.
    func dismissPrompt() {
        if let app = promptApp, let run = runningApp(app.bundleID) { _ = run.hide() }
        promptApp = nil
    }

    /// ⌘⇧L: lock every app immediately.
    func handleLockAllShortcut() {
        lockAll(showPrompt: true)
    }

    private func registerRevealHotKey() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: OSType(kEventHotKeyPressed))
        // InstallApplicationEventHandler is a C macro; use its expansion.
        let handlerStatus = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ -> OSStatus in
            LockManager.shared.handleLockAllShortcut()
            return noErr
        }, 1, &eventType, nil, &eventHandlerRef)
        guard handlerStatus == noErr else {
            NSLog("AppLocker: hotkey handler install failed (%d)", handlerStatus)
            return
        }
        var hotKeyID = EventHotKeyID(signature: OSType(0x414C434B), id: 1) // 'ALCK'
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_L), UInt32(cmdKey | shiftKey),
                                         hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
        if status != noErr {
            NSLog("AppLocker: Command-Shift-L registration failed (%d)", status)
        }
    }

    func lockAll(showPrompt: Bool) {
        let frontID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let frontLocked = frontID.flatMap { app(for: $0) }
        for bid in unlocked {
            if let run = runningApp(bid) { _ = run.hide() }
        }
        unlocked.removeAll()
        lastUsed.removeAll()
        if showPrompt, let front = frontLocked,
           frontID != nil, frontID != Self.selfBundleID,
           NSWorkspace.shared.frontmostApplication?.processIdentifier
               != ProcessInfo.processInfo.processIdentifier {
            promptApp = front
        }
    }

    // MARK: - Monitoring

    private func observeWorkspace() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(handleAppEvent(_:)),
                       name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleAppEvent(_:)),
                       name: NSWorkspace.didActivateApplicationNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleTerminate(_:)),
                       name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        nc.addObserver(self, selector: #selector(systemWillSleep),
                       name: NSWorkspace.willSleepNotification, object: nil)
    }

    private func observeScreenLock() {
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(screenLocked),
            name: Notification.Name("com.apple.screenIsLocked"), object: nil)
    }

    @objc private func handleAppEvent(_ note: Notification) {
        guard let run = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              run.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let bid = run.bundleIdentifier, let app = app(for: bid) else { return }
        if unlocked.contains(bid) {
            lastUsed[bid] = Date()
            if promptApp?.bundleID == bid { promptApp = nil }
        } else {
            secure(app)
        }
    }

    @objc private func handleTerminate(_ note: Notification) {
        guard let run = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bid = run.bundleIdentifier else { return }
        unlocked.remove(bid)
        lastUsed[bid] = nil
        if promptApp?.bundleID == bid { promptApp = nil }
    }

    @objc private func screenLocked() {
        if lockOnScreenLock { lockAll(showPrompt: false) }
    }

    @objc private func systemWillSleep() {
        if lockOnScreenLock { lockAll(showPrompt: false) }
    }

    @objc private func poll() {
        // Keep the prompted app hidden, and catch any locked app that
        // somehow became frontmost (backup to the workspace notifications).
        if let prompt = promptApp, let run = runningApp(prompt.bundleID), !run.isHidden {
            _ = run.hide()
        }
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
           let bid = front.bundleIdentifier, let app = app(for: bid),
           !unlocked.contains(bid), promptApp?.bundleID != bid {
            secure(app)
        }

        // Re-lock an unlocked app once you've been away from it long enough.
        if autoRelockEnabled {
            let now = Date()
            let activeID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            for bid in Array(unlocked) {
                if bid == activeID {
                    lastUsed[bid] = now
                    continue
                }
                guard let used = lastUsed[bid] else {
                    lastUsed[bid] = now
                    continue
                }
                if now.timeIntervalSince(used) >= TimeInterval(autoRelockMinutes * 60) {
                    unlocked.remove(bid)
                    lastUsed[bid] = nil
                }
            }
        }

        // Lock everything after the whole system sits idle.
        if idleLockEnabled, !unlocked.isEmpty,
           idleSeconds() >= TimeInterval(idleLockMinutes * 60) {
            lockAll(showPrompt: true)
        }
    }

    private func idleSeconds() -> TimeInterval {
        guard hidService != 0,
              let value = IORegistryEntryCreateCFProperty(
                hidService, "HIDIdleTime" as NSString, kCFAllocatorDefault, 0)?
                  .takeUnretainedValue() as? Int64 else { return 0 }
        return Double(value) / 1_000_000_000
    }

    // MARK: - Password (salted SHA-256 in UserDefaults; personal use)

    func verify(password: String) -> Bool { Self.verifyPassword(password) }

    static func verifyPassword(_ password: String) -> Bool {
        let d = UserDefaults.standard
        guard let saltHex = d.string(forKey: Keys.salt),
              let hashHex = d.string(forKey: Keys.hash),
              let salt = Data(hex: saltHex) else { return false }
        return sha256Hex(salt: salt, password: password) == hashHex
    }

    func setPassword(_ password: String) {
        var salt = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, salt.count, &salt)
        let saltData = Data(salt)
        let d = UserDefaults.standard
        d.set(saltData.map { String(format: "%02x", $0) }.joined(), forKey: Keys.salt)
        d.set(Self.sha256Hex(salt: saltData, password: password), forKey: Keys.hash)
        hasPassword = true
    }

    private static func sha256Hex(salt: Data, password: String) -> String {
        var data = salt
        data.append(password.data(using: .utf8) ?? Data())
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Touch ID

    func refreshTouchID() {
        let ctx = LAContext()
        var err: NSError?
        touchIDAvailable = ctx.canEvaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics, error: &err) && ctx.biometryType != .none
    }

    func authenticateTouchID(completion: @escaping (Bool, String?) -> Void) {
        // One prompt at a time: starting a second evaluation cancels the first.
        guard activeAuthContext == nil else { completion(false, nil); return }
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) else {
            touchIDAvailable = false
            completion(false, err?.localizedDescription ?? "Touch ID isn't available on this Mac.")
            return
        }
        ctx.localizedFallbackTitle = "Use Password"
        let name = promptApp?.name ?? "AppLocker"
        // Retain the context until the reply fires: releasing it early
        // makes the Touch ID prompt flash and disappear.
        activeAuthContext = ctx
        isTouchIDPromptActive = true
        ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                           localizedReason: "Unlock \(name) with Touch ID") { ok, error in
            DispatchQueue.main.async {
                self.activeAuthContext = nil
                self.isTouchIDPromptActive = false
                completion(ok, ok ? nil : (error?.localizedDescription ?? "Authentication failed."))
                if !ok { self.onTouchIDFinished?() }
            }
        }
    }
}

private extension Data {
    init?(hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            guard let byte = UInt8(hex[idx..<next], radix: 16) else { return nil }
            bytes.append(byte)
            idx = next
        }
        self.init(bytes)
    }
}
