import Foundation
import EventKit
import CryptoKit

public struct CalendarInfo: Codable, Sendable { public var id: String; public var title: String; public var writable: Bool }
public struct EventInfo: Codable, Sendable {
    public var id: String; public var calendarID: String; public var title: String; public var start: String; public var end: String
    public var occurrenceStart: String; public var timeZone: String; public var allDay: Bool; public var location: String; public var notes: String; public var recurring: Bool; public var version: String
}
public struct EventInput: Codable, Sendable {
    public var calendarID: String
    public var title: String
    public var start: String
    public var end: String
    public var timeZone: String
    public var allDay: Bool?
    public var location: String?
    public var notes: String?
    public var recurrence: Recurrence?
    public struct Recurrence: Codable, Sendable { public var frequency: String; public var interval: Int; public var count: Int? }
}
public protocol CalendarProviding: Sendable {
    func permission() async -> String
    func calendars() async throws -> [CalendarInfo]
    func events(start: String, end: String, calendarID: String?) async throws -> [EventInfo]
    func create(_ input: EventInput) async throws -> EventInfo
    func update(id: String, expectedVersion: String, input: EventInput, scope: String, occurrenceStart: String?) async throws -> EventInfo
}
public actor CalendarService: CalendarProviding {
    private let store = EKEventStore()
    public init() {}
    public func permission() -> String {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: "fullAccess"
        case .writeOnly: "writeOnly"
        case .notDetermined: "notDetermined"
        case .denied: "denied"
        case .restricted: "restricted"
        @unknown default: "unknown"
        }
    }
    public func requestAccess() async throws -> Bool { try await store.requestFullAccessToEvents() }
    private func check() throws {
        try DispatchAccess.check()
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { throw VorkursError.message("Grant Calendar access in Vorkurs Settings first") }
    }
    public func calendars() throws -> [CalendarInfo] {
        try check()
        return store.calendars(for: .event).map { CalendarInfo(id: $0.calendarIdentifier, title: $0.title, writable: $0.allowsContentModifications) }
    }
    public func events(start: String, end: String, calendarID: String?) throws -> [EventInfo] {
        try check()
        let from = try Self.date(start); let to = try Self.date(end)
        guard to > from, to.timeIntervalSince(from) <= 366 * 86400 else { throw VorkursError.message("Calendar range must be positive and at most one year") }
        var calendars: [EKCalendar]?
        if let calendarID {
            guard let calendar = store.calendar(withIdentifier: calendarID) else { throw VorkursError.message("Calendar not found") }
            calendars = [calendar]
        }
        let matches = store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: calendars))
        guard matches.count <= 1000 else { throw VorkursError.message("More than 1000 events; narrow the date range") }
        return matches.sorted { $0.startDate < $1.startDate }.map(snapshot)
    }
    public func create(_ input: EventInput) throws -> EventInfo {
        try check()
        let event = EKEvent(eventStore: store)
        try populate(event, input)
        try DispatchAccess.check()
        try store.save(event, span: .thisEvent, commit: true)
        return snapshot(event)
    }
    public func update(id: String, expectedVersion: String, input: EventInput, scope: String, occurrenceStart: String? = nil) throws -> EventInfo {
        try check()
        guard scope == "occurrence" || scope == "future", let found = store.event(withIdentifier: id) else { throw VorkursError.message("Event missing or invalid recurrence scope (occurrence/future)") }
        let event: EKEvent
        if found.hasRecurrenceRules {
            guard let occurrenceStart else { throw VorkursError.message("Recurring updates require occurrenceStart from the fetched event") }
            let date = try Self.date(occurrenceStart)
            let candidates = store.events(matching: store.predicateForEvents(withStart: date.addingTimeInterval(-1), end: date.addingTimeInterval(1), calendars: [found.calendar]))
            guard let occurrence = candidates.first(where: { $0.calendarItemIdentifier == found.calendarItemIdentifier && $0.startDate == date }) else { throw VorkursError.message("Occurrence changed or no longer exists") }
            event = occurrence
            if scope == "occurrence", input.recurrence != nil { throw VorkursError.message("Change recurrence using future scope, not a single occurrence") }
        } else { event = found }
        try Self.validateUpdate(expected: expectedVersion, current: snapshot(event).version, writable: event.calendar.allowsContentModifications, hasAttendees: !(event.attendees ?? []).isEmpty)
        let priorRules = event.recurrenceRules
        try populate(event, input)
        if input.recurrence == nil { event.recurrenceRules = priorRules }
        try DispatchAccess.check()
        try store.save(event, span: scope == "future" ? .futureEvents : .thisEvent, commit: true)
        return snapshot(event)
    }
    private func populate(_ event: EKEvent, _ input: EventInput) throws {
        guard let calendar = store.calendar(withIdentifier: input.calendarID), calendar.allowsContentModifications else { throw VorkursError.message("Calendar unavailable or read only") }
        let (start, end, zone) = try Self.validateInput(input)
        event.calendar = calendar; event.title = input.title; event.startDate = start; event.endDate = end
        event.timeZone = zone; event.isAllDay = input.allDay ?? false; event.location = input.location; event.notes = input.notes
        if let rule = input.recurrence {
            let frequency: EKRecurrenceFrequency
            switch rule.frequency { case "daily": frequency = .daily; case "weekly": frequency = .weekly; case "monthly": frequency = .monthly; case "yearly": frequency = .yearly; default: throw VorkursError.message("Unsupported recurrence frequency") }
            guard (1...365).contains(rule.interval), rule.count.map({ (1...1000).contains($0) }) ?? true else { throw VorkursError.message("Invalid recurrence interval/count") }
            event.recurrenceRules = [EKRecurrenceRule(recurrenceWith: frequency, interval: rule.interval, end: rule.count.map { EKRecurrenceEnd(occurrenceCount: $0) })]
        } else { event.recurrenceRules = nil }
    }
    static func validateInput(_ input: EventInput) throws -> (Date, Date, TimeZone) {
        guard let zone = TimeZone(identifier: input.timeZone), !input.title.isEmpty, input.title.count <= 4096 else { throw VorkursError.message("Valid title and IANA time zone required") }
        let start = try Self.date(input.start); let end = try Self.date(input.end)
        guard end > start else { throw VorkursError.message("Event end must be after start") }
        if input.allDay == true {
            var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
            guard cal.startOfDay(for: start) == start, cal.startOfDay(for: end) == end else { throw VorkursError.message("All-day start and exclusive end must be midnight in the selected time zone") }
        }
        if let rule = input.recurrence {
            guard ["daily", "weekly", "monthly", "yearly"].contains(rule.frequency), (1...365).contains(rule.interval), rule.count.map({ (1...1000).contains($0) }) ?? true else { throw VorkursError.message("Invalid recurrence rule") }
        }
        return (start, end, zone)
    }
    static func validateUpdate(expected: String, current: String, writable: Bool, hasAttendees: Bool) throws {
        guard expected == current else { throw VorkursError.message("Event changed; fetch it again before updating") }
        guard writable else { throw VorkursError.message("Calendar is read only") }
        guard !hasAttendees else { throw VorkursError.message("Vorkurs only updates personal events without attendees") }
    }
    private static func recurrenceSignature(_ rules: [EKRecurrenceRule]?) -> String {
        (rules ?? []).map { rule in
            let weekdays = rule.daysOfTheWeek?.map { "\($0.dayOfTheWeek.rawValue):\($0.weekNumber)" }.joined(separator: ",") ?? ""
            let numbers = [rule.daysOfTheMonth, rule.monthsOfTheYear, rule.weeksOfTheYear, rule.daysOfTheYear, rule.setPositions].map { ($0 ?? []).map(\.stringValue).joined(separator: ",") }.joined(separator: ";")
            return [String(rule.frequency.rawValue), String(rule.interval), String(rule.firstDayOfTheWeek), weekdays, numbers, rule.recurrenceEnd?.endDate.map(Self.iso) ?? "", String(rule.recurrenceEnd?.occurrenceCount ?? 0)].joined(separator: "|")
        }.joined(separator: "\n")
    }
    private func snapshot(_ event: EKEvent) -> EventInfo {
        let start = Self.iso(event.startDate); let end = Self.iso(event.endDate)
        let signature = [event.calendarItemIdentifier, event.calendar.calendarIdentifier, event.title ?? "", start, end, event.notes ?? "", event.location ?? "", event.timeZone?.identifier ?? "", String(event.isAllDay), event.lastModifiedDate.map(Self.iso) ?? "", Self.recurrenceSignature(event.recurrenceRules)].joined(separator: "\u{0}")
        let version = SHA256.hash(data: Data(signature.utf8)).map { String(format: "%02x", $0) }.joined()
        return EventInfo(id: event.eventIdentifier ?? event.calendarItemIdentifier, calendarID: event.calendar.calendarIdentifier, title: event.title ?? "", start: start, end: end, occurrenceStart: start, timeZone: event.timeZone?.identifier ?? TimeZone.current.identifier, allDay: event.isAllDay, location: event.location ?? "", notes: event.notes ?? "", recurring: event.hasRecurrenceRules, version: version)
    }
    static func date(_ string: String) throws -> Date {
        let format = ISO8601DateFormatter()
        guard string.contains("T"), string.hasSuffix("Z") || string.dropFirst(10).contains("+") || string.dropFirst(10).contains("-") else { throw VorkursError.message("ISO 8601 date with explicit UTC offset required") }
        if let date = format.date(from: string) { return date }
        format.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        guard let date = format.date(from: string) else { throw VorkursError.message("Invalid ISO 8601 date") }
        return date
    }
    static func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
}
