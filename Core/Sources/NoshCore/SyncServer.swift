import Foundation

public struct RemoteManifest: Sendable, Equatable {
    public var files: [String: String]          // path: sha256
    public var deleted: Set<String>
    public init(files: [String: String], deleted: Set<String>) {
        self.files = files
        self.deleted = deleted
    }
}

public enum SyncError: Error, Equatable {
    case unreachable(String)
    case unauthorized
    case disabled
    case notANoshServer
    case differentVault
    case linkReplaced
    case server(Int)

    public var message: String {
        switch self {
        case .unreachable: "Can't reach your Mac. Changes are kept here and sync when it's back."
        case .unauthorized: "The server didn't accept this token."
        case .disabled: "Sync is turned off on the server. It needs a token set."
        case .notANoshServer: "Nothing at this address looks like the restaurant server."
        case .differentVault: "This server holds a different set of restaurants. Disconnect first to switch to it."
        case .linkReplaced: "This pairing link was replaced by a newer one. Use the newest link."
        case .server(let code): "The server answered with an error (\(code))."
        }
    }
}

public enum PutResult: Equatable, Sendable { case saved(sha: String), conflict }

/// Restauranteer's file sync protocol (its docs/sync-api.md).
public protocol SyncServer: Sendable {
    func vaultID() async throws -> String
    func manifest() async throws -> RemoteManifest
    /// Nil when the file is gone.
    func get(_ path: String) async throws -> Data?
    /// `replacing` is the hash being replaced, or nil to create.
    func put(_ path: String, _ data: Data, replacing sha: String?) async throws -> PutResult
    /// False when the server's copy changed first.
    func delete(_ path: String, replacing sha: String) async throws -> Bool
}

public struct ServerSettings: Codable, Equatable, Sendable {
    public var url: URL
    public var token: String

    public init(url: URL, token: String) {
        self.url = url
        self.token = token
    }

    /// Accepts `mac.tailnet.ts.net:8798`, with or without https://. Nil for
    /// anything else: iOS blocks plain http.
    public init?(address: String, token: String) {
        let address = address.trimmed, token = token.trimmed
        guard !token.isEmpty, !address.isEmpty,
              let parts = URLComponents(string: address.contains("://") ? address : "https://\(address)"),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty else { return nil }
        var origin = URLComponents()
        origin.scheme = "https"
        origin.host = host
        origin.port = parts.port
        guard let url = origin.url else { return nil }
        self.init(url: url, token: token)
    }

    /// The code Restauranteer's Settings page shows: `{"v":1,"url":…,"token":…}`.
    public init?(pairingCode: String) {
        struct Code: Decodable { var url, token: String }
        guard let code = try? JSONDecoder().decode(Code.self, from: Data(pairingCode.utf8)) else { return nil }
        self.init(address: code.url, token: code.token)
    }
}

public struct HTTPSyncServer: SyncServer {
    let settings: ServerSettings
    let session: URLSession

    public init(settings: ServerSettings) {
        self.settings = settings
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
    }

    public func vaultID() async throws -> String {
        struct Info: Decodable { var app, vault_id: String }
        let (data, code) = try await send("GET", "info")
        guard code == 200, let info = try? JSONDecoder().decode(Info.self, from: data), info.app == "restauranteer" else {
            throw code >= 500 ? SyncError.server(code) : .notANoshServer
        }
        return info.vault_id
    }

    public func manifest() async throws -> RemoteManifest {
        struct Reply: Decodable {
            struct File: Decodable { var path, sha256: String }
            struct Tombstone: Decodable { var path: String }
            var files: [File]
            var tombstones: [Tombstone]
        }
        let data = try await expect(200, send("GET", "manifest"))
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw SyncError.notANoshServer }
        return RemoteManifest(files: Dictionary(reply.files.map { ($0.path, $0.sha256) }, uniquingKeysWith: { $1 }),
                              deleted: Set(reply.tombstones.map(\.path)))
    }

    public func get(_ path: String) async throws -> Data? {
        let reply = try await send("GET", "file", path: path)
        return reply.1 == 404 ? nil : try expect(200, reply)
    }

    public func put(_ path: String, _ data: Data, replacing sha: String?) async throws -> PutResult {
        struct Reply: Decodable { var sha256: String }
        let reply = try await send("PUT", "file", path: path, match: sha, body: data)
        if reply.1 == 409 { return .conflict }
        guard let saved = try? JSONDecoder().decode(Reply.self, from: expect(200, reply)) else { throw SyncError.notANoshServer }
        return .saved(sha: saved.sha256)
    }

    public func delete(_ path: String, replacing sha: String) async throws -> Bool {
        let reply = try await send("DELETE", "file", path: path, match: sha)
        if reply.1 == 404 { return true }
        if reply.1 == 409 { return false }
        _ = try expect(200, reply)
        return true
    }

    private func expect(_ code: Int, _ reply: (Data, Int)) throws -> Data {
        guard reply.1 == code else { throw SyncError.server(reply.1) }
        return reply.0
    }

    private func send(_ method: String, _ endpoint: String, path: String? = nil, match: String? = nil, body: Data? = nil) async throws -> (Data, Int) {
        var url = settings.url.appending(path: "api/sync/\(endpoint)").absoluteString
        if let path {
            let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            url += "?path=" + (path.addingPercentEncoding(withAllowedCharacters: safe) ?? "")
        }
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method
        request.setValue("Bearer \(settings.token)", forHTTPHeaderField: "Authorization")
        if let match { request.setValue("\"\(match)\"", forHTTPHeaderField: "If-Match") }
        if let body {
            request.httpBody = body
            request.setValue("text/markdown; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, response) = try await session.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401 { throw SyncError.unauthorized }
            // Tailscale answers for the Mac when the server itself is not running.
            if code == 502 || code == 504 { throw SyncError.unreachable("\(code)") }
            if code == 503, String(decoding: data, as: UTF8.self).contains("sync_disabled") { throw SyncError.disabled }
            return (data, code)
        } catch let error as SyncError {
            throw error
        } catch {
            throw SyncError.unreachable(error.localizedDescription)
        }
    }
}
