# Business Analysis: Now-playing like state matches the track's real rating (#285 follow-up)

## Executive summary
The "now playing" controls (player bar, mini player, the Like menu command) show an empty thumbs-up for a track the user has liked, while the track's row shows it filled. We fix this so the now-playing like state always matches the current track's rating. We also show liked rows with a filled thumbs-up that stays visible without hovering. The point is that one track shows one like state on every surface.

## Functional requirements
1. Every now-playing like control shows the current track's rating. That means the player bar Like/Dislike (`App/PlayerBar/PlayerBar.swift:164-172`) and the mini player Like (`App/PlayerBar/MiniPlayer.swift:85-86`). A liked track shows a filled thumbs-up. `[user]`: brief, "Decisions from grilling", scope. The surfaces were checked: they all read `player.like` `[fact]` (`PlayerBar.swift:166,171`, `MiniPlayer.swift:86`).
2. When a new track starts, the now-playing state never carries over the previous track's rating. Until the player's own status arrives, it starts from the rating the app already knows for that track (row value). If the app knows nothing, it starts as not rated. `[user]` — brief, decision "a row's value is only a starting value until that status arrives". It rests on a `[fact]`: `PlayerEngine.commit` does not reset `like` (`Packages/PlayerEngine/Sources/PlayerEngine/PlayerEngine.swift:379-394`). Only `stop()` resets it (`:140`).
3. When the player's own server status for the current track arrives, it replaces the starting value. It wins even when a row says something else. `[user]`: brief, decision "Player's own data".
4. A like or unlike made anywhere in this session shows up on all surfaces for the same track. A row like on the playing track updates the bar. A bar like updates that track's rows. `[inference]`: this rests on the brief's "consistent everywhere" and on two `[fact]`s:
   - Rows read `rowRatings ?? knownRating ?? song.rating` (`App/Components/TrackRow.swift:52`). Row likes go through `LibraryService.rate` (`Packages/Music/Sources/Library/LibraryService.swift:30-44`).
   - The bar reads `PlayerEngine.like`. Bar likes go through `PlayerEngine.setLike` (`PlayerEngine.swift:226-242`).
   - Nothing syncs the two stores.
5. A track row whose rating is "liked" shows a filled thumbs-up without hover, focus or selection. `[user]`: brief, grilling scope "Also always-visible row like". Today the whole action cluster has opacity 0 unless the row is hovered, focused or selected `[fact]` (`TrackRow.swift:51,100-102`).
6. Rows that are not liked look the same as today at rest. Disliked rows get no always-visible indicator. `[inference]`: the grilling decision names only the liked (filled thumbs-up) indicator.
7. The Like/Dislike menu commands and ⌥⌘L / ⌥⌘D keep toggling against the corrected state. Liking a track that already shows as liked removes the like. `[fact]`: `NowPlayingModel.rate` toggles on `player.like == status` (`App/PlayerBar/NowPlayingModel.swift:156-162`), so a wrong `player.like` makes ⌥⌘L send LIKE again instead of removing it.

## Non-functional requirements
- Performance: no extra network request per track if avoidable. `[fact]`: a `next` request already goes out on every song change (`NowPlayingModel.swift:352-380`), and its response may carry the status (see API sketch).
- Security: ratings remain signed-in only. A guest still gets the sign-in prompt and no rating is sent `[fact]` (`NowPlayingModel.swift:157-160`, `PlayerEngine.swift:227-229`). Never route credentials through app code (CLAUDE.md).
- Compliance / accessibility:
  - The always-visible indicator keeps the "Like" label and the selected trait (`TrackRow.swift:246-260`).
  - The bar keeps the Differentiate Without Color variant (`App/Components/ButtonStyles.swift:136-147`).
  - The resting-state indicator should not be a dead hit area that traps keyboard focus in a new way `[inference]`.
- State on account switch: the corrected state must reset with the account. `LibraryService.reset` (`LibraryService.swift:72-75`) and engine `stop()` (`PlayerEngine.swift:116-148`) do this today `[fact]`.

## User stories (Gherkin)

### Story 1: Bar shows a liked track as liked
**As a** signed-in listener
**I want** the player bar's thumbs-up filled when the playing track is liked
**So that** I can trust the bar and don't like a track twice by accident

