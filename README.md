<p align="center">
  <img src="docs/assets/banner.png" alt="RutaWave — a native YouTube Music client for macOS" width="100%">
</p>

<p align="center">
  <a href="https://github.com/AratKruglik/ruta-wave/releases"><img src="https://img.shields.io/github/v/release/AratKruglik/ruta-wave?include_prereleases&label=release&color=E8253F" alt="Latest release"></a>
  <a href="https://github.com/AratKruglik/ruta-wave/releases"><img src="https://img.shields.io/endpoint?url=https%3A%2F%2Frutawave.kruhlyk.pro%2Fdownloads.json" alt="Downloads"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-111?logo=apple&logoColor=white" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-111" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white" alt="Swift 6">
  <a href="https://github.com/AratKruglik/ruta-wave/actions/workflows/ci.yml"><img src="https://github.com/AratKruglik/ruta-wave/actions/workflows/ci.yml/badge.svg?branch=develop" alt="CI"></a>
</p>

<p align="center">
  <b>YouTube Music as a real Mac app: a native SwiftUI interface, media keys, a menu bar player and no Electron.</b>
</p>

<p align="center">
  <img src="docs/assets/screenshots/home.jpg" alt="RutaWave home screen" width="92%">
</p>

---

## Why RutaWave

YouTube Music has no macOS app. Today you listen to it in a browser tab, a PWA or an Electron wrapper. Each of those runs a whole Chromium for one website. They lose media keys among browser tabs, and they never feel like a Mac app.

RutaWave is a YouTube Music client built for the Mac:

- **Native.** Every screen is SwiftUI: a real sidebar, menus, keyboard focus, VoiceOver and system window behaviour.
- **Light.** There is no bundled browser. Playback runs in one hidden `WKWebView` holding the site's own player, and the app controls it from Swift.
- **Full catalogue.** Your account, library, recommendations and Premium audio quality are all there, because playback goes through the official web player.
- **Works without an account.** Guest mode lets you browse, search and play without signing in.

> The name comes from *Chervona Ruta*, a song every Ukrainian knows. "Ruta" stands for music and for red; "Wave" is sound.

## Features

### 🎧 Listening
- Player bar with artwork, seek, volume, like/dislike, shuffle and repeat
- Full-screen **player page** with the *Up next* queue, lyrics and *Related* tabs
- Queue management: jump, drag to reorder, remove, *Play next*, *Add to queue*, radio filter chips and *Save queue as playlist*
- Audio keeps playing while the window is minimized, hidden or on another Space
- The player recovers on its own from a web view crash and returns to the same track and position

### 🧭 Discovery
- **Home** with mood chips and horizontal shelves
- **Explore**: new releases, **charts** with a country picker, moods & genres
- Artist pages (with *Subscribe* and *Radio*), album and playlist pages, plus *More* lists for every shelf
- **Search** with suggestions as you type, a top result and filters (songs, videos, albums, artists, playlists, podcasts, episodes)

### 📚 Library (signed in)
- Playlists, songs, albums, artists, subscriptions and liked music
- Your playlists in the sidebar, and *New playlist* (⌘N)
- Like, save to library, add to playlist, edit your own playlists
- Listening history, with removal from history

### 🎙️ Podcasts (signed in)
- A **Podcasts** section in the sidebar (⌘4): saved shows, *Episodes for Later* and the podcast channels you follow
- Show pages with the description, *Play latest*, *Save* and episodes with date, length and listening progress
- Podcast channel pages with the latest episodes and the channel's shows
- Podcast links open in the app, and Podcasts can be the start page

### 🍎 Built for macOS
- **Now Playing** in Control Centre, media keys and AirPods controls
- A full **app menu** with keyboard shortcuts (⌘→ / ⌘← for tracks, ⇧⌘→ / ⇧⌘← to seek, ⌘↑ / ⌘↓ for volume, ⌥⌘L to like, ⌘P for the player page, ⌥⌘U for Up next, ⌘F to search)
- **Menu bar item** with the current track; you can set a click on it to play or pause
- **Mini player** (⇧⌘M), *Keep window on top*, *Hide Dock icon*, *Launch at login*, start page choice
- The interface **takes its colours from the artwork** of the current album or playlist
- Opens `music.youtube.com/…` links and `rutawave://` links
- Interface in **English and Ukrainian**

