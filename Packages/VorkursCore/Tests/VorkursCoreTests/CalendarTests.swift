import Foundation
import Testing
@testable import VorkursCore
@Test func dateParsingRequiresOffsetAndHandlesDST() throws {
    #expect(throws: VorkursError.self) { try CalendarService.date("2026-03-29T02:30:00") }
    let before = try CalendarService.date("2026-03-29T01:30:00+01:00")
    let after = try CalendarService.date("2026-03-29T03:30:00+02:00")
    #expect(after.timeIntervalSince(before) == 3600)
    let midnight = try CalendarService.date("2026-03-29T00:00:00+01:00")
    let next = try CalendarService.date("2026-03-30T00:00:00+02:00")
    #expect(next.timeIntervalSince(midnight) == 23 * 3600)
}
@Test func compositionRejectsHeaderInjection() {
    #expect(throws: VorkursError.self) { try MailComposition(accountID:"a",to:["x@example.test\nBcc: other@example.test"],subject:"Hello",body:"Body").validate() }
    #expect(throws: VorkursError.self) { try MailComposition(accountID:"a",to:["x@example.test"],subject:"Hello\r\nInjected: yes",body:"Body").validate() }
}
@Test func calendarValidationRejectsInvalidAllDayAndRecurrence() throws {
    var input = EventInput(calendarID: "fixture", title: "Workshop", start: "2026-03-29T00:00:00+01:00", end: "2026-03-30T00:00:00+02:00", timeZone: "Europe/Berlin", allDay: true)
    let (start, end, _) = try CalendarService.validateInput(input)
    #expect(end.timeIntervalSince(start) == 23 * 3600)
    input.start = "2026-03-29T12:00:00+02:00"
    #expect(throws: VorkursError.self) { try CalendarService.validateInput(input) }
    input.allDay = false
    input.recurrence = .init(frequency: "weekly", interval: 1, count: 0)
    #expect(throws: VorkursError.self) { try CalendarService.validateInput(input) }
    input.recurrence = .init(frequency: "weekly", interval: 1, count: 3)
    _ = try CalendarService.validateInput(input)
    #expect(throws: VorkursError.self) { try CalendarService.validateUpdate(expected: "old", current: "new", writable: true, hasAttendees: false) }
    #expect(throws: VorkursError.self) { try CalendarService.validateUpdate(expected: "same", current: "same", writable: false, hasAttendees: false) }
    #expect(throws: VorkursError.self) { try CalendarService.validateUpdate(expected: "same", current: "same", writable: true, hasAttendees: true) }
}
