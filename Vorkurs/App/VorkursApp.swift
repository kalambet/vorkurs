import SwiftUI
import Darwin
import ServiceManagement
import VorkursCore
import VorkursArrivalInbox

@main
struct VorkursApp: App {
    @NSApplicationDelegateAdaptor(VorkursDelegate.self) private var delegate
    @State private var model: AppModel
    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        VorkursDelegate.shutdown = { await model.shutdown() }
    }
    var body: some Scene {
        MenuBarExtra {
            VorkursMenu(model: model)
        } label: {
            Image(model.serviceState == .stopped || model.serviceState == .failed ? "VorkursStatusStopped" : "VorkursStatus")
                .renderingMode(.template)
                .accessibilityLabel("Vorkurs — \(model.status)")
                .help("Vorkurs — \(model.status)")
        }
        Window("Vorkurs", id: "management") {
            ManagementView(model: model)
                .frame(minWidth: 720, minHeight: 600)
                .background(VorkursWindowPresence(presenter: .management).allowsHitTesting(false))
        }
            .defaultSize(width: 900, height: 620)
    }
}
/// Keep the management window in the Dock and application switcher until it closes.
private struct VorkursWindowPresence: NSViewRepresentable {
    let presenter: WindowPresenter
    func makeNSView(context: Context) -> PresenceView {
        let view = PresenceView()
        view.presenter = presenter
        return view
    }
    func updateNSView(_ nsView: PresenceView, context: Context) {}

    final class PresenceView: NSView {
        var presenter: WindowPresenter?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            presenter?.register(window)
            NotificationCenter.default.addObserver(self, selector: #selector(windowOpened), name: NSWindow.didBecomeKeyNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(windowClosed), name: NSWindow.willCloseNotification, object: window)
            if window.isVisible || window.isMiniaturized {
                NSApplication.shared.setActivationPolicy(.regular)
            }
        }
        @objc private func windowOpened(_ notification: Notification) {
            if let window = notification.object as? NSWindow { presenter?.register(window) }
            NSApplication.shared.setActivationPolicy(.regular)
        }
        @objc private func windowClosed(_ notification: Notification) {
            if let window = notification.object as? NSWindow { presenter?.closed(window) }
        }
    }
}

@MainActor
private final class WindowPresenter {
    static let management = WindowPresenter()
    var hasSheet: Bool { window?.attachedSheet != nil }
    private weak var window: NSWindow?
    private var pending = false

