# Security Review: Now-playing like state matches the track's real rating (#285 follow-up)

Branch `bugfix/285-player-bar-liked-state` (uncommitted working tree), base `develop`.

## Summary
- Critical: 0 (handed to the fix pass)
- High: 0 (handed to the fix pass)
- Medium: 0
- Low: 0
- Info: 7 (hardening and tripwires, no fix required this run)

STATUS: clean.

**Method.** The analyst has no shell, so `git diff develop` was not run. I derived the changed regions from `02-development-backend.md`, the plan, and the git-status snapshot. Then I read every modified file on disk, plus the callers and boundaries listed below.

The dev report says the PlayerEngine "stop() clears the stash" test was not added. That understates the work: `LikeStateTests.swift:48-55` covers it.

Commits #286 (`547d807`, "liked state on every song") and #288 have no `04-security` report under `docs/plans`. This review read the current state of every like path #286 touched (engine, `NowPlayingModel`, `TrackRow`, bar, mini player), so that code is covered as of this branch. #288 (pointer-hand UI) was not reviewed.

## Critical findings (for the fix pass)

None.

## High findings (for the fix pass)

None.

## Medium recommendations (not fixed this run)

None.

## Low

None.

## Info

### Info 1. The overlay rating is bound to the served video, but stamped with the requested one: `WatchNextParser.swift:35-39`, `NowPlayingModel.swift:393-396`, `WatchNext.swift:26`
**Issue:** `overlayRating` matches `likeButtonRenderer.target.videoId` against `currentVideoEndpoint.watchEndpoint.videoId`. That is the server's echo of what it served, not the request. `loadDetails` then stores `next.rating` under `song.videoId`, and the doc comment on `WatchNext.rating` says "the requested track's rating".
**Scenario:** the server serves a different current video than requested, for example a counterpart swap or a playlist-led start. The bar and the current row would then show that video's rating for the playing track. The toggle direction follows the displayed value, so the user still gets what they see. The harm is display only.
**Reachability:** `loadDetails` always sends `videoId = song.videoId`, and all three fixtures echo it.
**Fix (cheap):**
1. Have `overlayRating` return the matched id alongside the status. For example, add `public let ratedVideoId: VideoID?` to `WatchNext`, filled with `VideoID(requested)`.
2. In `loadDetails`, write `rating: next.ratedVideoId == song.videoId ? next.rating : nil`.
3. Alternatively, at minimum, correct the doc comment to "the served track's rating".

### Info 2. An invalid page videoId still means "about the current song": `BridgeMessage.swift:58`, `PlayerEngine.swift:332`
**Issue:** `envelope.videoId.flatMap(VideoID.init)` collapses "absent" and "present but invalid" into `nil`. The new stash logic treats `nil` as "the current song" and applies it directly.
**Scenario:** a malformed id, which today only page code could produce, skips the stash and changes the current track's displayed status.
**Why it stays Info:** the page origin is already trusted for this message. The only effect is display, plus the direction of the next toggle. Do not prescribe an isolated content world, because `bridge.js` must see `#movie_player`.
**Fix (cheap):** in `case "like":`, add `if envelope.videoId != nil && videoId == nil { return nil }` before the map.

### Info 3. Bar and mini player rating failures lost their log line: `LibraryService.swift:38-42` (previously `PlayerEngine.swift:242`)
**Issue:** the old bar path (`PlayerEngine.setLike`) logged `rate failed: <domain> <code>`. The new path (`library.rate`) rolls back and toasts, but logs nothing. This is the silent-failure checklist's "lost diagnostics" case. The user still sees "Couldn't update the rating", so it is not a silent wrong answer.
**Fix (optional):** in the `LibraryService.rate` catch, log only the `NSError` domain and code with `privacy: .public`. Never log the `NSError` itself, because its userInfo carries URLs (3.2 M1 calibration).

### Info 4. A nil client is a silent success on the bar path: `NowPlayingModel.swift:96-98`, `:166`
**Issue:** the `LibraryService` default closure is `try await client?.rate(...)`, which succeeds without writing when `client` is nil. The dev's deviation (`02-development-backend.md` "Decisions") deliberately calls `library.rate` instead of `rate(videoId:)`, so the bar path no longer has the `client != nil` guard (`:293`).
**Reachability:** none in production. `client` is always non-nil (`RutawaveApp.swift:118`, `:122`), and the fixture path, the only nil client (`:115`), has `isSignedIn: { false }`, so `rate` returns at `:161`.
**Fix (if the fixture path ever gets a signed-in mode):** make the default closure throw on a nil client: `guard let client else { throw InnerTubeError.signInRequired }`.

