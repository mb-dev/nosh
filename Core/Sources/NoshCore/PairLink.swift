import Foundation

/// A link that connects this phone to the server without typing. The page at
/// `https://…/pair/CODE` opens `nosh://pair?url=…&code=CODE`; either form works
/// here. The link holds a code to exchange for the token, never the token.
public struct PairLink: Equatable, Sendable {
    public var url: URL
    public var code: String

    public init?(_ link: URL) {
        guard let parts = URLComponents(url: link, resolvingAgainstBaseURL: false) else { return nil }
        let address: String, code: String
        switch parts.scheme?.lowercased() {
        case "nosh" where parts.host == "pair":
            func value(_ name: String) -> String { parts.queryItems?.first { $0.name == name }?.value ?? "" }
            (address, code) = (value("url"), value("code"))
        case "https" where parts.path.hasPrefix("/pair/"):
            (address, code) = (link.absoluteString, String(parts.path.dropFirst("/pair/".count)))
        default:
            return nil
        }
        guard code.wholeMatch(of: /[0-9a-f]{24}/) != nil, let server = ServerSettings(address: address, token: code) else { return nil }
        (self.url, self.code) = (server.url, code)
    }

    public init?(_ text: String) {
        guard let url = URL(string: text.trimmed) else { return nil }
        self.init(url)
    }

    public func exchange() async throws -> ServerSettings {
        struct Reply: Decodable { var token: String }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url.appending(path: "pair"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["code": code])
        let data: Data, status: Int
        do {
            let (body, response) = try await session.data(for: request)
            (data, status) = (body, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw SyncError.unreachable(error.localizedDescription)
        }
        switch status {
        case 200:
            guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw SyncError.notANoshServer }
            return ServerSettings(url: url, token: reply.token)
        case 403: throw SyncError.linkReplaced
        case 502, 504: throw SyncError.unreachable("\(status)")
        case 500...: throw SyncError.server(status)
        default: throw SyncError.notANoshServer
        }
    }
}
