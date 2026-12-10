import Foundation

struct ReminderDate: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case date, floating, zoned }
    let kind: Kind
    let day: String
    let hour: Int?
    let minute: Int?
    let second: Int?
    let timeZone: String?
    let offsetSeconds: Int?

    init(kind: Kind, day: String, hour: Int? = nil, minute: Int? = nil, second: Int? = nil,
         timeZone: String? = nil, offsetSeconds: Int? = nil) {
        self.kind = kind
        self.day = day
        self.hour = hour
        self.minute = minute
        self.second = second
        self.timeZone = timeZone
        self.offsetSeconds = offsetSeconds
    }

    init?(_ source: DateComponents?) {
        guard let source, let year = source.year, let month = source.month, let day = source.day else { return nil }
        let zone = source.timeZone
        self.init(
            kind: source.hour == nil && source.minute == nil && source.second == nil ? .date : (zone == nil ? .floating : .zoned),
            day: String(format: "%04d-%02d-%02d", year, month, day),
            hour: source.hour, minute: source.minute, second: source.second,
            timeZone: zone?.identifier,
            offsetSeconds: zone.flatMap { zone in
                source.hour == nil ? nil : source.date.map { zone.secondsFromGMT(for: $0) }
            }
        )
    }

    func components() throws -> DateComponents {
        let digits = Array(day.utf8)
        guard digits.count == 10, digits[4] == 45, digits[7] == 45,
              digits.enumerated().allSatisfy({ [4, 7].contains($0.offset) || (48...57).contains($0.element) }),
              let year = Int(day.prefix(4)), let month = Int(day.dropFirst(5).prefix(2)), let dayOfMonth = Int(day.suffix(2)),
              year >= 1 else { throw VorkursError.message("Use a Gregorian day in YYYY-MM-DD format.") }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(secondsFromGMT: 0)!
        let dateOnly = DateComponents(year: year, month: month, day: dayOfMonth)
        guard dateOnly.isValidDate(in: gregorian) else { throw VorkursError.message("Invalid Gregorian day.") }

        var result = DateComponents(calendar: gregorian, year: year, month: month, day: dayOfMonth)
        switch kind {
        case .date:
            guard hour == nil, minute == nil, second == nil, timeZone == nil, offsetSeconds == nil else {
                throw VorkursError.message("A date-only reminder takes only a day.")
            }
        case .floating, .zoned:
            guard let hour, (0...23).contains(hour), let minute, (0...59).contains(minute), (0...59).contains(second ?? 0) else {
                throw VorkursError.message("A timed reminder requires a valid hour and minute.")
            }
            result.hour = hour
            result.minute = minute
            result.second = second ?? 0
            if kind == .floating {
                guard timeZone == nil, offsetSeconds == nil else {
                    throw VorkursError.message("A floating time has no timezone or UTC offset.")
                }
            } else {
                guard let timeZone, let zone = TimeZone(identifier: timeZone), let offsetSeconds,
                      (-64_800...64_800).contains(offsetSeconds),
                      let naiveDate = gregorian.date(from: result) else {
                    throw VorkursError.message("A zoned time requires an IANA timezone and its UTC offset in seconds.")
                }
                let instant = naiveDate.addingTimeInterval(-Double(offsetSeconds))
                guard zone.secondsFromGMT(for: instant) == offsetSeconds else {
                    throw VorkursError.message("The time or offset does not exist in that timezone.")
                }
                result.timeZone = zone
                gregorian.timeZone = zone
                result.calendar = gregorian
                guard gregorian.date(from: result) == instant else {
                    throw VorkursError.message("EventKit cannot preserve that occurrence of the repeated local time. Choose an unambiguous time.")
                }
            }
        }
        // DateComponents.timeZone remains nil for floating and date-only input.
        return result
    }
}

struct ReminderListInfo: Codable, Sendable {
    let id: String
    let name: String
    let source: String
    let writable: Bool
}

struct ReminderItem: Codable, Sendable {
    let id: String
    let listID: String
    let title: String
    let notes: String?
    let url: String?
    let priority: Int
    let start: ReminderDate?
    let due: ReminderDate?
    let completed: Bool
    let completedAt: Date?
    let modifiedAt: Date?
    let recurring: Bool
    var version: String?
}

struct ReminderPage: Codable, Sendable {
    let items: [ReminderItem]
    let matchedCount: Int
    let truncated: Bool
}

struct ReminderPatch: Codable, Sendable {
    enum ClearField: String, Codable, Sendable { case notes, url, start, due }
    var title: String?
    var notes: String?
    var url: String?
    var priority: Int?
    var start: ReminderDate?
    var due: ReminderDate?
    var completed: Bool?
    var clearFields: [ClearField]?

    func validate(isCreate: Bool) throws {
        if let title {
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  title.count <= 4_096 else { throw VorkursError.message("Use a title between 1 and 4,096 characters.") }
        } else if isCreate { throw VorkursError.message("A title is required.") }
        guard (notes?.count ?? 0) <= 64_000, (0...9).contains(priority ?? 0) else {
            throw VorkursError.message("Use at most 64,000 notes characters and a priority from 0 to 9.")
        }
        if let url {
            guard url.utf8.count <= 4_096, let parsed = URL(string: url),
                  let scheme = parsed.scheme?.lowercased(), ["https", "http"].contains(scheme),
                  parsed.host != nil else { throw VorkursError.message("Use an HTTP or HTTPS URL.") }
        }
        guard start?.kind != .zoned, due?.kind != .zoned else {
            throw VorkursError.message("Use a date or floating time for this reminder. EventKit can drop the submitted timezone.")
        }
        _ = try start?.components()
        _ = try due?.components()
        let clearing = Set(clearFields ?? [])
        guard clearing.count == (clearFields?.count ?? 0),
              !(clearing.contains(.notes) && notes != nil),
              !(clearing.contains(.url) && url != nil),
              !(clearing.contains(.start) && start != nil),
              !(clearing.contains(.due) && due != nil),
              !(isCreate && (!clearing.isEmpty || completed != nil)) else {
            throw VorkursError.message("A field cannot be cleared and set in the same request.")
        }
    }

    func matches(_ item: ReminderItem) -> Bool {
        if let title, title != item.title { return false }
        if let notes, notes != (item.notes ?? "") { return false }
        if let url, URL(string: url)?.absoluteString != item.url { return false }
        if let priority, priority != item.priority { return false }
        if let completed, completed != item.completed { return false }
        if let start, !Self.matches(start, actual: item.start) { return false }
        if let due, !Self.matches(due, actual: item.due) { return false }
        return (clearFields ?? []).allSatisfy { field in
            switch field {
            case .notes: (item.notes ?? "").isEmpty
            case .url: item.url == nil
            case .start: item.start == nil
            case .due: item.due == nil
            }
        }
    }

    private static func matches(_ requested: ReminderDate, actual: ReminderDate?) -> Bool {
        guard let actual, requested.kind == actual.kind, requested.day == actual.day else { return false }
        if requested.kind == .date { return true }
        return requested.hour == actual.hour && requested.minute == actual.minute &&
            (requested.second ?? 0) == (actual.second ?? 0)
    }
}

struct ReminderQuery: Codable, Sendable {
    enum State: String, Codable, Sendable { case open, completed, all }
    let listIDs: [String]
    var state: State?
    var query: String?
    var dueAfter: String?
    var dueBefore: String?
    var completedAfter: String?
    var completedBefore: String?
    var limit: Int?
}
