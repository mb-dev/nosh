import Foundation
import Testing
@testable import NoshCore

@Suite struct PairLinkTests {
    let code = "0123456789abcdef01234567"

    @Test func bothFormsMeanTheSame() throws {
        let app = try #require(PairLink("nosh://pair?url=https%3A%2F%2Fmac.example.ts.net%3A8798&code=\(code)"))
        #expect(app.url.absoluteString == "https://mac.example.ts.net:8798")
        #expect(app.code == code)
        #expect(PairLink(" https://mac.example.ts.net:8798/pair/\(code)\n") == app)
    }

    @Test func refusesAnythingElse() {
        for text in ["", "nosh://", "nosh://pair", "nosh://pair?url=https%3A%2F%2Fa.example", "nosh://pair?code=\(code)",
                     "nosh://pair?url=http%3A%2F%2Fa.example&code=\(code)", "nosh://other?url=https%3A%2F%2Fa.example&code=\(code)",
                     "https://a.example/pair/", "https://a.example/pair/0123", "https://a.example/\(code)", "http://a.example/pair/\(code)",
                     #"{"v":1,"url":"https://a.example","token":"t"}"#] {
            #expect(PairLink(text) == nil, "\(text)")
        }
    }
}
