import Foundation
import AppKit

struct MessageHit: Identifiable, Decodable {
    var id: Int
    var date: String
    var contact: String
    var message: String

    private enum CodingKeys: String, CodingKey {
        case date = "Date"
        case contact = "Contact"
        case message = "Message"
    }

    init(id: Int, date: String, contact: String, message: String) {
        self.id = id
        self.date = date
        self.contact = contact
        self.message = message
    }

    init(from decoder: Decoder) throws {
        let row = try decoder.container(keyedBy: CodingKeys.self)
        id = 0
        date = try row.decodeIfPresent(String.self, forKey: .date) ?? ""
        contact = try row.decodeIfPresent(String.self, forKey: .contact) ?? ""
        message = try row.decodeIfPresent(String.self, forKey: .message) ?? ""
    }
}

struct AttachmentHit: Identifiable, Decodable, Hashable {
    var id: Int
    var sizeMB: Double
    var type: String
    var filename: String
    var filePath: String
    var date: String

    private enum CodingKeys: String, CodingKey {
        case sizeMB = "Size_MB"
        case type = "Type"
        case filename = "Filename"
        case filePath = "FilePath"
        case date = "Date"
    }

    init(from decoder: Decoder) throws {
        let row = try decoder.container(keyedBy: CodingKeys.self)
        id = 0
        sizeMB = try row.decodeIfPresent(Double.self, forKey: .sizeMB) ?? 0
        type = try row.decodeIfPresent(String.self, forKey: .type) ?? ""
        filename = try row.decodeIfPresent(String.self, forKey: .filename) ?? ""
        filePath = try row.decodeIfPresent(String.self, forKey: .filePath) ?? ""
        date = try row.decodeIfPresent(String.self, forKey: .date) ?? ""
    }
}

enum MessagesStore {
    static let tenMB = 10_485_760
    static let fiftyMB = 52_428_800

    static let databaseURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Messages/chat.db")

    static let exportURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Desktop/messages_search.txt")

    static func search(keyword: String) throws -> [MessageHit] {
        var rows: [MessageHit] = try decode(json(searchSQL(keyword)))
        for index in rows.indices { rows[index].id = index }
        return rows
    }

    /// Same column export as the Terminal command, then open the text file.
    static func exportSearch(keyword: String) throws -> URL {
        let text = try run(searchSQL(keyword), json: false)
        try text.write(to: exportURL, atomically: true, encoding: .utf8)
        NSWorkspace.shared.open(exportURL)
        return exportURL
    }

    static func largeAttachments(minBytes: Int) throws -> [AttachmentHit] {
        var rows: [AttachmentHit] = try decode(json(largeSQL(minBytes)))
        for index in rows.indices { rows[index].id = index }
        return rows
    }

    /// Moves attachment files to the Trash. The message rows stay in chat.db.
    static func trashAttachments(_ rows: [AttachmentHit]) throws -> TrashResult {
        var seen = Set<String>()
        var urls: [URL] = []
        var skipped = 0
        for row in rows {
            guard let url = attachmentFile(row.filePath) else {
                skipped += 1
                continue
            }
            if seen.insert(url.path).inserted {
                urls.append(url)
            }
        }
        var moved = 0
        var bytes = 0
        for url in urls {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            moved += 1
            bytes += size
        }
        return TrashResult(moved: moved, bytes: bytes, skipped: skipped)
    }

    static func reveal(_ row: AttachmentHit) {
        guard let url = attachmentFile(row.filePath) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func fileURL(_ row: AttachmentHit) -> URL? {
        attachmentFile(row.filePath)
    }

    static func openSystemSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!
        NSWorkspace.shared.open(url)
    }

    private static func searchSQL(_ keyword: String) -> String {
        let escaped = keyword.replacingOccurrences(of: "'", with: "''")
        return """
        SELECT
        datetime(message.date/1000000000 + 978307200,'unixepoch','localtime') AS Date,
        handle.id AS Contact,
        message.text AS Message
        FROM message
        LEFT JOIN handle ON message.handle_id = handle.ROWID
        WHERE message.text LIKE '%\(escaped)%' COLLATE NOCASE
        ORDER BY message.date DESC;
        """
    }

    private static func largeSQL(_ minBytes: Int) -> String {
        let bytes = max(minBytes, 1)
        return """
        SELECT
        ROUND(a.total_bytes / 1048576.0, 2) AS Size_MB,
        a.mime_type AS Type,
        a.transfer_name AS Filename,
        a.filename AS FilePath,
        datetime(m.date/1000000000 + 978307200,'unixepoch','localtime') AS Date
        FROM attachment a
        JOIN message_attachment_join maj ON maj.attachment_id = a.ROWID
        JOIN message m ON m.ROWID = maj.message_id
        WHERE a.total_bytes > \(bytes)
        ORDER BY a.total_bytes DESC;
        """
    }

    private static func json<T: Decodable>(_ sql: String) throws -> [T] {
        let output = try run(sql, json: true).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !output.isEmpty else { return [] }
        return try JSONDecoder().decode([T].self, from: Data(output.utf8))
    }

    private static func decode<T>(_ rows: [T]) -> [T] { rows }

    private static func run(_ sql: String, json: Bool) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        var arguments = ["-readonly", "-ifexists", "-batch", "-noinit"]
        if json {
            arguments.append("-json")
        } else {
            arguments.append(contentsOf: ["-header", "-column"])
        }
        arguments.append(contentsOf: [databaseURL.path, sql])
        process.arguments = arguments
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        let out = String(data: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let err = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard process.terminationStatus == 0 else {
            let lowered = err.lowercased()
            if lowered.contains("authorization") || lowered.contains("permission") || lowered.contains("unable to open") || lowered.contains("operation not permitted") {
                throw StoreError.needsSettings
            }
            let message = err.trimmingCharacters(in: .whitespacesAndNewlines)
            throw StoreError.failed(message.isEmpty ? "The query did not finish." : message)
        }
        return out
    }

    /// Only a real file inside this Mac's Messages attachments folder can be trashed.
    private static func attachmentFile(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let rooted: String
        if expanded.hasPrefix("/") {
            rooted = expanded
        } else {
            rooted = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(expanded)
                .path
        }
        let url = URL(fileURLWithPath: rooted).standardizedFileURL
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Messages/Attachments", isDirectory: true)
            .standardizedFileURL
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard url.path.hasPrefix(rootPath) else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return nil
        }
        return url
    }
}

struct TrashResult {
    var moved: Int
    var bytes: Int
    var skipped: Int
}

enum StoreError: LocalizedError {
    case needsSettings
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .needsSettings:
            return "macOS blocked ~/Library/Messages/chat.db. System Settings is open so you can check the switch for iMSG Cleaner."
        case .failed(let message):
            return message
        }
    }
}