**Acceptance criteria:**
- Given I am signed in and "Waterfall" is in my Liked music, When I play it from Liked music, Then the player bar and mini player show a filled thumbs-up (FR1).
- Given that track is playing and shows as liked, When I press ⌥⌘L, Then the like is removed and both the bar and the row show it as not liked (FR7, FR4).

### Story 2: Next track does not inherit the previous rating
**As a** listener
**I want** each track's rating shown on its own
**So that** a liked track's state doesn't leak onto the next one

**Acceptance criteria:**
- Given liked track A is playing, When playback moves to unrated track B, Then the bar shows an empty thumbs-up for B, also before any server status for B arrives (FR2).
- Given unrated A is playing, When playback moves to liked B whose row is known as liked, Then the bar shows filled at once and stays filled after the status arrives (FR2, FR3).

### Story 3: Server status wins over a stale row
**As a** listener who also uses YouTube Music elsewhere
**I want** the bar to follow the server's status for the playing track
**So that** an unlike made in another app is reflected

**Acceptance criteria:**
- Given a row shows track A as liked (stale page), and A was unliked on another device, When I play A, Then the bar may first show filled. Once the player's status for A arrives, it shows empty (FR3).
- Given the status arrives for a track that is no longer current, When it is applied, Then it does not change the bar for the new current track (FR2, FR3).

### Story 4: Rating changes stay in sync during the session
**As a** listener
**I want** a like from a row or from the bar to show up on both
**So that** the app never shows two different answers for the same track

**Acceptance criteria:**
- Given track A is playing and its row is visible, When I like A from the row, Then the bar shows filled without changing tracks (FR4).
- Given track A is playing, When I like it from the bar, Then A's row (any list currently showing it) shows filled (FR4, FR5).
- Given the rating request fails, When the error toast shows, Then the bar and the row both return to the previous state (FR4; matches `LibraryService.swift:38-41`).

### Story 5: Liked rows show it without hovering
**As a** listener scanning a list
**I want** liked songs to show a filled thumbs-up at rest
**So that** I see which songs I've liked without hovering each row

**Acceptance criteria:**
- Given a list where some rows are liked, When nothing is hovered, focused or selected, Then each liked row shows a filled thumbs-up and other rows show no rating control (FR5, FR6).
- Given a liked row, When I hover it, Then the full action cluster appears as today, with Like filled (FR5).
- Given a guest, When a list shows rows, Then no liked indicator is shown, because guests have no ratings (`[inference]`: guest responses carry INDIFFERENT, see fixtures).

## Data model sketch
These are existing types. Nothing new is required.
- `LikeStatus` (`.like/.dislike/.indifferent`): the player's state (`Packages/Music/Sources/Playback/PlayerState.swift:4`). It is exposed as `PlayerPort.like` (`PlayerPort.swift:14`) and changed through `PlaybackEvent.likeChanged` (`PlaybackEvent.swift:10`) `[fact]`.
- `Rating`: the row/library rating. `Track.rating` is filled by `ItemParser.rating` from the row menu's `likeButtonRenderer.likeStatus` (`Packages/InnerTube/Sources/InnerTube/ItemParser.swift:214-223`) `[fact]`.
- `LibraryService.rowRatings: [VideoID: Rating]`: session overrides for rows (`LibraryService.swift:13`) `[fact]`.
- `PlayerEngine.ratedLike`: the last bar rating, by videoId. It overrides the page's stale reports (`PlayerEngine.swift:46-47,329`) `[fact]`. It is set only by bar likes, never by row likes. A row change after a bar change on the same track is therefore masked by `ratedLike` `[inference from :329]`.
- `TrackRow.knownRating`: a caller-supplied rating. The library songs list passes `.like` (`App/Library/LibraryScreen.swift:172`) `[fact]`.
- Queue rows (`NowPlayingModel.queueSongs`, `NowPlayingModel.swift:285-293`) build `Track` without a rating. `WatchNext.queueItem` does not parse one either (`WatchNextParser.swift:33-44`, `ItemParser.swift:128-137`) `[fact]`.

## API contract sketch (internal types / InnerTube fields)
- Hidden page → engine:
  - `bridge.js` posts `{type:"like", status, videoId}` from `#like-button-renderer`'s `like-status` attribute. It posts on attach, on `videodatachange`, after an ad, and on attribute mutation (`Packages/PlayerEngine/Sources/PlayerEngine/Resources/bridge.js:167-183,251,260,276`) `[fact]`.
  - The message decodes to `BridgeMessage.like(LikeStatus, videoId:)` (`BridgeMessage.swift:57-59`).
  - The engine dedups on equality with the current `like` (`PlayerEngine.swift:328-333`) `[fact]`.
