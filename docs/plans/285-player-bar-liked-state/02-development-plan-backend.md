# Development plan: Now-playing like state matches the track's real rating (#285 follow-up)

Branch `bugfix/285-player-bar-liked-state` → PR into `develop`. Planning pass only; no source edited.

## Project shape

XcodeGen (`project.yml` → `Rutawave.xcodeproj`, not committed) · macOS app target `App/` + `AppTests/` (Swift Testing) · local SPM packages under `Packages/` (InnerTube, Music [Catalog / Playback / Library], PlayerEngine, …), each tested with `swift test --package-path` · SwiftUI + Observation (`@MainActor @Observable` models, environment-injected `NowPlayingModel`) · hidden `WKWebView` player (`PlayerEngine` + `bridge.js`) · String Catalog `App/Localizable.xcstrings` (en + uk, `LocalizationCatalogTests` requires a uk value for every key).

## Root cause: what the code proves and what needs a runtime check

Proven from code:
- **(c) Stale carry-over.** `PlayerEngine.commit` (`PlayerEngine.swift:379-394`) never resets `like`. The `.like` handler (`:328-333`) never compares the message's `videoId` with `song?.videoId`. Liked A → unrated B keeps the filled thumb on B until the page reports something different.
- **Two unsynced stores.** The bar reads `PlayerEngine.like` and writes via `PlayerEngine.setLike`. Rows read `LibraryService.rowRatings` and write via `LibraryService.rate`. A row like never reaches the bar. A bar like never reaches the rows. `ratedLike` masks later row changes.
- **Toggle against a wrong value.** `NowPlayingModel.rate` (`NowPlayingModel.swift:156-162`) toggles on `player.like`. A wrong neutral state makes ⌥⌘L send LIKE again instead of removing it.

(c) alone cannot produce the screenshot, where a liked track shows empty. That needs one of the following, and only runtime can tell which:
- **(a)** The hidden page's `#like-button-renderer` `like-status` does not hold the signed-in rating.
- **(b)** The element is replaced after `videodatachange`, so the `MutationObserver` watches a detached node (`bridge.js:175-183`).
- **(d)** A timing variant the BA did not list. `videodatachange` → `postLike` reads the old DOM `like-status` and tags it with the new `video_id`.

**Confirmation step (first task of the implement pass, before any code).** Use a DEBUG build, signed in, and play a liked track from Liked music.
1. Read the "Like / repeat / shuffle" row in `PlayerDebugView` (`App/PlayerDebugView.swift:55`).
2. In Web Inspector (`isInspectable` in DEBUG), run `document.querySelector('#like-button-renderer')?.getAttribute('like-status')`. Also run `document.querySelectorAll('#like-button-renderer').length`, which detects a second, wrong element.
3. Keep a reference to the element (`$0` / a global), skip to the next track, and check whether `document.querySelector('#like-button-renderer') === saved`. This confirms or rules out (b).
4. Capture one signed-in `next` response for that liked track and read `playerOverlays.playerOverlayRenderer.actions[].likeButtonRenderer.likeStatus` and `target.videoId`. For example, add a temporary log of the parsed value, or use Web Inspector's network tab on the hidden page's own `next` call. This confirms or refutes the BA's `[hypothesis]` that signed-in `next` reports `LIKE`. **Do not commit the captured response** (fixture privacy, `FixturePrivacyTests`).

Record the results in `02-development.md`. The fix below holds under (a), (b), (c) and (d). Only one switch depends on step 4 (see Proposal 2).

## Design

The rule: one write path, one read, every source tied to a videoId. There is no new store. `rowRatings` stays the session store, `TrackDetails` (already keyed by videoId, cleared per song and on `.stopped`) carries the server status, and the engine's `like` becomes reliable for the committed song.

Now-playing rating for the current track (`NowPlayingModel.likeRating`), in this order:
1. `library.rowRatings[videoId]`: a rating made in this session from any surface. It is the newest write and is optimistic with rollback.
2. `playerRating`: the player's own status for the current track.
   - It is `currentDetails?.rating` (the `next` overlay status) once details for this song are in.
   - Otherwise it is the engine's page status once details are in or failed.
   - While `next` is pending it is `nil`.
