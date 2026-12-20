import AppKit
import SwiftUI

final class OverlayController: NSObject, NSWindowDelegate {
    weak var manager: LockManager?
    private var windows: [NSWindow] = []

    func show() {
        guard let manager, manager.promptApp != nil else { return }
        hide()
        manager.refreshTouchID()
        for (index, screen) in NSScreen.screens.enumerated() {
            let window = OverlayWindow(contentRect: screen.frame, styleMask: [.borderless],
                                       backing: .buffered, defer: false)
            window.level = .screenSaver
            window.backgroundColor = .clear
            window.hasShadow = false
            window.isOpaque = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.delegate = self
            let hosting = NSHostingView(
                rootView: LockOverlayView(interactive: index == 0).environmentObject(manager))
            hosting.autoresizingMask = [.width, .height]
            window.contentView = hosting
            windows.append(window)
            if index == 0 {
                window.makeKeyAndOrderFront(nil)
            } else {
                window.orderFront(nil)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        windows.first?.makeKey()
        refocusPasswordField()
    }

    func hide() {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { false }

    private var refocusing = false

    /// After a Touch ID prompt (success or cancel) the system prompt may
    /// have stolen key status; put it and first responder back on the field.
    func refocusPasswordField() {
        // Never steal activation while a Touch ID prompt is on screen;
        // its completion callback refocuses afterwards.
        guard !refocusing, windows.first != nil,
              manager?.isTouchIDPromptActive != true else { return }
        refocusing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, let window = self.windows.first else { return }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            if let field = Self.secureField(in: window.contentView) {
                window.makeFirstResponder(field)
            }
            self.refocusing = false
        }
    }

    func windowDidBecomeKey(_ note: Notification) {
        guard let window = note.object as? NSWindow, window === windows.first else { return }
        // Async via refocusPasswordField: never change first responder
        // re-entrantly from inside this notification.
        refocusPasswordField()
    }

    private static func secureField(in view: NSView?) -> NSView? {
        guard let view else { return nil }
        if view is NSSecureTextField { return view }
        for subview in view.subviews {
            if let found = secureField(in: subview) { return found }
        }
        return nil
    }
}

// @State is a macro whose plugin isn't shipped with Command Line Tools,
// so view-local state lives in an ObservableObject instead.
final class OverlayState: ObservableObject {
    @Published var password = ""
    @Published var error: String?
}

struct LockOverlayView: View {
    @EnvironmentObject var manager: LockManager
    @ObservedObject private var state = OverlayState()
    var interactive: Bool

    var body: some View {
        ZStack {
            // Fully opaque dark backdrop: nothing behind the overlay shows.
            RadialGradient(colors: [Color(white: 0.13), Color.black],
                           center: .center, startRadius: 120, endRadius: 900)
                .ignoresSafeArea()
            if let app = manager.promptApp {
                if interactive {
                    card(app)
                } else {
                    VStack(spacing: 14) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(.white)
                        Text("Unlock on the main display")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .onAppear {
            guard interactive else { return }
            // Ask for Touch ID automatically once the overlay has activated
            // and settled; on cancel/failure the field is refocused.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                guard manager.promptApp != nil, manager.touchIDAvailable else { return }
                unlockWithTouchID()
            }
        }
    }

    private func card(_ app: LockedApp) -> some View {
        VStack(spacing: 24) {
            VStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(.white.opacity(0.06))
                        .overlay {
                            Circle().strokeBorder(.white.opacity(0.10), lineWidth: 1)
                        }
                    if let path = app.path {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                            .resizable()
                            .frame(width: 56, height: 56)
                    } else {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 34))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 96, height: 96)

                VStack(spacing: 4) {
                    Text(app.name)
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text("This app is locked")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 12) {
                if manager.hasPassword {
                    SecureFieldRepresentable(text: $state.password, onSubmit: {
                        unlockWithPassword()
                    }, onCancel: {
                        manager.dismissPrompt()
                    })
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                }
                if manager.touchIDAvailable {
                    Button(action: unlockWithTouchID) {
                        Label("Use Touch ID", systemImage: "touchid")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                if let error = state.error {
                    Label(error, systemImage: "exclamationmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 12) {
                    Button("Close") { manager.dismissPrompt() }
                        .keyboardShortcut(.escape)
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    Button(action: unlockWithPassword) {
                        Text("Unlock").frame(maxWidth: .infinity)
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(state.password.isEmpty && manager.hasPassword)
                }
                if !manager.hasPassword, !manager.touchIDAvailable {
                    VStack(spacing: 10) {
                        Label("Set a password in AppLocker first.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open AppLocker") {
                            manager.dismissPrompt()
                            manager.onShowMain?()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }
                }
            }

            Text("Press Enter to unlock · Esc to close")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(32)
        .frame(width: 420)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.55), radius: 24, y: 12)
    }

    private func unlockWithPassword() {
        if manager.verify(password: state.password) {
            manager.unlockCurrent()
        } else {
            state.error = "Incorrect password."
            state.password = ""
        }
    }

    private func unlockWithTouchID() {
        manager.authenticateTouchID { ok, message in
            if ok {
                manager.unlockCurrent()
            } else if let message {
                state.error = message
                // Focus itself is restored at AppKit level via
                // LockManager.onTouchIDFinished -> OverlayController.
            }
        }
    }
}

/// Borderless windows can't become key by default, which silently blocks
/// makeKey()/makeFirstResponder() and all text input. Allow both, and give
/// the field editor a small internal text inset.
final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func fieldEditor(_ create: Bool, for object: Any?) -> NSText? {
        let editor = super.fieldEditor(create, for: object)
        (editor as? NSTextView)?.textContainerInset = NSSize(width: 6, height: 2)
        return editor
    }
}

struct SecureFieldRepresentable: NSViewRepresentable {
    @Binding var text: String
    var onSubmit: () -> Void
    var onCancel: () -> Void

    func makeNSView(context: Context) -> NSSecureTextField {
        // Real AppKit field: SwiftUI's SecureField in a borderless overlay
        // window loses first responder after the Touch ID prompt.
        let field = NSSecureTextField()
        let indent = NSMutableParagraphStyle()
        indent.headIndent = 6
        field.placeholderAttributedString = NSAttributedString(
            string: "AppLocker password",
            attributes: [.paragraphStyle: indent,
                         .foregroundColor: NSColor.secondaryLabelColor,
                         .font: NSFont.systemFont(ofSize: 15)])
        field.font = .systemFont(ofSize: 15)
        field.delegate = context.coordinator
        field.stringValue = text
        return field
    }

    func updateNSView(_ field: NSSecureTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SecureFieldRepresentable
        init(_ parent: SecureFieldRepresentable) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView,
                     doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            // Esc in a text field means cancelOperation: — claim it for
            // closing the overlay instead of cancelling the edit.
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onCancel()
                return true
            }
            return false
        }
    }
}