### Info 5. The guest "sends nothing" assertion is now vacuous for the new write path: `AppTests/NowPlayingModelTests.swift:314-321`
**Issue:** `guestLikeAndDislikePromptInsteadOfSending` asserts `h.player.sent.isEmpty`. The bar no longer writes through `player.send`, so this assert cannot catch a guest write through `rateVideo`. The positive controls in `:323-335` and `:1256-1268` are sound: they wait on `rated.count == 3` before the "no `.setLike`" check.
**Fix:** in the guest test, pass a recording `rateVideo` and assert that it was never called after the positive control `likePrompt == .dislike`.

### Info 6. Identity-change render window, unchanged by this diff: `PlayerHost.swift:47-54`, `NowPlayingModel.swift:301-307`
**Sequence:**
1. On a brand or account switch, `onChange(of: session.identity)` runs `resetAccountState()`, which clears `rowRatings` and `startingRating`.
2. `PlayerEngine.stop()` runs at the start of the restarted `.task(id: PlayerSession)` (`PlayerEngine.swift:93-95`, no `await` before it). That is one render later.
3. In between, `currentDetails` still matches A's song, so `likeRating` shows A's `next` rating. A ⌥⌘L in that frame would rate A's playing track as B, with the direction taken from A's value.

**Why it stays Info:** it is a single user-initiated action on the visible track, inside a window of milliseconds. The old `setLike` path had the identical window.
**Tripwire:** if anything ever adds an `await` before `stop()` in `start`, or moves the player restart off the identity key, this becomes a real cross-identity rating gap. By the 4.6 calibration, that would be High. The fix would then be `details = nil` in `resetAccountState`. That is safe now, because `.songChanged` re-runs `loadDetails` (`:123-126`), unlike in 4.8.

### Info 7. Engine `like` now goes stale after any in-app rating: `PlayerEngine.swift:47`, `:229-245`, `:336`
**Issue:** `ratedLike` is set only by `setLike`, which now has no production caller (only `PlayerDebugView.swift:96-98`). After a bar or row rating, the hidden page keeps reporting its old DOM status, and `player.like` follows it. The bar is correct, because `rowRatings` wins (`NowPlayingModel.swift:185`).
**Consumers today:** no other consumer of `.likeChanged` or `player.like` exists (grep).
**Tripwire:** a future plugin, scrobbler or system Now Playing reader of `player.like` must read `NowPlayingModel.likeRating` instead.

## Checked and clean

