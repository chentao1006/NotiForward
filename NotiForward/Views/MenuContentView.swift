import AppKit
import SwiftUI

struct MenuContentView: View {
    @ObservedObject var model: AppModel
    let openSettings: () -> Void

    var body: some View {
        Group {
            Label(statusText, systemImage: statusIcon)
            if let error = model.deliveryError {
                Text(error).foregroundStyle(.secondary)
            } else if let date = model.lastForwardedAt {
                let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(model.language.locale))
                Text(L("Last forwarded: \(time)"))
                    .foregroundStyle(.secondary)
            }
            Divider()
            Button(model.isPaused ? L("Resume Forwarding") : L("Pause Forwarding")) {
                model.togglePaused()
            }
            .disabled(!model.general.isBarkConfigured)
            Button(L("Settings…")) {
                model.restoreMenuBar()
                openSettings()
            }
            .keyboardShortcut(",")
#if !APP_STORE
            Button(L("Check for Updates…")) { model.updater.checkForUpdates() }
#endif
            Divider()
            Button(L("Quit \(appName)")) { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .id(model.language.language)
    }

    private var statusText: String {
        switch model.captureStatus {
        case .starting: return L("Starting…")
        case .permissionRequired: return L("Notification folder access is required")
        case .failed(let message): return message
        case .running:
            if !model.general.isBarkConfigured { return L("No devices are configured") }
            if model.isPaused { return L("Forwarding is paused") }
            let count = model.general.configuredBarkDevices.count
            return count == 1 ? L("Forwarding to one device") : L("Forwarding to \(String(count)) devices")
        }
    }

    private var statusIcon: String {
        switch model.captureStatus {
        case .starting: return "clock"
        case .permissionRequired, .failed: return "exclamationmark.triangle.fill"
        case .running:
            if !model.general.isBarkConfigured { return "exclamationmark.triangle.fill" }
            return model.isPaused ? "pause.circle.fill" : "checkmark.circle.fill"
        }
    }
}