- InnerTube `next` (already fetched per song; `InnerTubeClient.swift:235`):
  - `playerOverlays.playerOverlayRenderer.actions[].likeButtonRenderer.likeStatus` plus `target.videoId` exist in every `next` fixture (`Packages/InnerTube/Tests/InnerTubeTests/Fixtures/next-album.json:406-495`) `[fact]`.
  - `WatchNext` does not expose them (`Packages/Music/Sources/Playback/WatchNext.swift:17-39`) `[fact]`.
  - All four fixtures say `INDIFFERENT` and look like guest captures (the dislike modal has a `signInEndpoint`, `next-album.json:419`). The claim that a signed-in `next` reports `LIKE` there is a `[hypothesis]` that the dev phase must check.
- InnerTube rating write: `rate(videoId:_:)` (`InnerTubeClient.swift:281-283`). The bar path uses it through `PlayerEngine.rate` (`App/PlayerHost.swift:58-65`). The row path uses it through `LibraryService` `[fact]`.

## Edge cases & error scenarios
- Status from the page or `next` arrives after the track has changed. Ignore it for the new track. Bridge messages carry a `videoId` that the like handler does not compare with `song.videoId` today `[fact]` (`PlayerEngine.swift:328-333`).
- A `like` bridge message arrives before `.song` commits. `.song` commits asynchronously after artwork resolves (`PlayerEngine.swift:353-368`) `[fact]`. Ordering must not drop the new track's status.
- Ads: during an ad, the page's video id is the ad's (`bridge.js:168-170`). The status must not be tagged to the wrong track.
- A rating write fails: roll back on every surface (Story 4).
- The user rates in the bar, then un-rates the same track from a row. `ratedLike` would mask it (see Data model).
- Guest mode, account switch and sign-out: no stale liked state from the previous account.
- Repeat-one or replay of the same videoId: the engine skips the `.song` re-commit (`PlayerEngine.swift:354-358`), so the status must stay correct.
- Episodes / podcasts: rating may not apply. Keep the current behaviour.

## Risks & dependencies
- Root cause of the neutral bar is unconfirmed `[hypothesis]`. Candidates:
  - (a) The hidden page's `#like-button-renderer` `like-status` doesn't reflect the signed-in rating.
  - (b) The element is replaced on track change, so the `MutationObserver` watches a detached node. `watchLike` re-queries only on `videodatachange` (`bridge.js:175-183`).
  - (c) A stale previous-track status is kept because `commit` doesn't reset `like`.

  Dev must diagnose it with `PlayerDebugView` (`App/PlayerDebugView.swift:55`) and Web Inspector (`isInspectable` in DEBUG, `PlayerEngine.swift:437-439`) before choosing a fix.
- Dependence on YouTube Music's web DOM and on its InnerTube shape. Either can change without notice.
- Two rating stores (`PlayerEngine.like` and `LibraryService.rowRatings`) are the underlying debt. The fix must make them agree without adding a third store `[inference]`.
- Row indicator layout: the actions overlay sits at the trailing edge over the duration column (`TrackRow.swift:68-103`). A resting indicator needs a layout decision so it doesn't hide the duration.
- Prior fix PR #286 (`547d807`) was not inspected with `git show` in this pass (no shell available). Its effect was confirmed through `ItemParser.swift:214-223` and the fixtures README (`Fixtures/README.md:76,78`).

## Open questions for stakeholders
1. Player page: the brief lists it as a now-playing surface, but `App/PlayerPage/` has no like control today `[fact]` (grep found none). Is the player page out of scope (the bar stays visible), or should it get a Like control?
2. Resting row indicator placement: should the filled thumbs-up sit in place of the Like button inside the trailing cluster (covering part of the duration), or in its own column beside the duration?
3. Coverage: `song.rating` exists only where the response row carries `likeStatus` (playlists, Liked music). Queue, search, home and album rows may never show the indicator. Is that acceptable for this fix, or must those surfaces be covered too, maybe only for the current track using the player's state?

## Estimated complexity
medium. The root cause still has to be diagnosed, and the change touches PlayerEngine, NowPlayingModel/LibraryService sync, possibly the WatchNext parser, and TrackRow layout, with tests in two packages plus AppTests.
