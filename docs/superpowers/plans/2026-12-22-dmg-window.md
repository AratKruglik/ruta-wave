# DMG Window Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The release DMG opens as a styled RutaWave window with an equalizer arrow from the app to Applications.

**Architecture:** A Swift script draws the background into committed PNGs. `make-dmg.sh` calls a pinned `dmgbuild` with a settings file that places the background and icons.

**Tech Stack:** bash, Swift/AppKit, dmgbuild 2.0.0 (Python).

**Spec:** [2026-12-22-dmg-window-design.md](../specs/2026-12-22-dmg-window-design.md)

## Global Constraints

- Content area 660 × 400 pt; icons 112 pt, centred about (170, 193) and (490, 193).
- Colours: `#0E0C10`, glow `#5A1424`, bars `#FF4D63`, pills `#E2253E`, text `#F4F1F2`.
- HFS+, UDZO, output `build/dmg/RutaWave-<version>.dmg`, volume `RutaWave <version>`.

## Review Focus

- Finder information written onto the app breaks its strict signature: do not use `hide_extensions`; verify the app inside the mounted image.
- Labels miss their pills: compare on a mounted image.
- The window clips the background because its height includes the title bar: check for scroll bars or cut text.
- The image is blurry on Retina: the background must hold both 1x and 2x.
- A second run on the same version must replace the old DMG.

### Task 1: Background

**Files:** Create `Scripts/dmg/background.swift`, `Scripts/dmg/background.png`, `Scripts/dmg/background@2x.png`

- [x] Draw the background from the constants above; `swift Scripts/dmg/background.swift` writes both PNGs beside itself.
- [x] `sips -g pixelWidth -g pixelHeight` gives 660 × 440 and 1320 × 880 (40 pt spare below the window); look at the 2x image.

### Task 2: Build

**Files:** Create `Scripts/dmg/settings.py`, `Scripts/dmg/requirements.txt`; modify `Scripts/make-dmg.sh`

**Interfaces:** `settings.py` takes the app path as `-D app=<path>`; it finds `background.png` through `-D background=<path>`.

- [x] Pin `dmgbuild==2.0.0`, `ds_store==1.3.4`, `mac_alias==2.2.4` with hashes; install with `--require-hashes` into `build/dmgbuild-venv`.
- [x] Replace the staging folder and `hdiutil create` with `dmgbuild`; keep `hdiutil verify` and signing.
- [x] Run `Scripts/make-dmg.sh 0.0.0` twice; both end with the DMG path.
- [x] Mount it: the root shows only the app and Applications, `codesign --verify --deep --strict` passes on the app inside, both licence files are in its resources, the background has two representations.
- [x] Look at the window in Finder and tune positions.
