import Foundation

/// Intercepts requests in-process: no server, Keychain writes, or network access.
final class NativeTestProtocol: URLProtocol {
    static var responseData = Data()
    static var status = 200
    static var captured: URLRequest?
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "native.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.captured = request
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.responseData)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct NativeNetworkTests {
    static func main() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [NativeTestProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let api = TravelAPI(credentials: Credentials(server: "https://native.test", token: "fixture-token"), session: session)
        NativeTestProtocol.responseData = Data("{\"destinations\":[],\"total\":0,\"page\":2,\"has_more\":false}".utf8)
        let data = try await api.request("destinations", query: ["q": "Paris & parks", "page": "2"])
        let result = try JSONDecoder.travel.decode(CatalogPage.self, from: data)
        precondition(result.page == 2 && result.total == 0)
        let request = NativeTestProtocol.captured!
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-token")
        precondition(request.url?.path == "/destinations" && request.httpMethod == "GET")
        precondition(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.contains(URLQueryItem(name: "q", value: "Paris & parks")) == true)
        NativeTestProtocol.responseData = Data("{\"shared\":true}".utf8)
        _ = try await api.request("posts/7/shares", method: "POST", body: JSONEncoder().encode(["recipient_id": 3]))
        precondition(NativeTestProtocol.captured?.httpMethod == "POST")
        precondition(NativeTestProtocol.captured?.value(forHTTPHeaderField: "Content-Type") == "application/json")
        NativeTestProtocol.status = 404
        NativeTestProtocol.responseData = Data("{\"error\":\"Post no longer shared.\"}".utf8)
        do { _ = try await api.request("posts/7"); preconditionFailure("Privacy errors must not decode as successful posts") }
        catch { precondition(error.localizedDescription == "Post no longer shared.") }
        do { _ = try await TravelAPI(credentials: Credentials(server: "file:///tmp", token: "")).request("sync"); preconditionFailure("Reject non-HTTP servers") }
        catch { precondition(error.localizedDescription.contains("valid server URL")) }
        print("Passed native HTTP tests: query encoding, bearer auth, mutations, privacy errors, and invalid server rejection")
    }
}
