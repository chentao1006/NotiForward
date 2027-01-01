import SwiftUI

struct ClientSettingsView: View {
    @ObservedObject var model: AppModel
    @State private var selectedClient: ClientConfiguration?

    var body: some View {
        SettingsForm {
            Section(L("Client")) {
                List(model.clients.clients) { client in
                    Button {
                        AnalyticsManager.shared.track(.client_editor_opened)
                        selectedClient = client
                    } label: {
                        HStack {
                            client.brandImage.resizable().scaledToFit()
                                .frame(width: 32, height: 32)
                            VStack(alignment: .leading) {
                                Text(client.kindName)
                                Text(client.destinationSummary)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }.padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.frame(minHeight: 140, maxHeight: 300)
                HStack {
                    Menu {
                        Button { addAndConfigure(.bark(BarkConfiguration())) } label: {
                            ClientMenuLabel(client: .bark(BarkConfiguration()))
                        }
                        ForEach(ExternalClientKind.allCases) { kind in
                            Button { addAndConfigure(ClientConfiguration(ExternalClientConfiguration(kind: kind))) } label: {
                                ClientMenuLabel(client: ClientConfiguration(ExternalClientConfiguration(kind: kind)))
                            }
                        }
                    } label: { Label(L("Add client"), systemImage: "plus") }
                    Spacer()
                }
            }
        }
        .sheet(item: $selectedClient) { client in
            ClientDetailView(model: model, client: client)
        }
    }

    private func addAndConfigure(_ client: ClientConfiguration) {
        model.addClient(client)
        AnalyticsManager.shared.track(.client_editor_opened)
        selectedClient = client
    }
}

private extension ClientConfiguration {
    var brandImage: Image {
        if let asset = brandIconAsset {
            return Image(asset).renderingMode(.original)
        }
        return Image(systemName: "network")
    }
}

private struct ClientMenuLabel: View {
    let client: ClientConfiguration

    var body: some View {
        Label {
            Text(client.kindName)
        } icon: {
            client.brandImage
        }
    }
}

private struct ClientDetailView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var client: ClientConfiguration
    @State private var testStatus: AppModel.TestStatus = .idle
    @State private var showsRemoveConfirmation = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(client.kindName).font(.title2)
            switch client {
            case .bark(var bark):
                VStack(alignment: .leading, spacing: 12) {
                    labeledField(L("Server"), text: Binding(get: { bark.serverURL }, set: { bark.serverURL = $0; client = .bark(bark) }))
                    labeledField(L("Device token or key"), text: Binding(get: { bark.input }, set: { bark.apply(input: $0); client = .bark(bark) }))
                    Picker(L("Interruption level"), selection: Binding(
                        get: { bark.level },
                        set: { bark.level = $0; client = .bark(bark) }
                    )) {
                        Text(L("Active")).tag(BarkLevel.active)
                        Text(L("Time Sensitive")).tag(BarkLevel.timeSensitive)
                        Text(L("Passive")).tag(BarkLevel.passive)
                    }
                    Toggle(L("Group notifications by app"), isOn: Binding(
                        get: { bark.groupByApp },
                        set: { bark.groupByApp = $0; client = .bark(bark) }
                    ))
                    Toggle(L("Show app icons"), isOn: Binding(
                        get: { bark.showsAppIcon },
                        set: { bark.showsAppIcon = $0; client = .bark(bark) }
                    ))
                    Toggle(L("Open the matching iPhone app on tap"), isOn: Binding(
                        get: { bark.opensAppOnTap },
                        set: { bark.opensAppOnTap = $0; client = .bark(bark) }
                    ))
                }
            case .telegram(let c), .ntfy(let c), .gotify(let c), .pushDeer(let c), .pushPlus(let c), .serverChan(let c), .pushover(let c), .webhook(let c):
                externalFields(c)
            }
            HStack {
                Button(L("Send Test Notification")) {
                    let draft = client
                    testStatus = .sending
                    Task {
                        do {
                            try await model.sendTest(to: draft)
                            testStatus = .succeeded
                        } catch {
                            testStatus = .failed(error.localizedDescription)
                        }
                    }
                }
                .disabled(!client.isConfigured || testStatus == .sending)
                switch testStatus {
                case .idle: EmptyView()
                case .sending: ProgressView().controlSize(.small)
                case .succeeded: Label(L("Sent"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .failed(let message): Text(message).font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            HStack {
                Button(L("Remove"), role: .destructive) { showsRemoveConfirmation = true }
                Spacer()
                Button(L("Cancel")) {
                    AnalyticsManager.shared.track(.client_editor_cancelled)
                    dismiss()
                }
                Button(L("Save")) { model.updateClient(client); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding().frame(width: 480, height: isBark ? 500 : isWebhook ? 540 : 340)
        .alert(L("Remove client?"), isPresented: $showsRemoveConfirmation) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Remove"), role: .destructive) {
                model.removeClient(id: client.id)
                dismiss()
            }
        } message: {
            Text(client.kindName + " · " + client.destinationSummary)
        }
        .onChange(of: client) { _, _ in
            if testStatus != .sending { testStatus = .idle }
        }
    }

    private func externalFields(_ c: ExternalClientConfiguration) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            labeledField(L("Endpoint"), text: Binding(get: { c.serviceURL }, set: { setExternal(c, endpoint: $0) }))
            if c.kind == .webhook {
                Picker(L("HTTP method"), selection: webhookBinding(c, \.method)) {
                    ForEach(["POST", "PUT", "PATCH", "GET", "DELETE"], id: \.self) { Text($0).tag($0) }
                }
                Text(L("Headers (JSON)"))
                TextEditor(text: webhookBinding(c, \.headers)).font(.system(.body, design: .monospaced)).frame(height: 70)
                Text(L("Example: {\"Authorization\": \"Bearer YOUR_TOKEN\"}"))
                    .font(.caption).foregroundStyle(.secondary)
                if (c.webhook ?? WebhookOptions()).method != "GET" {
                    Text(L("Request body (JSON)"))
                    TextEditor(text: webhookBinding(c, \.body)).font(.system(.body, design: .monospaced)).frame(height: 120)
                    Text(L("Use {{title}} and {{body}} inside JSON strings. URL query parameters go in the endpoint."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !(c.webhook ?? WebhookOptions()).isValid {
                    Text(L("Enter valid JSON. Header values must be strings."))
                        .font(.caption).foregroundStyle(.red)
                }
            } else {
                labeledField(L("Token"), text: Binding(get: { c.token }, set: { setExternal(c, token: $0) }))
                labeledField(L("Recipient"), text: Binding(get: { c.recipient }, set: { setExternal(c, recipient: $0) }))
            }
        }
    }

    private func labeledField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("", text: text)
                .accessibilityLabel(title)
        }
    }

    private var isWebhook: Bool {
        if case .webhook = client { return true }
        return false
    }

    private var isBark: Bool {
        if case .bark = client { return true }
        return false
    }

    private func webhookBinding(_ configuration: ExternalClientConfiguration, _ key: WritableKeyPath<WebhookOptions, String>) -> Binding<String> {
        Binding(get: { (configuration.webhook ?? WebhookOptions())[keyPath: key] }, set: { value in
            var updated = configuration
            var options = updated.webhook ?? WebhookOptions()
            options[keyPath: key] = value
            updated.webhook = options
            client = ClientConfiguration(updated)
        })
    }

    private func setExternal(_ original: ExternalClientConfiguration, name: String? = nil, endpoint: String? = nil, token: String? = nil, recipient: String? = nil) {
        var c = original
        if let name { c.name = name }; if let endpoint { c.endpoint = endpoint }
        if let token { c.token = token }; if let recipient { c.recipient = recipient }
        client = ClientConfiguration(c)
    }
}

private struct LegacyBarkSettingsView: View {
    @ObservedObject var model: AppModel
    @State private var selectedDeviceID: UUID?
    @State private var editingDeviceID: UUID?
    @State private var pendingDeviceRemovalID: UUID?
    @FocusState private var focusedDeviceID: UUID?

    var body: some View {
        SettingsForm {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "iphone.radiowaves.left.and.right")
                        .font(.title)
                        .foregroundStyle(.tint)
                        .frame(width: 36)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("\(appName) uses Bark, a free open-source iPhone app, to receive notifications. Install Bark on your iPhone first. Forwarded notifications pass through the Bark server set below."))
                            .fixedSize(horizontal: false, vertical: true)
                        Link(L("Visit the Bark website"), destination: URL(string: "https://bark.day.app")!)
                    }
                }
                .padding(.vertical, 4)
            }

            Section {
                VStack(spacing: 0) {
                    List(model.general.barkDevices) { device in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                if editingDeviceID == device.id {
                                    TextField(L("Device token or key"), text: Binding(
                                        get: { deviceValue(device.id)?.input ?? "" },
                                        set: { model.setBarkInput($0, deviceID: device.id) }
                                    ), prompt: Text(L("Paste the device token, key or URL from the Bark app")))
                                    .labelsHidden()
                                    .textFieldStyle(.plain)
                                    .font(.system(.body, design: .monospaced))
                                    .focused($focusedDeviceID, equals: device.id)
                                    .onSubmit { finishEditing() }
                                    .onExitCommand { finishEditing() }
                                } else {
                                    let input = deviceValue(device.id)?.input ?? ""
                                    Text(input.isEmpty ? L("Paste the device token, key or URL from the Bark app") : input)
                                        .font(.system(.body, design: .monospaced))
                                        .foregroundStyle(input.isEmpty ? .secondary : .primary)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }

                                if let current = deviceValue(device.id), !current.deviceToken.isEmpty {
                                    if model.isRegistering(deviceID: device.id) {
                                        Text(L("Registering device token…"))
                                            .font(.caption).foregroundStyle(.secondary)
                                    } else if current.isConfigured {
                                        Text(L("Registered as key \(current.deviceKey)"))
                                            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                    }
                                }
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { beginEditing(device.id) }
                        .onTapGesture {
                            if selectedDeviceID != device.id { finishEditing() }
                            selectedDeviceID = device.id
                        }
                        .listRowBackground(selectedDeviceID == device.id ? Color.accentColor.opacity(0.18) : Color.clear)
                    }
                    .listStyle(.plain)
                    .frame(height: min(180, max(72, CGFloat(model.general.barkDevices.count) * 52)))

                    Divider()

                    HStack(spacing: 0) {
                        Button {
                            model.addBarkDevice()
                            selectedDeviceID = model.general.barkDevices.last?.id
                            if let selectedDeviceID { beginEditing(selectedDeviceID) }
                        } label: {
                            Image(systemName: "plus").frame(width: 28, height: 26)
                        }
                        .help(L("Add Device"))

                        Divider().frame(height: 20)

                        Button {
                            guard let selectedDeviceID, hasValidDeviceSelection else { return }
                            finishEditing()
                            pendingDeviceRemovalID = selectedDeviceID
                        } label: {
                            Image(systemName: "minus").frame(width: 28, height: 26)
                        }
                        .disabled(!hasValidDeviceSelection)
                        .help(L("Remove"))

                        Spacer()
                    }
                    .buttonStyle(.plain)
                }
                .background(.background)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay {
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(.quaternary)
                }
            } header: {
                Text(L("Device token or key"))
            } footer: {
                Text(L("Paste the device token from Bark, or the key from its server list. A full URL such as https://api.day.app/yourkey/ also works."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Button(L("Send Test Notification")) { model.sendTest() }
                        .disabled(!model.general.isBarkConfigured || model.testStatus == .sending)
                    testStatusView
                }
                if let error = model.deliveryError {
                    HStack { Text(L("Delivery error")); Spacer(); Text(error).foregroundStyle(.red) }
                }
            }

            Section(L("Advanced")) {
                HStack {
                    Text(L("Server"))
                    Spacer()
                    HStack {
                        TextField(L("Server"), text: Binding(
                            get: { model.sharedBarkConfiguration.serverURL },
                            set: { model.setBarkServer($0) }
                        ), prompt: Text(BarkConfiguration.defaultServer))
                        .labelsHidden()
                        if model.sharedBarkConfiguration.serverURL != BarkConfiguration.defaultServer {
                            Button(L("Reset")) { model.resetBarkServer() }
                        }
                    }
                }
                Picker(L("Interruption level"), selection: Binding(
                    get: { model.sharedBarkConfiguration.level },
                    set: { model.setBarkLevel($0) }
                )) {
                    Text(L("Active")).tag(BarkLevel.active)
                    Text(L("Time Sensitive")).tag(BarkLevel.timeSensitive)
                    Text(L("Passive")).tag(BarkLevel.passive)
                }
                Toggle(L("Group notifications by app"), isOn: Binding(
                    get: { model.sharedBarkConfiguration.groupByApp },
                    set: { model.setBarkGroupByApp($0) }
                ))
                Toggle(L("Show app icons"), isOn: Binding(
                    get: { model.sharedBarkConfiguration.showsAppIcon },
                    set: { model.setBarkShowsAppIcon($0) }
                ))
                Toggle(L("Open the matching iPhone app on tap"), isOn: Binding(
                    get: { model.sharedBarkConfiguration.opensAppOnTap },
                    set: { model.setBarkOpensAppOnTap($0) }
                ))
            }
            .disabled(model.general.barkDevices.isEmpty)
        }
        .onChange(of: model.general.barkDevices.map(\.id)) { _, deviceIDs in
            if selectedDeviceID.map(deviceIDs.contains) != true {
                selectedDeviceID = nil
            }
            if editingDeviceID.map(deviceIDs.contains) != true { finishEditing() }
        }
        .confirmationDialog(
            "\(L("Remove")) “\(pendingDeviceRemovalLabel)”?",
            isPresented: Binding(
                get: { pendingDeviceRemovalID != nil },
                set: { if !$0 { pendingDeviceRemovalID = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(L("Remove"), role: .destructive) {
                guard let pendingDeviceRemovalID else { return }
                model.removeBarkDevice(id: pendingDeviceRemovalID)
                selectedDeviceID = nil
                self.pendingDeviceRemovalID = nil
            }
        }
    }

    private func deviceValue(_ id: UUID) -> BarkConfiguration? {
        model.general.barkDevices.first { $0.id == id }
    }

    private var hasValidDeviceSelection: Bool {
        guard let selectedDeviceID else { return false }
        return model.general.barkDevices.contains { $0.id == selectedDeviceID }
    }

    private var pendingDeviceRemovalLabel: String {
        guard let pendingDeviceRemovalID,
              let device = model.general.barkDevices.first(where: { $0.id == pendingDeviceRemovalID }) else { return "" }
        let input = device.input.trimmingCharacters(in: .whitespacesAndNewlines)
        return input.isEmpty ? "\(L("Device token or key")) (—)" : input
    }

    private func beginEditing(_ id: UUID) {
        selectedDeviceID = id
        editingDeviceID = id
        DispatchQueue.main.async { focusedDeviceID = id }
    }

    private func finishEditing() {
        focusedDeviceID = nil
        editingDeviceID = nil
    }

    @ViewBuilder private var testStatusView: some View {
        switch model.testStatus {
        case .idle: EmptyView()
        case .sending: ProgressView().controlSize(.small)
        case .succeeded: Label(L("Sent"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let message): Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }
}
