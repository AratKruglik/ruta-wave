# Brief — issue #285 follow-up (reopened)

Source: https://github.com/AratKruglik/ruta-wave/issues/285#issuecomment-7905513242

## Original issue (#285, "bug: liked songs playlist")
In the playlist "Liked music" none of the items show the like button.
Expected: like shown on every composition in this playlist and for every liked
composition in any other playlists/screens.

## First fix (PR #286, commit 547d807)
`fix(library): show the server's like status on every track row (#285)` —
ItemParser now reads `likeButtonRenderer.likeStatus` on track rows.

## Reopen comment (yamnyk, 2026-12-21)
"has to be reopened. Not fixed properly" + screenshot.

Screenshot shows Liked Music with "Waterfall — Pola & Bryson" playing:
- The track row (hovered) shows a FILLED thumbs-up (liked) — row is now correct.
- The player bar at the bottom, for the same now-playing track, shows an OUTLINED
  (not liked) thumbs-up. Both are circled in red.

So the remaining defect: the player bar (and likely mini player / player page)
does not reflect the liked state of the current track, even though the track is
liked and its row says so. Expected: the like state is consistent everywhere the
track appears, including the now-playing controls.

## Decisions from grilling
- Scope: now-playing controls only, or also an always-visible row indicator? → Both: fix the now-playing like state (player bar, mini player, player page) AND show a liked (filled thumbs-up) indicator in track rows without hover.
- Source of truth for the player bar when row and server disagree? → The player's own data (server status for the current track); a row's value is only a starting value until that status arrives.
