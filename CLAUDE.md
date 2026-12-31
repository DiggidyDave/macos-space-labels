# Space Labels — notes for agents

macOS menubar app (Swift, AppKit, SwiftPM, no Xcode project) that names Spaces: shows
`Space: {name}` in the menubar, flashes the name in large text on space switch, and labels
Mission Control thumbnails. User-facing overview: `README.md`. **Releases, signing,
notarization, GitHub secrets and Apple account setup: `RELEASING.md`. Read it before touching
any of those.**

## Commands

```sh
./build.sh                         # universal, ad-hoc signed → build/Space Labels.app
./make-dmg.sh                      # → build/SpaceLabels.dmg
pkill -x SpaceLabels; open "build/Space Labels.app"   # relaunch after a rebuild
defaults read io.github.diggidydave.SpaceLabels       # saved names/settings
```

No test suite. Verify visual changes by running the app; text rendering can be checked
offscreen by drawing the same attributed strings into an `NSImage` and saving a PNG.

## How it works

- `SkyLight.swift`: undocumented CGS calls, resolved at runtime with `dlsym` so a missing
  symbol degrades instead of crashing. `CGSCopyManagedDisplaySpaces` gives displays → spaces
  (ID, type, UUID, current space). Space **IDs** are per-session; **UUIDs** persist and are the
  storage keys. A display's original desktop has an empty UUID and is keyed
  `default:<displayUUID>`. `pin(window:to:)` uses `CGSAddWindowsToSpaces` and
  `CGSRemoveWindowsFromSpaces` to put our own window on exactly one space (works on macOS 26
  without SIP changes).
- `LabelWindow.swift`: one transparent, click-through, non-activating panel per desktop space.
  It's visible (alpha 1) on spaces you aren't on, so macOS bakes it into that space's Mission
  Control thumbnail, and faded (alpha 0) on the current space. Don't give it
  `.canJoinAllSpaces` or `.stationary`. Text is drawn twice, stroke underneath then fill on top:
  SF heavy glyphs have overlapping contours, so a fill-and-stroke attribute draws lines inside
  letters.
- `AppController.swift`: `reconcile()` is the single source of truth. It runs on
  `activeSpaceDidChange`, screen changes, a 2 s poll (spaces can be added or removed without a
  notification) and before menu or rename actions. It creates, pins and removes windows and
  detects per-display current-space changes. On a change, the old space's label goes to alpha 1
  and the new one flashes, then fades after the configurable duration (default 0.75 s, in
  `labelDuration`) or on a global click, scroll or keypress. Keypresses need Accessibility.
- `Support.swift`: `NameStore` (UserDefaults `spaceNames`, plus a legacy-ID migration),
  the Carbon `HotKey` (⌃⌥N, no permissions needed), and the rename popover.
- Full-screen app spaces (type ≠ 0) can be named but get no label window.

## Constraints and decisions

- The owner explicitly chose: rename only the **current** space (no list of all spaces in the menu).
- Distribution is outside the App Store (private APIs). Keep it notarizable: hardened runtime,
  no entitlements needed so far.
- `docs/` is published by GitHub Pages; anything put there is public.
- Commits on `main` trigger CI (ad-hoc DMG artifact). `v*` tags trigger a signed release.
