import Foundation

/// Typed errors from the sharing server.
enum ShareError: Error, Equatable {
    case offline, rateLimited, tooLarge, notFound, expired, unauthorized, badRequest, server, invalid, render

    /// Localised, plain-language text for the user.
    var userMessage: String {
        switch self {
        case .offline: return Theme.loc("share.err.offline")
        case .rateLimited: return Theme.loc("share.err.rateLimited")
        case .tooLarge: return Theme.loc("share.err.tooLarge")
        case .notFound, .unauthorized: return Theme.loc("share.err.notFound")
        case .expired: return Theme.loc("share.err.expired")
        case .invalid, .badRequest: return Theme.loc("share.err.invalid")
        case .render: return Theme.loc("share.err.render")
        case .server: return Theme.loc("share.err.server")
        }
    }

    static func from(_ error: Error) -> ShareError {
        if let share = error as? ShareError { return share }
        if error is URLError { return .offline }
        return .server
    }
}

/// A challenge as returned by GET /api/challenges/<id>.
struct ShareRemoteChallenge: Decodable {
    let id: String
    let imageUrl: String
    let species: String
    let x: Double
    let y: Double
    let radius: Double
    let width: Double
    let height: Double
    let senderName: String?
    let senderSeconds: Double?
    let expiresAt: String?
}

/// One friend's result as returned to the sender.
struct ShareRemoteResult: Decodable {
    let name: String?
    let found: Bool
    let seconds: Double?
    let source: String?
    let at: String?
}

struct ShareRemoteResults: Decodable {
    let results: [ShareRemoteResult]
    let reported: Bool?
    let expiresAt: String?
}

struct ShareCreated: Decodable {
    let id: String
    let url: String
    let ownerToken: String
    let expiresAt: String?
}

/// What a link opened in the app carries into a one-round game.
struct ShareChallengeContext: Equatable {
    let id: String
    let senderName: String
    let senderSeconds: Double?
}

/// HTTP client for the challenge server (see SHARE_CONTRACT.md).
enum ShareClient {
    private static let nameKey = "stowaway.share.firstName"
    private static let explainerKey = "stowaway.share.explainerSeen"
    static let seenChallengeKey = "stowaway.share.seenChallenge"

    static var origin: URL {
        if let s = Bundle.main.object(forInfoDictionaryKey: "ShareURL") as? String,
           s.hasPrefix("http"), let url = URL(string: s) {
            return url
        }
        return URL(string: "https://hunt.highbough.org")!
    }

    // MARK: Local settings

    static var firstName: String {
        get { UserDefaults.standard.string(forKey: nameKey) ?? "" }
        set { UserDefaults.standard.set(cleanName(newValue), forKey: nameKey) }
    }

    static var explainerSeen: Bool {
        get { UserDefaults.standard.bool(forKey: explainerKey) }
        set { UserDefaults.standard.set(newValue, forKey: explainerKey) }
    }

    /// Set once a challenge has been created or played (hides the Home hint).
    static func markChallengeSeen() {
        UserDefaults.standard.set(true, forKey: seenChallengeKey)
    }