3. `startingRating`: the rating the clicked row showed. It applies only to that videoId and only while `playerRating` is `nil`.
4. The engine's `like`, which is now always about the committed song. Otherwise `.indifferent`.

A track row reads, for the current track: `rowRatings ?? playerRating ?? knownRating ?? song.rating`. For any other track it reads the same as today. The row and the bar can't disagree about the playing track once the player's status is in.

## Files to modify

### Data
- `Packages/InnerTube/Sources/InnerTube/ItemParser.swift`: split the `"LIKE"/"DISLIKE"/"INDIFFERENT"` switch out of the private `rating(_:)` into an internal `static func rating(likeStatus: String?) -> Rating?`. The row parser keeps calling it, so its behaviour is unchanged.
- `Packages/Music/Sources/Playback/WatchNext.swift`: add `public let rating: Rating?`, documented as "the requested track's rating from the player overlay; `nil` when missing or for another video". The init parameter gets `rating: Rating? = nil`, so `AppTests/NowPlayingModelTests.swift:92` and the previews still compile.
- `Packages/InnerTube/Sources/InnerTube/WatchNextParser.swift`: read `playerOverlays.playerOverlayRenderer.actions[].likeButtonRenderer`.
  - Use its `likeStatus` only when its `target.videoId` equals `currentVideoEndpoint.watchEndpoint.videoId`. That way a mismatched overlay is never tagged to the wrong track. All four `next-*` fixtures have both ids and they match (checked).
  - Map the status through `ItemParser.rating(likeStatus:)`.
- `Packages/PlayerEngine/Sources/PlayerEngine/PlayerEngine.swift`:
  - Add `@ObservationIgnored var pageLike: (videoId: VideoID, status: LikeStatus)?`, the page's last report.
  - In `.like(reported, videoId)`, when `videoId` is non-nil and differs from `song?.videoId`, store it in `pageLike` and return `nil`. Otherwise apply it as today: the `ratedLike` override, then dedup. A nil `videoId` keeps today's meaning, "about the current song". Existing tests rely on it, and the bridge only omits the id when `getVideoData` is missing.
  - In `commit`, set `like` from `ratedLike`, then `pageLike`, matching `newSong.videoId`, else `.indifferent`. Emit `.likeChanged` after `.songChanged` when the value changed.
  - In `stop()`, clear `pageLike`.
  - The repeat-one / same-videoId replay skips `commit` (`:354-358`), so the state stays as it is.
- `Packages/PlayerEngine/Sources/PlayerEngine/Resources/bridge.js`: call `watchLike()` instead of `postLike()` after an ad ends, and add `watchLike` to the `loadedmetadata` listener. A like element replaced after `videodatachange` is then re-queried and re-observed (b). The observer then catches the DOM's update from a stale to a fresh status (d). Scope the selector to `ytmusic-player-bar #like-button-renderer` only if step 2 finds more than one element.

### State
- `App/PlayerBar/NowPlayingModel.swift`:
  - Give `TrackDetails` a `var rating: Rating? = nil`, filled from `next.rating` in `loadDetails`.
  - Add `private(set) var startingRating: (videoId: VideoID, rating: Rating)?` and `func noteStartingRating(_ rating: Rating?, for videoId: VideoID)`. A nil rating clears it.
  - Clear it on `.stopped` and in `resetAccountState()`.
  - Add `var playerRating: Rating?` and `var likeRating: Rating` with the order given in Design. Add one `fileprivate` `Rating.init(_ status: LikeStatus)`.
  - `toggleLike` / `toggleDislike` keep the guest prompt. For a signed-in user they call the existing `rate(videoId:_:)` with `likeRating == target ? .indifferent : target` for `player.song?.videoId`, instead of `player.send(.setLike)`. A failure rolls back and shows "Couldn't update the rating" through the existing `LibraryNotice` path. This is Story 4 AC3 on both surfaces.

