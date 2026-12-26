# 04. The original's plugins and what happens to them

41 plugin identifiers were found in the original **[bundle]**.

The "What it does" column is based on the plugin name and general knowledge of
the `pear-desktop` project. Plugins were **not traced** individually; before
implementing one, check its source in the repository.

Labels in the "Decision" column:
- **Shipped** — in the app, under Settings → Extras;
- **1.1** — a candidate for the first release after 1.0.0 ([milestone](https://github.com/AratKruglik/ruta-wave/milestone/5));
- **Built in** — in a native interface this is an ordinary property, not a plugin;
- **Later** — moved after 1.0.0, not scheduled;
- **Dropped** — planned once, then closed as not planned: the audio plugins on 2026-11-26, the rest on 2026-12-23 in the 1.0.0 review;
- **No** — never planned.

| # | Plugin | What it does | Decision | In the Swift version |
|---|---|---|---|---|
| 1 | `album-actions` | action buttons for a whole album (like or dislike all tracks) | Built in | album context menu |
| 2 | `album-color-theme` | interface theme from the artwork colour | Dropped ([#46](https://github.com/AratKruglik/ruta-wave/issues/46)) | no plugin needed: the interface already takes its colours from the artwork (Settings → General → *Use artwork colours*) |
| 3 | `ambient-mode` | blurred glow around the video or artwork | Dropped ([#46](https://github.com/AratKruglik/ruta-wave/issues/46)) | the interface already takes its colours from the artwork |
| 4 | `amuse` | integration with the 6K Labs Amuse widget | Dropped ([#50](https://github.com/AratKruglik/ruta-wave/issues/50)) | no request for it; a user's request can reopen it |
| 5 | `api-server` | local HTTP and WebSocket control API | Dropped ([#45](https://github.com/AratKruglik/ruta-wave/issues/45)) | nobody asked for it, and it adds a listening port to maintain and secure |
| 6 | `audio-compressor` | dynamic range compressor | Dropped ([#41](https://github.com/AratKruglik/ruta-wave/issues/41)) | Web Audio cannot reach the stream (#40) |
| 7 | `auth-proxy-adapter` | support for authenticated proxies (SOCKS) | No | the system proxy is used |
| 8 | `blur-nav-bar` | blurred navigation bar | Built in | SwiftUI materials |
| 9 | `captions-selector` | caption selection | Later (#12) | command through the bridge, menu in the player |
| 10 | `clock` | shows a clock in the interface | Dropped ([#50](https://github.com/AratKruglik/ruta-wave/issues/50)) | no request for it; a user's request can reopen it |
| 11 | `crossfade` | smooth transition between tracks | Dropped ([#42](https://github.com/AratKruglik/ruta-wave/issues/42)) | Web Audio cannot reach the stream (#40) |
| 12 | `custom-output-device` | audio output device selection | Dropped ([#44](https://github.com/AratKruglik/ruta-wave/issues/44)) | macOS already picks the output device |
| 13 | `disable-autoplay` | do not start playback automatically | 1.1 ([#37](https://github.com/AratKruglik/ruta-wave/issues/37)) | pause after `songChanged` under a condition |
| 14 | `discord` | Discord Rich Presence | Later ([#36](https://github.com/AratKruglik/ruta-wave/issues/36)) | Discord's local IPC socket, no SDK |
| 15 | `do-not-track` | blocks analytics requests | No | the same class of interference as ad blocking |
| 16 | `downloader` | downloads tracks to files | **No** | violates YouTube's terms and copyright |
| 17 | `equalizer` | equalizer | Dropped ([#41](https://github.com/AratKruglik/ruta-wave/issues/41)) | Web Audio cannot reach the stream (#40) |
| 18 | `exponential-volume` | exponential volume curve | 1.1 ([#37](https://github.com/AratKruglik/ruta-wave/issues/37)) | transform the value before `setVolume` |
| 19 | `in-app-menu` | app menu inside the window | Built in | the system menu bar |
| 20 | `lumiastream` | Lumia Stream integration | Dropped ([#50](https://github.com/AratKruglik/ruta-wave/issues/50)) | no request for it; a user's request can reopen it |
| 21 | `music-together` | listening together over PeerJS | Dropped ([#50](https://github.com/AratKruglik/ruta-wave/issues/50)) | no request for it; a user's request can reopen it |
| 22 | `navigation` | back and forward buttons | Built in | `NavigationStack` |
| 23 | `notifications` | track-change notifications | Shipped | `UNUserNotificationCenter` |
| 24 | `performance-improvement` | web page optimizations | No | a native UI does not need them |
| 25 | `picture-in-picture` | picture-in-picture mode | Later (#12) | music videos only; needs a visible web view |
| 26 | `playback-speed` | playback speed | 1.1 ([#37](https://github.com/AratKruglik/ruta-wave/issues/37)) | `video.playbackRate` through the bridge |
| 27 | `precise-volume` | precise volume step, hotkeys | 1.1 ([#37](https://github.com/AratKruglik/ruta-wave/issues/37)) | logic in Swift, value through the bridge |
| 28 | `quality-changer` | quality selection | Dropped ([#39](https://github.com/AratKruglik/ruta-wave/issues/39)) | needs the site player to expose quality selection, which was never confirmed |
| 29 | `scrobbler` | Last.fm and ListenBrainz | 1.1 ([#35](https://github.com/AratKruglik/ruta-wave/issues/35)) | `URLSession`, keys in the Keychain |
| 30 | `shortcuts` | global hotkeys | 1.1 ([#38](https://github.com/AratKruglik/ruta-wave/issues/38)) | Carbon `RegisterEventHotKey` |
| 31 | `skip-disliked-songs` | skips disliked tracks | 1.1 ([#37](https://github.com/AratKruglik/ruta-wave/issues/37)) | `next` after `songChanged` if the status is dislike |
| 32 | `skip-silences` | skips silence | Dropped ([#43](https://github.com/AratKruglik/ruta-wave/issues/43)) | Web Audio cannot reach the stream (#40) |
| 33 | `sponsorblock` | skips segments using SponsorBlock data | Dropped ([#44](https://github.com/AratKruglik/ruta-wave/issues/44)) | a third-party service for little gain in a music app |
| 35 | `taskbar-mediacontrol` | buttons on the Windows taskbar | No | Windows only |
| 36 | `touchbar` | Touch Bar controls | Dropped ([#46](https://github.com/AratKruglik/ruta-wave/issues/46)) | Touch Bar Macs are no longer made |
| 37 | `transparent-player` | transparent player window | Built in | window materials |
| 38 | `tuna-obs` | sends the track to OBS (Tuna plugin) | Dropped ([#50](https://github.com/AratKruglik/ruta-wave/issues/50)) | no request for it; a user's request can reopen it |
| 39 | `unobtrusive-player` | hides the player while scrolling | Built in | player bar behaviour |
| 40 | `video-toggle` | switches between video and artwork | Later (#12) | the native UI shows artwork by default; video is a separate mode |
| 41 | `visualizer` | audio visualization | Dropped ([#43](https://github.com/AratKruglik/ruta-wave/issues/43)) | Web Audio cannot reach the stream (#40) |

## Summary

| Decision | Count |
|---|---|
| Shipped | 1 |
| 1.1 | 7 |
| Later (`discord`; music video mode, #12) | 4 |
| Built into the native UI | 6 |
| Dropped on 2026-12-23 (#39, #44, #45, #46, #50) | 12 |
| Dropped on 2026-11-26 (#41, #42, #43) | 5 |
| No | 5 |

## Notes

- **Ad blocking.** The `@ghostery/adblocker-electron` library is among the
  original's dependencies, but text search found no separate entry for it among
  the 41 plugin identifiers — it may be enabled another way or have a different
  name. The Swift version does not implement ad blocking.
- **Audio plugins** (6, 11, 12, 17, 32, 41) run inside the player page: the app
  injects JS that builds a Web Audio graph around the `<video>` element. Only
  the settings interface is native. **Blocked: the #40 spike was a no-go**
  ([05 risk 7](05-risks-and-scope.md)). WebKit does not route the page's MSE
  stream through `MediaElementSource`, so audio bypasses any graph built in the
  page. All six are dropped.
- **Synced lyrics** (original `synced-lyrics`, #34) is not listed above: it is a
  built-in part of the player page Lyrics tab, not a plugin. The first version
  has no romanization; the original's dictionaries (kuromoji, pinyin-pro and
  others) are not needed. If wanted later, `CFStringTransform` from the system
  SDK can be used.
