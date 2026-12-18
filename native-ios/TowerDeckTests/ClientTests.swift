import Foundation
import Testing
@testable import TowerDeck

/// Intercepts requests of a client built with `StubProtocol.configuration`
/// and answers them with `handler`.
final class StubProtocol: URLProtocol {
    struct Reply {
        var status = 200
        var headers: [String: String] = ["Content-Type": "application/json"]
        var body: Any? = nil
    }

    nonisolated(unsafe) static var handler: (URLRequest, JSON) -> Reply = { _, _ in Reply() }

    static var configuration: URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubProtocol.self]
        return c
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = request.httpBodyStream.map(Self.read) ?? request.httpBody ?? Data()
        let reply = Self.handler(request, (try? JSONSerialization.jsonObject(with: body)) as? JSON ?? [:])
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                       headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if let body = reply.body { client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body)) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }
}

/// Runs the client against a stubbed transport that mimics the Unraid API.
@Suite(.serialized) @MainActor struct ClientTests {
    func client(key: String = "secret") -> UnraidClient {
        UnraidClient(baseUrl: URL(string: "http://tower.test")!, apiKey: key, configuration: StubProtocol.configuration)
    }

    static func validationError(_ field: String) -> StubProtocol.Reply {
        StubProtocol.Reply(status: 400, body: ["errors": [[
            "message": "Cannot query field \"\(field)\" on type \"DockerMutations\".",
            "extensions": ["code": "GRAPHQL_VALIDATION_FAILED"],
        ]]])
    }

    @Test func sendsApiKeyAndReturnsData() async throws {
        var seenKey: String?
        var seenQuery: String?
        var seenPath: String?
        StubProtocol.handler = { request, body in
            seenKey = request.value(forHTTPHeaderField: "x-api-key")
            seenQuery = body["query"] as? String
            seenPath = request.url?.path
            return .init(body: ["data": [
                "info": ["os": ["hostname": "Tower"], "versions": ["core": ["unraid": "7.3.1"]]],
                "me": ["roles": ["ADMIN"]],
            ]])
        }
        let probe = try await UnraidAPI(client: client()).probe()
        #expect(seenKey == "secret")
        #expect(seenPath == "/graphql")
        #expect(seenQuery?.contains("Probe") == true)
        #expect(probe == Probe(hostname: "Tower", roles: ["ADMIN"], version: "7.3.1"))
    }

    @Test func mapsUnauthenticated() async {
        StubProtocol.handler = { _, _ in
            .init(body: ["errors": [["message": "Invalid CSRF token", "extensions": ["code": "UNAUTHENTICATED"]]],
                         "data": NSNull()])
        }
        await #expect { try await client().execute("{ info { os { hostname } } }") } throws: {
            ($0 as? UnraidApiError)?.kind == .unauthorized
        }
    }

    @Test func maps401And403() async {
        StubProtocol.handler = { _, _ in .init(status: 401) }
        await #expect { try await client().execute("{ online }") } throws: { ($0 as? UnraidApiError)?.kind == .unauthorized }
        StubProtocol.handler = { _, _ in .init(status: 403) }
        await #expect { try await client().execute("{ online }") } throws: { ($0 as? UnraidApiError)?.kind == .forbidden }
    }

    @Test func mapsValidationErrorsToUnsupported() async {
        StubProtocol.handler = { _, _ in Self.validationError("restart") }
        await #expect { try await client().execute("mutation { docker { restart(id: \"x\") { id } } }") } throws: {
            ($0 as? UnraidApiError)?.kind == .unsupported
        }
    }

    @Test func restartFallsBackToStopAndStart() async throws {
        var calls: [String] = []
        StubProtocol.handler = { _, body in
            let query = body["query"] as? String ?? ""
            let op = query.firstMatch(of: /docker \{ (\w+)/).map { String($0.1) } ?? "?"
            calls.append(op)
            if op == "restart" { return Self.validationError("restart") }
            return .init(body: ["data": ["docker": [op: ["id": "x", "state": "RUNNING"]]]])
        }
        try await UnraidAPI(client: client()).containerAction("x", .restart)
        #expect(calls == ["restart", "stop", "start"])
    }

    @Test func reportsRedirectTarget() async {
        StubProtocol.handler = { _, _ in .init(status: 302, headers: ["Location": "https://tower.local/graphql"]) }
        await #expect { try await client().execute("{ online }") } throws: { error in
            guard let e = error as? UnraidApiError else { return false }
            return e.kind == .redirect && e.redirectTo?.scheme == "https" && e.redirectTo?.host() == "tower.local"
        }
    }

    @Test func keepsPartialData() async throws {
        StubProtocol.handler = { _, _ in
            .init(body: ["errors": [["message": "VM service not running"]], "data": ["vms": NSNull(), "online": true]])
        }
        let data = try await client().execute("{ online vms { id } }")
        #expect(J.bool(data["online"]) == true)
    }

    @Test func nonJsonIsANetworkError() async {
        StubProtocol.handler = { _, _ in .init(status: 200, headers: ["Content-Type": "text/html"], body: nil) }
        await #expect { try await client().execute("{ online }") } throws: { ($0 as? UnraidApiError)?.kind == .network }
    }

    @Test func sendsVariables() async throws {
        var seen: JSON = [:]
        StubProtocol.handler = { _, body in
            seen = J.map(body["variables"])
            return .init(body: ["data": ["notifications": ["list": []]]])
        }
        _ = try await UnraidAPI(client: client()).notifications(archived: true)
        #expect(J.string(J.map(seen["filter"])["type"]) == "ARCHIVE")
    }
}
