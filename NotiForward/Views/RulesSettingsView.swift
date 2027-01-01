import AppKit
import SwiftUI

struct RulesSettingsView: View {
    @ObservedObject var model: AppModel
    @State private var isChoosingApps = false
    @State private var isChoosingKeywordApps = false
    @State private var selectedAppID: String?
    @State private var selectedKeywordAppID: String?
    @State private var pendingAppRemoval: PendingAppRemoval?
    @State private var pendingKeywordEditor: KeywordEditorTarget?
    @State private var keywordEditor: KeywordEditorTarget?

    /// Selected apps, including ones not found in the scanned folders.
    private var selectedApps: [CatalogApp] {
        Set(model.rules.appBundleIDs.map { $0.lowercased() })
            .map { id in model.catalog.first { $0.bundleID.lowercased() == id.lowercased() } ?? CatalogApp.resolve(bundleID: id) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var keywordApps: [CatalogApp] {
        model.rules.keywordAppBundleIDs
            .map { id in model.catalog.first { $0.bundleID.lowercased() == id.lowercased() } ?? CatalogApp.resolve(bundleID: id) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        SettingsForm {
            Section {
                Picker(L("Forwarding strategy"), selection: $model.rules.appMode) {
                    Text(L("Only forward selected apps")).tag(AppFilterMode.onlyAllowed)
                    Text(L("Forward all except selected apps")).tag(AppFilterMode.allExceptBlocked)
                }
                .onChange(of: model.rules.appMode) { _, _ in
                    AnalyticsManager.shared.track(.app_filter_mode_changed)
                    model.saveSettings()
                }
                VStack(spacing: 0) {
                    if selectedApps.isEmpty {
                        Text(L("No apps selected."))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    } else {
                        ForEach(selectedApps) { app in
                            HStack(spacing: 10) {
                                AppIconView(app: app, size: 22)
                                Text(app.name)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(selectedAppID == app.bundleID ? Color.accentColor.opacity(0.18) : Color.clear)
                            .contentShape(Rectangle())
                            .onTapGesture { selectedAppID = app.bundleID }
                        }
                    }

                    Divider()

                    HStack(spacing: 0) {
                        Button { isChoosingApps = true } label: {
                            Image(systemName: "plus").frame(width: 28, height: 26)
                        }
                        .help(L("Choose Apps…"))

                        Divider().frame(height: 20)

                        Button {
                            guard let selectedAppID, hasValidAppSelection else { return }
                            pendingAppRemoval = .appFilter(selectedAppID)
                        } label: {
                            Image(systemName: "minus")
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        .disabled(!hasValidAppSelection)
                        .help(L("Remove"))

                        Spacer()
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text(L("Apps"))
            } footer: {
                Group {
                    if model.rules.appMode == .allExceptBlocked {
                        Text(L("Notifications from these apps are not forwarded."))
                    } else {
                        Text(L("Only notifications from these apps are forwarded."))
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                VStack(spacing: 0) {
                    keywordProfileRow(title: L("All Apps"), app: nil)
                    ForEach(keywordApps) { app in
                        keywordProfileRow(title: app.name, app: app, isSelected: selectedKeywordAppID == app.bundleID)
                    }

                    Divider()

                    HStack(spacing: 0) {
                        Button { isChoosingKeywordApps = true } label: {
                            Image(systemName: "plus").frame(width: 28, height: 26)
                        }
                        .help(L("Choose Apps…"))

                        Divider().frame(height: 20)

                        Button {
                            guard let selectedKeywordAppID, hasValidKeywordAppSelection else { return }
                            pendingAppRemoval = .keywordFilter(selectedKeywordAppID)
                        } label: {
                            Image(systemName: "minus")
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        .disabled(!hasValidKeywordAppSelection)
                        .help(L("Remove"))

                        Spacer()
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text(L("App Keyword Strategy"))
            } footer: {
                Text(L("The default applies to apps without their own keyword settings. App settings override the default."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $isChoosingApps) {
            AppPickerView(model: model, selectedBundleIDs: appFilterSelectionBinding)
        }
        .sheet(isPresented: $isChoosingKeywordApps, onDismiss: presentPendingKeywordEditor) {
            AppPickerView(
                model: model,
                selectedBundleIDs: keywordAppSelectionBinding,
                onAppAdded: { bundleID in
                    let title = keywordApps.first(where: { $0.bundleID == bundleID })?.name ?? bundleID
                    pendingKeywordEditor = KeywordEditorTarget(title: title, bundleID: bundleID)
                    isChoosingKeywordApps = false
                }
            )
        }
        .sheet(item: $keywordEditor) { target in
            KeywordSettingsSheet(
                title: target.title,
                configuration: keywordConfigurationBinding(for: target.bundleID)
            )
        }
        .onChange(of: selectedApps.map(\.bundleID)) { _, appIDs in
            if selectedAppID.map(appIDs.contains) != true {
                selectedAppID = nil
            }
        }
        .onChange(of: keywordApps.map(\.bundleID)) { _, appIDs in
            if selectedKeywordAppID.map(appIDs.contains) != true {
                selectedKeywordAppID = nil
            }
        }
        .confirmationDialog(
            L("\(L("Remove")) “\(pendingAppRemovalName)”?"),
            isPresented: Binding(
                get: { pendingAppRemoval != nil },
                set: { if !$0 { pendingAppRemoval = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(L("Remove"), role: .destructive) {
                guard let pendingAppRemoval else { return }
                switch pendingAppRemoval {
                case .appFilter(let bundleID):
                    model.rules.appBundleIDs = model.rules.appBundleIDs.filter { $0.lowercased() != bundleID.lowercased() }
                    selectedAppID = nil
                    AnalyticsManager.shared.track(.app_filter_apps_removed)
                case .keywordFilter(let bundleID):
                    model.rules.removeKeywordApp(bundleID: bundleID)
                    selectedKeywordAppID = nil
                    AnalyticsManager.shared.track(.keyword_profile_removed)
                }
                model.saveSettings()
                self.pendingAppRemoval = nil
            }
        }
    }

    private var hasValidAppSelection: Bool {
        guard let selectedAppID else { return false }
        return selectedApps.contains { $0.bundleID == selectedAppID }
    }

    private var hasValidKeywordAppSelection: Bool {
        guard let selectedKeywordAppID else { return false }
        return keywordApps.contains { $0.bundleID == selectedKeywordAppID }
    }

    private var pendingAppRemovalName: String {
        guard let pendingAppRemoval else { return "" }
        let bundleID: String
        let apps: [CatalogApp]
        switch pendingAppRemoval {
        case .appFilter(let id):
            bundleID = id
            apps = selectedApps
        case .keywordFilter(let id):
            bundleID = id
            apps = keywordApps
        }
        return apps.first(where: { $0.bundleID == bundleID })?.name ?? bundleID
    }

    private func presentPendingKeywordEditor() {
        guard let pendingKeywordEditor else { return }
        self.pendingKeywordEditor = nil
        AnalyticsManager.shared.track(.keyword_editor_opened)
        keywordEditor = pendingKeywordEditor
    }

    @ViewBuilder
    private func keywordProfileRow(title: String, app: CatalogApp?, isSelected: Bool = false) -> some View {
        let configuration = model.rules.keywordConfiguration(forBundleID: app?.bundleID)
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                if let app {
                    AppIconView(app: app, size: 22)
                } else {
                    Image(systemName: "globe")
                        .frame(width: 22, height: 22)
                        .foregroundStyle(.secondary)
                }
                Text(title)
                    .lineLimit(1)
                Spacer()
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if let app { selectedKeywordAppID = app.bundleID }
            }

            Spacer(minLength: 8)
            Text(keywordConfigurationSummary(configuration))
                .font(.caption)
                .foregroundStyle(configuration.enabled ? Color.accentColor : Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 150, alignment: .trailing)
            Button {
                AnalyticsManager.shared.track(.keyword_editor_opened)
                keywordEditor = KeywordEditorTarget(title: title, bundleID: app?.bundleID)
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .buttonStyle(.borderless)
            .help(L("Configure Keywords"))
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
    }

    private func keywordConfigurationSummary(_ configuration: KeywordFilterConfiguration) -> String {
        guard configuration.enabled else { return L("Disabled") }
        let count = configuration.rules.filter {
            !$0.keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.count
        switch count {
        case 0: return L("No keywords")
        case 1: return L("1 keyword")
        default: return L("\(String(count)) keywords")
        }
    }

    private var appFilterSelectionBinding: Binding<Set<String>> {
        Binding(
            get: { model.rules.appBundleIDs },
            set: {
                if !$0.subtracting(model.rules.appBundleIDs).isEmpty { AnalyticsManager.shared.track(.app_filter_apps_added) }
                if !model.rules.appBundleIDs.subtracting($0).isEmpty { AnalyticsManager.shared.track(.app_filter_apps_removed) }
                model.rules.appBundleIDs = $0
                model.saveSettings()
            }
        )
    }

    private var keywordAppSelectionBinding: Binding<Set<String>> {
        Binding(
            get: { Set(model.rules.keywordAppBundleIDs.map { $0.lowercased() }) },
            set: { selectedIDs in
                let currentIDs = Set(model.rules.keywordAppBundleIDs.map { $0.lowercased() })
                if !currentIDs.subtracting(selectedIDs).isEmpty { AnalyticsManager.shared.track(.keyword_profile_removed) }
                if !selectedIDs.subtracting(currentIDs).isEmpty { AnalyticsManager.shared.track(.keyword_profile_added) }
                for bundleID in currentIDs.subtracting(selectedIDs) {
                    model.rules.removeKeywordApp(bundleID: bundleID)
                }
                for bundleID in selectedIDs.subtracting(currentIDs) {
                    model.rules.addKeywordApp(bundleID: bundleID)
                }
                model.saveSettings()
            }
        )
    }

    private func keywordConfigurationBinding(for bundleID: String?) -> Binding<KeywordFilterConfiguration> {
        Binding(
            get: { model.rules.keywordConfiguration(forBundleID: bundleID) },
            set: {
                let previous = model.rules.keywordConfiguration(forBundleID: bundleID)
                let analytics = AnalyticsManager.shared
                if previous.enabled != $0.enabled { analytics.track($0.enabled ? .keyword_filter_enabled : .keyword_filter_disabled) }
                // Imported duplicate rule IDs must not cause a telemetry-only crash.
                let oldModes = Dictionary(previous.rules.map { ($0.id, $0.mode) }, uniquingKeysWith: { first, _ in first })
                let newModes = Dictionary($0.rules.map { ($0.id, $0.mode) }, uniquingKeysWith: { first, _ in first })
                if !Set(newModes.keys).subtracting(oldModes.keys).isEmpty { analytics.track(.keyword_rule_added) }
                if !Set(oldModes.keys).subtracting(newModes.keys).isEmpty { analytics.track(.keyword_rule_removed) }
                if newModes.contains(where: { oldModes[$0.key] != nil && oldModes[$0.key] != $0.value }) { analytics.track(.keyword_rule_mode_changed) }
                // Do not track changes to the keyword text itself.
                model.rules.setKeywordConfiguration($0, forBundleID: bundleID)
                model.saveSettings()
            }
        )
    }
}

private enum PendingAppRemoval {
    case appFilter(String)
    case keywordFilter(String)
}

private struct KeywordEditorTarget: Identifiable {
    let title: String
    let bundleID: String?
    var id: String { bundleID ?? "default" }
}

private struct KeywordSettingsSheet: View {
    let title: String
    @Binding var configuration: KeywordFilterConfiguration
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.headline)

            Toggle(L("Enable keyword filtering"), isOn: $configuration.enabled)

            Text(L("Exclude matches always block. If Include keywords are set, only matching notifications are forwarded."))
                .font(.caption)
                .foregroundStyle(.secondary)

            List {
                ForEach($configuration.rules) { $rule in
                    HStack(spacing: 8) {
                        TextField(L("Keyword"), text: $rule.keyword)
                        Picker("", selection: $rule.mode) {
                            Text(L("Include")).tag(KeywordFilterMode.allowed)
                            Text(L("Exclude")).tag(KeywordFilterMode.blocked)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 150)
                        .accessibilityLabel(L("Keyword strategy"))
                        Button(role: .destructive) {
                            configuration.rules.removeAll { $0.id == rule.id }
                        } label: {
                            Image(systemName: "minus.circle")
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.borderless)
                        .help(L("Remove"))
                        .accessibilityLabel(L("Remove"))
                    }
                    .padding(.vertical, 4)
                }
            }
            .listStyle(.plain)
            .frame(minHeight: 100, maxHeight: 190)
            .disabled(!configuration.enabled)

            HStack {
                Button {
                    configuration.rules.append(KeywordFilterRule())
                } label: {
                    Label(L("Add Keyword"), systemImage: "plus")
                }
                .disabled(!configuration.enabled)
                Spacer()
                Button(L("Done")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460, height: 340)
    }
}

private struct AppPickerView: View {
    @ObservedObject var model: AppModel
    @Binding var selectedBundleIDs: Set<String>
    var onAppAdded: ((String) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var filteredApps: [CatalogApp] {
        let recentIDs = Set(model.recentSources.map { $0.identifier.lowercased() })
        let apps = model.catalog.filter { !recentIDs.contains($0.bundleID.lowercased()) }
        return search.isEmpty ? apps : apps.filter {
            $0.name.localizedCaseInsensitiveContains(search) || $0.bundleID.localizedCaseInsensitiveContains(search)
        }
    }

    private var filteredRecentSources: [RecentNotificationSource] {
        search.isEmpty ? model.recentSources : model.recentSources.filter {
            $0.name.localizedCaseInsensitiveContains(search) || $0.identifier.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L("Search apps"), text: $search)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))

            List {
                if !filteredRecentSources.isEmpty {
                    Section(L("Recent Sources")) {
                        ForEach(filteredRecentSources) { source in
                            Toggle(isOn: binding(for: source.identifier)) {
                                HStack(spacing: 10) {
                                    AppIconView(app: .resolve(bundleID: source.identifier), size: 28)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(source.name)
                                        HStack(spacing: 6) {
                                            if source.name != source.identifier {
                                                Text(source.identifier)
                                            }
                                            Text(source.lastSeenAt, style: .relative)
                                        }
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .toggleStyle(.checkbox)
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section(L("Apps")) {
                    ForEach(filteredApps) { app in
                        Toggle(isOn: binding(for: app.bundleID)) {
                            HStack(spacing: 10) {
                                AppIconView(app: app, size: 28)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(app.name)
                                    Text(app.bundleID).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .toggleStyle(.checkbox)
                        .padding(.vertical, 2)
                    }
                }
            }
            .listStyle(.bordered)

            HStack {
                Spacer()
                Button(L("Done")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 480, height: 540)
    }

    private func binding(for bundleID: String) -> Binding<Bool> {
        Binding(
            get: { selectedBundleIDs.contains { $0.lowercased() == bundleID.lowercased() } },
            set: { selected in
                var ids = Set(selectedBundleIDs.map { $0.lowercased() })
                if selected {
                    let isNew = ids.insert(bundleID.lowercased()).inserted
                    selectedBundleIDs = ids
                    if isNew { onAppAdded?(bundleID) }
                    return
                }
                ids.remove(bundleID.lowercased())
                selectedBundleIDs = ids
            }
        )
    }
}

private struct AppIconView: View {
    let app: CatalogApp
    let size: CGFloat

    var body: some View {
        Image(nsImage: app.icon)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
    }
}
