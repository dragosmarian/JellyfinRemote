import Foundation
import Combine

@MainActor
final class AppState: ObservableObject {
    @Published var sessions: [JellyfinSession] = []
    @Published var selectedSessionId: String?
    @Published var lastError: String?
    @Published var connectionSummary: String = "Disconnected"
    @Published var statusArtworkData: Data?
    @Published var canGoToNextEpisode: Bool = false

    private let client: JellyfinClient
    private let defaults: UserDefaults
    private var refreshTask: Task<Void, Never>?
    private var lastSessionsRefreshAt: Date?
    private var artworkItemId: String?
    private var artworkImageType: JellyfinImageType?

    private enum DefaultsKey {
        static let serverURL = "serverURL"
        static let username = "username"
        static let userId = "userId"
        static let accessToken = "accessToken"
        static let selectedSessionId = "selectedSessionId"
    }

    init(client: JellyfinClient = JellyfinClient(), defaults: UserDefaults = .standard) {
        self.client = client
        self.defaults = defaults

        selectedSessionId = defaults.string(forKey: DefaultsKey.selectedSessionId)

        Task {
            await refreshSessionsOnce()
            startPolling()
        }
    }

    deinit {
        refreshTask?.cancel()
    }

    func login(serverURLString: String, username: String, password: String) async {
        do {
            guard let serverURL = URL(string: serverURLString), serverURL.scheme != nil else {
                throw JellyfinClient.ClientError.invalidServerURL
            }

            let (auth, token) = try await client.authenticate(serverURL: serverURL, username: username, password: password)

            defaults.set(serverURL.absoluteString, forKey: DefaultsKey.serverURL)
            defaults.set(username, forKey: DefaultsKey.username)
            defaults.set(auth.user.id, forKey: DefaultsKey.userId)
            defaults.set(token, forKey: DefaultsKey.accessToken)

            connectionSummary = "Connected as \(username)"
            lastError = nil
            await refreshSessionsOnce()
        } catch {
            lastError = error.localizedDescription
            connectionSummary = "Auth failed"
        }
    }

    func logout() {
        defaults.removeObject(forKey: DefaultsKey.serverURL)
        defaults.removeObject(forKey: DefaultsKey.username)
        defaults.removeObject(forKey: DefaultsKey.userId)
        defaults.removeObject(forKey: DefaultsKey.accessToken)
        defaults.removeObject(forKey: DefaultsKey.selectedSessionId)
        selectedSessionId = nil
        sessions = []
        statusArtworkData = nil
        canGoToNextEpisode = false
        lastSessionsRefreshAt = nil
        artworkItemId = nil
        artworkImageType = nil
        connectionSummary = "Disconnected"
        lastError = nil
    }

    func selectSession(id: String?) {
        selectedSessionId = id
        defaults.set(id, forKey: DefaultsKey.selectedSessionId)
    }

