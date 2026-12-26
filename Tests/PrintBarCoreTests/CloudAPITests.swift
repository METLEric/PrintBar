import Foundation
import Testing
@testable import PrintBarCore

private final class Stub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var reply: (URLRequest) -> (Int, String) = { _ in (500, "") }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (status, body) = Self.reply(request)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite(.serialized) struct CloudAPITests {
    private func api(_ reply: @escaping (URLRequest) -> (Int, String)) -> CloudAPI {
        Stub.reply = reply
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        return CloudAPI(configuration: config)
    }

    @Test func signsInWithOpaqueToken() async throws {
        let api = api { request in
            #expect(request.value(forHTTPHeaderField: "User-Agent") == "PrintBar/1.0")
            return request.url!.path.hasSuffix("login") ? (200, #"{"accessToken":"opaque"}"#) : (200, #"{"uid":123456789}"#)
        }
        #expect(try await api.signIn(email: "a@example.com", code: "1") == Credentials(email: "a@example.com", userID: "u_123456789", token: "opaque"))
    }

    @Test func readsUserFromJWT() {
        let payload = Data(#"{"username":"u_42"}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        #expect(CloudAPI.userID(fromJWT: "h.\(payload).s") == "u_42")
        #expect(CloudAPI.userID(fromJWT: "opaque") == nil)
    }

    @Test(arguments: [
        (400, #"{"code":1}"#, CloudError.codeExpired), (400, #"{"code":2}"#, .codeIncorrect),
        (200, #"{"accessToken":"","loginType":"tfa"}"#, .authenticatorRequired),
        (200, "<html>", .unexpectedResponse), (403, "cloudflare", .blocked), (429, "", .busy),
        (502, "", .rejected(status: 502)),
    ])
    func mapsSignInErrors(status: Int, body: String, error: CloudError) async {
        let api = api { _ in (status, body) }
        await #expect(throws: error) { try await api.signIn(email: "a@example.com", code: "1") }
    }

    @Test func listsPrinters() async throws {
        let creds = Credentials(email: "", userID: "u", token: "t")
        var api = api { _ in (200, #"{"devices":[{"dev_id":"01P","name":"","dev_product_name":"P1S","online":false},{"dev_id":"x/#","name":"bad"},{"name":"no id"}]}"#) }
        #expect(try await api.printers(creds) == [PrinterInfo(serial: "01P", name: "P1S", model: "P1S", online: false)])
        api = self.api { _ in (200, #"{"devices":null}"#) }
        #expect(try await api.printers(creds).isEmpty)
        api = self.api { _ in (401, "") }
        await #expect(throws: CloudError.signInExpired) { try await api.printers(creds) }
    }
}
