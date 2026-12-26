# InnerTube fixtures

Every `*.json` file here is test input for the parsers. `FixturePrivacyTests` runs over all of them and fails on cookies, emails, `visitorData`, account keys and any continuation or feedback token that is not a `PLACEHOLDER_*` value. It also fails on a file that has no row in the tables below.

Real captures were taken as a **guest** (no cookies) on 2026-11-19 with `hl=en`, `gl=US` and client version `1.20261115.14.00`, `POST https://music.youtube.com/youtubei/v1/<endpoint>?prettyPrint=false`, client `WEB_REMIX`. Follow-up calls (continuations, subpages) reused the `X-Goog-Visitor-Id` returned by the first Home response. Raw captures were never committed. They were scrubbed and trimmed with `../../../Scripts/scrub-fixture.py`.

## Real guest captures

Guest Home, Explore, New releases and mood content follows the capturer's IP address regardless of `gl` (the captures show Ukrainian content and a `UA` tastebuilder image). Parsers must not depend on it.

| File | Request body (besides `context`) | Trim |
|---|---|---|
| `home.json` | `endpoint browse`: `{"browseId":"FEmusic_home"}` | 3 shelves, 3 items each |
| `home-continuation.json` | `browse`: `{"continuation": <token from home>}` plus the visitor header | 3 shelves, 3 items each |
| `explore.json` | `browse`: `{"browseId":"FEmusic_explore"}` | 5 sections, 3 items each |
| `new-releases.json` | `browse`: `{"browseId":"FEmusic_new_releases"}` | 3 sections, 3 items each |
| `moods-and-genres.json` | `browse`: `{"browseId":"FEmusic_moods_and_genres"}` | 3 items per grid |
| `mood-category.json` | `browse`: `{"browseId":"FEmusic_moods_and_genres_category","params":<tile params from explore>}` | 2 shelves, 3 items each |
| `more-albums.json` | `browse`: `{"browseId":"FEmusic_new_releases_albums"}` (the "More" target of a shelf) | 3 grid items |
| `charts.json` | `browse`: `{"browseId":"FEmusic_charts","formData":{"selectedValues":["US"]}}`. The country must be explicit: without `formData` it follows the caller IP, not `gl`. | 5 sections, 3 items plus one item per trend, 4 countries (`ZZ`, `AR`, `DE` and the selected `US`) |
| `search.json` | `search`: `{"query":"radiohead"}` | top card plus one item of each kind (album, episode, song, artist, video, playlist, profile, podcast). Names of private individuals, their channel IDs, and the IDs and covers of their playlist and podcast are placeholders. Profile data is masked. |
| `search-songs.json` | `search`: `{"query":"radiohead","params":<Songs chip params>}` | 3 items |
| `search-songs-continuation.json` | `search`: `{"continuation": <token from search-songs>}` plus the visitor header | 3 items |
| `search-correction.json` | `search`: `{"query":"radiohed"}` | correction line, card, 2 items |
| `suggestions.json` | `music/get_search_suggestions`: `{"input":"radi"}` | none |
| `album.json` | `browse`: `{"browseId":"MPREb_yXhSI4FCUo6"}` (OK Computer) | 3 tracks, both carousels |
| `artist.json` | `browse`: `{"browseId":"UCr_iyUANcn9OX_yy9piYoLw"}` (Radiohead) | 20 sections, 2 items each, so About survives |
| `artist-albums.json` | `browse`: the "Albums" More target (`MPADUCr_…` plus params) | 3 grid items |
| `playlist.json` | `browse`: `{"browseId":"VLRDCLAK5uy_nZiG9ehz_MQoWQxY5yElsLHCcG0tv9PRg"}` (a YouTube Music playlist of 118 tracks) | 3 tracks, the trailing track continuation and the section-list continuation kept |
| `playlist-continuation.json` | `browse`: `{"continuation": <track token>}` plus the visitor header of the first call | last page (no token), 3 tracks |
| `playlist-top-songs.json` | `browse`: the artist "Top songs" target (`VLOLAK5uy_…` plus params), a single-column playlist | 3 tracks plus the trailing continuation |
| `playlist-missing.json` | `browse`: `{"browseId":"VLPLdoesnotexist0000000000000000000"}`. HTTP 200 and no `contents` key. | as returned |
| `liked-music-guest.json` | `browse`: `{"browseId":"VLLM"}` as a guest. Only a sign-in message. | as returned |
| `library-guest.json` | `browse`: `{"browseId":"FEmusic_liked_playlists"}` as a guest. Only a sign-in message. | as returned |
| `guide-guest.json` | `guide`: `{}` as a guest. Home, Explore and Library entries, no playlists. | as returned |
| `history-guest.json` | `browse`: `{"browseId":"FEmusic_history"}` as a guest. Only a sign-in message. | as returned |
| `next-radio.json` | `next`: `{"videoId":"jNY_wLukVW0","playlistId":"RDAMVMjNY_wLukVW0"}` | 3 queue items (current first), chips and the radio continuation |
| `next-album.json` | `next`: `{"videoId":"jNY_wLukVW0","playlistId":"OLAK5uy_nc6afxSnmK8OFML8dF9q_0D1MBMXsGnL4"}` | 2 queue items plus the automix preview |
| `next-no-lyrics.json` | `next`: `{"videoId":"L7p47zYKJoM"}`. The Lyrics tab keeps its endpoint and is `unselectable`. | 2 queue items |
| `next-continuation.json` | `next`: `{"continuation": <radio token>}` | 2 items |
| `lyrics.json` | `browse`: `{"browseId":"MPLYt_yXhSI4FCUo6-1"}`. **The lyric text is replaced** by placeholder lines (copyright): the `\r\n` line breaks, the blank line and the "Source: LyricFind" footer are kept. | one description |
| `lyrics-none.json` | `browse`: `{"browseId":"MPLYt_ob5cslgCNc0-5"}`. "Lyrics not available" message. | as returned |
| `related.json` | `browse`: `{"browseId":"MPTRt_yXhSI4FCUo6-1"}` | 6 sections, 2 items each. Every card of a private individual (a user playlist, a user upload) was removed. |
| `podcast.json` | `browse`: `{"browseId":"MPSPPLk1Sqn_f33KuWf3tW9BBe_4TP7x8l0m3T"}` (a public show, 2026-11-30). Header without a play button or description, Save as `toggleButtonRenderer`, the sort chips kept (the parser ignores them). | 3 episode rows and the trailing continuation |
| `podcast-continuation.json` | `browse`: `{"continuation": <token from podcast>}` plus the visitor header. A `musicShelfContinuation`, not the playlist `onResponseReceivedActions` shape. | 3 rows and a token |
| `podcast-missing.json` | `browse`: `{"browseId":"MPSPPLdoesnotexist0000000000000000000"}`. HTTP 200 and no `contents` key. | as returned |
| `search-episodes.json` | `search`: `{"query":"joe rogan","params":"EgWKAQJIAWoSEAUQCRADEAQQEBAKEA4QFRAR"}` (Episodes filter) | 3 rows and a token |
| `search-podcasts.json` | `search`: `{"query":"joe rogan","params":"EgWKAQJQAWoSEAUQCRADEAQQEBAKEA4QFRAR"}` (Podcasts filter) | 3 rows and a token |
| `search-podcast-show.json` | `search`: `{"query":"Бездушне електро"}`, guest, `hl=uk`, `gl=UA`, 2026-12-02 (#230), the playlist owner masked: no top-result card; the show is alone in an untitled first `musicShelfRenderer`, a video and a community playlist follow in `itemSectionRenderer`s | none (3 rows) |
| `artist-podcast-channel.json` | `browse`: `{"browseId":"UCoARnCIREsjOp-YlyqRAZ2w"}`, guest, `hl=uk`, `gl=UA`, 2026-12-02 (#230): the channel of the "Бездушне Електро" show; a Videos carousel (watch-endpoint cards) and a Playlists carousel, no podcasts shelf | 3 items per shelf |

## Real signed-in captures (2026-11-30, `hl=uk`)

Taken from a signed-in session, `POST https://music.youtube.com/youtubei/v1/browse`, client `WEB_REMIX`. Scrubbed with `../../../Scripts/scrub-fixture.py`, then checked for the owner's name, handle, own channel ID, avatar URL, `playerParams` and `playlistSetVideoId` (0 hits). Texts are Ukrainian and use U+00A0 / U+202F inside numbers and dates.

| File | Request body (besides `context`) | Trim |
|---|---|---|
| `library-podcasts.json` | `{"browseId":"FEmusic_library_non_music_audio_list"}`: the grid sits directly in the section list. Cards: "add podcast" (popup, no browse endpoint), `VLRDPN` "New episodes", 2 saved shows. Chips Podcasts and Channels (`params` `ggMCCAQ%3D`), 3 sort options. | 4 grid cards |
| `podcast-saved.json` | `{"browseId":"MPSPPLwj_3ikgO3CK7mV-cgtj7AXkkFFp3wDl9"}`, a saved public show. Signed-in header: description, share button, `isToggled` bookmark. Rows carry `playbackProgressPercentage` 30, 100 and 0 (synthetic), and "Played" in `playedText` on every row. `playerParams` deleted by hand. | 3 episode rows and the old-style continuation |
| `podcast-saved-continuation.json` | `{"continuation": <token from podcast-saved>}`: a `musicShelfContinuation`, last page. `playerParams` deleted by hand. | 3 rows, no token |
| `episodes-for-later-empty.json` | `{"browseId":"VLSE"}` with no episodes: the shelf has no `contents`, only an `emptyState`. The facepile owner is masked by hand (`Placeholder Owner`). | as returned |
| `episodes-for-later.json` | `{"browseId":"VLSE"}`, a signed-in capture of "Listen later" with 1 episode row. The facepile owner, avatar, channel id and microformat description are masked by hand; `playerParams` deleted; the per-row menu is dropped by the scrubber. | 1 episode row, no continuation |
| `library-podcast-channels.json` | `{"browseId":"FEmusic_library_non_music_audio_channels_list","params":"ggMCCAQ%3D"}`: `musicShelfRenderer` directly in the section list, `USER_CHANNEL` rows. The subscription list is personal, so `mask_profile_items` blanked every row and only the public fwdays row was restored by hand (named fields only). | 1 row and the shelf continuation |
| `library-podcast-channels-continuation.json` | `{"continuation": <token from library-podcast-channels>}`: `musicShelfContinuation`. Only the public DOU row was restored by hand. | 1 row, no token |
| `podcast-channel.json` | `{"browseId":"UC3NDbeN0Jq_InNAhiJtvHcQ"}`, a public podcast channel: visual header with a subscribe button, no play or radio buttons, shelves "latest episodes" (episodes) and "podcasts" (a show). `subscribed` set to `false` by hand and `playerParams` deleted. | 3 episodes in the first shelf |

## Synthetic files

These shapes only occur when signed in or could not be reproduced as a guest. They are hand-written, use placeholder data and are expected to be replaced by real, scrubbed captures later.

| File | What it stands for |
|---|---|
| `home-signed-in.json` | Home with a chip row, a "Listen again" shelf with a strapline and a "Mixed for you" shelf with a radio card, a mix card with a cropped-square gstatic cover and a Liked music card |
| `search-empty.json` | A search that has chips and no results (Google returns fuzzy results for every guest query, so this could not be captured) |
| `suggestions-history.json` | History suggestions with `feedbackToken`. Shape checked against the `parse_search_suggestions` function of the public `ytmusicapi` project (`historySuggestionRenderer`, `serviceEndpoint.feedbackEndpoint.feedbackToken`, `navigationEndpoint.searchEndpoint.query`). |
| `playlist-own.json` | An own playlist: the header wrapped in `musicEditablePlaylistDetailHeaderRenderer`, 2 tracks and a section-list continuation. Shape after `ytmusicapi` (`get_playlist`). Hand-added: a `likeButtonRenderer` (`likeStatus: DISLIKE`) on the first row's `menu`, shape after `ytmusicapi` `MENU_LIKE_STATUS`. |
| `playlist-suggestions.json` | The section-list continuation of an own playlist: `sectionListContinuation` holding a "Suggestions" `musicShelfRenderer`. Shape after `ytmusicapi`. |
| `liked-music.json` | `VLLM` signed in: two-column "Liked music" header without an owner link, 2 tracks and a trailing continuation. Hand-added: a `likeButtonRenderer` (`likeStatus: LIKE`) on each row's `menu`, shape after `ytmusicapi` `MENU_LIKE_STATUS`. |
| `library-playlists.json` | `FEmusic_liked_playlists`: the header of a signed-in capture (2026-11-23): a `musicSideAlignedItemRenderer` with an icon-only chip back to `FEmusic_library_landing`, the section's own chip and a `musicSortFilterButtonRenderer` whose options reload by `browseSectionListReloadEndpoint`; a grid with the "New playlist" card, Liked music (`VLLM`), a playlist and a continuation. Placeholder data. |
| `library-landing.json` | `FEmusic_library_landing`: the same header shape with every section chip, Podcasts and Profiles included (Profiles is dropped). Section ids and order verified against the owner capture S2 (2026-11-30, `hl=uk`); the grid stays placeholder data because the real one is the owner's whole library. |
| `library-reload.json` | A sort reload (`browse` with the option's `continuation`): `sectionListContinuation` that repeats the header with the chosen order as the button title, and a grid. Placeholder data. |
| `library-songs.json` | `FEmusic_liked_videos`: a `musicShelfRenderer` directly in the section list with a song, a video and a continuation |
| `library-albums.json` | `FEmusic_liked_albums`: a grid of 2 albums and a podcast show (kept as a podcast; its place in Albums is a guess) |
| `library-artists.json` | `FEmusic_library_corpus_track_artists`: a shelf of 2 artist rows in an `itemSectionRenderer`. As in a signed-in capture, rows open `MUSIC_PAGE_TYPE_LIBRARY_ARTIST` with `MPLA` + channel id, and the header adds a Subscriptions chip. |
| `library-subscriptions.json` | `FEmusic_library_corpus_artists`: a shelf of 2 artist rows |
| `library-continuation.json` | A library continuation: `gridContinuation` with one playlist and no token |
| `episodes-for-later-mixed.json` | The old hand-written `VLSE` page: the `playlist.json` envelope with 2 episode rows, 1 music track row (dropped) and a track continuation. Row shape copied from `search-episodes.json`. Covers the track-row-dropped and continuation-token cases that the real capture lacks. |
| `episodes-for-later-continuation.json` | `browse` with the `episodes-for-later-mixed.json` token: the `playlist-continuation.json` envelope with 1 episode row and no token. **Hand-written**: the real S5 list has one row, so no page 2 exists to capture. |
| `guide.json` | `guide` signed in: Home, Explore and Library, then Liked music (`VLLM`) and 2 placeholder playlists. Shape after `youtubei.js` (`GuideSection`, `GuideEntry`). It has no owner field. It also holds a synthetic `VLSE` "Episodes for Later" entry, which the sidebar must drop. |
| `history.json` | `FEmusic_history`: "Today" with 2 rows that carry a `REMOVE_FROM_HISTORY` menu item with a `PLACEHOLDER_FEEDBACK_*` token, "Yesterday" with a row that has no token. Shape after `ytmusicapi` (`get_history`). |
| `next-counterpart.json` | A radio queue with one `playlistPanelVideoWrapperRenderer` (a song with its video counterpart) and a plain row. A guest never received this shape. Shape after `ytmusicapi` (`parse_watch_playlist`). |
| `playlist-create.json` | `playlist/create` response with a placeholder `playlistId`. Shape after `ytmusicapi` (`create_playlist`). |
| `edit-playlist.json` | `browse/edit_playlist` response: `STATUS_SUCCEEDED` and two `playlistEditVideoAddedResultData` entries. Shape after `ytmusicapi` (`edit_playlist`, `add_playlist_items`). |
| `feedback.json` | `feedback` response with two processed entries. Shape after `ytmusicapi` (`remove_history_items`). |

### Mobile captures (timed lyrics)

`browse` as a guest with `ANDROID_MUSIC` 7.27.52, the Android app User-Agent and no visitor header (2026-11-26). After `scrub-fixture.py` (which drops `frameworkUpdates`) the lyric text was replaced by `Placeholder line N`, the tracking blobs by placeholders, and a `frameworkUpdates` stub was re-added by hand to prove the parser skips it.

| File | Request body (besides `context`) | Trim |
|---|---|---|
| `timed-lyrics.json` | `{"browseId":"MPLYt_eEpQf8QskKl-11"}`: a song with timed lines (`cueRange` in milliseconds) and "Source: Musixmatch". | 8 lines |
| `timed-lyrics-untimed.json` | `{"browseId":"MPLYt_wUbiMNbaE6O"}`: the music video of the same song; `timedLyricsModel` lines without `cueRange`. | 6 lines |
| `timed-lyrics-none.json` | `{"browseId":"MPLYt_JL3tq9xT4hB-12"}`: an instrumental; a `musicMessageModel` "Lyrics not available at this time." | as returned |

## Adding a real signed-in capture

1. Capture the response with your own account. Keep the raw file outside the repository.
2. Run `python3 Scripts/scrub-fixture.py RAW.json Tests/InnerTubeTests/Fixtures/NAME.json` from the package directory. It deletes `responseContext`, every `visitorData` / `VISITOR_DATA` and the tracking keys, and replaces continuation and feedback tokens. Pass `--mask NAME` for each private individual's name and `--mask-id ID` (without the `VL`/`MPSP` prefix) for each of their playlist or show IDs.
3. Replace each history `query` and its `suggestion.runs` text with generic queries (`placeholder query 1`).
4. Personalised shelves (Listen again, Recently played, Mixed for you, "Because you listened to ..."):
   - keep at most 2 items;
   - replace them with public catalogue items taken from the guest fixtures (title, IDs, thumbnails);
   - replace a strapline that names you, and the header avatar thumbnail, with placeholders.
5. Remove anything that holds the account name, handle, own channel ID (`UC...` of the account), avatar URL or email.
5a. `mask_profile_items` blanks every `USER_CHANNEL` row. To keep a public channel row, restore only the named fields (row title and subtitle `runs`, own `browseEndpoint.browseId`, thumbnail `url`s) from the raw. Never paste a raw row or object. The `tracking key` guard fails on anything the scrubber would have dropped.
6. Add a row to the tables above, run `swift test --filter FixturePrivacyTests`, then read the diff by eye before committing.

## Entity pages (issue 2.3)

Private individuals appear in real captures as playlist owners, uploaders and `facepile` entries. Only YouTube Music-owned (`RDCLAK…`) and artist-owned (`OLAK…`) playlists were captured. For the history capture steps, keep each `REMOVE_FROM_HISTORY` item (its token stays a `PLACEHOLDER_FEEDBACK_*` value, the other menu items are dropped) and replace titles and IDs with public catalogue items. Check `python3 -I Scripts/test_scrub_fixture.py` after every change to the scrubber.
| `search-artist-subscribe.json` | A signed-in unfiltered search whose artist top-result card carries a `subscribeButtonRenderer` in `buttons[]` after Shuffle and Mix. The renderer shape is copied from artist.json's `header.subscriptionButton.subscribeButtonRenderer`. Its placement in `buttons[]` is an **assumption** (no signed-in search capture exists). Replace with a scrubbed signed-in capture. |

S5 scrub checklist (signed-in capture of `browse VLSE`). Applied to `episodes-for-later.json` and `episodes-for-later-empty.json`. The captured list has one row and no continuation, so `episodes-for-later-continuation.json` stays hand-written. Follow it again for any new `VLSE` capture:

- delete `playerParams` from signed-in episode rows
- post-scrub grep for the owner name, own `UC…` id and `ggpht`: 0 hits
- per-row `menu` (remove from Episodes for Later, Mark as played) is dropped by `scrub-fixture.py`
- feedback tokens become `PLACEHOLDER_`
- `playlistSetVideoId` is **not** replaced by `scrub-fixture.py`. Replace it by hand with a public value (e.g. `56B44F6D10557CC6` from `playlist.json`), and replace or drop its base64 copies in `multiSelectItem` (field 2) and `playerParams` `ygY…` (field 100). Decode one of each to check.
- `videoPlaybackPositionFeedbackToken` becomes `PLACEHOLDER_FEEDBACK_n`
- decide whether to keep or normalise the progress values
- mask any show run by a private individual (`--mask` / `--mask-id`)
- header: `facepile.avatarStackViewModel` (`text.content`, avatar `url`, any `browseEndpoint` under `rendererContext`) and any `straplineTextOne` / owner thumbnail carry the account holder, and neither the scrubber nor `FixturePrivacyTests` catches them. Set the name to `Placeholder Owner`, the avatar to `https://yt3.googleusercontent.com/placeholder=s48` and any channel id to `UCplaceholder0000000000000`, the values the other fixtures already use (`liked-music.json` shows the masked facepile). `microformat.microformatDataRenderer.description` also names the account holder. Run the scrubber with `--mask "<owner name>"` spelled exactly as in the raw (`--mask` is a case-sensitive `str.replace`), then overwrite the facepile `text.content` with `Placeholder Owner`.
