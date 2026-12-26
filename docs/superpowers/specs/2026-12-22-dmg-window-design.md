# DMG window — design

Size: small change. Status: approved by the owner, 2026-12-22.

## Intent

Opening the DMG today shows a plain Finder window with the app, the Applications folder and two licence files. It should look like RutaWave and make the one step, dragging the app to Applications, obvious.

## Goals, non-goals, anti-goals

- Goal: the window matches the landing page and app icon, and stays readable in light and dark mode.
- Goal: the same script builds the same window locally and in the release workflow.
- Non-goal: animation (a DMG window cannot animate), a translated background, a custom volume icon, a licence prompt.
- Anti-goal: a release that fails, or loses its styling, because Finder was not available on the CI machine.

## Design (direction B, "Equalizer", chosen by the owner)

- **Window**: 660 × 400 pt content area, icon view, no toolbar, sidebar or status bar. Title stays `RutaWave <version>`.
- **Background**: near-black `#0E0C10` with a dark red glow `#5A1424` behind the app icon.
- **Arrow**: equalizer bars in `#FF4D63` between the two icons. The shaft bars vary in height and grow more opaque to the right; four bars of falling height form the arrowhead.
- **Icons**: RutaWave at the left, Applications at the right, 112 pt, centres about (170, 193) and (490, 193).
- **Labels**: Finder draws them and picks black or white itself. Each sits on a `#E2253E` pill in the background; black and white both have about 4.6:1 contrast on that colour.
- **Text**: one line above the icons, "Drag to Applications", `#F4F1F2`. The bottom of the window is left empty because the optional Finder path and status bars cover it. It is part of the image, so it is English only.
- **Licence files**: removed from the window. `project.yml` already copies both into the app's resources.

## Approaches

1. **`dmgbuild`** — writes the window layout directly, without Finder, so it suits CI; builds a Retina background from `@2x` images. Adds a pinned Python build tool. **Chosen.**
2. `create-dmg` — popular, but scripts a live Finder window through AppleScript, which is less dependable on CI.
3. Keep `hdiutil` and commit a hand-made `.DS_Store` — no new tool, but the layout is an opaque binary that is redone by hand for each change.

## What changes

- `Scripts/make-dmg.sh`: `dmgbuild` replaces the staging folder and `hdiutil create`. HFS+, UDZO, the output name, `hdiutil verify` and signing stay the same, so notarization and the landing page are unaffected.
- `Scripts/dmg/`: the `dmgbuild` settings, the script that draws the background, and its committed 1x and 2x PNGs.
- `Scripts/dmg/requirements.txt`: `dmgbuild` and its two dependencies, pinned by hash because they run in the signing job. `make-dmg.sh` installs them into `build/`, so the build command stays the same. `dmgbuild` needs Python 3.11 or later, so the release workflow installs a current one.

## Checks

- Mount a locally built DMG and look at it in light and dark mode, checking label position on the pills.
- `RutaWave.app` in the image passes `codesign --verify --deep --strict`, and both licence files are in its resources.
- The first signed release confirms notarization; it cannot be checked locally without the certificate.

## Left to the builder

Exact bar heights, glow radius and pill size, tuned on the real window.
