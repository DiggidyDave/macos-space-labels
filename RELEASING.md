# Releasing, signing & notarization

Releases are built by GitHub Actions, signed with a **Developer ID Application** certificate,
notarized by Apple, and published as `SpaceLabels.dmg` on GitHub Releases. The project page
(`docs/index.html`, served by GitHub Pages from `main:/docs`) links to
`releases/latest/download/SpaceLabels.dmg`, so it always serves the newest release.

## Cutting a release

1. Bump `CFBundleShortVersionString` in `Resources/Info.plist` (CI also overrides it from the tag).
2. Commit and push to `main`.
3. Tag and push: `git tag v0.2.0 && git push github v0.2.0` (the remote for GitHub is named
   `github` in the original checkout; it may be `origin` in a fresh clone).
4. Watch the **Release** workflow (`gh run list -w Release`). It:
   - checks all six signing secrets are present (fails if some are missing, publishes unsigned
     with a warning if *all* are missing),
   - imports the certificate into a temporary keychain,
   - builds a universal app with hardened runtime, packages the DMG,
   - notarizes and staples the DMG,
   - refuses to publish unless `spctl` reports `source=Notarized Developer ID`.
5. Optional end-to-end check, as a downloader would see it:
   ```sh
   curl -fsSLO https://github.com/DiggidyDave/macos-space-labels/releases/latest/download/SpaceLabels.dmg
   xattr -w com.apple.quarantine "0081;$(printf %x $(date +%s));Safari;" SpaceLabels.dmg
   spctl -a -vv -t open --context context:primary-signature SpaceLabels.dmg   # expect: accepted, Notarized Developer ID
   ```

To redo a failed release for the same version: `gh release delete vX.Y.Z --yes --cleanup-tag`,
`git tag -d vX.Y.Z`, fix, then tag and push again. A run that failed only because of secrets
can simply be re-run (`gh run rerun <id>`) after fixing the secrets.

## GitHub repository secrets

| Secret | What it is |
| --- | --- |
| `MACOS_CERTIFICATE_P12` | base64 of the Developer ID Application certificate + private key, exported as .p12 |
| `MACOS_CERTIFICATE_PASSWORD` | password protecting that .p12 (random; nobody needs to know it) |
| `SIGN_IDENTITY` | `Developer ID Application: David Smith (NUF8BH64B2)` |
| `NOTARY_TEAM_ID` | `NUF8BH64B2` |
| `NOTARY_APPLE_ID` | Apple ID email of the developer account |
| `NOTARY_PASSWORD` | an app-specific password for that Apple ID (see below) |

Secret values can't be read back from GitHub; to change one, set it again.

### Re-uploading the certificate (e.g. after renewal)

If the login keychain holds only that one identity (`security find-identity` lists 1), this
exports it with a throwaway password and uploads both without ever displaying them. macOS asks
for the login password to allow the export.

```sh
R=DiggidyDave/macos-space-labels
D=$(mktemp -d); PASS=$(openssl rand -base64 24)
security export -k ~/Library/Keychains/login.keychain-db -t identities -f pkcs12 -P "$PASS" -o "$D/id.p12"
base64 -i "$D/id.p12" | gh secret set MACOS_CERTIFICATE_P12 -R $R
printf %s "$PASS" | gh secret set MACOS_CERTIFICATE_PASSWORD -R $R
rm -rf "$D"; unset PASS
```

If there are other identities, export just the Developer ID one from Keychain Access instead
(login → My Certificates → right-click → Export…), then run the two `gh secret set` lines on
that file. **Check the file path exists before piping it to `base64`**: a missing file uploads
an empty secret, which is what broke the first v0.1.1 build.

## Apple account setup (one-time; requires the account owner)

The Apple Developer Program membership is an **individual** account (Team ID `NUF8BH64B2`), so
the owner is the account holder. Only the account holder can create Developer ID certificates.

### Developer ID Application certificate

- Current certificate expires **2028-01-27**. Releases already signed stay valid after expiry
  (they're timestamped); you only need a new certificate to sign *new* releases. Renew before
  then and re-upload it (above).
- Creating it in Xcode (Settings → Apple Accounts → Manage Certificates → + → Developer ID
  Application) failed with *"This operation can only be performed by the account holder"*, even
  for the account holder, after accepting a new Program License Agreement. The website route works:
  1. Keychain Access → Certificate Assistant → *Request a Certificate From a Certificate
     Authority…* → *Saved to disk*. The private key stays in the login keychain.
  2. developer.apple.com → Certificates, IDs & Profiles → Certificates → + → **Developer ID
     Application** → **G2 Sub-CA** → upload the request → download the `.cer`.
  3. Install it from the command line. Double-clicking failed with error **-25294** (no such
     keychain):
     `security import developerID_application.cer -k ~/Library/Keychains/login.keychain-db`
  4. If `security find-identity -v -p codesigning` shows **0 valid** identities but
     `security find-identity -p codesigning` lists it, the **Developer ID G2 intermediate** is
     missing (Xcode normally installs it; the website route doesn't):
     ```sh
     curl -fsSLO https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer
     security import DeveloperIDG2CA.cer -k ~/Library/Keychains/login.keychain-db
     ```
- The private key only exists in the owner's login keychain. Losing that Mac means creating a
  new certificate (allowed; Apple permits several). A .p12 backup in a password manager avoids that.

### Notarization credentials

`notarytool` can't use the normal Apple ID password (no 2FA prompt on the command line), so it
uses an **app-specific password**: account.apple.com → Sign-In and Security → App-Specific
Passwords → +. It's shown once; it doesn't need to be kept after it's stored. To replace one,
generate a new one, update wherever it's used, and revoke the old one.

- **Local**: stored in the login keychain as the `notarytool` profile `space-labels-notary`:
  ```sh
  xcrun notarytool store-credentials space-labels-notary --apple-id <apple-id-email> --team-id NUF8BH64B2
  xcrun notarytool history --keychain-profile space-labels-notary   # quick check that it works
  ```
- **CI**: the `NOTARY_*` secrets. They currently use a different app-specific password from
  the local profile; either can be revoked without affecting the other.

If notarization starts failing with an agreement error, a new Apple agreement probably needs
accepting at developer.apple.com.

## Signed build on this Mac (no CI)

```sh
export SIGN_IDENTITY="Developer ID Application: David Smith (NUF8BH64B2)" NOTARY_PROFILE=space-labels-notary
VERSION=0.2.0 ./build.sh && ./make-dmg.sh
spctl -a -vv -t open --context context:primary-signature build/SpaceLabels.dmg
```

Without those variables, `build.sh` signs ad-hoc and `make-dmg.sh` skips signing and
notarization. That's fine for development, but macOS forgets the app's Accessibility permission
on every ad-hoc rebuild.

## Things not to change casually

- **Bundle identifier** `io.github.diggidydave.SpaceLabels`: macOS ties Accessibility
  permission, Launch at Login and the saved settings (space names, label duration) to it. If it
  ever changes again, extend `NameStore.migrateLegacySettings()` to copy from the old one.
- **Hardened runtime** (`--options runtime` in `build.sh`) is required for notarization.
- **App Store**: not possible. The app uses undocumented SkyLight/CGS functions (App Review
  guideline 2.5.1). Notarization is only an automated malware check and accepts them.
