import AppKit
import SwiftUI
import TetherCore

/// The "Desk Keypad Wi-Fi" window. A menu can't hold a password field, so this is a window of its own.
@MainActor
final class KeypadWifiWindowController {
    private let keypad: KeypadController
    private var window: NSWindow?

    init(keypad: KeypadController) { self.keypad = keypad }

    func show() {
        if window?.isVisible != true {
            keypad.clearWifiMessage()
            let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Desk Keypad Wi-Fi"
            // A new view each time, so a password that was typed but not sent doesn't stay around.
            window.contentView = NSHostingView(rootView: KeypadWifiView(keypad: keypad))
            window.isReleasedWhenClosed = false
            // Floating, or it could open behind other apps' windows (CLAUDE.md §7).
            window.level = .floating
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.orderFrontRegardless()
        window?.makeKey()
    }
}

private struct KeypadWifiView: View {
    let keypad: KeypadController
    @State private var ssid = ""
    @State private var password = ""

    private var canSetUp: Bool { keypad.isOnUSB && !ssid.isEmpty && keypad.wifiSetup != .working }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Keypad: \(keypad.isEnabled ? keypad.statusTitle : "turned off in the menu")").font(.headline)

            Text(keypad.isOnUSB
                 ? "Enter your Wi-Fi details once. They go to the keypad over USB."
                 : "To set up Wi-Fi, plug the keypad into this Mac.")
            Form {
                TextField("Network name:", text: $ssid, prompt: Text("2.4 GHz"))
                SecureField("Password:", text: $password)
            }
            .onSubmit { if canSetUp { setUp() } }
            HStack {
                message
                Spacer()
                Button("Set Up", action: setUp)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSetUp)
            }

            Divider()
            Toggle("Connect over Wi-Fi", isOn: Binding(get: { keypad.isWifiOn && keypad.hasWifiKey },
                                                       set: { keypad.setWifi($0) }))
                .disabled(!keypad.hasWifiKey || keypad.wifiSetup == .working)
            if keypad.wifiIsBlocked {
                Text("The keypad can't find this Mac. macOS may be blocking Tether: turn it on under Local Network, then restart Tether if this message stays.")
                    .foregroundStyle(.red)
                Button("Open Local Network Settings…") { keypad.openLocalNetworkSettings() }
            }
            note("Both devices must be on the same network. While this is on, others on it can see that Tether is running on this Mac, but not your sessions, which are encrypted.")
            note("The keypad stores the Wi-Fi password unencrypted, so someone holding it could read it. Tether doesn't save the password.")
            Button("Forget Keypad", action: keypad.forgetWifi)
                .disabled(!keypad.hasWifiKey || keypad.wifiSetup == .working)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 440)
    }

    private func setUp() {
        keypad.setUpWifi(ssid: ssid, password: password)
        password = ""
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
    }

    /// "Saved" doesn't mean the password was right, so this follows along until the keypad really connects.
    @ViewBuilder private var message: some View {
        switch keypad.wifiSetup {
        case .idle: EmptyView()
        case .working: ProgressView().controlSize(.small)
        case .saved where keypad.isOnWifi: Text("Connected over Wi-Fi. You're done.").foregroundStyle(.green)
        case .saved where keypad.isOnUSB: Text("Saved. Now unplug the keypad from this Mac and plug it into a charger.")
        case .saved:
            Text("Waiting for the keypad, which takes up to 30 seconds. If it doesn't connect, plug it in here and check the name and password. Some routers also keep devices from seeing each other.")
        case .forgotten(keypadToo: true): Text("Forgotten, on this Mac and on the keypad.")
        case .forgotten(keypadToo: false):
            Text("Forgotten on this Mac, so the keypad gets nothing more. It still holds the Wi-Fi password.")
        case .failed(let reason): Text(reason).foregroundStyle(.red)
        }
    }
}
