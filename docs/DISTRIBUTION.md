# Distribution

## Signing today

| | Status |
|---|---|
| Signature | Ad hoc: it shows that the app hasn't been changed since it was built, not who built it |
| Developer ID certificate | None. It needs an Apple Developer Program membership ($99 a year) |
| Notarization | None. Apple has not scanned these builds |
| Hardened runtime | On. No entitlements |

What follows from that:

- macOS blocks a downloaded copy until you allow it yourself under System Settings › Privacy & Security › Open Anyway. The setting applies to this one app. Apple describes it [here](https://support.apple.com/102445).
- **Don't disable Gatekeeper, and don't run commands that switch it off.** If you'd rather not allow an app that Apple hasn't checked, build it from source. A copy built on your own Mac isn't quarantined.
- Every build is a new identity to macOS, so the Accessibility permission for Mouse Jiggler has to be granted again after an update.

File names of such builds end in `-unnotarized`, so they can't be mistaken for anything else.

## Free distribution plan

1. **Source code on GitHub, built on the user's Mac**, by hand or with the [Homebrew tap](https://github.com/koustagh/homebrew-tap). Releases contain the source, no app.
2. **No disk image until it can be notarized.** `scripts/release.sh --adhoc` makes one for testing on your own Macs.
3. **No Homebrew cask for now.** Homebrew's own collection requires apps to pass Gatekeeper. The tap has a formula that builds from source, so it hands out no app that Apple hasn't checked.
4. **No automatic updates.** The app makes no connection you didn't ask for. Use *Watch › Custom › Releases* on GitHub to hear about new versions.
5. **Notarization later, perhaps.** `scripts/release.sh --notarize` is ready for the day there is a certificate. It has not been run yet.

## Making a release

1. Set `VERSION` and `PRERELEASE` in `scripts/build-app.sh` and add an entry to `CHANGELOG.md`. Commit.
2. In a fresh clone, run `scripts/check.sh all`, then `scripts/release.sh --adhoc`. The second one tests, builds, packages, mounts and verifies the image, and writes the commit and the SHA-256 next to it. Four kinds of rows say FAIL, because there is no certificate: Developer ID, timestamp, notarization tickets and, where Gatekeeper is on, Gatekeeper.
3. Go through [MANUAL_TESTS.md](MANUAL_TESTS.md) with that exact file.
4. Tag the commit from the `.dmg.txt` file (`git tag -a v1.0.0 COMMIT`), push the tag, and create a release from it. Attach the image only if it's notarized.
5. For a notarized image: download it in a browser, compare the checksum and open it on a Mac with Gatekeeper on.
6. Update the [Homebrew tap](https://github.com/koustagh/homebrew-tap): in `Formula/awake-and-online.rb`, set the new tag in `url` and the SHA-256 of that archive (`curl -sL URL | shasum -a 256`). Install it from a local copy of the tap, run `brew test`, then push.

Never replace a published file or move a published tag: the formula's checksum would no longer match. Make a new version instead.

With a certificate, step 2 becomes:

```sh
SIGN_IDENTITY="Developer ID Application: NAME (TEAMID)" NOTARY_PROFILE=PROFILE scripts/release.sh --notarize
```

Signing happens on the maintainer's Mac. There are no secrets in GitHub Actions, and there should never be any.

## A stable signature for development

An ad hoc signature changes with every build, and the Accessibility permission goes with it. A self-signed certificate avoids that on your own Mac:

1. Keychain Access › Certificate Assistant › Create a Certificate…
2. Any name, for example `Awake & Online Dev`. Identity Type: *Self Signed Root*. Certificate Type: *Code Signing*.
3. `SIGN_IDENTITY="Awake & Online Dev" scripts/build-app.sh`

It means nothing to other Macs.
