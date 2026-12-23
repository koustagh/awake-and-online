# Roadmap

A spare-time project, so there are no dates. What people report decides the order: [issues](https://github.com/koustagh/awake-and-online/issues).

**In 1.1.0, written and waiting for its release.** Session Rules (low activity, low battery), power events, and activity that stays low after a recovery. Details in the [changelog](CHANGELOG.md).

**Next**

1. **Close the open checks.** Close the open rows in [docs/MANUAL_TESTS.md](docs/MANUAL_TESTS.md): a full night, real sleep and wake, macOS 15, real VPNs, a second Mac. Fix what turns up.
2. **Make installing easier.** First a ready-made build through the Homebrew tap, which costs nothing. A notarized disk image and a cask, if the project turns out to justify Apple's yearly fee.

**Research only.** Nothing is promised, and nothing is built until the findings support it.

- The display of a locked Mac, and what Keep Awake can do about it
- Running with the lid closed. Only with a supported way, without administrator rights and without touching thermal protection

**Ideas.** Each needs somebody who has the problem.

- Timing details for a failed check: name lookup, connection, TLS

**Not planned**

- Accounts, telemetry, a cloud service or a paid version
- A helper with administrator rights, or changes to the Mac's power settings
- Hiding absence from an employer, or getting around security policies
- Looking into packets, or claiming that a VPN or an upload works when the app can't know
