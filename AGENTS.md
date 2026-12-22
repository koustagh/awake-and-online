# Notes for coding agents

Awake & Online is a native macOS menu bar app (Swift 6, SwiftUI, SwiftPM). People and tools follow the same rules: read [CONTRIBUTING.md](CONTRIBUTING.md) and [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) first.

- Build `swift build`, test `scripts/test.sh`, everything `scripts/check.sh all`, bundle `scripts/build-app.sh`.
- `scripts/build-app.sh --test` replaces the test copy in `~/Applications`. Ask before running it: it may be in use.
- Don't add features, dependencies, network requests or permissions unless the issue asks for them.
- Never commit real session data, screenshots of real sessions, addresses, signing material or absolute home paths. Screenshots come from `scripts/design-snapshots.sh` with simulated data.
- Never publish, tag, notarize or upload anything on your own.