### UI
- `App/PlayerBar/PlayerBar.swift`: `isOn: nowPlaying.likeRating == .like` / `== .dislike` (lines 166 and 171). The "Paused, liked" preview stays liked: preview details carry no rating, so `playerRating` falls back to `player.like`.
- `App/PlayerBar/MiniPlayer.swift`: the same change at line 86.
- `App/Components/TrackRow.swift`:
  - `rating` uses `nowPlaying.playerRating` for the current track (`isCurrent`), in the order given in Design.
  - `play()` calls `nowPlaying.noteStartingRating(rating, for: song.videoId)` after the ⌘/⇧ selection early return and before `onPlay` / `nowPlaying.play`, so every list's play path records the row's value and a selection click records nothing.
  - Resting indicator: in the main button's `HStack`, before the duration, add a fixed-width slot (`Metrics.iconRow` wide). When `nowPlaying.isSignedIn && rating == .like` it shows `Image(systemName: "hand.thumbsup.fill")` (`.rwIcon(Metrics.iconRow)`, `.textSecondary`). The slot is `.accessibilityHidden(true)`.
  - The slot is inside the row's button, so it adds no focus stop and no dead hit area. The hover cluster's capsule covers it as it covers the duration today. The cluster's Like button keeps its "Like" label and `.isSelected` trait.
  - Append `String(localized: "Liked")` to `accessibilityLabel` when the indicator shows.
- `App/Localizable.xcstrings`: add the `"Liked"` key with uk `"Вподобано"`.

### Not changed
- `AppCommands.swift`: goes through `toggleLike` / `toggleDislike`.
- `PlayerHost.swift` / engine `setLike`: left for `PlayerDebugView`, with no deletion.
- `PlayerPort` and its fakes: the protocol is untouched.
- `App/PlayerPage/*`: see Proposal 7.

## Files to create

None. Tests extend existing files.

## Tests (Swift Testing, existing files)
- `Packages/InnerTube/Tests/InnerTubeTests/WatchNextParserTests.swift`:
  - Every `next-*` fixture parses `rating == .indifferent`.
  - A fixture JSON edited in memory to `LIKE` parses `.like`.
  - A mismatched overlay `target.videoId` parses `nil`.
  - A missing overlay parses `nil`.
  - Use the same in-memory edit pattern as `selecting(_:in:)` and line 92. No new fixture files.
- `Packages/InnerTube/Tests/InnerTubeTests/ItemParserTests.swift`: existing row rating tests keep passing. That is the regression guard for the helper split.
- `Packages/PlayerEngine/Tests/PlayerEngineTests/PlayerEngineTests.swift`:
  - A report for another video does not change `like` and is applied when that song commits.
  - Liked A → commit B with no report resets to `.indifferent` and emits `.likeChanged(.indifferent)`.
  - `stop()` clears the stash.
  - Update `signedInLikeGoesThroughRate` line 175. A `def` report while `abc` plays now returns `nil` and is applied when `def` commits. This change is intended and is stated in the commit.
- `AppTests/NowPlayingModelTests.swift`:
  - Rewrite `signedInLikeTogglesBackToIndifferent` deliberately. It now asserts the `rateVideo` calls `(id, .like)`, `(id, .indifferent)`, `(id, .dislike)` and that `player.sent` has no `.setLike`.
  - New tests:
    - A row like on the current track sets `likeRating`.
    - `next` rating `.like` wins over starting `.indifferent`, and `.indifferent` wins over a stale starting `.like` (Story 3).
    - The starting value shows while `next` is pending and is ignored for another videoId (Story 2).
    - A details failure falls back to `player.like`.
    - A failed rate rolls `likeRating` back and shows the toast.
    - `resetAccountState` and `.stopped` clear the starting value.
    - A guest toggle still prompts and sends nothing.