    func sendCommand(_ command: PlaybackCommand) async {
        do {
            guard let credentials = try loadCredentials() else {
                throw JellyfinClient.ClientError.noCredentials
            }

            guard let sessionId = selectedSessionId else {
                lastError = "Select an Android TV session first."
                return
            }

            try await client.sendCommand(serverURL: credentials.serverURL, accessToken: credentials.accessToken, sessionId: sessionId, command: command)
            lastError = nil
            await refreshSessionsOnce()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func play() async {
        await sendCommand(.unpause)
    }

    func pause() async {
        await sendCommand(.pause)
    }

    func togglePlayPause() async {
        let isPaused = selectedSession()?.playState?.isPaused ?? false
        let command: PlaybackCommand = isPaused ? .unpause : .pause
        await sendCommand(command)
    }

    func refreshSessionsOnce() async {
        do {
            guard let credentials = try loadCredentials() else {
                connectionSummary = "Disconnected"
                return
            }

            let fetched = try await client.fetchSessions(serverURL: credentials.serverURL, accessToken: credentials.accessToken)
            sessions = fetched
            lastSessionsRefreshAt = Date()
            connectionSummary = "Connected: \(fetched.count) active session(s)"

            if let selected = selectedSessionId, !fetched.contains(where: { $0.id == selected }) {
                selectedSessionId = nil
                defaults.removeObject(forKey: DefaultsKey.selectedSessionId)
                statusArtworkData = nil
                canGoToNextEpisode = false
                artworkItemId = nil
                artworkImageType = nil
            }

            if selectedSessionId == nil {
                if let androidSession = fetched.first(where: { session in
                    let combined = "\(session.deviceName ?? "") \(session.client ?? "") \(session.appName ?? "")".lowercased()
                    return combined.contains("android") || combined.contains("tv")
                }) {
                    selectSession(id: androidSession.id)
                }
            }

            await refreshArtworkIfNeeded(credentials: credentials)
            await refreshNextEpisodeAvailability(credentials: credentials)

            lastError = nil
        } catch {
            lastError = error.localizedDescription
            connectionSummary = "Connection error"
        }
    }

    func playNextEpisode() async {
        await sendCommand(.nextTrack)
    }

    func selectedSession() -> JellyfinSession? {
        guard let id = selectedSessionId else {
            return nil
        }

        return sessions.first(where: { $0.id == id })
    }

    func estimatedPositionTicks(for session: JellyfinSession) -> Int64? {
        guard let baseTicks = session.playState?.positionTicks else {
            return nil
        }

        let isPaused = session.playState?.isPaused ?? true
        guard !isPaused, let refreshedAt = lastSessionsRefreshAt else {
            return max(0, baseTicks)
        }

        let elapsedSeconds = max(0, Date().timeIntervalSince(refreshedAt))
        let elapsedTicks = Int64(elapsedSeconds * 10_000_000)
        return max(0, baseTicks + elapsedTicks)
    }

    private func startPolling() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self else {
                return
            }

            while !Task.isCancelled {
                await refreshSessionsOnce()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func loadCredentials() throws -> SavedCredentials? {
        guard
            let serverURLString = defaults.string(forKey: DefaultsKey.serverURL),
            let serverURL = URL(string: serverURLString),
            let username = defaults.string(forKey: DefaultsKey.username),
            let userId = defaults.string(forKey: DefaultsKey.userId),
            let accessToken = defaults.string(forKey: DefaultsKey.accessToken)
        else {
            return nil
        }

        return SavedCredentials(serverURL: serverURL, username: username, userId: userId, accessToken: accessToken)
    }

    private func refreshArtworkIfNeeded(credentials: SavedCredentials) async {
        let candidates = preferredArtworkCandidates()

        guard let firstCandidate = candidates.first else {
            statusArtworkData = nil
            artworkItemId = nil
            artworkImageType = nil
            return
        }

        if artworkItemId == firstCandidate.itemId, artworkImageType == firstCandidate.imageType {
            return
        }

        do {
            var resolvedImageData: Data?
            var resolvedItemId: String?
            var resolvedType: JellyfinImageType?

            for candidate in candidates {
                let imageData = try await client.fetchImage(
                    serverURL: credentials.serverURL,
                    accessToken: credentials.accessToken,
                    itemId: candidate.itemId,
                    imageType: candidate.imageType
                )

                if imageData != nil {
                    resolvedImageData = imageData
                    resolvedItemId = candidate.itemId
                    resolvedType = candidate.imageType
                    break
                }
            }

            statusArtworkData = resolvedImageData
            artworkItemId = resolvedItemId
            artworkImageType = resolvedType
        } catch {
            statusArtworkData = nil
            artworkItemId = nil
            artworkImageType = nil
        }
    }

    private func refreshNextEpisodeAvailability(credentials: SavedCredentials) async {
        guard let nowPlaying = selectedSession()?.nowPlayingItem else {
            canGoToNextEpisode = false
            return
        }

        guard nowPlaying.type?.caseInsensitiveCompare("Episode") == .orderedSame else {
            canGoToNextEpisode = false
            return
        }

        guard let seriesId = nowPlaying.seriesId else {
            canGoToNextEpisode = false
            return
        }

        do {
            let nextUp = try await client.fetchNextUpEpisodes(
                serverURL: credentials.serverURL,
                accessToken: credentials.accessToken,
                userId: credentials.userId,
                seriesId: seriesId,
                limit: 3
            )

            canGoToNextEpisode = !nextUp.isEmpty
        } catch {
            canGoToNextEpisode = false
        }
    }

    private func preferredArtworkCandidates() -> [(itemId: String, imageType: JellyfinImageType)] {
        guard let nowPlaying = selectedSession()?.nowPlayingItem else {
            return []
        }

        let rawCandidates: [(String?, JellyfinImageType)] = [
            (nowPlaying.parentThumbItemId, .thumb),
            (nowPlaying.seriesId, .thumb),
            (nowPlaying.seriesId, .primary),
            (nowPlaying.parentPrimaryItemId, .primary),
            (nowPlaying.id, .thumb),
            (nowPlaying.id, .primary)
        ]

        var seen = Set<String>()
        var unique: [(itemId: String, imageType: JellyfinImageType)] = []

        for (itemId, imageType) in rawCandidates {
            guard let itemId, !itemId.isEmpty else {
                continue
            }

            let key = "\(itemId)|\(imageType.rawValue)"
            if seen.contains(key) {
                continue
            }

            seen.insert(key)
            unique.append((itemId, imageType))
        }

        return unique
    }
}
