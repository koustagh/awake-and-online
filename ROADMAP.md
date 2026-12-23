# Roadmap

A spare-time project that is finding out whether it is useful to others. Bugs and security problems come first. There are no dates. Tell me in the [issues](https://github.com/koustagh/awake-and-online/issues).

**Done in 1.1.0.** Session Rules (low activity, low battery), power events, and activity that stays low after a recovery. Details in the [changelog](CHANGELOG.md).

**In development: 1.2.0.** A session can follow one app or command and end when it exits, also from the terminal ([#18](https://github.com/koustagh/awake-and-online/issues/18), [#19](https://github.com/koustagh/awake-and-online/issues/19)). This is my own idea of what is missing, not something people asked for. After 1.2.0 I add no more features until I have heard how the app is really used, so [tell me](https://github.com/koustagh/awake-and-online/issues), also if you don't need it.

**Open checks.** The open rows in [docs/MANUAL_TESTS.md](docs/MANUAL_TESTS.md): a full night, real sleep and wake, macOS 15, real VPNs, a second Mac. Help is welcome.

**Postponed.** Installing without developer tools ([#3](https://github.com/koustagh/awake-and-online/issues/3)). A prebuilt Homebrew package works on one Mac but hasn't been checked on one without the tools, and Apple wouldn't have checked it either. A notarized disk image and a cask need a paid Apple membership, which this project doesn't have.

**Research only.** Nothing is promised, and nothing is built until the findings support it.

- The display of a locked Mac, and what Keep Awake can do about it ([#7](https://github.com/koustagh/awake-and-online/issues/7))
- Running with the lid closed ([#8](https://github.com/koustagh/awake-and-online/issues/8)). Only with a supported way, without administrator rights and without touching thermal protection

**Ideas.** Each needs somebody who has the problem.

- Timing details for a failed check: name lookup, connection, TLS

**Not planned**

- Accounts, telemetry, a cloud service or a paid version
- A helper with administrator rights, or changes to the Mac's power settings
- Hiding absence from an employer, or getting around security policies
- Looking into packets, or claiming that a VPN or an upload works when the app can't know
