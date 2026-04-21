import AppKit
import Foundation
import MediaPlayer

@MainActor
final class StatusBarController: NSObject {
    private let statusItem: NSStatusItem
    private let appState: AppState
    private var currentMenu: NSMenu?
    private var pendingSingleClickWorkItem: DispatchWorkItem?
    private weak var playbackProgressIndicator: NSProgressIndicator?
    private weak var playbackRemainingLabel: NSTextField?
    private var playbackRuntimeTicks: Int64?
    private var menuLiveUpdateTimer: Timer?
    private let remoteCommandCenter = MPRemoteCommandCenter.shared()
    private var mediaCommandsConfigured = false
    private lazy var jellyfinIcon: NSImage? = {
        guard let url = Bundle.module.url(forResource: "jellyfin", withExtension: "png") else {
            let fallback = NSImage(systemSymbolName: "play.square.fill", accessibilityDescription: "Jellyfin Remote")
            fallback?.isTemplate = true
            return fallback
        }

        let image = NSImage(contentsOf: url)
        image?.size = NSSize(width: 18, height: 18)
        image?.isTemplate = false
        return image
    }()

    init(appState: AppState) {
        self.appState = appState
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            button.image = jellyfinIcon
            button.title = ""
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        configureMediaKeyHandling()
        rebuildMenu()
    }