### 🧩 Plugins
- **Notifications** when the track changes
- **Karaoke lyrics**, an experimental mode that highlights each word as it is sung

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/assets/screenshots/player-queue.jpg" alt="Player page with the Up next queue"><p align="center"><sub><b>Player page</b>: artwork, the <i>Up next</i> queue and radio chips</sub></p></td>
    <td width="50%"><img src="docs/assets/screenshots/player-related.jpg" alt="Player page with the Related tab"><p align="center"><sub><b>Related</b>: more music like the current track</sub></p></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/screenshots/explore.jpg" alt="Explore"><p align="center"><sub><b>Explore</b>: new releases, charts, moods &amp; genres</sub></p></td>
    <td width="50%"><img src="docs/assets/screenshots/charts.jpg" alt="Charts"><p align="center"><sub><b>Charts</b>: daily and weekly, for any country</sub></p></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/screenshots/artist.jpg" alt="Artist page"><p align="center"><sub><b>Artist</b>: top songs, shuffle, radio, subscribe</sub></p></td>
    <td width="50%"><img src="docs/assets/screenshots/album.jpg" alt="Album page"><p align="center"><sub><b>Album</b>: description, track list and a filter</sub></p></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/screenshots/playlist.jpg" alt="Playlist page"><p align="center"><sub><b>Playlist</b>: play, shuffle, save, share and filter</sub></p></td>
    <td width="50%"><img src="docs/assets/screenshots/library.jpg" alt="Library"><p align="center"><sub><b>Library</b>: your playlists, with a filter, sorting and history</sub></p></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/assets/screenshots/search.jpg" alt="Search results"><p align="center"><sub><b>Search</b>: filters, the top result and songs</sub></p></td>
    <td width="50%"><img src="docs/assets/screenshots/podcasts.jpg" alt="Podcasts"><p align="center"><sub><b>Podcasts</b>: saved shows, <i>Episodes for Later</i> and channels</sub></p></td>
  </tr>
</table>

### Settings and the mini player

<table>
  <tr>
    <td width="33%" valign="top"><img src="docs/assets/screenshots/settings.jpg" alt="General settings"><p align="center"><sub><b>General</b>: language, start page, menu bar, Dock, window</sub></p><img src="docs/assets/screenshots/settings-updates.jpg" alt="Update settings"><p align="center"><sub><b>Updates</b>: channel, automatic checks and installs</sub></p></td>
    <td width="33%" valign="top"><img src="docs/assets/screenshots/settings-playback.jpg" alt="Playback settings"><p align="center"><sub><b>Playback</b>: resume, dislike button, pause during calls</sub></p><img src="docs/assets/screenshots/settings-extras.jpg" alt="Extras settings"><p align="center"><sub><b>Extras</b>: notifications and karaoke lyrics</sub></p><img src="docs/assets/screenshots/mini-player.jpg" alt="Mini player"><p align="center"><sub><b>Mini player</b>: ⇧⌘M</sub></p></td>
    <td width="33%" valign="top"><img src="docs/assets/screenshots/settings-shortcuts.jpg" alt="Shortcuts list in settings"><p align="center"><sub><b>Shortcuts</b>: every key and mouse action</sub></p></td>
  </tr>
</table>

## Install

**Requirements:** a Mac with Apple Silicon and macOS 14 or later.