| Area | Where | Result |
|---|---|---|
| Bridge `like` decode | `BridgeMessage.swift:39`, `:57-59`; `PageStates.swift:4-11` | 256 KB cap before parse. Status is a closed `LIKE`/`DISLIKE`/`INDIFFERENT` set. The videoId goes through `VideoID.init`. No new message type. |
| `bridge.js` re-query | `bridge.js:167-183`, `:243-253`, `:263-266` | Constant selector. No new `post` shape. No Swift-supplied input reaches the page. The ad guard (`adShowing`) still suppresses ad-tagged reports. |
| `evaluateJavaScript` inputs | `PlayerEngine.swift:216-227` | Unchanged. Structured `callAsyncJavaScript` arguments, with no interpolation. |
| `pageLike` stash | `PlayerEngine.swift:49`, `:331-335`, `:401-402`, `:133` | A single slot. Consumed on commit, cleared in `stop()`, and `stop()` runs on every identity change (`:93-95`). A forgery can only change display and toggle direction. |
| Commit reset | `PlayerEngine.swift:399-406` | Liked A no longer leaks onto B. `.likeChanged` is emitted after `.songChanged`. Test: `LikeStateTests.swift:32-46`. |
| `next` identity | `InnerTubeClient.swift:229-236`, `:393-396`; `InnerTubeRequest.swift:82` | Signed `fetch` with `currentCredentials()`, the same `pageId` as `rate` (`:281-283` → `mutate` `:368-378`). Not on `sessionless()`. A brand channel sees its own rating. |
| Bar and mini player write path | `NowPlayingModel.swift:157-167`; `LibraryService.swift:30-44` | Guest → prompt (`:161-164`). The videoId is captured synchronously at the call site. Optimistic write with a generation-guarded rollback and toast. `reset()` bumps the generation. |
| Account state on `NowPlayingModel` | `:58-59`, `:127-132`, `:301-307` | `startingRating` is cleared on `.stopped` and `resetAccountState`, and it is videoId-bound (`:184`). `TrackDetails.rating` is cleared on `.stopped` (`:130`) and gated by `currentDetails` (`:48`). |
| 4.8 L1 (`loadDetails` staleness) | `NowPlayingModel.swift:123-132`, `:385-390` | Closed in effect. `.stopped` cancels `detailsTask` before any B `.songChanged` (same ordered stream). The post-await check is `!Task.isCancelled && player.song?.videoId == song.videoId`. `details` now carries account data, which Info 6 tracks. |
| Always-visible row indicator | `TrackRow.swift:52-55`, `:81-86`, `:282` | Shows nothing the hover cluster did not already show (`:237`). Row writes keep the same `rating == target ? .indifferent : target` toggle (`:277`). Sign-out hides it (`isSignedIn`). `rowRatings` and `playerRating` are reset per identity. The only `knownRating:` caller is Liked songs (`LibraryScreen.swift:172`), whose list already shows that data. I did not trace whether each list model re-resolves `song.rating` on a brand switch. Any staleness there predates this diff. No focus stop is added (`.accessibilityHidden`). |
| New `sessionless()` caller | `NowPlayingModelTests.swift:1250` | Test-only. It makes no network call: `mutate` throws `signInRequired` on nil credentials (`InnerTubeClient.swift:371`), and the test never starts `run()`. |
| Row play path | `TrackRow.swift:132-142` | The selection click returns before `noteStartingRating`. Unavailable rows are still refused by `NowPlayingModel.play` (`:193`). |
| Logging | all changed files | No new `Logger` lines. Existing `songChanged` log stays `.private` (`PlayerEngine.swift:413`). |
| Fixtures | `WatchNextRatingTests.swift` | No new fixture files. In-memory edits only (`"someOtherVideo"`), so no PII. |
| Localization | `Localizable.xcstrings` | Adds the `"Liked"` key, with uk `"Вподобано"`. |

## Carry-over tracking

- **4.6 M1** (`rateAll`, no cap or confirm): still open, now `LibraryService.swift:48`.
- **4.6 M2** (`TrackDrag` `CodableRepresentation` with no `.visibility(.ownProcess)` or validation): still open, `TrackDrag.swift:31`.
- **plugin-infra L2** (`error.localizedDescription` `.public` at `.error`): still open, `PluginRegistry.swift:52`.
- **list-filter L1** (`allTrackIds` bypasses `paging`): still open, `EntityModel.swift:477-483` (loop at `:480-481`).
- **undo-redo-shortcuts M1** (chained step went out as the next channel): **closed**. `SidebarModel.edit` now checks `generation` before the request (`:159`) and on the success path (`:162`). Chained steps pass the original `captured` (`:143`, `:149`).
- **ui-player-page-tabs (4.8) L1**: closed in effect (see the table). Info 6 is its residual tripwire.
- **The 401 → `expireSession` gap**: unchanged in count. The bar's write moved from `PlayerEngine.setLike` (log only) to `LibraryService.rate` (toast only). Neither expires the session.

## Out of scope

- Proposal 2 is still pending runtime confirmation (`02-development-backend.md` "Runtime diagnosis"). If a signed-in `next` reports `INDIFFERENT` for a liked track, `playerRating` (`NowPlayingModel.swift:176`) overrides the page's `LIKE` and the starting value, and the original bug remains. ⌥⌘L would then send an idempotent LIKE. This is correctness, not security, so it belongs to QA.
- Do not commit the captured `next` response from the manual check (fixture privacy).

## Severity counts

| Severity | Count |
|---|---|
| Critical | 0 |
| High | 0 |
| Medium | 0 |
| Low | 0 |
| Info | 7 |
