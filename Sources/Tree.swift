import Foundation

/// A file or a folder of the explorer. A folder knows what is in it once it was opened.
final class Node: NSObject {
    var path: String
    var name: String
    let isFolder: Bool
    weak var parent: Node?
    var children: [Node]?
    var isReading = false
    /// Where a link leads: the system names that place when something changes in it.
    var real: String?

    init(_ path: String, isFolder: Bool, parent: Node?) {
        self.path = path
        name = (path as NSString).lastPathComponent
        self.isFolder = isFolder
        self.parent = parent
    }
}

struct Entry: Equatable, Sendable { var name: String; var isFolder: Bool }

enum Listing {
    /// What an editor hides too.
    static let hidden: Set<String> = [".git", ".svn", ".hg", "CVS", ".DS_Store", "Thumbs.db"]

    /// Folders first, then files; numbers by their size: «2» before «10».
    static func isBefore(_ a: Entry, _ b: Entry) -> Bool {
        if a.isFolder != b.isFolder { return a.isFolder }
        let order = a.name.localizedStandardCompare(b.name)
        return order == .orderedSame ? a.name < b.name : order == .orderedAscending
    }

    static func of(_ folder: String) throws -> [Entry] {
        // Without this a link to a folder shows nothing.
        let url = URL(fileURLWithPath: folder, isDirectory: true).resolvingSymlinksInPath()
        return try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]).compactMap { one in
            let name = one.lastPathComponent
            guard !hidden.contains(name) else { return nil }
            let facts = try? one.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            var isFolder = facts?.isDirectory ?? false
            if facts?.isSymbolicLink == true {
                var found: ObjCBool = false
                isFolder = FileManager.default.fileExists(atPath: one.path, isDirectory: &found) && found.boolValue
            }
            return Entry(name: name, isFolder: isFolder)
        }.sorted(by: isBefore)
    }

    /// The nodes for `entries`; those that are still there stay the same, with all that is open below them.
    static func merged(_ old: [Node]?, _ entries: [Entry], under parent: Node) -> [Node] {
        let known = Dictionary((old ?? []).map { ("\($0.isFolder) \($0.name)", $0) }, uniquingKeysWith: { $1 })
        return entries.map { known["\($0.isFolder) \($0.name)"] ?? Node(parent.path == "/" ? "/\($0.name)" : "\(parent.path)/\($0.name)", isFolder: $0.isFolder, parent: parent) }
    }

    /// The place as the system itself names it, with no link on the way.
    static func real(_ path: String) -> String {
        guard let found = realpath(path, nil) else { return path }
        defer { free(found) }
        return String(cString: found)
    }

    /// Whether two names, which differ by capitals at most, lead to one file. On some disks they are two files.
    static func isSame(_ a: String, _ b: String) -> Bool {
        var (x, y) = (stat(), stat())
        return a.compare(b, options: .caseInsensitive) == .orderedSame && lstat(a, &x) == 0 && lstat(b, &y) == 0 && x.st_ino == y.st_ino && x.st_dev == y.st_dev
    }

    /// Nil when a file or folder may have this name in `folder`.
    static func objection(_ name: String, in folder: String, old: String? = nil) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Scrie un nume" }
        if name.hasPrefix("/") || name.contains(":") || name.contains("\0") || name.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) { return "Numele nu e bun" }
        if name.utf8.count > 250 { return "Numele e prea lung" }
        // Only the size of the letters is another one: that is the same file.
        if let old, isSame("\(folder)/\(old)", "\(folder)/\(name)") { return nil }
        var facts = stat()
        return lstat("\(folder)/\(name)", &facts) == 0 ? "«\(name)» există deja" : nil
    }
}

/// Tells when something changes below a folder.
final class Watch {
    private var stream: FSEventStreamRef?
    private let run: ([String], Bool) -> Void

    /// `run` gets the folders where something changed, and whether some may be missing from the list.
    init(_ path: String, _ run: @escaping ([String], Bool) -> Void) {
        self.run = run
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let call: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            let me = Unmanaged<Watch>.fromOpaque(info!).takeUnretainedValue()
            let all = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
            let isPart = (0..<count).contains { flags[$0] & UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged) != 0 }
            me.run(all.map { $0.count > 1 && $0.hasSuffix("/") ? String($0.dropLast()) : $0 }, isPart)
        }
        stream = FSEventStreamCreate(nil, call, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2,
                                     UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}

