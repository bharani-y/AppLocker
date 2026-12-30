import AppKit
import SwiftUI

// @State is a macro whose plugin isn't shipped with Command Line Tools,
// so view-local state lives in an ObservableObject instead.
final class ContentState: ObservableObject {
    @Published var addError: String?
    @Published var currentPassword = ""
    @Published var newPassword = ""
    @Published var confirmPassword = ""
    @Published var pwMessage: (text: String, ok: Bool)?
    @Published var mainPassword = ""
    @Published var mainError: String?
}

struct ContentView: View {
    @EnvironmentObject var manager: LockManager
    @ObservedObject private var state = ContentState()

    var body: some View {
        Group {
            if manager.hasPassword, !manager.mainWindowVerified {
                mainLockView
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        header
                        if !manager.hasPassword {
                            Label("Set an AppLocker password below (or use Touch ID) so locked apps can be unlocked.",
                                  systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                        lockedAppsSection
                        settingsSection
                        securitySection
                        Text("Note: a locked app may flash for a split second when it launches — macOS doesn't let normal apps intercept a launch earlier than this. The app is hidden immediately and this unlock screen covers the display until you authenticate or cancel.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .onAppear { manager.refreshTouchID() }
    }

    private var mainLockView: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 40))
            Text("AppLocker is locked").font(.title2.bold())
            Text("Verify to open AppLocker settings.")
                .foregroundStyle(.secondary)
            SecureField("AppLocker password", text: $state.mainPassword)
                .textFieldStyle(.roundedBorder)
                .frame(width: 260)
                .onSubmit(unlockMainWithPassword)
            if let error = state.mainError {
                Text(error).foregroundStyle(.red).font(.caption)
            }
            HStack {
                if manager.touchIDAvailable {
                    Button("Use Touch ID", action: unlockMainWithTouchID)
                }
                Button("Unlock", action: unlockMainWithPassword)
                    .keyboardShortcut(.defaultAction)
                    .disabled(state.mainPassword.isEmpty)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .onAppear {
            manager.refreshTouchID()
            guard manager.touchIDAvailable else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if manager.hasPassword, !manager.mainWindowVerified {
                    unlockMainWithTouchID()
                }
            }
        }
    }

    private func unlockMainWithPassword() {
        if manager.verify(password: state.mainPassword) {
            state.mainPassword = ""
            state.mainError = nil
            manager.mainWindowVerified = true
        } else {
            state.mainError = "Incorrect password."
            state.mainPassword = ""
        }
    }

    private func unlockMainWithTouchID() {
        manager.authenticateTouchID { ok, message in
            if ok {
                manager.mainWindowVerified = true
                state.mainError = nil
                activateMainWindow()
            } else if let message {
                state.mainError = message
                activateMainWindow()
            }
        }
    }

    /// The system Touch ID prompt steals activation while it's up and
    /// macOS hands it back to the previous app when it dismisses;
    /// bring AppLocker to the front again once that has settled.
    private func activateMainWindow() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            NSApp.activate(ignoringOtherApps: true)
            let window = NSApp.keyWindow
                ?? NSApp.windows.first { $0.styleMask.contains(.titled) }
            window?.makeKeyAndOrderFront(nil)
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 34))
            VStack(alignment: .leading, spacing: 2) {
                Text("AppLocker").font(.title.bold())
                Text("Locked apps stay hidden until you unlock them.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Lock All Now") { manager.lockAll(showPrompt: true) }
                .disabled(manager.unlocked.isEmpty)
                .help("Lock every currently-unlocked app")
            Button(role: .destructive, action: { NSApplication.shared.terminate(nil) }) {
                Text("Quit")
            }
            .help("Quit AppLocker completely")
        }
    }

    private var lockedAppsSection: some View {
        GroupBox(label: Label("Locked Apps", systemImage: "lock")) {
            VStack(alignment: .leading, spacing: 10) {
                if manager.lockedApps.isEmpty {
                    Text("No apps locked yet. Add one — it will be hidden the moment it launches or comes to the front, until you unlock it.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(manager.lockedApps, id: \.bundleID) { app in
                        HStack(spacing: 10) {
                            if let path = app.path {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                                    .resizable()
                                    .frame(width: 28, height: 28)
                            }
                            VStack(alignment: .leading) {
                                Text(app.name)
                                Text(app.bundleID).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(manager.unlocked.contains(app.bundleID) ? "Unlocked" : "Locked")
                                .font(.caption.bold())
                                .foregroundStyle(manager.unlocked.contains(app.bundleID) ? .green : .secondary)
                            Button(role: .destructive) { manager.removeApp(app) } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove from locked list")
                        }
                        Divider()
                    }
                }
                HStack {
                    Button("Add App…", action: addApps).buttonStyle(.borderedProminent)
                    if let addError = state.addError {
                        Text(addError).foregroundStyle(.red).font(.caption)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var settingsSection: some View {
        GroupBox(label: Label("Auto-Lock", systemImage: "clock")) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Toggle("Re-lock an app after I switch away from it",
                           isOn: $manager.autoRelockEnabled)
                    Spacer()
                    Stepper(value: $manager.autoRelockMinutes, in: 0...120) {
                        Text(manager.autoRelockMinutes == 0
                             ? "Immediately" : "\(manager.autoRelockMinutes) min")
                            .frame(width: 90, alignment: .leading)
                    }
                    .disabled(!manager.autoRelockEnabled)
                }
                HStack {
                    Toggle("Lock all apps after the system is idle",
                           isOn: $manager.idleLockEnabled)
                    Spacer()
                    Stepper(value: $manager.idleLockMinutes, in: 1...120) {
                        Text("\(manager.idleLockMinutes) min")
                            .frame(width: 90, alignment: .leading)
                    }
                    .disabled(!manager.idleLockEnabled)
                }
                Toggle("Lock all apps when the screen locks or the Mac sleeps",
                       isOn: $manager.lockOnScreenLock)
                Text("Press Command-Shift-L anywhere to lock all apps.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Show AppLocker icon in the menu bar",
                       isOn: $manager.showMenuBarIcon)
                Text("When off, open AppLocker from Finder to reach these settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    private var securitySection: some View {
        GroupBox(label: Label("Security", systemImage: "key")) {
            VStack(alignment: .leading, spacing: 10) {
                Label(manager.touchIDAvailable
                      ? "Touch ID is available — the unlock screen offers it."
                      : "Touch ID isn't available on this Mac — use your AppLocker password.",
                      systemImage: manager.touchIDAvailable ? "touchid" : "touchid.slash")
                    .foregroundStyle(manager.touchIDAvailable ? .primary : .secondary)
                if manager.hasPassword {
                    SecureField("Current password", text: $state.currentPassword)
                        .textFieldStyle(.roundedBorder)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                }
                SecureField(manager.hasPassword ? "New password" : "Choose a password",
                            text: $state.newPassword)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                SecureField("Confirm password", text: $state.confirmPassword)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .onSubmit(savePassword)
                HStack {
                    Button(manager.hasPassword ? "Change Password" : "Set Password",
                           action: savePassword)
                        .disabled(state.newPassword.isEmpty)
                    if let pwMessage = state.pwMessage {
                        Text(pwMessage.text)
                            .foregroundStyle(pwMessage.ok ? .green : .red)
                            .font(.caption)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func addApps() {
        state.addError = nil
        let panel = NSOpenPanel()
        panel.title = "Choose apps to lock"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let error = manager.addApp(at: url) { state.addError = error }
        }
    }

    private func savePassword() {
        guard state.newPassword.count >= 4 else {
            state.pwMessage = ("Use at least 4 characters.", false); return
        }
        guard state.newPassword == state.confirmPassword else {
            state.pwMessage = ("Passwords don't match.", false); return
        }
        if manager.hasPassword, !manager.verify(password: state.currentPassword) {
            state.pwMessage = ("Current password is wrong.", false); return
        }
        manager.setPassword(state.newPassword)
        // Setting the first password flips hasPassword, which would
        // otherwise swap this window to the lock screen mid-edit.
        manager.mainWindowVerified = true
        state.currentPassword = ""; state.newPassword = ""; state.confirmPassword = ""
        state.pwMessage = ("Password saved.", true)
    }
}
