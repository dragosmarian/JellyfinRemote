# JellyfinRemote (macOS Menu Bar MVP)

A native macOS menu bar app that controls an active Jellyfin playback session (for example, your Android TV Jellyfin client).

This project was developed with AI assistance (GitHub Copilot).

## What this MVP does

- Runs as a menu bar app (no dock icon).
- Authenticates against your Jellyfin server.
- Lists active Jellyfin sessions.
- Lets you select a playback session (auto-picks Android/TV-like sessions when possible).
- Sends playback commands:
  - Play/Pause (single toggle action)
- Shows `Next Episode` only when a next episode exists for the current series.
- Supports double-click on menu bar icon to toggle play/pause.
- Supports macOS keyboard media Play/Pause key integration.
- Shows now-playing artwork preview in the dropdown menu.
- Shows a live-updating progress bar and remaining time while the menu is open.
- Polls sessions every 5 seconds.
- Stores access token in UserDefaults (plain local storage).

## Build and run

From project root:

```bash
swift build
swift run
```

The app appears in the menu bar with a Jellyfin icon.

## First-time setup in the app

1. Open the menu bar item.
2. Go to `Login to Jellyfin`.
3. In the login dialog, enter your server URL, for example:
   - `http://192.168.1.10:8096`
   - `https://jellyfin.yourdomain.com`
4. Enter username and password.
5. Click `Login`.
6. Open `Choose Session` and pick your Android TV session.
7. Use the single `Play/Pause` button from the menu.
8. Use `Next Episode` when it appears (episodes only, hidden for movies/final episodes).
9. Optional: press the keyboard media Play/Pause key on macOS.
10. Optional: double-click the menu bar icon to toggle play/pause quickly.
11. When something is playing, the dropdown menu shows a preview image for the current title and a live remaining-time bar.

## Notes

- This is an MVP scaffold designed for fast iteration.
- Jellyfin endpoint behavior can vary by server/client version.
- UserDefaults token storage is less secure than Keychain; use this only on a trusted machine/account.
- If commands do not work for your specific client, we can add per-client command handling and fallback endpoints.

## GitHub notes

- This repository includes source code and app resources only.
- Build artifacts and local guide notes are ignored via `.gitignore`.

## Next enhancements

- Better login/settings UI window.
- App Intents for Shortcuts integration.
- Launch at login.
