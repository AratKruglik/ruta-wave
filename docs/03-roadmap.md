# 03. Roadmap

Seven development stages and an eighth for building the DMG.
After each one the app launches and does something useful.
There are deliberately no day estimates: stages 1–3 contain unknowns the rest depends on.

The order is by risk: first whatever could stop the project
(sign-in → data → audio), then the interface, and plugins last.

The stages led to the 0.1 and 0.2 betas. Since 2026-12-23 releases follow
milestones, not stages: [1.0.0](https://github.com/AratKruglik/ruta-wave/milestone/4) is the first stable release
(checklist in [#308](https://github.com/AratKruglik/ruta-wave/issues/308)) and [1.1](https://github.com/AratKruglik/ruta-wave/milestone/5) comes after it. The plugin
release once planned as 0.2.0 was dropped ([#47](https://github.com/AratKruglik/ruta-wave/issues/47)); 0.2.x shipped without it.

---

## Stage 0. Preparation

- [ ] `git init`, `.gitignore` for Xcode and Swift.
- [x] Choose the app name and bundle ID: **RutaWave**, `dev.kruhlyk.rutawave` (was Redwave) ([00](00-prd.md#1-name-and-positioning)); the icon is done (2026-11-25, [spec](superpowers/specs/2026-11-25-app-icon-design.md)), pending the trademark review of [#28](https://github.com/AratKruglik/yt-music-mac/issues/28).
- [ ] Xcode project: macOS 14+, Swift 6, an empty window.
- [ ] `Packages/` directory with empty packages from [02](02-architecture.md#12-repository-layout).

**Done when:** `xcodebuild build` and `swift test` in every package pass.

---

## Stage 1. Sign-in and session

The goal is to prove that Google sign-in works in a `WKWebView`. If it does not,
the plan is revised before the rest of the code is written.

- [ ] `Auth`: a window with a `WKWebView`, Safari User-Agent, URL
      `accounts.google.com/ServiceLogin?ltmpl=music&service=youtube&continue=…`.
- [ ] Detecting a successful sign-in: navigation returned to `music.youtube.com`
      and the store contains the `SAPISID` cookie.
- [ ] Read cookies from `WKHTTPCookieStore`, save them to the Keychain.
- [ ] `InnerTube`: a minimal client — `WEB_REMIX` context, `SAPISIDHASH`
      signature, a single `account/account_menu` request.
- [ ] Screen: account name and avatar, a "Sign out" button.
- [ ] Sign-out: clear the Keychain and website data.
- [ ] Test of the `SAPISIDHASH` signature on a known vector.

**Done when:** after signing in and relaunching, the app shows the account name
without signing in again; after "Sign out" it asks to sign in again.

**Decision point:** if Google blocks sign-in in the web view even with a Safari
User-Agent, stop and pick a fallback (importing cookies from a browser, or
sign-in through `ASWebAuthenticationSession`) before going further.

---

## Stage 2. InnerTube client

- [ ] Fetch `INNERTUBE_CLIENT_VERSION` from the `music.youtube.com` page and cache it.
- [ ] Typed requests: `browse`, `search`, `music/get_search_suggestions`,
      `next`, `like/*`, `playlist/*`, `browse/edit_playlist`.
- [ ] `continuation` support — a `Page<T>` type with paging.
- [ ] `JSONValue` and helpers for walking "renderer" structures.
- [ ] Parsers: home (shelves), explore, search results, suggestions, album,
      artist, playlist, library (playlists, songs, albums, artists), history,
      "up next" queue.
- [ ] Models: `Song`, `Album`, `Artist`, `Playlist`, `Shelf`, `SearchResults`.
- [ ] Fixtures: save real responses and strip personal data from them.
- [ ] Unit tests of every parser on the fixtures.
- [ ] Error handling: 401 → session invalid → sign-in window; network errors
      with a retry; an unknown block in a response is skipped and logged.

**Done when:** parser tests pass; from the command line or a temporary screen
you can fetch home, search results for a query and the contents of a playlist.

---

## Stage 3. Playback engine

- [ ] `PlayerEngine`: hidden `WKWebView` attached to a window; verify that audio
      does not stop when the window is minimized or hidden.
- [ ] `bridge.js`: waiting for the player, event subscriptions, the command function.
- [ ] Check on the live page which player methods are really available
      (the list in [02](02-architecture.md#42-js-bridge) is labelled unverified);
      on any mismatch, consult the `pear-desktop` source.
- [ ] `PlayerCommand`, `PlayerEvent`, `SongInfo`; the event `AsyncStream`.
- [ ] Build `SongInfo` from the player response; title cleaning; artwork selection.
- [ ] Commands: play, pause, next, previous, seek, volume, mute, shuffle, repeat, like.
- [ ] Read and change the queue through the bridge.
- [ ] Failure handling: the page did not load, the player did not appear within
      N seconds, the track is unavailable, the web view crashed (reload and
      restore the position).
- [ ] Tests: title cleaning; integration test "load → `songChanged` → pause → seek".

**Done when:** from a test window with a `videoId` field and buttons, a track
plays, every command works, and the log shows the event stream with a correct `SongInfo`.

---

## Stage 4. Main interface

- [ ] Skeleton: `NavigationSplitView`, sidebar, `NavigationStack`, routes.
- [ ] Player bar: artwork, title, artist, buttons, position slider, volume,
      like, shuffle, repeat, queue button.
- [ ] Home: horizontally scrolling shelves.
- [ ] Explore.
- [ ] Search: toolbar field, suggestions, filters, results.
- [ ] Album page.
- [ ] Artist page.
- [ ] Playlist page with paging.
- [ ] Library: playlists, songs, albums, artists, liked.
- [ ] Queue panel: view, jump, drag to reorder, remove.
- [ ] Context menus: play next, add to queue, add to playlist, go to album or
      artist, share link.
- [ ] Loading states, empty states, errors with a retry button.
- [ ] Keyboard: space, arrows, ⌘F, ⌘L and so on.
- [ ] Accessibility: VoiceOver labels, focus order.

**Done when:** you can sign in, find a track through search or the library,
start it, and control playback and the queue without touching the web interface.

---

## Stage 5. macOS integration

- [x] Now Playing through the page's Media Session, driven from an isolated
      `WKContentWorld`: title, artist, album, artwork, position.
- [x] Media keys and headphones through Media Session action handlers: play,
      pause, next, previous, seek to a position. Skip ±10 s is not offered
      (02 §8).
- [x] WebKit Media Session conflict: the page's own Media Session is blocked at
      document start, so there is a single entry (risk 5).
- [ ] Track-change notifications with artwork (can be turned off in settings).
- [ ] App menu: Playback, View, Go.
- [ ] Menu bar item with mini controls.
- [ ] Dock menu.
- [ ] Settings window: General, Playback, Plugins, Account.
- [ ] `resumeOnStart`: store track, playlist and position; restore paused.
- [ ] Starting page, always on top, launch at login.
- [ ] Mini player.
- [ ] Handling `music.youtube.com/...` links dropped on the icon or opened
      through "Open with".

**Done when:** media keys and Control Centre control playback, and after a
relaunch the app returns to the last track.

---

## Stage 6. Plugins, first wave

- [x] Infrastructure: `Plugin` protocol, registry, toggles in settings, `PluginContext`.
- [x] `notifications` (move from stage 5 into plugin form).
- [x] Synced lyrics, built into the player page Lyrics tab (not a plugin): lyrics
      source, synchronized line highlighting.
- [x] Karaoke lyrics: word-by-word highlight, experimental ([#79](https://github.com/AratKruglik/ruta-wave/issues/79)).

Moved to 1.1:

- [ ] [#35](https://github.com/AratKruglik/ruta-wave/issues/35) `scrobbler`: Last.fm (`ws.audioscrobbler.com/2.0/`) and ListenBrainz
      (`api.listenbrainz.org/1/`); keys in the Keychain.
- [ ] [#37](https://github.com/AratKruglik/ruta-wave/issues/37) `precise-volume`: volume step, hotkeys, scrolling.
- [ ] [#37](https://github.com/AratKruglik/ruta-wave/issues/37) `exponential-volume`.
- [ ] [#37](https://github.com/AratKruglik/ruta-wave/issues/37) `playback-speed`.
- [ ] [#37](https://github.com/AratKruglik/ruta-wave/issues/37) `skip-disliked-songs`.
- [ ] [#37](https://github.com/AratKruglik/ruta-wave/issues/37) `disable-autoplay`.
- [ ] [#38](https://github.com/AratKruglik/ruta-wave/issues/38) `shortcuts`: configurable global hotkeys.

Later or dropped:

- `discord`: Rich Presence through Discord's local IPC socket — later ([#36](https://github.com/AratKruglik/ruta-wave/issues/36)).
- `quality-changer` — dropped ([#39](https://github.com/AratKruglik/ruta-wave/issues/39)).
- `captions-selector`, `video-toggle` — later, music video mode is deferred ([#12](https://github.com/AratKruglik/yt-music-mac/issues/12)).

**Done when:** every shipped plugin can be turned on and off without a relaunch and has
unit tests for its logic.

---

## Stage 7. Plugins, second wave

This stage is dropped; the reasons are in [04](04-plugins.md).

- `equalizer`, `audio-compressor` ([#41](https://github.com/AratKruglik/ruta-wave/issues/41)), `crossfade` ([#42](https://github.com/AratKruglik/ruta-wave/issues/42)), `visualizer`,
  `skip-silences` ([#43](https://github.com/AratKruglik/ruta-wave/issues/43)) — dropped 2026-11-26, after the Web Audio spike
  ([#40](https://github.com/AratKruglik/ruta-wave/issues/40)) was a no-go ([05 risk 7](05-risks-and-scope.md)).
- `custom-output-device`, `sponsorblock` ([#44](https://github.com/AratKruglik/ruta-wave/issues/44)), `api-server` ([#45](https://github.com/AratKruglik/ruta-wave/issues/45)),
  `album-color-theme`, `ambient-mode`, `touchbar` ([#46](https://github.com/AratKruglik/ruta-wave/issues/46)) — dropped 2026-12-23.
  The artwork colours themselves are built into the interface.
- `amuse`, `clock`, `lumiastream`, `music-together`, `tuna-obs` — dropped
  2026-12-23 ([#50](https://github.com/AratKruglik/ruta-wave/issues/50)); a request from a user can reopen any of them.
- `picture-in-picture` — later, music video mode is deferred ([#12](https://github.com/AratKruglik/yt-music-mac/issues/12)).

---

## Stage 8. Building the DMG

The app is distributed as a DMG file, not through the App Store (a no-go, [#197](https://github.com/AratKruglik/ruta-wave/issues/197)). The build
script is worth adding right after stage 5, so working builds can be installed
on your own machine.

- [ ] Release configuration: Hardened Runtime, no sandbox, architecture
      arm64 only (decided in [#29](https://github.com/AratKruglik/yt-music-mac/issues/29)).
- [ ] `scripts/build-dmg.sh`:
      1. `xcodebuild archive` → `xcodebuild -exportArchive` (the `mac-application`
         method, no Developer ID);
      2. ad-hoc signing: `codesign --force --deep --sign -`;
      3. a temporary folder with the `.app` and a symlink to `/Applications`;
      4. `hdiutil create -volname … -srcfolder … -format UDZO` → `<Name>-<version>-arm64.dmg`.
- [ ] The version comes from a single place (`MARKETING_VERSION`) and ends up in the file name.
- [ ] Check: mount the DMG, drag to `/Applications`, launch, sign in, play a track.

There are two signing options; which one is used determines how the app opens for other people:

| Option | What it needs | How it opens |
|---|---|---|
| **Developer ID + notarization** | paid Apple Developer Program; `codesign --options runtime`, `xcrun notarytool submit --wait`, `xcrun stapler staple` for the `.app` and the `.dmg` | double-click, no warnings |
| **No Developer ID** (ad-hoc signature) | nothing | Gatekeeper blocks it; the user allows the launch in "System Settings → Privacy & Security" or removes the quarantine flag with `xattr -dr com.apple.quarantine` |

**Chosen: no Developer ID** (user's decision, 2026-11-18). The script signs the
app ad-hoc (`codesign --force --deep --sign -`) — on Apple Silicon an app with
no signature at all does not launch. There is no notarization.

Consequences:
- on the machine where the app was built it launches without obstacles, because
  it carries no quarantine flag;
- on another Mac, after downloading the DMG, Gatekeeper blocks the first launch;
  the README needs instructions: "System Settings → Privacy & Security → Open
  Anyway" or `xattr -dr com.apple.quarantine /Applications/<Name>.app`;
- the ad-hoc signature changes with every build, so Keychain access and system
  permissions may be requested again after an update;
- Sparkle works without a Developer ID too (updates are signed with your own EdDSA key).
- Superseded from 0.1.0-beta.6: release builds are signed with a Developer ID and notarized (#188), so these consequences now apply only to local and fork builds.

**Done when:** one command produces the DMG, and the app from it installs and
works on a clean user account.

---

## Before the first public release

- [x] ~~README instructions on allowing a non-notarized app to launch~~: releases are signed with a Developer ID and notarized from 0.1.0-beta.6 (#188).
- [ ] Auto-update (Sparkle) from GitHub Releases, with stable and beta channels and an appcast on GitHub Pages at `rutawave.kruhlyk.pro` (#109): built and keyed, waiting for the first update delivered end to end.
- [ ] README: installing from the DMG, limitations, disclaimer of any affiliation with Google.
- [ ] Review the name, icon and copy for Google trademarks.
- [x] License review: MIT (`LICENSE`); no code or text from `pear-desktop` was found in the app, and
      bundled components are listed in `THIRD_PARTY_NOTICES.md` (#194).
