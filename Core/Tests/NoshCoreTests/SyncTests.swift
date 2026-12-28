import Foundation
import Testing
@testable import NoshCore

/// Follows the documented protocol, and can lose replies or go offline.
actor FakeServer: SyncServer {
    var files: [String: Data] = [:]
    var deleted: Set<String> = []
    var id = "vault-1"
    var offline = false
    var loseNextReply = false
    var beforeNextPut: (@Sendable () async -> Void)?
    var puts = 0

    func set(_ path: String, _ text: String?) {
        if let text { files[path] = Data(text.utf8); deleted.remove(path) } else { files[path] = nil; deleted.insert(path) }
    }
    func text(_ path: String) -> String? { files[path].map { String(decoding: $0, as: UTF8.self) } }
    func setOffline(_ value: Bool) { offline = value }
    func setID(_ value: String) { id = value }
    func loseReply() { loseNextReply = true }
    func vanish(_ path: String) { files[path] = nil }
    func beforePut(_ run: @escaping @Sendable () async -> Void) { beforeNextPut = run }

    private func check() throws { if offline { throw SyncError.unreachable("offline") } }
    func vaultID() throws -> String { try check(); return id }
    func manifest() throws -> RemoteManifest { try check(); return RemoteManifest(files: files.mapValues(Vault.hash), deleted: deleted) }
    func get(_ path: String) throws -> Data? { try check(); return files[path] }
    func put(_ path: String, _ data: Data, replacing sha: String?) async throws -> PutResult {
        try check()
        if let run = beforeNextPut { beforeNextPut = nil; await run() }
        guard files[path].map(Vault.hash) == sha else { return .conflict }
        files[path] = data
        deleted.remove(path)
        puts += 1
        if loseNextReply { loseNextReply = false; throw SyncError.unreachable("lost") }
        return .saved(sha: Vault.hash(data))
    }
    func delete(_ path: String, replacing sha: String) throws -> Bool {
        try check()
        guard let data = files[path] else { return true }
        guard Vault.hash(data) == sha else { return false }
        set(path, nil)
        return true
    }
}

