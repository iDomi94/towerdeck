import CryptoKit
import Foundation

enum ApiErrorKind: Equatable {
    case network, timeout, tls, unauthorized, forbidden, graphql, redirect, unsupported
}

struct UnraidApiError: Error, LocalizedError {
    var kind: ApiErrorKind
    var message: String
    /// Set when the server answered with a redirect (typically http → https).
    var redirectTo: URL?

    var errorDescription: String? { message }
}

/// Minimal GraphQL-over-HTTP client for the Unraid API.
///
/// Authentication uses the `x-api-key` header. Self-signed certificates are
/// only accepted when `allowSelfSigned` is set, and then pinned by their
/// SHA-256 fingerprint (trust on first use).
final class UnraidClient {
    let baseUrl: URL
    let apiKey: String
    let timeout: TimeInterval

    private let delegate: TrustDelegate
    private let session: URLSession

    init(baseUrl: URL, apiKey: String, allowSelfSigned: Bool = false, pinnedFingerprint: String? = nil,
         timeout: TimeInterval = 15, configuration: URLSessionConfiguration = .ephemeral) {
        self.baseUrl = baseUrl
        self.apiKey = apiKey
        self.timeout = timeout
        delegate = TrustDelegate(allowSelfSigned: allowSelfSigned, pinned: pinnedFingerprint)
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    /// Fingerprint of the self-signed certificate seen during the last request,
    /// so the caller can pin it after a successful first connection.
    var observedFingerprint: String? { delegate.observedFingerprint }

    var endpoint: URL {
        var c = URLComponents(url: baseUrl, resolvingAgainstBaseURL: false)!
        c.path = "/graphql"
        c.query = nil
        return c.url!
    }

    /// Runs a query or mutation and returns its `data` object.
    ///
    /// `timeout` overrides the client default for slow operations such as
    /// container updates, which only return once the image is pulled.
    @discardableResult
    func execute(_ document: String, variables: JSON? = nil, timeout: TimeInterval? = nil) async throws -> JSON {
        var request = URLRequest(url: endpoint, timeoutInterval: timeout ?? self.timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        var body: JSON = ["query": document]
        if let variables { body["variables"] = variables }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data
        let response: HTTPURLResponse
        do {
            let (d, r) = try await session.data(for: request)
            data = d
            response = r as! HTTPURLResponse
        } catch let error as URLError {
            throw Self.map(error, tlsRejected: delegate.rejectedCertificate)
        }

        if [301, 302, 303, 307, 308].contains(response.statusCode) {
            let location = response.value(forHTTPHeaderField: "Location")
            throw UnraidApiError(
                kind: .redirect,
                message: "Server redirects to \(location ?? "?")",
                redirectTo: location.flatMap { URL(string: $0, relativeTo: endpoint)?.absoluteURL }
            )
        }
        if response.statusCode == 401 { throw UnraidApiError(kind: .unauthorized, message: "Invalid API key") }
        if response.statusCode == 403 { throw UnraidApiError(kind: .forbidden, message: "Access denied") }

        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? JSON else {
            throw UnraidApiError(
                kind: .network,
                message: "Unexpected response (HTTP \(response.statusCode)) – is this an Unraid server?"
            )
        }

        if let first = J.list(json["errors"]).first {
            let code = J.string(J.map(first["extensions"])["code"])
            let message = J.string(first["message"]) ?? "Unknown error"
            if code == "UNAUTHENTICATED" { throw UnraidApiError(kind: .unauthorized, message: message) }
            if code == "FORBIDDEN" || message.lowercased().contains("forbidden") {
                throw UnraidApiError(kind: .forbidden, message: message)
            }
            // Validation errors mean the server's API predates a field we use.
            if code == "GRAPHQL_VALIDATION_FAILED" || message.hasPrefix("Cannot query field") {
                throw UnraidApiError(kind: .unsupported, message: message)
            }
            // Partial data is still useful (e.g. one disk failing to report);
            // only fail when nothing came back.
            if json["data"] == nil || json["data"] is NSNull {
                throw UnraidApiError(kind: .graphql, message: message)
            }
        }
        return J.map(json["data"])
    }

    private static func map(_ error: URLError, tlsRejected: Bool) -> UnraidApiError {
        switch error.code {
        case .timedOut:
            return UnraidApiError(kind: .timeout, message: "Server did not respond in time")
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
             .serverCertificateNotYetValid, .secureConnectionFailed, .clientCertificateRejected:
            return UnraidApiError(kind: .tls, message: "TLS error: \(error.localizedDescription)")
        case .cancelled where tlsRejected:
            return UnraidApiError(kind: .tls, message: "TLS error: certificate not trusted")
        default:
            return UnraidApiError(kind: .network, message: error.localizedDescription)
        }
    }

    static func fingerprint(of certificate: SecCertificate) -> String {
        let der = SecCertificateCopyData(certificate) as Data
        return SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }
}

/// Validates server certificates and refuses to follow redirects, so the
/// caller can see http → https switches.
private final class TrustDelegate: NSObject, URLSessionTaskDelegate {
    let allowSelfSigned: Bool
    let pinned: String?

    private let lock = NSLock()
    private var _observed: String?
    private var _rejected = false

    init(allowSelfSigned: Bool, pinned: String?) {
        self.allowSelfSigned = allowSelfSigned
        self.pinned = pinned
    }

    var observedFingerprint: String? { lock.withLock { _observed } }
    var rejectedCertificate: Bool { lock.withLock { _rejected } }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust
        else { return completionHandler(.performDefaultHandling, nil) }

        if SecTrustEvaluateWithError(trust, nil) {
            return completionHandler(.useCredential, URLCredential(trust: trust))
        }
        guard allowSelfSigned,
              let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first
        else {
            lock.withLock { _rejected = true }
            return completionHandler(.cancelAuthenticationChallenge, nil)
        }
        let fp = UnraidClient.fingerprint(of: leaf)
        lock.withLock { _observed = fp }
        if pinned == nil || pinned == fp {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            lock.withLock { _rejected = true }
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
