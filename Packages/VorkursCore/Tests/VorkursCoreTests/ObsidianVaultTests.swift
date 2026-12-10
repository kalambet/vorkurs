import Foundation
import Testing
@testable import VorkursCore

@Test func obsidianReadsOnlyFromTheSelectedVault() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let first = root.appendingPathComponent("First")
    let second = root.appendingPathComponent("Second")
    let nested = first.appendingPathComponent("Nested")
    let hidden = first.appendingPathComponent(".obsidian")
    try files.createDirectory(at: nested, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    try files.createDirectory(at: second, withIntermediateDirectories: true)
    try files.createDirectory(at: hidden, withIntermediateDirectories: true)
    try Data("Hello 👋".utf8).write(to: nested.appendingPathComponent("Note.md"))
    try Data("Other content".utf8).write(to: first.appendingPathComponent("Other.md"))
    try Data("Hidden".utf8).write(to: hidden.appendingPathComponent("Hidden.md"))
    try Data("Secret".utf8).write(to: second.appendingPathComponent("Secret.md"))
    try files.createSymbolicLink(at: first.appendingPathComponent("External"), withDestinationURL: second)
    try files.createSymbolicLink(at: first.appendingPathComponent("Link.md"),
                                 withDestinationURL: second.appendingPathComponent("Secret.md"))

    let vault = ObsidianVault()
    try await vault.selectFolder(first)
    let page = try await vault.list(cursor: nil, limit: 1)
    #expect(page.paths == ["Nested/Note.md"])
    #expect(page.nextCursor == "Nested/Note.md")
    #expect(try await vault.list(cursor: page.nextCursor, limit: 1).paths == ["Other.md"])
    #expect(try await vault.list(query: "hello", cursor: nil, limit: 10).paths == ["Nested/Note.md"])
    #expect(try await vault.read(path: "Nested/Note.md", offset: 0, limit: 6).nextOffset == 6)
    #expect(try await vault.read(path: "Nested/Note.md", offset: 6, limit: 1).text == "👋")

    for path in ["../Second/Secret.md", ".obsidian/Hidden.md", "External/Secret.md", "Link.md"] {
        await #expect(throws: VorkursError.self) {
            try await vault.read(path: path, offset: 0, limit: 10)
        }
    }

    try await vault.selectFolder(second)
    #expect(try await vault.list(cursor: nil, limit: 10).paths == ["Secret.md"])
    try await vault.selectFolder(nil)
    await #expect(throws: VorkursError.self) {
        try await vault.list(cursor: nil, limit: 10)
    }
}