    func register(_ window: NSWindow) {
        self.window = window
        if pending {
            pending = false
            // Avoid reentering SwiftUI attachment/key notification delivery.
            Task { @MainActor [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                self.bringForward(window)
            }
        }
    }
    func closed(_ window: NSWindow) {
        guard self.window === window else { return }
        self.window = nil
        pending = false
        NSApplication.shared.setActivationPolicy(.accessory)
    }
    func show(open: @escaping @MainActor () -> Void) {
        // Let the status menu dismiss before requesting window focus.
        DispatchQueue.main.async {
            let app = NSApplication.shared
            app.setActivationPolicy(.regular)
            if app.isHidden { app.unhideWithoutActivation() }
            if let window = self.window {
                self.bringForward(window)
            } else {
                self.pending = true
                open()
            }
            guard !app.isActive else { return }
            // Opening the running bundle asks macOS to bring it to the foreground.
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.addsToRecentItems = false
            configuration.allowsRunningApplicationSubstitution = false
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
        }
    }
    private func bringForward(_ window: NSWindow) {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        window.attachedSheet?.makeKeyAndOrderFront(nil)
    }
}

struct VorkursMenu: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Text(model.status)
        Button("Open Vorkurs") {
            WindowPresenter.management.show { openWindow(id: "management") }
        }
        if !model.pending.isEmpty {
            Button("Review approvals (\(model.pending.count))") {
                if WindowPresenter.management.hasSheet { model.pendingDestination = .approvals }
                else { model.destination = .approvals }
                WindowPresenter.management.show { openWindow(id: "management") }
            }
        }
        Button(model.serviceState.actionTitle) { Task { await model.toggleService() } }
            .disabled(model.serviceTransition || model.serviceState.isTransitioning)
            .help("Stopping the service also pauses synchronization.")
        Divider()
        Button("Quit Vorkurs") { VorkursDelegate.current?.requestShutdown() }.keyboardShortcut("q")
    }
}
@MainActor
final class VorkursDelegate: NSObject, NSApplicationDelegate {
    static var shutdown: (@MainActor () async -> Void)?
    static weak var current: VorkursDelegate?
    private var signals: [DispatchSourceSignal] = []
    private var cleanup: Task<Void, Never>?
    private var shutdownComplete = false
    private var replyPending = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.current = self
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.requestShutdown() }
            }
            source.resume(); signals.append(source)
        }
    }
    func requestShutdown() {
        guard cleanup == nil else { return }
        cleanup = Task {
            await Self.shutdown?()
            shutdownComplete = true
            if replyPending { NSApplication.shared.reply(toApplicationShouldTerminate: true) }
            else { NSApplication.shared.terminate(nil) }
        }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if shutdownComplete { return .terminateNow }
        replyPending = true
        requestShutdown()
        return .terminateLater
    }
}
@MainActor @Observable
final class AppModel {
    var status = "Starting"
    var serviceState: ServiceLifecycle = .stopped
    var serviceTransition = false
    var syncTransition = false
    var syncRunState: SyncRunState = .paused
    var syncProgress: SyncProgress?
    var busyActions: Set<String> = []
    var syncActionTitle: String {
        if syncTransition { return syncRunState == .pausing ? "Pausing…" : "Resuming…" }
        return syncRunState.isActive ? "Pause sync" : "Resume sync"
    }
    func beginAction(_ action: String) -> Bool {
        guard !busyActions.contains(action) else { return false }
        busyActions.insert(action); return true
    }
    func toggleService() async {
        if serviceState == .running { await stop() } else { await start() }
    }
    func toggleSync() async {
        if syncRunState.isActive { await pauseIndex() } else { await resumeIndex() }
    }
    var clients: [ClientCredential] = []
    var token = ""
    var clientName = "My Mac"
    var newClientGrants = ClientGrants()
    var newClientIssue = ""
    var loginIssue = ""
    var approvalError = ""
    var destination: ManagementDestination? = .overview
    var pendingDestination: ManagementDestination?
    var error = ""
    var coverage: ArchiveStatus?
    var indexState = "Paused"
    var calendarPermission = "Not requested"
    var pending: [PreparedMessage] = []
    var selected: PreparedMessage?
    var probeStatus = "Not run"
    var arrivalStorageStatus = "Not checked"
    var arrivalStatus: ArrivalInboxStatus?
    var arrivalSyncStatus: ArrivalSyncStatus?
    private var arrivalImporter: ArrivalImporter?
    var arrivalExtensionVersion: String? {
        guard let plugins = Bundle.main.builtInPlugInsURL,
              let bundle = Bundle(url: plugins.appendingPathComponent("VorkursMailArrivalExtension.appex")) else { return nil }
        return bundle.infoDictionary?["CFBundleVersion"] as? String
    }
    var arrivalCheckStatus = "Waiting for a MailKit arrival"
    private var arrivalInbox: ArrivalInbox?
    private var lastArrivalRefresh: TimeInterval = 0
    private var lastArrivalReport: Data?

