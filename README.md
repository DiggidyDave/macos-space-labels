# Space Labels

A small menubar app for naming macOS Spaces.

- **Menubar** shows `Space: {name}` for the current space and updates as you switch.
- **Switch label**: the name appears in large text when you arrive on a space and fades
  after 0.75 seconds (change it under *Label Duration* in the menu), or right away on a
  click, scroll or keypress.
- **Mission Control**: each space's name shows on its thumbnail in the Spaces bar.
- **Rename**: click the menubar item → *Rename This Space…*, or press **⌃⌥N** anywhere.
  Leave the field empty to go back to the default `Desktop N`.

## Download

Get the latest `SpaceLabels.dmg` from the [project page](https://diggidydave.github.io/macos-space-labels/)
or [Releases](https://github.com/DiggidyDave/macos-space-labels/releases/latest), then drag the app to
Applications. Releases are signed with a Developer ID and notarized by Apple.

## Build & run

```sh
./build.sh            # universal app → build/Space Labels.app
./make-dmg.sh         # → build/SpaceLabels.dmg
open "build/Space Labels.app"
```

## Releasing

Push a version tag and CI builds the DMG and publishes a GitHub Release:

```sh
git tag v0.2.0 && git push origin v0.2.0
```

Every push to `main` also builds an (ad-hoc signed) DMG as a workflow artifact. Releases are
signed and notarized using the repository secrets listed at the top of
`.github/workflows/release.yml`; without them the release is unsigned.

To build a signed, notarized DMG locally (needs the Developer ID certificate in your keychain
and a `notarytool store-credentials` profile):

```sh
export SIGN_IDENTITY="Developer ID Application: …" NOTARY_PROFILE=space-labels-notary
./build.sh && ./make-dmg.sh
```

## How it works

Each desktop space gets its own transparent, click-through window with the name in it.
On spaces you're not looking at, the window stays visible, so macOS draws it into that
space's Mission Control thumbnail. On the current space it fades out shortly after you
arrive.

macOS has no public Spaces API, so the app uses a few undocumented SkyLight calls
(the same kind yabai and WhichSpace use) to identify spaces and place each label window
on its space. Names are stored by each space's UUID, so they survive restarts and
reordering. The calls are looked up at runtime: if a macOS update removes them, the app
degrades instead of crashing.

## Notes

- To dismiss the label with a **keypress**, grant Accessibility access (menu →
  *Allow Keypress to Dismiss Label…*). Clicks and scrolls work without it. The build is
  ad-hoc signed, so after rebuilding you may need to grant it again.
- The current space's own thumbnail in Mission Control has no label, because the label is
  hidden there while you work.
- Full-screen app spaces can be named (menubar), but don't get an on-screen label.
