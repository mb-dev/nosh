import CryptoKit
import Foundation
import Observation

/// Every restaurant file, kept whole on the phone, and its sync with the Mac.
///
/// A file needs syncing when its hash differs from the one last agreed with
/// the server, so nothing is lost if the app is killed at any point.
@MainActor @Observable
public final class Vault {
    public enum SyncState: Equatable { case notConnected, idle, syncing, failed(SyncError) }

    public private(set) var places: [Place] = []
    public private(set) var syncState: SyncState = .notConnected
    public private(set) var lastSync: Date?
    public private(set) var pendingChanges = 0

    private struct Entry { var data: Data; var sha: String }

    private struct Record: Codable {
        var vaultID: String?
        var lastSync: Date?
        /// The hash each file had when phone and server last agreed.
        var agreed: [String: String] = [:]
        /// Hashes sent but not confirmed, in case the reply was lost.
        var sent: [String: String] = [:]
    }

    private let root: URL
    private var entries: [String: Entry] = [:]
    private var record = Record()
    private var server: (any SyncServer)?
    private var running: Task<Void, Never>?
    private var wantsAnother = false

    public init(folder: URL) {
        root = folder
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: recordURL), let saved = try? JSONDecoder().decode(Record.self, from: data) { record = saved }
        lastSync = record.lastSync
        let folderPath = files.resolvingSymlinksInPath().path + "/"
        for case let url as URL in FileManager.default.enumerator(at: files, includingPropertiesForKeys: nil) ?? .init() {
            let path = String(url.resolvingSymlinksInPath().path.dropFirst(folderPath.count))
            if Self.isRestaurant(path), let data = try? Data(contentsOf: url) { entries[path] = Entry(data: data, sha: Self.hash(data)) }
        }
        refresh()
    }

    private var files: URL { root.appending(path: "files", directoryHint: .isDirectory) }
    private var base: URL { root.appending(path: "base", directoryHint: .isDirectory) }
    private var recordURL: URL { root.appending(path: "sync.json") }

    public func place(at path: String) -> Place? { places.first { $0.path == path } }

    public func place(appleIDs: Set<String>) -> Place? {
        places.first { $0.appleID.map(appleIDs.contains) ?? false }
    }

    // MARK: Changes from the app

    @discardableResult
    public func add(_ details: PlaceDetails, status: PlaceStatus? = nil, notes: String = "") -> String {
        let taken = Set(entries.keys.map { ($0 as NSString).lastPathComponent })
        let path = "Restaurants/" + FileName.free(for: details.name, area: details.area, taken: taken)
        var file = PlaceFile(new: details, status: status)
        file.setNotes(notes)
        write(file, to: path)
        return path
    }

    /// Applies an edit made while looking at `seen`. If a sync changed the file
    /// in the meantime, both changes are kept.
    /// Returns the place as this edit left it, to base the next edit on.
    @discardableResult
    public func edit(_ seen: Place, _ change: (inout PlaceFile) -> Void) -> Place {
        var edited = seen.file
        change(&edited)
        guard edited != seen.file else { return seen }
        let current = place(at: seen.path)?.file
        write(current.map { Merge.files(base: seen.file, ours: edited, theirs: $0) } ?? edited, to: seen.path)
        return Place(path: seen.path, file: edited)
    }

    public func remove(_ place: Place) {
        store(nil, at: place.path)
        refresh()
        sync()
    }

    private func write(_ file: PlaceFile, to path: String) {
        store(Data(file.text.utf8), at: path)
        refresh()
        sync()
    }

    // MARK: Connection

    public func connect(_ server: (any SyncServer)?) {
        running?.cancel()
        running = nil
        self.server = server
        syncState = server == nil ? .notConnected : .idle
        sync()
    }

    /// Whether this phone's restaurants belong with that server, or with none yet.
    public func belongs(to vaultID: String) -> Bool { record.vaultID == nil || record.vaultID == vaultID }

    /// Keeps the restaurants on the phone, and forgets which server they match.
    public func disconnect() {
        connect(nil)
        record = Record()
        lastSync = nil
        saveRecord()
        refresh()
    }

    /// Starts a sync, or queues one more pass if one is already running.
    public func sync() {
        guard server != nil else { return }
        guard running == nil else { wantsAnother = true; return }
        syncState = .syncing
        running = Task {
            var result = SyncState.idle
            do {
                for _ in 0..<5 {
                    wantsAnother = false
                    try await pass()
                    if !wantsAnother { break }
                }
                record.lastSync = .now
                lastSync = record.lastSync
            } catch let error as SyncError {
                result = .failed(error)
            } catch {
                result = .idle
            }
            guard !Task.isCancelled else { return }
            forgetOldBases()
            saveRecord()
            refresh()
            syncState = result
            running = nil
        }
    }

    public func syncAndWait() async {
        sync()
        await running?.value
    }

    // MARK: Sync

    private func pass() async throws {
        guard let server else { return }
        let vaultID = try await server.vaultID()
        try Task.checkCancellation()
        if record.vaultID == nil { record.vaultID = vaultID }
        guard belongs(to: vaultID) else { throw SyncError.differentVault }
        let manifest = try await server.manifest()
        try Task.checkCancellation()
        let remote = manifest.files.filter { Self.isRestaurant($0.key) }

        // New files arrive several at a time; everything else goes one by one.
        let new = remote.keys.filter { entries[$0] == nil && record.agreed[$0] == nil }.sorted()
        for start in stride(from: 0, to: new.count, by: 8) {
            try await withThrowingTaskGroup(of: (String, Data?).self) { group in
                for path in new[start..<min(start + 8, new.count)] { group.addTask { (path, try await server.get(path)) } }
                for try await (path, data) in group where entries[path] == nil {
                    try Task.checkCancellation()
                    if let data { accept(data, at: path) }
                }
            }
            refresh()
        }
        for path in Set(entries.keys).union(remote.keys).union(record.agreed.keys).sorted() {
            try await step(path, remote: remote[path], deleted: manifest.deleted.contains(path), taken: remote, server)
            try Task.checkCancellation()
        }
        refresh()
    }

    private func step(_ path: String, remote: String?, deleted: Bool, taken: [String: String], _ server: any SyncServer) async throws {
        // A lost reply: the server already has what was sent.
        if let sent = record.sent[path] {
            if sent == remote { agree(on: sent, at: path) }
            record.sent[path] = nil
        }
        let local = entries[path]?.sha, agreed = record.agreed[path]

        if local == remote {
            if let local, agreed != local { agree(on: local, at: path) }
            if local == nil { record.agreed[path] = nil }
            return
        }
        if remote == agreed, let agreed {                    // changed only here
            guard let entry = entries[path] else {
                let done = try await server.delete(path, replacing: agreed)
                if done { record.agreed[path] = nil } else { wantsAnother = true }
                return
            }
            return try await upload(entry, to: path, replacing: agreed, server)
        }
        guard let remote else {                              // not on the server
            if let agreed, local == agreed {
                // Without a tombstone this could be an unplugged or half-loaded
                // folder on the Mac, so leave the phone's copy alone.
                if deleted { store(nil, at: path); record.agreed[path] = nil }
            } else if let entry = entries[path] {
                if agreed == nil, taken.keys.contains(where: { $0.lowercased() == path.lowercased() && $0 != path }) {
                    rename(path, taken: taken)               // same name but for case: one file on a Mac
                    wantsAnother = true
                } else {
                    try await upload(entry, to: path, replacing: nil, server)
                }
            } else {
                record.agreed[path] = nil
            }
            return
        }
        guard let data = try await server.get(path) else { wantsAnother = true; return }
        try Task.checkCancellation()
        guard let entry = entries[path], entry.sha != agreed else { return accept(data, at: path) }   // changed only there

        // Changed on both sides.
        let ours = Self.file(entry.data), theirs = Self.file(data)
        let shared = agreed.flatMap { try? Data(contentsOf: base.appending(path: $0)) }
        let mine = Place(path: path, file: ours).uuid, other = Place(path: path, file: theirs).uuid
        if shared == nil, let mine, let other, mine != other {
            rename(path, taken: taken)                       // two restaurants with one name
            accept(data, at: path)
            wantsAnother = true
            return
        }
        let merged = Data(Merge.files(base: shared.map(Self.file), ours: ours, theirs: theirs).text.utf8)
        accept(data, at: path)
        guard Self.hash(merged) != remote else { return }
        store(merged, at: path)
        try await upload(entries[path]!, to: path, replacing: Self.hash(data), server)
    }

    private func upload(_ entry: Entry, to path: String, replacing sha: String?, _ server: any SyncServer) async throws {
        try? entry.data.write(to: base.appending(path: entry.sha))
        record.sent[path] = entry.sha
        saveRecord()
        let result = try await server.put(path, entry.data, replacing: sha)
        try Task.checkCancellation()
        record.sent[path] = nil
        switch result {
        case .saved(let sha) where sha == entry.sha: record.agreed[path] = sha
        case .saved, .conflict: wantsAnother = true
        }
    }

    private func accept(_ data: Data, at path: String) {
        store(data, at: path)
        agree(on: Self.hash(data), at: path)
    }

    private func agree(on sha: String, at path: String) {
        let kept = base.appending(path: sha)
        if entries[path]?.sha == sha, !FileManager.default.fileExists(atPath: kept.path) { try? entries[path]?.data.write(to: kept) }
        record.agreed[path] = sha
    }

    private func rename(_ path: String, taken: [String: String]) {
        guard let entry = entries[path] else { return }
        let place = Place(path: path, file: Self.file(entry.data))
        let names = Set((Array(entries.keys) + Array(taken.keys)).map { ($0 as NSString).lastPathComponent })
        store(entry.data, at: (path as NSString).deletingLastPathComponent + "/" + FileName.free(for: place.name, area: place.area, taken: names))
        store(nil, at: path)
    }

    // MARK: Disk

    /// The lists and photos Restauranteer keeps beside the restaurants are its own.
    nonisolated static func isRestaurant(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count > 1 && parts[0] == "Restaurants" && path.hasSuffix(".md")
            && !parts.contains { $0.isEmpty || $0.hasPrefix("_") && $0 != parts.last! || $0.hasPrefix(".") }
    }

    nonisolated static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    private static func file(_ data: Data) -> PlaceFile { PlaceFile(text: String(decoding: data, as: UTF8.self)) }

    private func store(_ data: Data?, at path: String) {
        let url = files.appending(path: path)
        if let data {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
            entries[path] = Entry(data: data, sha: Self.hash(data))
        } else {
            try? FileManager.default.removeItem(at: url)
            entries[path] = nil
        }
    }

    private func refresh() {
        let known = Dictionary(places.map { ($0.path, $0) }, uniquingKeysWith: { $1 })
        let updated = entries.map { path, entry in
            let file = Self.file(entry.data)
            return known[path].flatMap { $0.file == file ? $0 : nil } ?? Place(path: path, file: file)
        }.sorted { ($0.name.localizedLowercase, $0.path) < ($1.name.localizedLowercase, $1.path) }
        if updated != places { places = updated }
        pendingChanges = Set(entries.keys).union(record.agreed.keys).count { entries[$0]?.sha != record.agreed[$0] }
    }

    private func saveRecord() {
        if let data = try? JSONEncoder().encode(record) { try? data.write(to: recordURL, options: .atomic) }
    }

    private func forgetOldBases() {
        let used = Set(record.agreed.values).union(record.sent.values)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? [] where !used.contains(name) {
            try? FileManager.default.removeItem(at: base.appending(path: name))
        }
    }
}