@MainActor @Suite struct SyncTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let server = FakeServer()
    let path = "Restaurants/A.md"
    let text = "---\nid: 1\nname: A\nrating: 3\n---\n## Notes\n\none\ntwo\n\n## Visits\n"

    func connected() async -> Vault {
        let vault = Vault(folder: folder)
        vault.connect(server)
        await vault.syncAndWait()
        return vault
    }

    @Test func pullsEditsAndPushes() async {
        await server.set(path, text)
        await server.set("Restaurants/_Lists/L.md", "x")
        let vault = await connected()
        #expect(vault.places.map(\.name) == ["A"])
        vault.edit(vault.places[0]) { $0.setRating(5) }
        await vault.syncAndWait()
        #expect(await server.text(path) == text.replacingOccurrences(of: "rating: 3", with: "rating: 5"))
        #expect(vault.pendingChanges == 0 && vault.syncState == .idle && vault.lastSync != nil)
        await server.set(path, text.replacingOccurrences(of: "name: A", with: "name: B"))
        await vault.syncAndWait()
        #expect(vault.places[0].name == "B")
    }

    @Test func offlineEditsSurviveRestartAndMerge() async {
        await server.set(path, text)
        let first = await connected()
        await server.setOffline(true)
        first.edit(first.places[0]) { $0.setRating(5); $0.addVisit(Visit(date: "2026-01-02", notes: "phone")) }
        first.add(PlaceDetails(name: "New"), status: .wantToTry)
        await first.syncAndWait()
        #expect(first.syncState == .failed(.unreachable("offline")) && first.pendingChanges == 2)

        await server.set(path, text.replacingOccurrences(of: "two", with: "two\nthree").replacingOccurrences(of: "name: A", with: "name: A+")
            + "\n### 2026-01-01\n\nmac\n")
        await server.setOffline(false)
        let second = await connected()
        let merged = await server.text(path)!
        #expect(second.pendingChanges == 0 && second.places.count == 2)
        #expect(second.place(at: path)!.file.text == merged)
        let place = second.place(at: path)!
        #expect(place.name == "A+" && place.rating == 5 && place.notes == "one\ntwo\nthree")
        #expect(Set(place.visits.compactMap(\.notes)) == ["phone", "mac"])
        #expect(await server.text("Restaurants/New.md") != nil)
    }

    @Test func deletions() async {
        await server.set(path, text)
        await server.set("Restaurants/B.md", text)
        await server.set("Restaurants/C.md", text)
        let vault = await connected()
        await server.set(path, nil)                                   // deleted on the Mac
        await server.vanish("Restaurants/C.md")                       // missing without a trace: keep
        vault.remove(vault.place(at: "Restaurants/B.md")!)            // deleted here
        await vault.syncAndWait()
        #expect(vault.places.map(\.path) == ["Restaurants/C.md"])
        #expect(await server.text("Restaurants/B.md") == nil)
    }

    @Test func anEditBeatsADeletion() async {
        await server.set(path, text)
        await server.set("Restaurants/B.md", text)
        let vault = await connected()
        await server.setOffline(true)
        vault.edit(vault.place(at: path)!) { $0.setRating(1) }
        vault.remove(vault.place(at: "Restaurants/B.md")!)
        await vault.syncAndWait()
        await server.set(path, nil)
        await server.set("Restaurants/B.md", text + "more\n")
        await server.setOffline(false)
        await vault.syncAndWait()
        #expect(await server.text(path)?.contains("rating: 1") == true)
        #expect(vault.place(at: "Restaurants/B.md") != nil)
    }

    @Test func aLostReplyIsNotAConflict() async {
        await server.set(path, text)
        let vault = await connected()
        await server.loseReply()
        vault.edit(vault.places[0]) { $0.setNotes("one\ntwo\nphone") }
        await vault.syncAndWait()
        #expect(vault.pendingChanges == 1)
        vault.edit(vault.places[0]) { $0.setNotes("one\ntwo\nphone again") }
        await vault.syncAndWait()
        #expect(vault.places[0].notes == "one\ntwo\nphone again")
        #expect(await server.text(path) == vault.places[0].file.text)
    }

    @Test func aChangeDuringUploadIsMerged() async {
        await server.set(path, text)
        let vault = await connected()
        let (server, path, text) = (server, path, text)
        await server.beforePut { await server.set(path, text.replacingOccurrences(of: "name: A", with: "name: Mac")) }
        vault.edit(vault.places[0]) { $0.setRating(5) }
        await vault.syncAndWait()
        #expect(vault.places[0].name == "Mac" && vault.places[0].rating == 5 && vault.pendingChanges == 0)
        #expect(await server.text(path) == vault.places[0].file.text)
    }

    @Test func editingAStaleScreenKeepsBoth() async {
        await server.set(path, text)
        let vault = await connected()
        let seen = vault.places[0]
        await server.set(path, text.replacingOccurrences(of: "rating: 3", with: "rating: 2"))
        await vault.syncAndWait()
        vault.edit(seen) { $0.setNotes("new") }
        #expect(vault.places[0].rating == 2 && vault.places[0].notes == "new")
        await vault.syncAndWait()
    }

    @Test func sameNameDifferentPlaces() async {
        await server.setOffline(true)
        let vault = await connected()
        vault.add(PlaceDetails(name: "a", area: "Reno"), status: .wantToTry)
        await server.set(path, text)
        await server.setOffline(false)
        await vault.syncAndWait()
        #expect(Set(await server.files.keys) == [path, "Restaurants/a (Reno).md"])
        #expect(vault.places.count == 2 && vault.pendingChanges == 0)
    }

    @Test func refusesAnotherVault() async {
        await server.set(path, text)
        let vault = await connected()
        await server.setID("vault-2")
        await vault.syncAndWait()
        #expect(vault.syncState == .failed(.differentVault))
        vault.disconnect()
        #expect(vault.places.count == 1)
        vault.connect(server)
        await vault.syncAndWait()
        #expect(vault.syncState == .idle)
    }
}
