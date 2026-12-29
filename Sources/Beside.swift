import Foundation

/// Asks the small mod inside a Claude session to arrange the window: only a session on screen may ask the app for that.
/// The questions are lines in `requests.jsonl`; each answer is a file named after its question.
@MainActor final class HelperLine {
    enum Verb: String { case split, close, layout }
    enum Answer: Equatable { case done(String), noHelper, refused(String) }

    nonisolated static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/bara-sesiuni")
    private let requests: URL
    private let answers: URL
    /// The bar is moving something: the helpers then look more often for a while.
    var isBusy: () -> Bool = { false }
    private var waiting: [(name: String, line: Data)] = []

    init(folder: URL = HelperLine.folder) {
        requests = folder.appendingPathComponent("requests.jsonl")
        answers = folder.appendingPathComponent("answers")
        try? FileManager.default.createDirectory(at: answers, withIntermediateDirectories: true)
        sweep(olderThan: 0)
    }

    /// `host` is the session that must ask, by the app's own id; "*" is whichever is there, for the layout only.
    /// `cli` is the older name of a session: a helper that started before an update still goes by it.
    func ask(_ verb: Verb, host: String, cli: String = "", id: String? = nil, patience: Double, isWanted: () -> Bool = { true }) async -> Answer {
        let name = UUID().uuidString.lowercased()
        let start = Date()
        let end = start.addingTimeInterval(patience)
        var line: [String: Any] = ["name": name, "host": host, "asker": cli, "verb": verb.rawValue,
                                   "at": Int(start.timeIntervalSince1970 * 1000), "until": Int(end.timeIntervalSince1970 * 1000)]
        line["id"] = id
        if isBusy() { line["soon"] = true }
        guard let data = try? JSONSerialization.data(withJSONObject: line) else { return .noHelper }
        waiting.append((name, data))
        guard write() else { waiting.removeAll { $0.name == name }; return .noHelper }
        let file = answers.appendingPathComponent("\(name).json")
        defer {
            // Out of the file too, so that a session that wakes up later does not act on it.
            waiting.removeAll { $0.name == name }
            if verb != .layout { _ = write() }
            try? FileManager.default.removeItem(at: file)
        }
        var isTaken = false
        // The app gives its own window ten seconds.
        while Date() < (isTaken ? start.addingTimeInterval(max(patience, 12)) : end) {
            try? await Task.sleep(for: .milliseconds(15))
            if Task.isCancelled { return .refused("cancelled") }
            // Taken back, unless a session is at it already.
            if !isTaken, !isWanted() { return .noHelper }
            guard let json = (try? Data(contentsOf: file)).flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any] else { continue }
            isTaken = true
            guard json["isDone"] as? Bool == true else { continue }
            if let error = json["error"] as? String { return .refused(error) }
            return .done(json["text"] as? String ?? "")
        }
        return isTaken ? .refused("no answer") : .noHelper
    }

    /// All open questions stay in the file, so that one never wipes another out.
    private func write() -> Bool {
        let text = waiting.reduce(Data()) { $0 + $1.line + Data("\n".utf8) }
        return (try? text.write(to: requests, options: .atomic)) != nil
    }

    /// Answers nobody waits for any more.
    func sweep(olderThan age: Double) {
        let files = (try? FileManager.default.contentsOfDirectory(at: answers, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files {
            let stamp = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if Date().timeIntervalSince(stamp) >= age { try? FileManager.default.removeItem(at: file) }
        }
    }
}