/// What git says of the files: for the colours only. It writes nothing.
enum Git {
    /// The letter for each path that is not as in the last commit.
    typealias Marks = [String: Character]

    private static let tool = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/Library/Developer/CommandLineTools/usr/bin/git", "/Applications/Xcode.app/Contents/Developer/usr/bin/git"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    /// The repositories to ask: the one around the folder, and those right in it or in a folder that is open.
    static func repositories(_ root: String, open: [String]) -> [String] {
        let files = FileManager.default
        func has(_ folder: String) -> Bool { files.fileExists(atPath: folder + "/.git") }
        var all: [String] = [], up = root
        while up.count > 1 { if has(up) { all.append(up); break }; up = (up as NSString).deletingLastPathComponent }
        // In the home folder a look into each folder would make the Mac ask for one permission after another.
        guard root != NSHomeDirectory(), root != "/" else { return Array((all + open.filter(has)).prefix(24)) }
        let near = (try? files.contentsOfDirectory(atPath: root))?.map { root + "/" + $0 } ?? []
        for one in near + open where !all.contains(one) && has(one) { all.append(one) }
        return Array(all.prefix(24))
    }

    static func marks(_ repository: String) -> Marks {
        // A repository that names its own programs for its files gets no colours: a look must not start them.
        guard let own = ask(repository, ["config", "--show-scope", "--name-only", "--get-regexp", "^filter\\."]),
              !String(decoding: own.data, as: UTF8.self).split(separator: "\n").contains(where: { $0.hasPrefix("local") || $0.hasPrefix("worktree") }) else { return [:] }
        guard let said = ask(repository, ["status", "--porcelain=v1", "-z", "--untracked-files=normal", "--ignore-submodules=all"]), said.isDone else { return [:] }
        return read(said.data, repository)
    }

    /// Nil when git is not there or does not start.
    private static func ask(_ repository: String, _ words: [String]) -> (data: Data, isDone: Bool)? {
        guard let tool else { return nil }
        let run = Process(), out = Pipe()
        run.executableURL = URL(fileURLWithPath: tool)
        // No locks, no helper programs that a repository may name, and nothing from the network.
        run.arguments = ["--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-C", repository] + words
        run.environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "GIT_TERMINAL_PROMPT": "0", "GIT_NO_LAZY_FETCH": "1", "LC_ALL": "C"]
        run.standardOutput = out
        run.standardError = FileHandle.nullDevice
        run.standardInput = FileHandle.nullDevice
        guard (try? run.run()) != nil else { return nil }
        let stop = DispatchWorkItem { if run.isRunning { run.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: stop)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        run.waitUntilExit()
        stop.cancel()
        return (data, run.terminationStatus == 0)
    }

    static func read(_ data: Data, _ repository: String) -> Marks {
        var marks: Marks = [:], isOld = false
        for part in data.split(separator: 0) {
            // After a renamed file comes its old name.
            if isOld { isOld = false; continue }
            guard part.count > 3, let line = String(data: part, encoding: .utf8) else { continue }
            let (x, y) = (line.first!, line.dropFirst().first!)
            isOld = x == "R" || x == "C"
            var path = repository + "/" + line.dropFirst(3)
            if path.hasSuffix("/") { path.removeLast() }
            marks[path] = x == "?" ? "U" : x == "U" || y == "U" || x == "A" && y == "A" || x == "D" && y == "D" ? "!" : y == "D" || x == "D" ? "D" : x == "A" ? "A" : x == "R" ? "R" : "M"
        }
        return marks
    }

    /// The folders with something changed below them.
    static func folders(_ marks: Marks, below root: String) -> Set<String> {
        var all = Set<String>()
        for path in marks.keys {
            var up = (path as NSString).deletingLastPathComponent
            while up.count > root.count, all.insert(up).inserted { up = (up as NSString).deletingLastPathComponent }
        }
        return all
    }
}
