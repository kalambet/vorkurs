import AppKit
import SwiftUI
import ServiceManagement
import VorkursCore

struct ManagementView: View {
    @Bindable var model: AppModel
    @State private var editingClient: ClientEditDraft?
    @State private var revokingClient: ClientCredential?
    @State private var addingClient = false
    @State private var copyError = false
    @State private var selectedIntegration: IntegrationID = .mail
    @State private var activityIntegration: IntegrationID?
    @State private var activityOutcome = "All outcomes"
    var body: some View {
        NavigationSplitView {
            List(selection: $model.destination) {
                ForEach(ManagementDestination.allCases, id: \.self) { destination in
                    Label(destination.rawValue, systemImage: destination.symbol).tag(destination)
                }
            }
            .navigationTitle("Vorkurs")
            .navigationSplitViewColumnWidth(min: 155, ideal: 180)
        } detail: {
            Group {
                switch model.destination ?? .overview {
                case .overview: overviewView
                case .integrations: integrationsView
                case .clients: clientsView
                case .activity: activityView
                case .approvals: approvalsView
                }
            }
            .navigationTitle((model.destination ?? .overview).rawValue)
            .formStyle(.grouped)
        }
        .safeAreaInset(edge: .bottom) { if !model.error.isEmpty { Text(model.error).foregroundStyle(.red).textSelection(.enabled).padding() } }
        .confirmationDialog("Remove cached records?", isPresented: $model.showingPurge, titleVisibility: .visible) {
            if let preview = model.purgePreview, preview.count > 0 {
                Button("Permanently remove \(preview.count) cached records", role: .destructive) { Task { await model.purge() } }
                    .disabled(model.busyActions.contains("purge"))
            }
            Button("Cancel", role: .cancel) { model.purgePreview = nil }
        } message: {
            Text("\(model.purgePreview?.count ?? 0) cached records were repeatedly absent and could not be resolved in Mail. This removes their local cached text and search entries. It does not change Mail. Create a backup first if you want to retain them.")
        }
        .sheet(item: $editingClient, onDismiss: resumePendingNavigation) { draft in
            ClientAccessEditor(model: model, draft: draft)
        }
        .confirmationDialog("Revoke client access?", isPresented: Binding(
            get: { revokingClient != nil }, set: { if !$0 { revokingClient = nil } }
        ), presenting: revokingClient) { client in
            Button("Revoke \(client.name)", role: .destructive) { Task { await model.revoke(client.id) } }
        } message: { client in
            Text("\(client.name) will be disconnected and its credential will stop working.")
        }
        .sheet(isPresented: $addingClient, onDismiss: resumePendingNavigation) {
            Form {
                if model.token.isEmpty {
                    Group {
                        TextField("Name", text: $model.clientName)
                        GrantControls(grants: $model.newClientGrants)
                    }.disabled(model.busyActions.contains("credential"))
                    Button("Create credential") { Task { await model.createClient() } }
                        .disabled(model.busyActions.contains("credential") || model.clientName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    Text("Copy this credential to the client's secure configuration.")
                    Button("Copy credential") {
                        NSPasteboard.general.clearContents()
                        if NSPasteboard.general.setString(model.token, forType: .string) {
                            model.token = ""
                            model.newClientGrants = ClientGrants()
                            addingClient = false
                        } else { copyError = true }
                    }
                    if copyError { Text("Clipboard unavailable. Try copying again.") }
                    Button("Discard displayed token", role: .destructive) {
                        model.token = ""
                        model.newClientGrants = ClientGrants()
                        addingClient = false
                    }
                }
                if !model.newClientIssue.isEmpty { Text(model.newClientIssue).foregroundStyle(.red) }
                if model.token.isEmpty {
                    Button("Cancel", role: .cancel) { addingClient = false }
                        .disabled(model.busyActions.contains("credential"))
                }
            }
            .padding().frame(minWidth: 430)
            .interactiveDismissDisabled(!model.token.isEmpty || model.busyActions.contains("credential"))
        }
        .sheet(item: $model.selected, onDismiss: resumePendingNavigation) { prepared in
            VStack(alignment: .leading, spacing: 12) {
                Text("Approve this exact message").font(.title2)
                ManagementStatus("Client", value: model.clients.first(where: { $0.id == prepared.principal })?.name ?? "Unavailable")
                ManagementStatus("Expires", value: prepared.expiresAt.formatted())
                ScrollView { VStack(alignment: .leading, spacing: 12) {
                Text("From: \(prepared.message.senderAddress ?? "Sender unavailable; prepare a new message")")
                Text("To: \(prepared.message.to.joined(separator: ", "))")
                Text("Cc: \(prepared.message.cc.joined(separator: ", "))")
                Text("Bcc: \(prepared.message.bcc.joined(separator: ", "))")
                Text("Subject: \(prepared.message.subject)").bold()
                Text(prepared.message.body).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                Text("No attachments. Approval expires ten minutes after preparation. The requesting client can then send this message once.").font(.caption)
                } }
                if !model.approvalError.isEmpty { Text(model.approvalError).foregroundStyle(.red) }
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let expired = context.date >= prepared.expiresAt
                    HStack {
                        Button(expired ? "Close" : "Deny", role: .cancel) {
                            if expired { model.selected = nil } else { Task { await model.deny(prepared) } }
                        }
                        Spacer()
                        if expired { Text("Expired").foregroundStyle(.secondary) }
                        Button("Approve sending") { Task { await model.approve(prepared) } }.disabled(expired)
                    }
                    .disabled(model.busyActions.contains("approval"))
                }
            }.padding().frame(minWidth: 520, idealWidth: 620, minHeight: 420, idealHeight: 520)
        }

    }

