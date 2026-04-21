import AppKit
import Foundation

@MainActor
final class StatusBarController: NSObject {
    private let statusItem: NSStatusItem
    private let appState: AppState
    private var currentMenu: NSMenu?
    private var pendingSingleClickWorkItem: DispatchWorkItem?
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

        Task {
            while true {
                rebuildMenu()
                try? await Task.sleep(for: .seconds(1))
            }
        }

        rebuildMenu()
    }

    @MainActor
    private func rebuildMenu() {
        updateStatusBarIcon()

        let menu = NSMenu()

        let header = NSMenuItem(title: appState.connectionSummary, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        if let selected = appState.selectedSession() {
            let nowPlaying = selected.nowPlayingItem?.name ?? "Nothing playing"
            let selectedItem = NSMenuItem(title: "Target: \(selected.displayName)", action: nil, keyEquivalent: "")
            selectedItem.isEnabled = false
            menu.addItem(selectedItem)

            if let artworkItem = makeNowPlayingArtworkItem(from: appState.statusArtworkData) {
                menu.addItem(artworkItem)
            }

            let nowPlayingItem = NSMenuItem(title: "Now: \(nowPlaying)", action: nil, keyEquivalent: "")
            nowPlayingItem.isEnabled = false
            menu.addItem(nowPlayingItem)

            menu.addItem(.separator())
            menu.addItem(makeMenuItem(title: "Play", action: #selector(playTapped)))
            menu.addItem(makeMenuItem(title: "Pause", action: #selector(pauseTapped)))
            menu.addItem(makeMenuItem(title: "Stop", action: #selector(stopTapped)))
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

    private func makeNowPlayingArtworkItem(from imageData: Data?) -> NSMenuItem? {
        guard let imageData, let image = NSImage(data: imageData) else {
            return nil
        }

        let menuItem = NSMenuItem()

        let containerWidth: CGFloat = 280
        let imageWidth: CGFloat = 192
        let imageHeight: CGFloat = 108
        let imageX = (containerWidth - imageWidth) / 2

        let container = NSView(frame: NSRect(x: 0, y: 0, width: containerWidth, height: 132))
        let imageView = NSImageView(frame: NSRect(x: imageX, y: 12, width: imageWidth, height: imageHeight))
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.image = image

        container.addSubview(imageView)
        menuItem.view = container

        return menuItem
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

        guard let menu = currentMenu else {
            rebuildMenu()
            if let rebuilt = currentMenu {
                rebuilt.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
            }
            return
        }

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    private func togglePlayPause() async {
        let isPaused = appState.selectedSession()?.playState?.isPaused ?? false
        let command: PlaybackCommand = isPaused ? .unpause : .pause
        await appState.sendCommand(command)
    }

    private func makeMenuItem(title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func playTapped() {
        Task { await appState.sendCommand(.unpause) }
    }

    @objc private func pauseTapped() {
        Task { await appState.sendCommand(.pause) }
    }

    @objc private func stopTapped() {
        Task { await appState.sendCommand(.stop) }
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