1. Download the latest `RutaWave-<version>.dmg` from [Releases](https://github.com/AratKruglik/ruta-wave/releases).
2. Open it and drag **RutaWave** to **Applications**.

Releases from 0.1.0-beta.6 on are signed with a Developer ID and notarized by Apple, so macOS opens them without extra steps.

The app starts in guest mode. To get your library and Premium, sign in from the account button in the top-right corner. Sign-in happens on Google's own page inside the app, and your password never passes through RutaWave's code. The session is stored in the Keychain. *Sign out* clears it from this Mac.

## Updates

RutaWave checks for new versions on its own and installs them with [Sparkle](https://sparkle-project.org). The **Updates** tab in Settings has the choices:

- **Channel:** *Stable* gets regular releases. *Beta* also gets pre-releases, which ship more often and may have bugs. A beta build starts on the Beta channel.
- **Check for updates automatically** (on by default) and **Download and install updates automatically** (off by default; the update then installs when you quit).
- **Notify about new versions:** a system notification when an update is found while RutaWave is in the background or has no Dock icon.

Switching from Beta back to Stable never installs an older version: you stay on the current beta until a stable version with a higher number ships. *Check for Updates…* is also in the RutaWave menu and in the menu bar item.

Builds up to 0.1.0-beta.7 have no updater, so the first version with one has to be installed from the DMG by hand.

## Build from source

You need Xcode 27 (macOS 26 SDK) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
```

```bash
xcodegen generate
```

```bash
open Rutawave.xcodeproj
```

Then run the **Rutawave** scheme. To build a release DMG into `build/dmg/` (needs Python 3.11 or later):

```bash
Scripts/make-dmg.sh 0.1.0
```

To run the tests the same way CI does:

```bash
for package in Packages/*/; do swift test --package-path "$package"; done
```

```bash
xcodebuild test -project Rutawave.xcodeproj -scheme Rutawave -destination 'platform=macOS'
```

## How it works

```
┌────────────────────────── RutaWave.app (SwiftUI) ──────────────────────────┐
│  Shell · Home · Explore · Search · Library · Podcasts · Player · Settings  │
│        │                          │                          │              │
│   InnerTube  ◄── cookies ──  Auth (Keychain)           PlayerEngine         │
│   (browse, search, library,                            hidden WKWebView     │
│    likes, queue — JSON API)                            + JS bridge          │
│        │                                                     │              │
│   SystemKit: Now Playing · media keys · notifications · network monitor     │
│   Plugins:   notifications · karaoke lyrics                                 │
└─────────────────────────────────────────────────────────────────────────────┘
```

| Module | Role |
|---|---|
| [`App`](App) | The SwiftUI interface: shell, navigation, screens, player bar, menus |
| [`Packages/InnerTube`](Packages/InnerTube) | Client for the `music.youtube.com` InnerTube API: parsers for shelves, pages, search and lyrics |
| [`Packages/Auth`](Packages/Auth) | Google sign-in in a `WKWebView` and the session in the Keychain |
| [`Packages/PlayerEngine`](Packages/PlayerEngine) | Hidden web player, its command and event bridge, crash recovery |
| [`Packages/SystemKit`](Packages/SystemKit) | Now Playing, remote commands, track notifications, network state |
| [`Packages/Plugins`](Packages/Plugins) | Plugin registry and the built-in plugins |
| [`Packages/AppSettings`](Packages/AppSettings) | User preferences |

The [`docs/`](docs) folder explains the reasoning: [product requirements](docs/00-prd.md), [architecture](docs/02-architecture.md), [roadmap](docs/03-roadmap.md), [design book](docs/07-designbook.md) and [UI spec](docs/08-ui-spec.md). It also covers why audio goes through the site's player and not through direct streams.

## What RutaWave does not do

These are product decisions, not gaps:

- download tracks or cache audio for offline listening;
- block ads or analytics (free accounts and guests hear the ads YouTube serves);
- run on Windows, Linux or iOS, or ship through the App Store.

## License

[MIT](LICENSE). RutaWave is provided as is, without warranty of any kind: you use it at your own risk.
Bundled third-party components and their licenses are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Disclaimer

*RutaWave is an independent project and is not affiliated with, endorsed or sponsored by Google or YouTube.* "YouTube" and "YouTube Music" are trademarks of Google LLC and appear here only to describe what the app works with.

<p align="center"><sub>Made in Ukraine 🇺🇦</sub></p>