    var purgePreview: PurgePreview?
    var showingPurge = false
    var backupURL: URL?
    var loginEnabled = SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval
    var loginNeedsApproval = SMAppService.mainApp.status == .requiresApproval
    var calendarPermissionLabel: String {
        switch calendarPermission {
        case "fullAccess": "Full access"
        case "notDetermined": "Not requested"
        case "denied": "Not allowed"
        case "restricted": "Restricted by system policy"
        case "writeOnly": "Write-only access"
        default: calendarPermission
        }
    }
    let credentials = CredentialStore()
    let mail: MailAutomation
    let workerLimit: Int
    let calendar = CalendarService()
    let reminders = RemindersService()
    let automation = NativeAppAutomation()
    let obsidian = ObsidianVault()
    var obsidianFolder = UserDefaults.standard.url(forKey: "obsidianVaultFolder")
    var obsidianIssue = ""
    let switches = IntegrationSwitches()
    var remindersEnabled = UserDefaults.standard.bool(forKey: "integration-reminders-enabled")
    var remindersPermission = "Not checked"
    var remindersIssue = ""
    var automationEnabled = Set([IntegrationID.notes, .things].filter { UserDefaults.standard.bool(forKey: "integration-\($0.rawValue)-enabled") })
    var automationCheckedAt: [IntegrationID: Date] = [:]
    var automationIssues: [IntegrationID: String] = [:]
    var activity: [ClientActivityEvent] = []
    var lastClientRequests: [String: Date] = [:]
    var activityWarning: String?
    var store: ArchiveStore?
    var index: IngestCoordinator?
    var server: VorkursHTTPServer?
    private var applicationLock: ApplicationLock?
    private var credentialsReady = false
    private var refreshTask: Task<Void, Never>?
    private var shuttingDown = false
    init() {
        let requestedLimit = UserDefaults.standard.object(forKey: "mailWorkerLimit") as? Int ?? 2
        workerLimit = min(2, max(1, requestedLimit))
        mail = MailAutomation(maximumConcurrentOperations: workerLimit)
        // Preserve the indexing preference from the prototype identifier, but
        // recheck Mail permission/probe under the new signing identity.
        if UserDefaults.standard.object(forKey: "indexEnabled") == nil,
           let enabled = UserDefaults.standard.persistentDomain(forName: "com.kalambet.vorkurs")?["indexEnabled"] as? Bool {
            UserDefaults.standard.set(enabled, forKey: "indexEnabled")
        }
        Task { await start()
            guard !shuttingDown, credentialsReady, store != nil else { return }
            refreshTask = Task { [weak self] in
                while !Task.isCancelled {
                    await self?.refresh()
                    do { try await Task.sleep(for: .seconds(1)) } catch { break }
                }
            }
            if CommandLine.arguments.contains("--arrival-check") { await checkArrival() }; if CommandLine.arguments.contains("--calendar-check") { await calendarProbe() }; if CommandLine.arguments.contains("--native-check") { await probe() }; if CommandLine.arguments.contains("--start-index") { await resumeIndex() };
            if CommandLine.arguments.contains("--index-trial") {
                await resumeIndex()
                do { try await Task.sleep(for: .seconds(120)) } catch {}
                await pauseIndex()
                if let store {
                    try? await JSONEncoder().encode(store.arrivalSyncStatus()).write(to: ArchiveStore.defaultDirectory.appendingPathComponent("arrival-trial-result.json"), options: .atomic)
                }
            }; if CommandLine.arguments.contains("--network-check") { await networkProbe() } } }
    func checkArrival() async {
        guard syncRunState == .paused, !syncTransition, !serviceTransition, beginAction("arrival-check") else { return }
        defer { busyActions.remove("arrival-check") }
        arrivalCheckStatus = "Checking arrival metadata…"
        do {
            let captured = try arrivalInbox?.pending(limit: 1).first?.envelope
            let staged = try await store?.stagedArrivalForProbe()
            guard let hint = captured ?? staged else {
                throw VorkursError.message("No captured arrival yet. Enable Vorkurs Arrivals in Mail Settings → Extensions, then wait for new mail.")
            }
            let report = try await ArrivalProbe.run(mail: mail, hint: hint)
            try JSONEncoder().encode(report).write(to: ArchiveStore.defaultDirectory.appendingPathComponent("arrival-probe.json"), options: .atomic)
            try? FileManager.default.removeItem(at: ArchiveStore.defaultDirectory.appendingPathComponent("arrival-probe-error.txt"))
            arrivalCheckStatus = "\(report.outcome) · \(report.lookupOperations) lookups · 0 body reads"
        } catch {
            arrivalCheckStatus = error.localizedDescription
            try? Data(error.localizedDescription.utf8).write(to: ArchiveStore.defaultDirectory.appendingPathComponent("arrival-probe-error.txt"), options: .atomic)
        }
        await refresh()
    }
    func networkProbe() async {
        do {
            try await Task.sleep(for: .seconds(2))
            let report = try await ConnectionProbe.run(credentials: credentials, checkArchive: CommandLine.arguments.contains("--archive-check"), checkCalendar: CommandLine.arguments.contains("--calendar-check"))
            try JSONEncoder().encode(report).write(to: ArchiveStore.defaultDirectory.appendingPathComponent("network-probe.json"), options: .atomic)
            try? FileManager.default.removeItem(at: ArchiveStore.defaultDirectory.appendingPathComponent("network-error.txt"))
        } catch { self.error = error.localizedDescription; try? Data(error.localizedDescription.utf8).write(to: ArchiveStore.defaultDirectory.appendingPathComponent("network-error.txt")) }
    }
    func start() async {
        guard !shuttingDown, !serviceTransition, serviceState != .running else { return }
        serviceTransition = true; serviceState = .starting
        defer { serviceTransition = false }
        do {
            if applicationLock == nil { applicationLock = try ApplicationLock(directory: ArchiveStore.defaultDirectory) }
            try await credentials.load()
            guard !shuttingDown else { return }
            await switches.setEnabled(remindersEnabled, for: .reminders)
            if let folder = obsidianFolder {
                do {
                    try await obsidian.selectFolder(folder)
                    await switches.setEnabled(true, for: .obsidian)
                } catch {
                    obsidianIssue = error.localizedDescription
                }
            }
            for integration in automationEnabled { await switches.setEnabled(true, for: integration) }
            credentialsReady = true
            if arrivalInbox == nil {
                do { arrivalInbox = try ArrivalInbox.sharedContainer(); arrivalStorageStatus = "Available" }
                catch { arrivalStorageStatus = error.localizedDescription }
            }
            if server == nil {
                let archive = try ArchiveStore(directory: ArchiveStore.defaultDirectory)
                try await archive.recoverOperations()
                guard !shuttingDown else { return }
                let index = IngestCoordinator(store: archive, mail: mail, maximumConcurrentOperations: workerLimit)
                let service = ToolService(store: archive, mail: mail, calendar: calendar, index: index,
                    arrivalInbox: arrivalInbox, arrivalStorage: arrivalStorageStatus, arrivalExtensionVersion: arrivalExtensionVersion,
                    reminders: reminders, automation: automation, switches: switches, credentials: credentials, obsidian: obsidian)
                if let arrivalInbox { arrivalImporter = ArrivalImporter(inbox: arrivalInbox, store: archive) }
                self.store = archive; self.index = index
                server = VorkursHTTPServer(credentials: credentials, tools: ToolCatalog.all, switches: switches, onDenied: { principal, integration in
                    await archive.recordDeniedRequest(principal: principal, integration: integration)
                }) { name, args, client in
                    try await service.call(name, arguments: args, client: client)
                }
            }
            await server?.start()
            guard !shuttingDown else { await server?.stop(); return }
            await refresh()
            if !shuttingDown && UserDefaults.standard.bool(forKey: "indexEnabled") && UserDefaults.standard.bool(forKey: "probePassed") { await index?.start() }
        } catch { self.error = error.localizedDescription; status = "Needs attention"; serviceState = .failed }
    }
    func shutdown() async {
        shuttingDown = true
        refreshTask?.cancel()
        await stop()
    }
    func stop() async {
        guard !serviceTransition || shuttingDown else { return }
        serviceTransition = true; serviceState = .stopping
        defer { serviceTransition = false }
        await index?.stop(); await server?.stop(); status = "Stopped"; serviceState = .stopped
        await refresh()
    }
    func refresh() async {
        if ProcessInfo.processInfo.systemUptime - lastArrivalRefresh >= 2 {
            lastArrivalRefresh = ProcessInfo.processInfo.systemUptime
            do {
                if let arrivalInbox {
                    try await arrivalImporter?.drain()
                    arrivalStatus = try arrivalInbox.status()
                    arrivalStorageStatus = "Available"
                    if let arrivalStatus {
                        let data = try JSONEncoder().encode(arrivalStatus)
                        if data != lastArrivalReport {
                            try data.write(to: ArchiveStore.defaultDirectory.appendingPathComponent("arrival-status.json"), options: .atomic)
                            lastArrivalReport = data
                        }
                    }
                }
            } catch { arrivalStorageStatus = error.localizedDescription }
        }
        if let server { status = await server.state; serviceState = await server.lifecycleState }
        clients = await credentials.list(); calendarPermission = await calendar.permission()
        remindersPermission = await reminders.permission()
        if let index { indexState = await index.state; syncRunState = await index.runState }
        do { coverage = try await store?.status(); syncProgress = try await store?.syncProgress(); arrivalSyncStatus = try await store?.arrivalSyncStatus(); pending = try await store?.pendingSends() ?? [] }
        catch { self.error = error.localizedDescription }
        if destination == .activity || destination == .overview || destination == .clients {
            do {
                if destination == .activity { activity = try await store?.clientActivity() ?? [] }
                lastClientRequests = try await store?.clientLastRequests() ?? [:]
                activityWarning = await store?.clientActivityWarning()
            } catch { activityWarning = "Recent client activity is unavailable." }
        }
    }
    func createClient() async {
        guard token.isEmpty, beginAction("credential") else { return }
        defer { busyActions.remove("credential") }
        guard credentialsReady else { newClientIssue = "Complete startup before creating a credential."; return }
        newClientIssue = ""
        do { token = try await credentials.create(name: clientName, grants: newClientGrants); await refresh() }
        catch { newClientIssue = error.localizedDescription }
    }

