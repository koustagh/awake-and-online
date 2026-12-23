# Contributing

Thank you for looking. The most useful contributions now are reports from setups I don't have: macOS 15, Intel, other Apple silicon Macs, real VPNs, long nights. [How to try another Mac](docs/TEST_ON_ANOTHER_MAC.md).

## Report a problem

Use the [bug form](https://github.com/koustagh/awake-and-online/issues/new/choose). *Copy report › Copy Full Report* gives most of what's needed. IP addresses and custom endpoints are left out by default, but the names of your sessions are included, so read it before you paste it. Don't attach `history.json`.

Security problems go through [SECURITY.md](SECURITY.md), not a public issue.

## Change something

Please open an issue before you write a feature. The project is deliberately small, and I'd rather say no before you've done the work. Fixes, tests and corrections of the documentation are welcome without asking.

```sh
scripts/test.sh                  # unit tests
scripts/build-app.sh --test      # a separate copy in ~/Applications to try by hand
scripts/check.sh all             # before you open a pull request
```

You need Swift 6.4 (Xcode 27 or its Command Line Tools), and no Apple Developer account. Swift 6.2.4 works too: keep long SwiftUI modifier chains in separate properties, because Swift 6.2 gives up on them.

New here? Look for [good first issue](https://github.com/koustagh/awake-and-online/labels/good%20first%20issue). [help wanted](https://github.com/koustagh/awake-and-online/labels/help%20wanted) mostly needs a Mac I don't have, not code.

## Rules

- Public macOS APIs only. No administrator rights, no changes to routes, VPN or security settings.
- No third-party dependencies.
- The app never contacts an address the user didn't choose. No telemetry, not even anonymous.
- Logic belongs in `NetworkAwareness` or `AwakeAndOnlineCore`, with a test. Views stay thin.
- Never show a guess as a fact. An unmeasured value is "—", not 0. A silent endpoint is not "the internet is down", and low traffic is not "the upload failed".
- New fields in saved files are optional, so that old files stay readable.
- Interface text and layout follow [docs/DESIGN.md](docs/DESIGN.md).

How it fits together: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## AI assistance

It's fine to use it; I do. You are still the author: read what you submit, run it, and be able to explain it. Say in the pull request if a tool wrote a substantial part.

## License

Contributions are accepted under the [MIT license](LICENSE) of this project.
