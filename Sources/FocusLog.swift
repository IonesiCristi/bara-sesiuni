import Foundation

/// Follows the one line the Claude app writes to its log each time the person goes to another session.
/// It says so at once, while the session files come seconds later. Only the session's id is read; the rest is skipped.
final class FocusLog {
    /// `id` is nil on a new session or another page.
    struct Focus: Equatable { var id: String?; var at: Date }

    private let file: URL
    private var handle: FileHandle?
    private var number: UInt64 = 0
    private var rest = Data()
    private(set) var last: Focus?
    private static let mark = Data("LocalSessions.setFocusedSession: sessionId=".utf8)

    init(file: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Claude/main.log")) {
        self.file = file
    }

    /// The newest focus written since the last look, if any.
    func look() -> Focus? {
        guard let facts = try? FileManager.default.attributesOfItem(atPath: file.path) else { return nil }
        let (inode, size) = (facts[.systemFileNumber] as? UInt64 ?? 0, facts[.size] as? UInt64 ?? 0)
        let isFirst = handle == nil && number == 0
        if handle == nil || inode != number {
            handle = try? FileHandle(forReadingFrom: file)
            number = inode
            rest = Data()
            // At the start only what comes next counts; a log begun anew is read whole.
            if isFirst { _ = try? handle?.seekToEnd() }
        }
        guard let handle, let at = try? handle.offset() else { return nil }
        if size < at { try? handle.seek(toOffset: 0); rest = Data() }
        guard size != at, let more = try? handle.read(upToCount: 2_000_000), !more.isEmpty else { return nil }
        let text = rest + more
        let end = text.lastIndex(of: 10).map { text.index(after: $0) } ?? text.startIndex
        rest = Data(text[end...].suffix(4000))
        guard let found = FocusLog.newest(in: Data(text[..<end])) else { return nil }
        last = Focus(id: found, at: Date())
        return last
    }

    /// Outer nil: no such line. Inner nil: no session has the focus.
    static func newest(in text: Data) -> String?? {
        guard let at = text.range(of: mark, options: .backwards) else { return nil }
        let id = String(decoding: text[at.upperBound...].prefix { $0 > 32 }, as: UTF8.self)
        return .some(Session.isSafe(id) ? id : nil)
    }
}