## Implementation order
1. Run the runtime confirmation step and record the results. Step 4 decides Proposal 2's switch.
2. Make the `ItemParser` helper split, then the `WatchNext.rating` parser, with tests (`swift test --package-path Packages/InnerTube`, then `Packages/Music`).
3. Make the engine videoId tagging and the commit reset, with tests (`swift test --package-path Packages/PlayerEngine`). Then the `bridge.js` re-query.
4. Make the `NowPlayingModel` read/write changes and `TrackDetails.rating`, with AppTests.
5. Change PlayerBar and MiniPlayer to `likeRating`.
6. Make the TrackRow current-track rating, starting-value note, resting indicator and accessibility label. Add the String Catalog key.
7. Run `xcodegen generate`, then `xcodebuild -scheme Rutawave -destination 'platform=macOS' -quiet build` and the AppTests. Then repeat step 1 manually to verify Stories 1-5.

## Proposals

### 1. Every like control, including the bar, mini player and ⌥⌘L / ⌥⌘D, writes through `LibraryService.rate`, so `rowRatings` is the one session store and the bar's `player.send(.setLike)` path is no longer used.
**Why not keep the engine's write and mirror its result into `rowRatings`?** Mirroring needs a new `LibraryService` write method and still leaves `ratedLike` masking a later row change. Routing through `LibraryService` gives sync both ways, optimistic display and Story 4's rollback plus error toast with no new code path. The engine path today only logs a failure. Background: FR4 is `[inference]` in the spec.
Alternatives:
- 1a — Keep engine writes and mirror them on success: two writers, `ratedLike` masking stays.
- 1b — Keep both paths unsynced: Story 4 fails.

### 2. The player's own status for the playing track comes from the `next` overlay `likeStatus` first, and from the hidden page's status only when `next` gives none or fails. If the runtime check finds that a signed-in `next` reports `INDIFFERENT` for a liked track, the parser is not wired (`TrackDetails.rating` stays `nil`) and the page status is used alone.
**Why not trust the page first?** The page's DOM status is the prime suspect for this bug ((a), (b), (d)). `next` is the response the page itself renders from, and the app already fetches it on every song change, so it costs no extra request. The fallback rule keeps the bar from being stuck wrong if the BA's `[hypothesis]` about signed-in `next` turns out false.
Alternatives:
- 2a — Page status first, `next` as fallback: depends on the buggy DOM path.
- 2b — `next` only, ignore the page: wrong if `next` fails or the hypothesis is false.

### 3. The engine ties the page's like reports to their videoId: it keeps a report for a not-yet-committed song, applies it when that song commits, and otherwise resets to not rated on every new song. The bridge re-queries the like element on `loadedmetadata` and after an ad.
Background: the bridge part rests on root-cause candidates (b) and (d), which are `[hypothesis]` until the runtime check; the engine part fixes (c), which the code proves.
**Why not rely on `next` alone and leave the engine?** The engine status is the fallback in Proposal 2 and the value shown before `next` arrives when no row value is known. Without the reset, liked A leaks onto B (Story 2 AC1). Without the stash, B's report that arrives before the artwork-delayed commit is dropped or tagged to A.
Alternatives:
- 3a — Engine fix only, no bridge change: a replaced element (b) stays unwatched.
- 3b — Add `likeVideoId` to `PlayerPort`: changes the protocol and four fakes for the same result.

### 4. A liked row shows a filled thumbs-up in a fixed-width slot just before the duration, inside the row's main button. The slot is reserved on every row so the columns stay aligned, is hidden from accessibility, and the row's spoken label gains "Liked".
**Why not show the cluster's own Like button at rest?** At rest it would float over the album or title column with no capsule behind it. Making it the only visible part of the cluster leaves a focusable button over other content. Inside the main button the glyph never covers the duration, adds no focus stop, and the hover cluster still covers it as today. This answers BA open question 2. Background: FR6 (unliked rows look the same at rest) and the no-dead-hit-area requirement are `[inference]`. The reserved slot does shift unliked rows' title and album columns by one icon width; their duration stays at the trailing edge. 4b keeps unliked rows unchanged, at the cost of misaligned columns.
Alternatives:
- 4a — The Like button stays visible in the cluster at rest: overlaps other columns, adds a resting focus target.
- 4b — A slot only on liked rows: the album column shifts between liked and unliked rows.