    func setRemindersEnabled(_ enabled: Bool) async {
        guard remindersEnabled != enabled else { return }
        await switches.setEnabled(enabled, for: .reminders)
        remindersEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "integration-reminders-enabled")
        await server?.invalidate(principals: Set(clients.filter { $0.grants[.reminders].allowsRead }.map(\.id)))
    }

    func grantRemindersAccess() async {
        guard beginAction("reminders-access") else { return }
        defer { busyActions.remove("reminders-access") }
        do {
            remindersIssue = try await reminders.requestAccess() ? "" : "Reminders access was declined."
        } catch { remindersIssue = error.localizedDescription }
        remindersPermission = await reminders.permission()
    }

    func selectObsidianFolder(_ folder: URL?) async {
        guard beginAction("obsidian-folder") else { return }
        defer { busyActions.remove("obsidian-folder") }
        do {
            try await obsidian.selectFolder(folder)
            await switches.setEnabled(folder != nil, for: .obsidian)
            UserDefaults.standard.set(folder, forKey: "obsidianVaultFolder")
            obsidianFolder = folder
            obsidianIssue = ""
        } catch {
            obsidianIssue = error.localizedDescription
        }
    }

    func setAutomationEnabled(_ enabled: Bool, for integration: IntegrationID) async {
        guard integration == .notes || integration == .things else { return }
        await switches.setEnabled(enabled, for: integration)
        if enabled { automationEnabled.insert(integration) } else { automationEnabled.remove(integration) }
        UserDefaults.standard.set(enabled, forKey: "integration-\(integration.rawValue)-enabled")
        await server?.invalidate(principals: Set(clients.filter { $0.grants[integration].allowsRead }.map(\.id)))
    }

    func checkAutomation(_ integration: IntegrationID) async {
        let action = "check-\(integration.rawValue)"
        guard beginAction(action) else { return }
        defer { busyActions.remove(action) }
        do {
            try await automation.check(integration)
            automationCheckedAt[integration] = .now
            automationIssues[integration] = nil
        } catch { automationIssues[integration] = error.localizedDescription }
    }
    func updateClient(id: String, name: String, grants: ClientGrants) async throws {
        guard credentialsReady else { throw VorkursError.message("Complete startup before editing a client.") }
        let key = "client-" + id
        guard beginAction(key) else { throw VorkursError.message("This client is already being updated.") }
        defer { busyActions.remove(key) }
        let permissionChanged = try await credentials.update(id: id, name: name, grants: grants)
        if permissionChanged { await server?.invalidate(principal: id) }
        await refresh()
    }
    func revoke(_ id: String) async {
        guard beginAction("client-" + id) else { return }
        defer { busyActions.remove("client-" + id) }
        do {
            try await credentials.revoke(id: id)
            await server?.invalidate(principal: id)
            try? await store?.forgetClientLastRequest(id)
            await refresh()
        }
        catch { self.error = error.localizedDescription }
    }
    func calendarProbe() async {
        do {
            guard try await calendar.requestAccess() else { throw VorkursError.message("Calendar access was not granted") }
            let calendars = try await calendar.calendars()
            let formatter = ISO8601DateFormatter()
            let now = Date()
            let events = try await calendar.events(start: formatter.string(from: now), end: formatter.string(from: now.addingTimeInterval(7 * 86400)), calendarID: nil)
            let report = ["calendars": calendars.count, "writableCalendars": calendars.filter(\.writable).count, "eventsNextSevenDays": events.count]
            try JSONEncoder().encode(report).write(to: ArchiveStore.defaultDirectory.appendingPathComponent("calendar-probe.json"), options: .atomic)
            try? FileManager.default.removeItem(at: ArchiveStore.defaultDirectory.appendingPathComponent("calendar-error.txt"))
            await refresh()
        } catch { self.error = error.localizedDescription; try? Data(error.localizedDescription.utf8).write(to: ArchiveStore.defaultDirectory.appendingPathComponent("calendar-error.txt"), options: .atomic) }
    }
    func calendarAccess() async {
        guard beginAction("calendar") else { return }
        defer { busyActions.remove("calendar") }
        do { _ = try await calendar.requestAccess(); await refresh() }
        catch { self.error = error.localizedDescription }
    }
    func probe() async {
        guard !syncRunState.isActive, !syncTransition, beginAction("probe") else { return }
        defer { busyActions.remove("probe") }
        UserDefaults.standard.set(false, forKey: "probePassed")
        probeStatus = "Reading bounded Mail sample…"
        let permission = MailPermission.status(prompt: true)
        guard permission == 0 else { error = "Mail automation permission status: \(permission)"; probeStatus = error; try? Data(error.utf8).write(to: ArchiveStore.defaultDirectory.appendingPathComponent("probe-error.txt")); return }
        do {
            guard let box = try await store?.probeMailbox() else {
                throw VorkursError.message("No known nonempty mailbox is available for a one-message check.")
            }
            let progressURL = ArchiveStore.defaultDirectory.appendingPathComponent("probe-progress.txt")
            let report = try await NativeProbe.run(mail: mail, mailbox: box) { stage in
                try? Data(stage.utf8).write(to: progressURL, options: .atomic)
            }
            let directory = ArchiveStore.defaultDirectory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(report).write(to: directory.appendingPathComponent("probe.json"), options: .atomic)
            probeStatus = "1 message checked — metadata and body accessible"
            self.error = ""
            UserDefaults.standard.set(true, forKey: "probePassed")
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("probe-error.txt"))
        } catch {
            self.error = error.localizedDescription; probeStatus = "Probe failed"
            try? Data(error.localizedDescription.utf8).write(to: ArchiveStore.defaultDirectory.appendingPathComponent("probe-error.txt"), options: .atomic)
        }
    }
    func resumeIndex() async {
        guard !shuttingDown, !syncTransition, busyActions.isDisjoint(with: ["probe", "arrival-check", "purge", "retry", "rebuild"]), serviceState == .running else { return }
        guard UserDefaults.standard.bool(forKey: "probePassed") else { error = "Run the one-message Mail access check first."; return }
        syncTransition = true
        defer { syncTransition = false }
        UserDefaults.standard.set(true, forKey: "indexEnabled"); await index?.start()
        await refresh()
    }
    func pauseIndex() async {
        guard !syncTransition else { return }
        syncTransition = true; syncRunState = .pausing
        defer { syncTransition = false }
        UserDefaults.standard.set(false, forKey: "indexEnabled"); await index?.stop()
        await refresh()
    }
    func retryBodies() async {
        guard syncRunState == .paused, !syncTransition, beginAction("retry") else { return }
        defer { busyActions.remove("retry") }
        do { try await store?.retryBodies(); await refresh() } catch { self.error = error.localizedDescription }
    }
    func rebuild() async {
        guard syncRunState == .paused, !syncTransition, beginAction("rebuild") else { return }
        defer { busyActions.remove("rebuild") }
        do { try await store?.rebuild() } catch { self.error = error.localizedDescription }
    }
    func approve(_ message: PreparedMessage) async {
        guard beginAction("approval") else { return }
        defer { busyActions.remove("approval") }
        do {
            guard let store else { throw VorkursError.message("The archive is unavailable.") }
            guard await credentials.client(id: message.principal)?.grants.allowsMailSend == true else {
                throw VorkursError.message("This client no longer has permission to send mail.")
            }
            try await store.approveSend(id: message.id)
            approvalError = ""
            selected = nil
            await refresh()
        } catch { approvalError = error.localizedDescription }
    }
    func deny(_ message: PreparedMessage) async {
        guard beginAction("approval") else { return }
        defer { busyActions.remove("approval") }
        do { try await store?.denySend(id: message.id); selected = nil; await refresh() }
        catch { self.error = error.localizedDescription }
    }
    func createBackup() async {
        guard beginAction("backup") else { return }
        defer { busyActions.remove("backup") }
        do { backupURL = try await store?.backup() }
        catch { self.error = error.localizedDescription }
    }
    func previewPurge() async {
        guard syncRunState == .paused, !syncTransition, beginAction("purge") else { return }
        defer { busyActions.remove("purge") }
        do { purgePreview = try await store?.previewPurge(); showingPurge = true }
        catch { self.error = error.localizedDescription }
    }
    func purge() async {
        guard syncRunState == .paused, !syncTransition, beginAction("purge") else { return }
        defer { busyActions.remove("purge") }
        guard let preview = purgePreview else { return }
        do { try await store?.purge(preview); purgePreview = nil; await refresh() }
        catch { self.error = error.localizedDescription }
    }
    func login(_ value: Bool) {
        do {
            if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginEnabled = SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval
            loginNeedsApproval = SMAppService.mainApp.status == .requiresApproval
            loginIssue = ""
        } catch { loginIssue = error.localizedDescription }
    }
}