    private func resumePendingNavigation() {
        if let pending = model.pendingDestination {
            model.pendingDestination = nil
            model.destination = pending
        }
    }

    private var overviewView: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    Image("VorkursStatus").renderingMode(.template)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Vorkurs").font(.title2.weight(.semibold))
                        Text("Manage what your assistants can access on this Mac.")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.vertical, 8)
            }
            Section("Service") {
                ManagementStatus("Server", value: model.status)
                if let recent = model.clients.compactMap({ client in model.lastClientRequests[client.id].map { (client.name, $0) } }).max(by: { $0.1 < $1.1 }) {
                    ManagementStatus("Last client tool request", value: "\(recent.0) · \(recent.1.formatted())")
                } else {
                    ManagementStatus("Client verification", value: "No authenticated tool request recorded")
                }
                ManagementStatus("Approvals", value: model.pending.count.formatted())
                Text("https://neurolambda.taila2fad.ts.net:8443/mcp").textSelection(.enabled)
                Toggle("Launch at login", isOn: Binding(get: { model.loginEnabled }, set: { model.login($0) }))
                if model.loginNeedsApproval {
                    Button("Allow in Login Items settings") { SMAppService.openSystemSettingsLoginItems() }
                }
                if !model.loginIssue.isEmpty { Text(model.loginIssue).foregroundStyle(.red) }
            }
            Section("Integrations") {
                ForEach(IntegrationID.allCases, id: \.self) { integration in
                    ManagementStatus(integration.displayName, value: summary(integration))
                }
            }
        }
    }

    private var integrationsView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Integration", selection: $selectedIntegration) {
                ForEach(IntegrationID.allCases, id: \.self) { integration in
                    Text(integration.displayName).tag(integration)
                }
            }
            .padding([.top, .horizontal])
            switch selectedIntegration {
            case .mail: mailView
            case .calendar: calendarView
            case .reminders: remindersView
            case .notes, .things: automationView(selectedIntegration)
            case .obsidian: obsidianView
            }
        }
    }

    private var clientsView: some View {
        Form {
            Section {
                if model.clients.isEmpty {
                    Text("No credentials yet").foregroundStyle(.secondary)
                }
                ForEach(model.clients) { client in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(client.name)
                                .fontWeight(.medium)
                            Spacer()
                            Button("Edit…") { editingClient = ClientEditDraft(client) }
                                .disabled(model.busyActions.contains("client-" + client.id))
                                .accessibilityLabel("Edit access for \(client.name)")
                            Button("Revoke") { revokingClient = client }
                                .disabled(model.busyActions.contains("client-" + client.id))
                                .accessibilityLabel("Revoke access for \(client.name)")
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(IntegrationID.allCases, id: \.self) { integration in
                                let access = client.grants[integration].indicator
                                HStack(spacing: 6) {
                                    Text(access.emoji).frame(width: 22)
                                    Text(integration.displayName)
                                }
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(integration.displayName)
                                .accessibilityValue(access.label)
                            }
                        }
                        if client.grants.allowsMailSend {
                            Text("Mail send requests require local approval")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let date = model.lastClientRequests[client.id] {
                            Text("Last tool request \(date.formatted())").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Existing credentials")
            } footer: {
                if !model.clients.isEmpty {
                    let indicators = [AccessLevel.read, .readWrite, .off].map(\.indicator)
                    Text(indicators.map { "\($0.emoji) \($0.label)" }.joined(separator: "   "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            Button("Add client…") {
                copyError = false
                model.newClientIssue = ""
                addingClient = true
            }
        }
    }

    private var activityView: some View {
        VStack(alignment: .leading) {
            HStack {
                Picker("Integration", selection: $activityIntegration) {
                    Text("All integrations").tag(nil as IntegrationID?)
                    ForEach(IntegrationID.allCases, id: \.self) { Text($0.displayName).tag(Optional($0)) }
                }
                Picker("Outcome", selection: $activityOutcome) {
                    ForEach(["All outcomes", "Succeeded", "Failed", "Rejected", "Pending", "Uncertain"], id: \.self) { Text($0) }
                }
            }
            .padding()
            if let warning = model.activityWarning { Text(warning).foregroundStyle(.secondary).padding(.horizontal) }
            let visible = model.activity.filter { row in
                (activityIntegration == nil || row.integration == activityIntegration) &&
                (activityOutcome == "All outcomes" || row.outcome == activityOutcome)
            }
            if visible.isEmpty {
                ContentUnavailableView("No matching activity", systemImage: "clock",
                                       description: Text("Recent client tool outcomes appear here."))
            } else {
                List(visible) { row in
                    LabeledContent {
                        VStack(alignment: .trailing) {
                            Text(row.outcome)
                            Text(row.occurredAt.formatted()).font(.caption).foregroundStyle(.secondary)
                        }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(row.action.replacingOccurrences(of: "_", with: " ").capitalized)
                            Text(model.clients.first(where: { $0.id == row.principal })?.name ?? "Revoked client")
                                .font(.caption).foregroundStyle(.secondary)
                            if row.outcome == "Uncertain" {
                                Text("Check the source app before retrying.").font(.caption)
                            }
                        }
                    }
                }
            }
        }
        .task { await model.refresh() }
    }

    private var approvalsView: some View {
        Form {
            if model.pending.isEmpty { Text("No messages awaiting approval") }
            ForEach(model.pending) { message in
                Button {
                    model.approvalError = ""
                    model.selected = message
                } label: {
                    VStack(alignment: .leading) {
                        Text(message.message.subject)
                        Text(message.message.to.joined(separator: ", ")).font(.caption)
                    }
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Review \(message.message.subject)")
                .accessibilityValue(message.message.to.joined(separator: ", "))
            }
        }
    }

    private var calendarView: some View {
        Form {
                ManagementStatus("Calendar", value: model.calendarPermissionLabel)
                if model.calendarPermission == "notDetermined" || model.calendarPermission == "writeOnly" {
                    Button(model.busyActions.contains("calendar") ? "Requesting…" : "Grant Calendar access") { Task { await model.calendarAccess() } }
                        .disabled(model.busyActions.contains("calendar"))
                } else if model.calendarPermission == "denied" || model.calendarPermission == "restricted" {
                    Text("Allow Calendar access in System Settings → Privacy & Security → Calendars.").font(.caption)
                }
        }
    }

    private var remindersView: some View {
        Form {
            Toggle("Enable Reminders tools", isOn: Binding(get: { model.remindersEnabled }, set: { value in
                Task { await model.setRemindersEnabled(value) }
            }))
            ManagementStatus("macOS permission", value: model.remindersPermission == "fullAccess" ? "Full access" : "Permission needed")
            if model.remindersPermission == "notDetermined" {
                Button("Grant Reminders access") { Task { await model.grantRemindersAccess() } }
                    .disabled(model.busyActions.contains("reminders-access"))
            } else if model.remindersPermission == "denied" || model.remindersPermission == "restricted" {
                Text("Manage Reminders access in System Settings → Privacy & Security → Reminders.")
            }
            if !model.remindersIssue.isEmpty { Text(model.remindersIssue).foregroundStyle(.red) }
            Section("Capabilities") {
                Text("Find lists and reminders, create reminders, and update or complete ordinary reminders.")
                Text("Recurring reminders are read-only through Vorkurs.").foregroundStyle(.secondary)
            }
        }
    }

    private var obsidianView: some View {
        Form {
            Section("Vault folder") {
                if let folder = model.obsidianFolder {
                    Text(folder.path).textSelection(.enabled)
                } else {
                    Text("No vault selected").foregroundStyle(.secondary)
                }
                HStack {
                    Button("Choose Folder…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        panel.directoryURL = model.obsidianFolder
                        panel.prompt = "Choose Vault"
                        if panel.runModal() == .OK, let folder = panel.url {
                            Task { await model.selectObsidianFolder(folder) }
                        }
                    }
                    if model.obsidianFolder != nil {
                        Button("Disconnect") { Task { await model.selectObsidianFolder(nil) } }
                    }
                }
                .disabled(model.busyActions.contains("obsidian-folder"))
                if !model.obsidianIssue.isEmpty {
                    Text(model.obsidianIssue).foregroundStyle(.red)
                }
                Text("Clients with Obsidian read access can list, search, and read Markdown notes in this folder.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func automationView(_ integration: IntegrationID) -> some View {
        Form {
            Toggle("Enable \(integration.displayName) tools", isOn: Binding(get: {
                model.automationEnabled.contains(integration)
            }, set: { enabled in
                Task { await model.setAutomationEnabled(enabled, for: integration) }
            }))
            Button("Check \(integration.displayName) access") { Task { await model.checkAutomation(integration) } }
                .disabled(model.busyActions.contains("check-\(integration.rawValue)"))
            ManagementStatus("Last successful check", value: model.automationCheckedAt[integration]?.formatted() ?? "Not checked")
            if let issue = model.automationIssues[integration] { Text(issue).foregroundStyle(.red) }
            Section("Capabilities") {
                if integration == .notes {
                    Text("Find and read accessible notes, and create plain-text notes. Existing-note changes are unavailable.")
                } else {
                    Text("Find tasks and projects, and create new ones. Existing-item changes are unavailable.")
                }
            }
        }
    }

    private var mailView: some View {
        Form {
            Section("Mail access") {
                Button(model.busyActions.contains("probe") ? "Checking one message…" : "Check Mail access") { Task { await model.probe() } }
                    .disabled(model.busyActions.contains("probe") || model.syncRunState.isActive || model.syncTransition)
                if model.syncRunState.isActive { Text("Pause sync before checking Mail access.").font(.caption) }
                Text(model.probeStatus).font(.caption)
            }
            SyncProgressView(progress: model.syncProgress, state: model.syncRunState, activity: model.indexState)
            if let c = model.coverage {
                LabeledContent("Cached bodies", value: c.cachedBodies.formatted())
                LabeledContent("Metadata records", value: c.messages.formatted())
                LabeledContent("Pending bodies", value: c.pendingBodies.formatted())
                LabeledContent("Unavailable bodies", value: c.unavailableBodies.formatted())
                Text(c.note).font(.caption)
            }
            Button(model.syncActionTitle) { Task { await model.toggleSync() } }
                .disabled(model.syncTransition || model.serviceState != .running || model.busyActions.contains("probe") || model.busyActions.contains("arrival-check"))
            Button(model.busyActions.contains("retry") ? "Retrying…" : "Retry unavailable bodies") { Task { await model.retryBodies() } }
                .disabled(model.busyActions.contains("retry") || model.syncRunState.isActive || (model.coverage?.unavailableBodies ?? 0) == 0)
            Button(model.busyActions.contains("rebuild") ? "Rebuilding…" : "Rebuild search index") { Task { await model.rebuild() } }
                .disabled(model.busyActions.contains("rebuild") || model.syncRunState.isActive)
            Button(model.busyActions.contains("backup") ? "Backing up…" : "Back up archive") { Task { await model.createBackup() } }
                .disabled(model.busyActions.contains("backup"))
            if let url = model.backupURL {
                Button("Show backup in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            Button("Review cached records missing from Mail…") { Task { await model.previewPurge() } }
                .disabled(model.busyActions.contains("purge") || model.syncRunState.isActive)
            Text("Cached source-missing mail is retained. Attachment files are not cached.").font(.caption)
            Section("New mail arrivals") {
                LabeledContent("Extension", value: model.arrivalExtensionVersion.map { "Bundled · build \($0)" } ?? "Not bundled")
                LabeledContent("Shared storage", value: model.arrivalStorageStatus)
                Text("Enable Vorkurs Arrivals in Mail → Settings → Extensions. Capture queues metadata even while sync is paused; disabling the extension stops capture.").font(.caption)
                if let status = model.arrivalStatus {
                    LabeledContent("Waiting to import", value: status.pending.formatted())
                    if let last = status.lastCallback {
                        LabeledContent("Last callback", value: Date(timeIntervalSince1970: last).formatted())
                    } else { Text("No callback observed yet").foregroundStyle(.secondary) }
                    if status.rejected > 0 { LabeledContent("Capture losses (at least)", value: status.rejected.formatted()) }
                }
                if let sync = model.arrivalSyncStatus {
                    LabeledContent("Pending arrivals", value: sync.pending.formatted())
                    LabeledContent("Awaiting reconciliation", value: sync.unresolved.formatted())
                    if model.syncRunState == .paused { Text("Arrivals queued; sync paused").foregroundStyle(.secondary) }
                    if sync.reconciliationRequired { Text("Capture gaps await a complete reconciliation.").font(.caption) }
                    LabeledContent("Last successful reconciliation", value: sync.lastSuccessfulReconciliation.map { Date(timeIntervalSince1970: $0).formatted() } ?? "Not completed yet")
                    LabeledContent("Last attempt completed", value: sync.lastAttemptCompleted.map { Date(timeIntervalSince1970: $0).formatted() } ?? "Not completed yet")
                    LabeledContent("Next reconciliation", value: sync.nextReconciliationDue.map { $0 <= Date().timeIntervalSince1970 ? "Due when sync runs" : Date(timeIntervalSince1970: $0).formatted() } ?? "After the current attempt")
                }
                Text("Matching is best effort. Periodic reconciliation also finds missed arrivals and messages moved by rules.").font(.caption)
            }
        }
    }

    private func summary(_ integration: IntegrationID) -> String {
        switch integration {
        case .mail:
            model.coverage == nil ? "Not checked" : model.indexState
        case .calendar:
            model.calendarPermissionLabel
        case .reminders:
            !model.remindersEnabled ? "Disabled" : model.remindersPermission == "fullAccess" ? "Access granted" : "Permission needed"
        case .obsidian:
            if !model.obsidianIssue.isEmpty { "Needs attention" }
            else { model.obsidianFolder == nil ? "No vault selected" : "Vault selected" }
        case .notes, .things:
            if !model.automationEnabled.contains(integration) { "Disabled" }
            else if model.automationIssues[integration] != nil { "Needs attention" }
            else { model.automationCheckedAt[integration] == nil ? "Not checked" : "Read check passed" }
        }
    }

}

private struct ManagementStatus: View {
    let label: String
    let value: String

    init(_ label: String, value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        LabeledContent(label, value: value)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value)
    }
}

private struct ClientEditDraft: Identifiable {
    let id: String
    let originalName: String
    let originalGrants: ClientGrants
    var name: String
    var grants: ClientGrants
    init(_ client: ClientCredential) {
        id = client.id; originalName = client.name; originalGrants = client.grants
        name = client.name; grants = client.grants
    }
    var normalizedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var validName: Bool { !normalizedName.isEmpty && normalizedName.count <= 100 }
    var hasChanges: Bool { normalizedName != originalName || grants != originalGrants }
}

private struct ClientAccessEditor: View {
    @Bindable var model: AppModel
    @State var draft: ClientEditDraft
    @State private var error = ""
    @Environment(\.dismiss) private var dismiss
    private var saving: Bool { model.busyActions.contains("client-" + draft.id) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit client access").font(.title2)
            Form {
                TextField("Name", text: $draft.name)
                GrantControls(grants: $draft.grants)
            }.disabled(saving)
            if !draft.validName {
                Text("Use a name between 1 and 100 characters.").foregroundStyle(.red)
            }
            Text("Mail sending requires local approval in Vorkurs.").font(.caption)
            Text("Your credential stays the same. Changing access disconnects this client's sessions; reconnect with the same credential if needed. Actions already accepted by Mail or Calendar cannot be undone by changing access.").font(.caption).foregroundStyle(.secondary)
            if !error.isEmpty { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction).disabled(saving)
                Spacer()
                Button(saving ? "Saving…" : "Save") {
                    Task {
                        error = ""
                        do {
                            try await model.updateClient(id: draft.id, name: draft.name, grants: draft.grants)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(saving || !draft.validName || !draft.hasChanges)
            }
        }
        .padding(24).frame(width: 440)
        .interactiveDismissDisabled(saving)
    }
}

struct SyncProgressView: View {
    let progress: SyncProgress?
    let state: SyncRunState
    let activity: String
    var body: some View {
        Section("Synchronization") {
            if state == .discovering {
                ProgressView("Discovering mailboxes…").progressViewStyle(.linear)
            } else if let progress {
                let title = progress.phase == .metadata ? "Step 1 of 2 — Headers and metadata" :
                    (progress.phase == .content ? "Step 2 of 2 — Message content" : "Sync round finished")
                Text(title).font(.headline)
                ProgressView(value: progress.total == 0 && progress.phase == .complete ? 1 : Double(progress.completed), total: Double(max(1, progress.total)))
                    .progressViewStyle(.linear)
                    .accessibilityLabel(title)
                    .accessibilityValue("\(progress.completed) of \(progress.total) completed; \(progress.deferred) deferred; \(state.rawValue)")
                if progress.phase == .metadata {
                    Text("\(progress.metadataCompleted) of \(progress.metadataTotal) mailboxes · \(progress.metadataMessages.formatted()) messages recorded")
                } else {
                    Text("\(progress.bodiesCompleted.formatted()) of \(progress.bodiesTotal.formatted()) message bodies cached")
                }
                if progress.deferred > 0 {
                    Label("\(progress.deferred) items deferred — coverage is incomplete", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("No synchronization round started")
            }
            Text(state == .paused ? "Paused" : activity).foregroundStyle(.secondary)
        }
    }
}

enum ManagementDestination: String, CaseIterable {
    case overview = "Overview"
    case integrations = "Integrations"
    case clients = "Clients"
    case activity = "Activity"
    case approvals = "Approvals"

    var symbol: String {
        switch self {
        case .overview: "rectangle.grid.1x2"
        case .integrations: "puzzlepiece"
        case .clients: "desktopcomputer"
        case .activity: "clock"
        case .approvals: "checkmark.seal"
        }
    }
}

private extension IntegrationID {
    var displayName: String {
        switch self {
        case .mail: "Mail"
        case .calendar: "Calendar"
        case .notes: "Notes"
        case .things: "Things 3"
        case .obsidian: "Obsidian"
        case .reminders: "Reminders"
        }
    }
}

private extension AccessLevel {
    var indicator: (emoji: String, label: String) {
        switch self {
        case .read: ("📖", "Read only")
        case .readWrite: ("✏️", "Read and write")
        case .off: ("🚫", "No access")
        }
    }
}

private struct GrantControls: View {
    @Binding var grants: ClientGrants
    var body: some View {
        ForEach(IntegrationID.allCases, id: \.self) { integration in
            Picker(integration.displayName, selection: Binding(
                get: { grants[integration] }, set: { grants[integration] = $0 }
            )) {
                Text("Off").tag(AccessLevel.off)
                Text("Read").tag(AccessLevel.read)
                if integration != .obsidian { Text("Read and write").tag(AccessLevel.readWrite) }
            }
        }
        Toggle("Allow Mail send requests", isOn: $grants.mailSend)
            .disabled(!grants[.mail].allowsWrite)
    }
}
