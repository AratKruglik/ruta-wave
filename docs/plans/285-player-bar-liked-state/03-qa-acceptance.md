# Acceptance tests: now-playing like state (#285)

All tests are red before implementation. InnerTube and AppTests fail to compile (planned `WatchNext.rating`, `NowPlayingModel.likeRating`, `noteStartingRating` do not exist); PlayerEngine tests compile and fail on behaviour.

## Files
- `Packages/InnerTube/Tests/InnerTubeTests/WatchNextRatingTests.swift`: FR3 source. Overlay status parses (INDIFFERENT / LIKE / DISLIKE), a mismatched overlay videoId gives nil, a missing overlay gives nil.
- `Packages/PlayerEngine/Tests/PlayerEngineTests/LikeStateTests.swift`: FR2. A report for another video does not change the current track; it applies when that song commits; liked A does not leak onto B and `.likeChanged(.indifferent)` follows `.songChanged`.
- `AppTests/NowPlayingModelTests.swift` (new suite `NowPlayingLikeStateTests` appended; existing tests untouched):
  - Story 1 / FR1: player status `.like` shows liked.
  - Story 2 / FR2: starting value shows until status arrives, ignored for another track.
  - Story 3 / FR3: `next` status beats a stale starting value in both directions; details failure falls back to engine status.
  - Story 4 / FR4: row like on the current track reaches the bar; failed bar like rolls back and toasts.
  - FR7: bar toggles go through `rateVideo` (.like, .indifferent, .dislike), no `.setLike` sent.
  - Account reset clears the starting value.

## Deferred to QA phase / manual check
- FR5/FR6 (resting filled thumbs-up on liked rows, hover cluster, accessibility label "Liked"): SwiftUI layout, check manually or via UI tests.
- Story 1 AC against a live signed-in page, bridge.js re-query (b)/(d): runtime check.
- Guest never shows indicator: view-level.
- Existing tests `signedInLikeGoesThroughRate` (PlayerEngineTests:175) and `signedInLikeTogglesBackToIndifferent` need the intentional rewrite from the plan in the dev phase.

## Run
- `swift test --package-path Packages/InnerTube --filter WatchNextRatingTests`
- `swift test --package-path Packages/PlayerEngine --filter LikeStateTests`
- `xcodegen generate && xcodebuild test -scheme Rutawave -destination 'platform=macOS' -only-testing:AppTests/NowPlayingLikeStateTests`
