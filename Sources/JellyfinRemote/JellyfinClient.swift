import Foundation

final class JellyfinClient {
    enum ClientError: LocalizedError {
        case invalidServerURL
        case invalidResponse
        case badStatus(Int)
        case missingToken
        case noCredentials

        var errorDescription: String? {
            switch self {
            case .invalidServerURL:
                return "Invalid Jellyfin server URL."
            case .invalidResponse:
                return "Invalid response from Jellyfin server."
            case .badStatus(let code):
                return "Jellyfin server returned status code \(code)."
            case .missingToken:
                return "Missing Jellyfin access token."
            case .noCredentials:
                return "Missing saved credentials."
            }
        }
    }

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func authenticate(serverURL: URL, username: String, password: String) async throws -> (AuthResponse, String) {
        let endpoint = try makeURL(base: serverURL, path: "/Users/AuthenticateByName")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(makeAuthorizationHeader(), forHTTPHeaderField: "Authorization")

        let body = LoginRequestBody(username: username, pw: password)
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ClientError.invalidResponse
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw ClientError.badStatus(httpResponse.statusCode)
        }

        let auth = try JSONDecoder().decode(AuthResponse.self, from: data)
        return (auth, auth.accessToken)
    }

    func fetchSessions(serverURL: URL, accessToken: String) async throws -> [JellyfinSession] {
        let endpoint = try makeURL(base: serverURL, path: "/Sessions")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        addAuthHeaders(token: accessToken, to: &request)

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ClientError.invalidResponse
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw ClientError.badStatus(httpResponse.statusCode)
        }

        return try JSONDecoder().decode([JellyfinSession].self, from: data)
    }

    func sendCommand(serverURL: URL, accessToken: String, sessionId: String, command: PlaybackCommand) async throws {
        let endpoint = try makeURL(base: serverURL, path: "/Sessions/\(sessionId)/Playing/\(command.rawValue)")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        addAuthHeaders(token: accessToken, to: &request)

        let (_, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ClientError.invalidResponse
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw ClientError.badStatus(httpResponse.statusCode)
        }
    }

    func fetchImage(serverURL: URL, accessToken: String, itemId: String, imageType: JellyfinImageType, maxWidth: Int = 216, maxHeight: Int = 132) async throws -> Data? {
        var endpoint = try makeURL(base: serverURL, path: "/Items/\(itemId)/Images/\(imageType.rawValue)")

        if var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) {
            components.queryItems = [
                URLQueryItem(name: "maxWidth", value: String(maxWidth)),
                URLQueryItem(name: "maxHeight", value: String(maxHeight)),
                URLQueryItem(name: "quality", value: "70")
            ]
            if let url = components.url {
                endpoint = url
            }
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        addAuthHeaders(token: accessToken, to: &request)

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ClientError.invalidResponse
        }

        if httpResponse.statusCode == 404 {
            return nil
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw ClientError.badStatus(httpResponse.statusCode)
        }

        return data.isEmpty ? nil : data
    }

    func fetchNextUpEpisodes(serverURL: URL, accessToken: String, userId: String, seriesId: String, limit: Int = 3) async throws -> [JellyfinLibraryItem] {
        var endpoint = try makeURL(base: serverURL, path: "/Shows/NextUp")

        if var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) {
            components.queryItems = [
                URLQueryItem(name: "UserId", value: userId),
                URLQueryItem(name: "SeriesId", value: seriesId),
                URLQueryItem(name: "Limit", value: String(limit)),
                URLQueryItem(name: "EnableUserData", value: "false")
            ]
            if let url = components.url {
                endpoint = url
            }
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        addAuthHeaders(token: accessToken, to: &request)

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ClientError.invalidResponse
        }

        if httpResponse.statusCode == 404 {
            return []
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw ClientError.badStatus(httpResponse.statusCode)
        }

        let decoded = try JSONDecoder().decode(JellyfinItemsResponse.self, from: data)
        return decoded.items
    }

    private func makeURL(base: URL, path: String) throws -> URL {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw ClientError.invalidServerURL
        }

        let sanitizedPath = path.hasPrefix("/") ? path : "/\(path)"
        let basePath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        if basePath.isEmpty {
            components.path = sanitizedPath
        } else {
            components.path = "/\(basePath)\(sanitizedPath)"
        }

        guard let finalURL = components.url else {
            throw ClientError.invalidServerURL
        }

        return finalURL
    }

    private func makeAuthorizationHeader() -> String {
        "MediaBrowser Client=\"JellyfinRemote\", Device=\"Mac\", DeviceId=\"jellyfin-remote-mac\", Version=\"0.1\""
    }

    private func addAuthHeaders(token: String, to request: inout URLRequest) {
        request.setValue("\(makeAuthorizationHeader()), Token=\"\(token)\"", forHTTPHeaderField: "Authorization")
        request.setValue(token, forHTTPHeaderField: "X-Emby-Token")
    }
}

enum PlaybackCommand: String {
    case pause = "Pause"
    case unpause = "Unpause"
    case stop = "Stop"
    case nextTrack = "NextTrack"
}

enum JellyfinImageType: String {
    case primary = "Primary"
    case thumb = "Thumb"
}