    @MainActor
    private func rebuildMenu() {
        updateStatusBarIcon()
        updateNowPlayingCenter()

        let menu = NSMenu()

        if let selected = appState.selectedSession() {
            let nowPlaying = selected.nowPlayingItem?.name ?? "Nothing playing"

            if let artworkItem = makeNowPlayingArtworkItem(from: appState.statusArtworkData) {
                menu.addItem(artworkItem)
            }

            let nowPlayingItem = NSMenuItem(title: "Now: \(nowPlaying)", action: nil, keyEquivalent: "")
            nowPlayingItem.isEnabled = false
            menu.addItem(nowPlayingItem)

            if let progressItem = makePlaybackProgressItem(for: selected) {
                menu.addItem(progressItem)
            }

            menu.addItem(.separator())
            menu.addItem(makeMenuItem(title: "Play/Pause", action: #selector(playPauseTapped)))
            if appState.canGoToNextEpisode {
                menu.addItem(makeMenuItem(title: "Next Episode", action: #selector(nextEpisodeTapped)))
            }
            menu.addItem(.separator())
        }

        let chooseItem = NSMenuItem(title: "Choose Session", action: nil, keyEquivalent: "")
        let sessionsSubmenu = NSMenu()
        if appState.sessions.isEmpty {
            let none = NSMenuItem(title: "No active sessions", action: nil, keyEquivalent: "")
            none.isEnabled = false
            sessionsSubmenu.addItem(none)
        } else {
            for session in appState.sessions {
                let item = NSMenuItem(title: session.displayName, action: #selector(selectSession(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = session.id
                if session.id == appState.selectedSessionId {
                    item.state = .on
                }
                sessionsSubmenu.addItem(item)
            }
        }

        chooseItem.submenu = sessionsSubmenu
        menu.addItem(chooseItem)

        menu.addItem(makeMenuItem(title: "Refresh Sessions", action: #selector(refreshTapped)))
        menu.addItem(.separator())

        menu.addItem(makeMenuItem(title: "Login to Jellyfin", action: #selector(showLoginPanel)))

        menu.addItem(makeMenuItem(title: "Logout", action: #selector(logoutTapped)))

        if let error = appState.lastError {
            menu.addItem(.separator())
            let errorItem = NSMenuItem(title: "Error: \(error)", action: nil, keyEquivalent: "")
            errorItem.isEnabled = false
            menu.addItem(errorItem)
        }

        menu.addItem(.separator())
        menu.addItem(makeMenuItem(title: "Quit", action: #selector(quitTapped)))

        currentMenu = menu
    }

    private func updateStatusBarIcon() {
        guard let button = statusItem.button else {
            return
        }
        button.image = jellyfinIcon
    }

    private func configureMediaKeyHandling() {
        guard !mediaCommandsConfigured else {
            return
        }

        mediaCommandsConfigured = true

        remoteCommandCenter.playCommand.isEnabled = true
        remoteCommandCenter.pauseCommand.isEnabled = true
        remoteCommandCenter.togglePlayPauseCommand.isEnabled = true

        remoteCommandCenter.playCommand.addTarget { [weak self] _ in
            guard let self else {
                return .commandFailed
            }

            Task { @MainActor in
                await self.appState.play()
            }
            return .success
        }

        remoteCommandCenter.pauseCommand.addTarget { [weak self] _ in
            guard let self else {
                return .commandFailed
            }

            Task { @MainActor in
                await self.appState.pause()
            }
            return .success
        }

        remoteCommandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self else {
                return .commandFailed
            }

            Task { @MainActor in
                await self.appState.togglePlayPause()
            }
            return .success
        }
    }

    private func updateNowPlayingCenter() {
        guard let session = appState.selectedSession() else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            return
        }

        var info: [String: Any] = [:]
        if let title = session.nowPlayingItem?.name {
            info[MPMediaItemPropertyTitle] = title
        }

        if let runtimeTicks = session.nowPlayingItem?.runTimeTicks {
            info[MPMediaItemPropertyPlaybackDuration] = ticksToSeconds(runtimeTicks)
        }

        if let estimatedTicks = appState.estimatedPositionTicks(for: session) {
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = ticksToSeconds(estimatedTicks)
        }

        let isPaused = session.playState?.isPaused ?? true
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPaused ? 0.0 : 1.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPaused ? .paused : .playing
    }

    private func ticksToSeconds(_ ticks: Int64) -> Double {
        Double(ticks) / 10_000_000.0
    }

    private func makeNowPlayingArtworkItem(from imageData: Data?) -> NSMenuItem? {
        guard let imageData, let image = NSImage(data: imageData) else {
            return nil
        }

        let menuItem = NSMenuItem()

        let containerWidth: CGFloat = 240
        let imageWidth: CGFloat = 160
        let imageHeight: CGFloat = 90
        let imageX = (containerWidth - imageWidth) / 2

        let container = NSView(frame: NSRect(x: 0, y: 0, width: containerWidth, height: 102))
        let imageView = NSImageView(frame: NSRect(x: imageX, y: 6, width: imageWidth, height: imageHeight))
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.image = image

        container.addSubview(imageView)
        menuItem.view = container

        return menuItem
    }

    private func makePlaybackProgressItem(for session: JellyfinSession) -> NSMenuItem? {
        guard
            let runtime = session.nowPlayingItem?.runTimeTicks,
            runtime > 0,
            let position = appState.estimatedPositionTicks(for: session)
        else {
            return nil
        }

        let clampedPosition = min(max(position, 0), runtime)
        let progressValue = Double(clampedPosition) / Double(runtime)
        let remainingTicks = max(0, runtime - clampedPosition)

        let menuItem = NSMenuItem()
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 30))

        let progress = NSProgressIndicator(frame: NSRect(x: 12, y: 12, width: 216, height: 8))
        progress.minValue = 0
        progress.maxValue = 1
        progress.doubleValue = progressValue
        progress.isIndeterminate = false
        progress.controlSize = .small
        progress.style = .bar

        let remainingLabel = NSTextField(labelWithString: "Remaining: \(formatTicksAsTime(remainingTicks))")
        remainingLabel.frame = NSRect(x: 12, y: -1, width: 216, height: 12)
        remainingLabel.font = NSFont.systemFont(ofSize: 11)
        remainingLabel.textColor = .secondaryLabelColor

        container.addSubview(progress)
        container.addSubview(remainingLabel)
        menuItem.view = container

        playbackRuntimeTicks = runtime
        playbackProgressIndicator = progress
        playbackRemainingLabel = remainingLabel

        return menuItem
    }

    private func formatTicksAsTime(_ ticks: Int64) -> String {
        let totalSeconds = ticks / 10_000_000
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60

        if hours > 0 {
            return String(format: "%02lld:%02lld:%02lld", hours, minutes, seconds)
        }

        return String(format: "%02lld:%02lld", minutes, seconds)
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            openMenu()
            return
        }

        if event.type == .rightMouseUp {
            openMenu()
            return
        }

        if event.clickCount >= 2 {
            pendingSingleClickWorkItem?.cancel()
            pendingSingleClickWorkItem = nil
            Task { await togglePlayPause() }
            return
        }

        let workItem = DispatchWorkItem { [weak self] in
            self?.openMenu()
        }
        pendingSingleClickWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: workItem)
    }

    private func openMenu() {
        guard let button = statusItem.button else {
            return
        }

        rebuildMenu()

        guard let menu = currentMenu else {
            stopLiveMenuUpdates()
            return
        }

        startLiveMenuUpdates()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: button)
        stopLiveMenuUpdates()
    }

    private func startLiveMenuUpdates() {
        stopLiveMenuUpdates()
        updateLiveProgressRow()

        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else {
                return
            }

            Task { @MainActor in
                self.updateLiveProgressRow()
            }
        }
        menuLiveUpdateTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopLiveMenuUpdates() {
        menuLiveUpdateTimer?.invalidate()
        menuLiveUpdateTimer = nil
    }

    private func updateLiveProgressRow() {
        guard
            let runtime = playbackRuntimeTicks,
            runtime > 0,
            let indicator = playbackProgressIndicator,
            let label = playbackRemainingLabel,
            let session = appState.selectedSession(),
            let estimatedPosition = appState.estimatedPositionTicks(for: session)
        else {
            return
        }

        let clamped = min(max(estimatedPosition, 0), runtime)
        indicator.doubleValue = Double(clamped) / Double(runtime)
        let remaining = max(0, runtime - clamped)
        label.stringValue = "Remaining: \(formatTicksAsTime(remaining))"
    }

    private func togglePlayPause() async {
        await appState.togglePlayPause()
    }

    private func makeMenuItem(title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func playPauseTapped() {
        Task { await togglePlayPause() }
    }

    @objc private func nextEpisodeTapped() {
        Task { await appState.playNextEpisode() }
    }

    @objc private func refreshTapped() {
        Task { await appState.refreshSessionsOnce() }
    }

    @objc private func selectSession(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else {
            return
        }

        appState.selectSession(id: id)
    }

    @objc private func showLoginPanel() {
        let alert = NSAlert()
        alert.messageText = "Login to Jellyfin"
        alert.informativeText = "Enter your server and account details."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Login")
        alert.addButton(withTitle: "Cancel")

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 128))

        let serverField = NSTextField(frame: NSRect(x: 0, y: 96, width: 320, height: 24))
        serverField.placeholderString = "Server URL (e.g. http://192.168.1.10:8096)"
        serverField.stringValue = ""

        let usernameField = NSTextField(frame: NSRect(x: 0, y: 64, width: 320, height: 24))
        usernameField.placeholderString = "Username"
        usernameField.stringValue = ""

        let passwordField = NSSecureTextField(frame: NSRect(x: 0, y: 32, width: 320, height: 24))
        passwordField.placeholderString = "Password"
        passwordField.stringValue = ""

        container.addSubview(serverField)
        container.addSubview(usernameField)
        container.addSubview(passwordField)
        alert.accessoryView = container

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else {
            return
        }

        let server = serverField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let username = usernameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = passwordField.stringValue

        Task {
            await appState.login(serverURLString: server, username: username, password: password)
        }
    }

    @objc private func logoutTapped() {
        appState.logout()
    }

    @objc private func quitTapped() {
        NSApplication.shared.terminate(nil)
    }

}
