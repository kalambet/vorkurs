import Foundation
import Darwin

public actor ObsidianVault {
    private static let maximumNoteBytes = 1_048_576
    private var folder: URL?

    public init() {}

    public func selectFolder(_ url: URL?) throws {
        guard let url else {
            folder = nil
            return
        }
        guard url.isFileURL, let path = realpath(url.path, nil) else {
            throw VorkursError.message("Could not resolve the selected Obsidian folder.")
        }
        defer { free(path) }
        let resolved = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        _ = try Self.openFolder(resolved)
        folder = resolved
    }

    struct Note: Encodable, Sendable {
        let path: String
        let text: String
        let nextOffset: Int?
    }

    struct Page: Encodable, Sendable {
        let paths: [String]
        let nextCursor: String?
        let skippedUnreadableNotes: Bool
    }

    func read(path: String, offset: Int, limit: Int) throws -> Note {
        let (_, root) = try selectedFolder()
        guard offset >= 0, (1...32_000).contains(limit) else {
            throw VorkursError.message("Use a nonnegative offset and a limit between 1 and 32000.")
        }
        let text = try noteText(path, root: root)
        guard offset <= text.count else { throw VorkursError.message("Offset exceeds note length.") }
        let page = text.dropFirst(offset).prefix(limit)
        let end = offset + page.count
        return Note(path: path, text: String(page), nextOffset: end < text.count ? end : nil)
    }

    func list(query: String? = nil, cursor: String?, limit: Int) throws -> Page {
        let (url, root) = try selectedFolder()
        guard (1...100).contains(limit) else { throw VorkursError.message("Use a limit between 1 and 100.") }
        let search = query?.trimmingCharacters(in: .whitespacesAndNewlines)
        if search?.isEmpty == true { throw VorkursError.message("Enter a search query.") }
        guard let entries = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { throw VorkursError.message("Could not list the selected Obsidian folder.") }
        var paths: [String] = []
        for case let file as URL in entries {
            try Task.checkCancellation()
            guard file.pathExtension.lowercased() == "md",
                  let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink == false else { continue }
            let components = file.pathComponents
            guard components.starts(with: url.pathComponents) else { continue }
            let path = components.dropFirst(url.pathComponents.count).joined(separator: "/")
            if cursor.map({ path > $0 }) ?? true { paths.append(path) }
        }
        var matches: [String] = []
        var skipped = false
        for path in paths.sorted() {
            try Task.checkCancellation()
            if let search, !path.localizedStandardContains(search) {
                guard let text = try? noteText(path, root: root) else {
                    skipped = true
                    continue
                }
                guard text.localizedStandardContains(search) else { continue }
            }
            if matches.count == limit {
                return Page(paths: matches, nextCursor: matches.last, skippedUnreadableNotes: skipped)
            }
            matches.append(path)
        }
        return Page(paths: matches, nextCursor: nil, skippedUnreadableNotes: skipped)
    }

    private func selectedFolder() throws -> (URL, FileHandle) {
        guard let folder else { throw VorkursError.message("Choose an Obsidian vault folder in Vorkurs.") }
        return (folder, try Self.openFolder(folder))
    }

    private static func openFolder(_ url: URL) throws -> FileHandle {
        guard url.isFileURL else { throw VorkursError.message("Choose a local Obsidian folder.") }
        let descriptor = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw VorkursError.message("Could not open the selected Obsidian folder.") }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    private func noteText(_ path: String, root: FileHandle) throws -> String {
        let components = path.components(separatedBy: "/")
        guard !path.utf8.contains(0), (path as NSString).pathExtension.lowercased() == "md",
              components.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }),
              let filename = components.last else {
            throw VorkursError.message("Use a visible Markdown path relative to the selected vault.")
        }
        // Open relative to directory descriptors so a link swap cannot redirect a read.
        var directory = root
        for component in components.dropLast() {
            let descriptor = openat(directory.fileDescriptor, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard descriptor >= 0 else { throw VorkursError.message("Could not open that vault note.") }
            directory = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        }
        let descriptor = openat(directory.fileDescriptor, filename, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw VorkursError.message("Could not open that vault note.") }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            throw VorkursError.message("The vault note must be a regular file.")
        }
        guard info.st_size <= Self.maximumNoteBytes,
              let data = try? handle.read(upToCount: Self.maximumNoteBytes + 1) ?? Data(),
              data.count <= Self.maximumNoteBytes, let text = String(data: data, encoding: .utf8) else {
            throw VorkursError.message("The note must be readable UTF-8 Markdown of at most 1 MiB.")
        }
        return text
    }
}