    static func cleanName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(24))
    }

    // MARK: Links

    /// True for https://<ShareURL host>/c/...
    static func isChallengeURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              host == (origin.host ?? "").lowercased() else { return false }
        return url.pathComponents.count >= 2 && url.pathComponents[1] == "c"
    }

    /// The 8-character id of a challenge link, or nil.
    static func challengeID(in url: URL) -> String? {
        guard isChallengeURL(url), url.pathComponents.count >= 3 else { return nil }
        let id = url.pathComponents[2]
        guard id.count == 8, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return id
    }

    // MARK: Requests

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        return URLSession(configuration: configuration)
    }()

    private static func endpoint(_ path: String) -> URL {
        URL(string: origin.absoluteString + path)!
    }

    private static func check(_ response: URLResponse, ok: Set<Int>) throws {
        guard let http = response as? HTTPURLResponse else { throw ShareError.server }
        if ok.contains(http.statusCode) { return }
        switch http.statusCode {
        case 400: throw ShareError.badRequest
        case 401: throw ShareError.unauthorized
        case 404: throw ShareError.notFound
        case 410: throw ShareError.expired
        case 413: throw ShareError.tooLarge
        case 429: throw ShareError.rateLimited
        default: throw ShareError.server
        }
    }

    private static func perform(_ request: URLRequest, body: Data? = nil, ok: Set<Int>) async throws -> Data {
        do {
            if let body = body {
                let (data, response) = try await session.upload(for: request, from: body)
                try check(response, ok: ok)
                return data
            }
            let (data, response) = try await session.data(for: request)
            try check(response, ok: ok)
            return data
        } catch {
            throw ShareError.from(error)
        }
    }

    static func parseDate(_ text: String?) -> Date? {
        guard let text = text else { return nil }
        let plain = ISO8601DateFormatter()
        if let d = plain.date(from: text) { return d }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }

    /// POST /api/challenges
    static func create(image: Data, teaser: Data, meta: Data) async throws -> ShareCreated {
        let boundary = "stowaway-" + UUID().uuidString
        var body = Data()
        func append(_ string: String) { body.append(Data(string.utf8)) }
        func part(name: String, filename: String, type: String, data: Data) {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n")
            append("Content-Type: \(type)\r\n\r\n")
            body.append(data)
            append("\r\n")
        }
        part(name: "image", filename: "image.jpg", type: "image/jpeg", data: image)
        part(name: "teaser", filename: "teaser.jpg", type: "image/jpeg", data: teaser)
        part(name: "meta", filename: "meta.json", type: "application/json", data: meta)
        append("--\(boundary)--\r\n")

        var request = URLRequest(url: endpoint("/api/challenges"), timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let data = try await perform(request, body: body, ok: [201])
        guard let created = try? JSONDecoder().decode(ShareCreated.self, from: data) else { throw ShareError.server }
        return created
    }

    /// GET /api/challenges/<id>
    static func fetchChallenge(id: String) async throws -> ShareRemoteChallenge {
        var request = URLRequest(url: endpoint("/api/challenges/\(id)"), timeoutInterval: 20)
        request.httpMethod = "GET"
        let data = try await perform(request, ok: [200])
        guard let challenge = try? JSONDecoder().decode(ShareRemoteChallenge.self, from: data) else { throw ShareError.server }
        return challenge
    }

    /// Downloads the challenge picture.
    static func downloadImage(from urlString: String) async throws -> Data {
        guard let url = URL(string: urlString), url.scheme?.lowercased() == "https" else { throw ShareError.invalid }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "GET"
        return try await perform(request, ok: [200])
    }

    /// POST /api/challenges/<id>/results
    static func postResult(id: String, name: String, found: Bool, seconds: Double) async throws {
        var payload: [String: Any] = [
            "found": found,
            "seconds": min(max(seconds, 0), 60),
            "source": "app",
        ]
        let clean = cleanName(name)
        if !clean.isEmpty { payload["name"] = clean }
        var request = URLRequest(url: endpoint("/api/challenges/\(id)/results"), timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        _ = try await perform(request, ok: [204, 200])
    }

    /// GET /api/challenges/<id>/results (owner)
    static func fetchResults(id: String, token: String) async throws -> ShareRemoteResults {
        var request = URLRequest(url: endpoint("/api/challenges/\(id)/results"), timeoutInterval: 20)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data = try await perform(request, ok: [200])
        guard let results = try? JSONDecoder().decode(ShareRemoteResults.self, from: data) else { throw ShareError.server }
        return results
    }

    /// DELETE /api/challenges/<id> (owner)
    static func delete(id: String, token: String) async throws {
        var request = URLRequest(url: endpoint("/api/challenges/\(id)"), timeoutInterval: 20)
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        _ = try await perform(request, ok: [204, 200])
    }
}
