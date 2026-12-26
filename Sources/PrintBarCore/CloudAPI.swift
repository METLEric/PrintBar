import Foundation

public struct Credentials: Codable, Equatable, Sendable {
    public var email: String
    var userID: String
    var token: String
}

public struct PrinterInfo: Equatable, Sendable {
    public var serial: String
    public var name: String
    public var model: String
    public var online: Bool
}

public enum CloudError: LocalizedError, Equatable {
    case signInExpired, codeExpired, codeIncorrect, authenticatorRequired, blocked, busy
    case rejected(status: Int), unexpectedResponse

    public var errorDescription: String? {
        switch self {
        case .signInExpired: "Your Bambu sign-in has expired. Sign in again."
        case .codeExpired: "That code has expired. Send a new one."
        case .codeIncorrect: "That code isn't right. Check the latest email from Bambu Lab."
        case .authenticatorRequired: "Bambu asked for an authenticator app code, which this app doesn't support."
        case .blocked: "Bambu's server blocked this request. Try again later."
        case .busy: "Bambu is limiting requests. Try again in a few minutes."
        case .rejected(let status): "Bambu's server returned an error (\(status))."
        case .unexpectedResponse: "Bambu's server sent a response this app doesn't understand."
        }
    }
}

public struct CloudAPI: Sendable {
    public static let userAgent = "PrintBar/1.0"

    private let base: URL
    private let session: URLSession

    public init(base: URL = URL(string: "https://api.bambulab.com")!, configuration: URLSessionConfiguration = .ephemeral) {
        configuration.timeoutIntervalForRequest = 15
        configuration.httpShouldSetCookies = false
        self.base = base
        session = URLSession(configuration: configuration)
    }

    public func sendCode(to email: String) async throws {
        let (status, body) = try await call("v1/user-service/user/sendemail/code",
                                            post: ["email": email, "type": "codeLogin"])
        try Self.check(status, body)
    }

    public func signIn(email: String, code: String) async throws -> Credentials {
        let (status, body) = try await call("v1/user-service/user/login", post: ["account": email, "code": code])
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        if status == 400 {
            switch json?["code"] as? Int {
            case 1: throw CloudError.codeExpired
            case 2: throw CloudError.codeIncorrect
            default: throw CloudError.rejected(status: status)
            }
        }
        try Self.check(status, body)
        if let token = json?["accessToken"] as? String, !token.isEmpty {
            return Credentials(email: email, userID: try await userID(token: token), token: token)
        }
        throw json?["loginType"] as? String == "tfa" ? CloudError.authenticatorRequired : .unexpectedResponse
    }

    public func printers(_ credentials: Credentials) async throws -> [PrinterInfo] {
        let body = try await get("v1/iot-service/api/user/bind", token: credentials.token)
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw CloudError.unexpectedResponse
        }
        // An account without printers may omit the list.
        guard let devices = json["devices"] as? [[String: Any]] else {
            if json["devices"] == nil || json["devices"] is NSNull { return [] }
            throw CloudError.unexpectedResponse
        }
        return devices.compactMap { device in
            guard let serial = device["dev_id"] as? String, !serial.isEmpty,
                  // The serial becomes part of a topic, so refuse anything that could widen it.
                  serial.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
            let model = device["dev_product_name"] as? String ?? ""
            let name = device["name"] as? String ?? ""
            return PrinterInfo(serial: serial, name: name.isEmpty ? (model.isEmpty ? "Printer" : model) : name,
                               model: model, online: device["online"] as? Bool ?? true)
        }
    }

    private func userID(token: String) async throws -> String {
        if let id = Self.userID(fromJWT: token) { return id }
        let body = try await get("v1/design-user-service/my/preference", token: token)
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let uid = json["uid"] as? NSNumber else { throw CloudError.unexpectedResponse }
        return "u_\(uid.int64Value)"
    }

    static func userID(fromJWT token: String) -> String? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var base64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["username"] as? String
    }

    private func get(_ path: String, token: String) async throws -> Data {
        let (status, body) = try await call(path, token: token)
        if status == 401 { throw CloudError.signInExpired }
        try Self.check(status, body)
        return body
    }

    private func call(_ path: String, post: [String: String]? = nil, token: String? = nil) async throws -> (Int, Data) {
        var request = URLRequest(url: base.appending(path: path))
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let post {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(post)
        }
        let (body, response) = try await session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, body)
    }

    private static func check(_ status: Int, _ body: Data) throws {
        switch status {
        case 200..<300: return
        case 403: throw CloudError.blocked
        case 429: throw CloudError.busy
        default: throw CloudError.rejected(status: status)
        }
    }
}
