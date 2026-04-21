import Foundation

struct AuthResponse: Decodable {
    let user: JellyfinUser
    let accessToken: String

    enum CodingKeys: String, CodingKey {
        case user = "User"
        case accessToken = "AccessToken"
    }
}

struct JellyfinUser: Decodable {
    let id: String
    let name: String

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
    }
}

struct JellyfinSession: Decodable {
    let id: String
    let userName: String?
    let deviceName: String?
    let client: String?
    let appName: String?
    let nowPlayingItem: JellyfinNowPlayingItem?
    let playState: JellyfinPlayState?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case userName = "UserName"
        case deviceName = "DeviceName"
        case client = "Client"
        case appName = "AppName"
        case nowPlayingItem = "NowPlayingItem"
        case playState = "PlayState"
    }

    var displayName: String {
        let device = deviceName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let device, !device.isEmpty {
            return device
        }

        let fallback = client?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let fallback, !fallback.isEmpty {
            return fallback
        }

        return id
    }
}

struct JellyfinNowPlayingItem: Decodable {
    let id: String?
    let name: String?
    let type: String?
    let runTimeTicks: Int64?
    let seriesId: String?
    let parentPrimaryItemId: String?
    let parentThumbItemId: String?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case type = "Type"
        case runTimeTicks = "RunTimeTicks"
        case seriesId = "SeriesId"
        case parentPrimaryItemId = "ParentPrimaryItemId"
        case parentThumbItemId = "ParentThumbItemId"
    }
}

struct JellyfinPlayState: Decodable {
    let isPaused: Bool?
    let positionTicks: Int64?

    enum CodingKeys: String, CodingKey {
        case isPaused = "IsPaused"
        case positionTicks = "PositionTicks"
    }
}

struct SavedCredentials {
    let serverURL: URL
    let username: String
    let userId: String
    let accessToken: String
}

struct LoginRequestBody: Encodable {
    let username: String
    let pw: String

    enum CodingKeys: String, CodingKey {
        case username = "Username"
        case pw = "Pw"
    }
}

struct JellyfinItemsResponse: Decodable {
    let items: [JellyfinLibraryItem]

    enum CodingKeys: String, CodingKey {
        case items = "Items"
    }
}

struct JellyfinLibraryItem: Decodable {
    let id: String

    enum CodingKeys: String, CodingKey {
        case id = "Id"
    }
}