### 5. The row of the playing track uses the player's status for that track once it is in, so queue, search, home and album rows show the right like for the current track. Other rows show the indicator only where the response carries `likeStatus`.
**Why not parse ratings for queue and other rows too?** `next` queue rows and most shelf responses carry no per-row `likeStatus` (`WatchNextParser`, `ItemParser.queueItem`). Covering them would need extra requests per list. The current-track fallback answers BA open question 3 with no extra request and makes the bar and the current row agree. Background: the claim that those surfaces lack the field is `[fact]` for the queue and `[inference]` for the rest.
Alternatives:
- 5a — No current-row fallback: queue rows never show the playing track's like.
- 5b — Fetch ratings for every listed track: extra requests, out of scope.

### 6. The starting value is the rating the clicked row showed (`rowRatings`, then `knownRating`, then `song.rating`), recorded in `TrackRow.play()` for every list's play path. A track reached by auto-advance or Next has no starting value and shows the engine's status until `next` arrives.
**Why not remember every rating any row has shown this session?** That is the third store the spec warns against. The clicked row is the case the user sees (Story 2 AC2). Auto-advance resolves within one `next` round trip. Background: FR2 rests on the brief's decision.
Alternatives:
- 6a — Record only in `NowPlayingModel.play`: misses lists that pass `onPlay`, and misses `knownRating`.
- 6b — No starting value: brief neutral flash on every liked track.

### 7. The player page stays as it is, with no new Like control. The player bar stays visible above it and shows the corrected state.
**Why not add a Like control to the player page?** It has none today (BA open question 1, `[fact]`). Adding one is a new feature, not this bug's fix, and the bar already serves that screen.
Alternatives:
- 7a — Add Like/Dislike to the player page: new UI scope and design.

## Convention skills to invoke during implementation
- `swift-foundation:swift-conventions`
- `swift-foundation:swift-testing`
- `apple-plugin:swiftui-state`
- `apple-plugin:swiftui-conventions`
- `apple-plugin:macos-app`
- `apple-plugin:apple-testing`

## Risks and edge cases
- **Unconfirmed `next` hypothesis.** Handled by Proposal 2's switch. If neither `next` nor the page reports the signed-in rating, the bar shows only session and starting values. Raise that as a BLOCKER rather than adding a per-track `get_song`/`like` request.
- **YouTube Music DOM / InnerTube changes.**
  - The overlay path is guarded: a missing or mismatched overlay gives `nil` and the code falls back.
  - The bridge change only re-queries.
- **Ads.** `postLike` is already silent during ads, and the stash keys on the reported id. The current-track check means an ad's id never matches the committed song.
- **Late `next`.** `loadDetails` already drops responses for a song that is no longer current, and `currentDetails` gates on the videoId.
- **Repeat-one / same-id replay.** There is no commit, so `like`, `details` and `startingRating` stay as they are, which is correct.
- **Account switch / sign-out.** Already handled or added:
  - `rowRatings` is reset by `library.reset()`.
  - `details` and `startingRating` are cleared on `.stopped` and in `resetAccountState`.
  - The engine `stop()` clears `pageLike` and `like`.
  - Guests see no indicator (`isSignedIn` check) and still get the sign-in prompt.
- **Row layout.** The reserved slot narrows the flexible title and album columns by one icon width on every row. Check the compact and numbered densities and the narrowest window.
- **Bar write moves from `PlayerHost`'s client to `NowPlayingModel`'s.** Both are `InnerTubeClient(session: session)` on the same `AuthSession` (`RutawaveApp.swift:117,121`, `PlayerHost.swift:64`), so the channel is the same. `client` is nil only in the DEBUG UI-test fixture mode, which is a guest; there the toggle prompts before reaching `rate(videoId:)`.
- **Episodes.** Episodes have no overlay, so the rating is `nil`, behaviour stays as today and the toggle is unchanged.
- **Changed test expectations.** Two existing tests change on purpose (`signedInLikeTogglesBackToIndifferent`, `signedInLikeGoesThroughRate` line 175). None are skipped.

## Contract for frontend
No frontend contract
