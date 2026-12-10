import CryptoKit
import EventKit
import Foundation

public actor RemindersService {
    private let store = EKEventStore()
    private var fetches: [UUID: Any] = [:]

    public init() {}

    public func permission() -> String {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: "fullAccess"
        case .writeOnly: "writeOnly"
        case .notDetermined: "notDetermined"
        case .denied: "denied"
        case .restricted: "restricted"
        @unknown default: "unknown"
        }
    }

    public func requestAccess() async throws -> Bool {
        try await store.requestFullAccessToReminders()
    }

    func lists() throws -> [ReminderListInfo] {
        try requireAccess()
        return store.calendars(for: .reminder).map {
            ReminderListInfo(id: $0.calendarIdentifier, name: $0.title,
                             source: $0.source.title, writable: $0.allowsContentModifications)
        }
    }

    func get(_ id: String) throws -> ReminderItem { Self.snapshot(try reminder(id)) }

    func validateDestination(_ id: String) throws {
        try requireAccess()
        _ = try writableList(id)
    }

    func validateUpdate(_ id: String, version: String) throws {
        let currentStore = EKEventStore()
        try validateUpdate(try reminder(id, in: currentStore), version: version, in: currentStore)
    }

    func create(listID: String, patch: ReminderPatch) throws -> ReminderItem {
        try requireAccess()
        try patch.validate(isCreate: true)
        let calendar = try writableList(listID)
        let item = EKReminder(eventStore: store)
        item.calendar = calendar
        try apply(patch, to: item)
        try DispatchAccess.check()
        try store.save(item, commit: true)
        return Self.snapshot(item)
    }

    func update(_ id: String, version: String, patch: ReminderPatch) throws -> ReminderItem {
        let currentStore = EKEventStore()
        let item = try reminder(id, in: currentStore)
        try validateUpdate(item, version: version, in: currentStore)
        try patch.validate(isCreate: false)
        try apply(patch, to: item)
        try DispatchAccess.check()
        try currentStore.save(item, commit: true)
        return Self.snapshot(item)
    }

    func search(_ query: ReminderQuery) async throws -> ReminderPage {
        try requireAccess()
        let limit = query.limit ?? 25
        guard (1...100).contains(limit), (1...8).contains(query.listIDs.count),
              Set(query.listIDs).count == query.listIDs.count, (query.query?.count ?? 0) <= 500 else {
            throw VorkursError.message("Choose 1–8 distinct lists and a limit between 1 and 100.")
        }
        let calendars = try query.listIDs.map {
            guard let calendar = store.calendar(withIdentifier: $0), calendar.allowedEntityTypes.contains(.reminder) else {
                throw VorkursError.message("One of the requested reminder lists is unavailable.")
            }
            return calendar
        }
        let predicate: NSPredicate
        let state = query.state ?? .open
        if state != .open, query.dueAfter != nil || query.dueBefore != nil {
            throw VorkursError.message("Due date searches require open reminders.")
        }
        if state != .completed, query.completedAfter != nil || query.completedBefore != nil {
            throw VorkursError.message("Completion date searches require completed reminders.")
        }
        switch state {
        case .open:
            let range = try Self.range(query.dueAfter, query.dueBefore)
            predicate = store.predicateForIncompleteReminders(withDueDateStarting: range.0, ending: range.1, calendars: calendars)
        case .completed:
            let range = try Self.range(query.completedAfter, query.completedBefore)
            predicate = store.predicateForCompletedReminders(withCompletionDateStarting: range.0, ending: range.1, calendars: calendars)
        case .all:
            predicate = store.predicateForReminders(in: calendars)
        }

        let id = UUID(), fetch = ReminderFetch(), needle = query.query ?? ""
        let timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            if fetch.finish(.timeout) { await self?.cancel(id) }
        }
        defer {
            timeout.cancel()
            fetches[id] = nil
        }
        let outcome = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard fetch.install(continuation) else { return }
                fetches[id] = store.fetchReminders(matching: predicate) { reminders in
                    Self.complete(fetch, reminders: reminders, needle: needle, limit: limit)
                }
            }
        } onCancel: { [weak self] in
            if fetch.finish(.cancelled) { Task { await self?.cancel(id) } }
        }
        switch outcome {
        case .timeout, .cancelled: cancel(id)
        default: break
        }
        try requireAccess()
        return try outcome.value()
    }

    private func cancel(_ id: UUID) {
        if let token = fetches.removeValue(forKey: id) { store.cancelFetchRequest(token) }
    }

    private static func range(_ after: String?, _ before: String?) throws -> (Date?, Date?) {
        let first = try after.map(CalendarService.date)
        let last = try before.map(CalendarService.date)
        if let first, let last, first >= last { throw VorkursError.message("Date bounds must be increasing.") }
        return (first, last)
    }

    private static func complete(_ fetch: ReminderFetch, reminders: [EKReminder]?, needle: String, limit: Int) {
        guard let reminders else { fetch.finish(.unavailable); return }
        var matches = 0
        var results: [ReminderItem] = []
        for reminder in reminders where needle.isEmpty || reminder.title.localizedCaseInsensitiveContains(needle)
            || (reminder.notes?.localizedCaseInsensitiveContains(needle) ?? false) {
            matches += 1
            if results.count < limit { results.append(snapshot(reminder)) }
        }
        fetch.finish(.delivered(ReminderPage(items: results, matchedCount: matches, truncated: matches > limit)))
    }

    private func requireAccess() throws {
        try DispatchAccess.check()
        guard permission() == "fullAccess" else {
            throw VorkursError.message("Grant Reminders access in Vorkurs first.")
        }
    }

    private func writableList(_ id: String, in currentStore: EKEventStore? = nil) throws -> EKCalendar {
        guard let calendar = (currentStore ?? store).calendar(withIdentifier: id),
              calendar.allowedEntityTypes.contains(.reminder), calendar.allowsContentModifications else {
            throw VorkursError.message("The reminder list is unavailable or read-only.")
        }
        return calendar
    }

    private func reminder(_ id: String, in currentStore: EKEventStore? = nil) throws -> EKReminder {
        try requireAccess()
        guard let item = (currentStore ?? store).calendarItem(withIdentifier: id) as? EKReminder else {
            throw VorkursError.message("Reminder not found. Fetch it again by searching its list.")
        }
        return item
    }

    private func validateUpdate(_ item: EKReminder, version: String, in currentStore: EKEventStore) throws {
        _ = try writableList(item.calendar.calendarIdentifier, in: currentStore)
        guard !item.hasRecurrenceRules else { throw VorkursError.message("Recurring reminders cannot be edited.") }
        guard Self.snapshot(item).version == version else {
            throw VorkursError.message("The reminder changed. Fetch its current version before editing.")
        }
    }

    private func apply(_ patch: ReminderPatch, to reminder: EKReminder) throws {
        if let title = patch.title { reminder.title = title }
        if let notes = patch.notes { reminder.notes = notes }
        if let url = patch.url { reminder.url = URL(string: url) }
        if let priority = patch.priority { reminder.priority = priority }
        if let start = patch.start { reminder.startDateComponents = try start.components() }
        if let due = patch.due { reminder.dueDateComponents = try due.components() }
        if let completed = patch.completed, completed != reminder.isCompleted { reminder.isCompleted = completed }
        for field in patch.clearFields ?? [] {
            switch field {
            case .notes: reminder.notes = nil
            case .url: reminder.url = nil
            case .start: reminder.startDateComponents = nil
            case .due: reminder.dueDateComponents = nil
            }
        }
    }

    private static func snapshot(_ reminder: EKReminder) -> ReminderItem {
        var item = ReminderItem(id: reminder.calendarItemIdentifier, listID: reminder.calendar.calendarIdentifier,
                                title: reminder.title, notes: reminder.notes, url: reminder.url?.absoluteString,
                                priority: reminder.priority, start: ReminderDate(reminder.startDateComponents),
                                due: ReminderDate(reminder.dueDateComponents), completed: reminder.isCompleted,
                                completedAt: reminder.completionDate, modifiedAt: reminder.lastModifiedDate,
                                recurring: reminder.hasRecurrenceRules)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if let data = try? encoder.encode(item) {
            item.version = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        return item
    }
}
