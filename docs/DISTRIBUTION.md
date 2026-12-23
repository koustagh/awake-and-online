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

## Ways to install

| | From source | Prebuilt Homebrew package ("bottle") | Notarized disk image or cask |
|---|---|---|---|
| State | **Public, the only one** | Postponed. Tried on one Mac, never published | Postponed. Scripts exist, never run with a certificate |
| Needs | Xcode 27 or its Command Line Tools, macOS 26.6 | Homebrew, macOS 26 | Nothing, or Homebrew |
| Time on the test Mac | 22 seconds | 2 seconds | - |
| Who made the binary | You | The maintainer | The maintainer, checked by Apple |
| What protects you | You can read what you build | HTTPS and a SHA-256 in the formula. **Apple hasn't checked it, and Gatekeeper doesn't either** (below) | Gatekeeper and notarization |
| Accessibility permission | New after every build, also of the same version | New after every version, kept when you reinstall the same one | Kept |
| Cost | None | None | $99 a year |

Both Homebrew ways would use the same formula and the same command. With a package, Homebrew takes it where it fits and builds from source where it doesn't. `brew install --build-from-source koustagh/tap/awake-and-online` always builds.

**Gatekeeper and the prebuilt package.** Gatekeeper checks files that carry a quarantine mark. Homebrew marks casks but not formula packages, so nobody removes a mark here, but nobody checks the app either. `syspolicy_check distribution` says what Gatekeeper would find: signed ad hoc, no notarization ticket. That is why the package isn't published without a clear note, and why building from source stays.

**No disk image and no cask** until they can be notarized. `scripts/release.sh --adhoc` makes an image for testing on your own Macs. Homebrew's own collection requires apps to pass Gatekeeper.

**No automatic updates.** The app makes no connection you didn't ask for. Use *Watch › Custom › Releases* on GitHub to hear about new versions.

### Tried on 23 December 2026

One Mac (M5, macOS 26.7.3, Homebrew 7), with a copy of the formula under another name and bundle ID.

| Check | Result |
|---|---|
| Upgrade from 1.0.0 built from source to a prebuilt 1.1.0, over HTTP | Works |
| The same with Xcode and the Command Line Tools reported as missing | Works, nothing is compiled. Simulated: the tools were still on the Mac |
| Signature after the installation | Valid, and identical to the one that was built |
| Quarantine mark on download and app | None |
| Start, `brew test`, removal | Work. Settings and history stay |
| Source build although a package exists | Works |
| No package and no tools | Homebrew stops and says how to install the tools |

**Not verified:** a Mac that never had developer tools (Homebrew then installs its own Git first), Gatekeeper (it was switched off on the test Mac), macOS 26.0 to 26.6, macOS 15 (a package built on macOS 26 isn't used there), and the Accessibility permission itself. What the table says about it follows from the signature: macOS ties the permission to the exact build.

## Making a release

1. Set `VERSION` and `PRERELEASE` in `scripts/build-app.sh` and add an entry to `CHANGELOG.md`. Commit.
2. In a fresh clone, run `scripts/check.sh all`, then `scripts/release.sh --adhoc`. The second one tests, builds, packages, mounts and verifies the image, and writes the commit and the SHA-256 next to it. Four kinds of rows say FAIL, because there is no certificate: Developer ID, timestamp, notarization tickets and, where Gatekeeper is on, Gatekeeper.
3. Go through [MANUAL_TESTS.md](MANUAL_TESTS.md) with that exact file.
4. Tag the commit from the `.dmg.txt` file (`git tag -a v1.0.0 COMMIT`), push the tag, and create a release from it. Attach the image only if it's notarized.
5. For a notarized image: download it in a browser, compare the checksum and open it on a Mac with Gatekeeper on.
6. Update the [Homebrew tap](https://github.com/koustagh/homebrew-tap): in `Formula/awake-and-online.rb`, set the new tag in `url` and the SHA-256 of that archive (`curl -sL URL | shasum -a 256`). Install it from a local copy of the tap, run `brew test`, then push.
7. Only if a prebuilt package is offered, after step 6 and before the push. Quit the app first, because this replaces the installed copy:

   ```sh
   brew uninstall awake-and-online
   brew install --build-bottle koustagh/tap/awake-and-online
   brew bottle --json --no-rebuild --root-url=https://github.com/koustagh/awake-and-online/releases/download/vX.Y.Z koustagh/tap/awake-and-online
   ```

   Attach the `.bottle.tar.gz` file to the release, with **one** dash before the version instead of two. Then `brew bottle --merge --write --no-commit *.bottle.json` adds it to the formula. Uninstall, install again (the output says *Pouring*), run `brew test`, and push the tap. Build it with Swift 6.4: Swift 6.2 gives the controls another look.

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
