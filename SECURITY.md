# Security

## Report a vulnerability

Please use GitHub's private form: [Report a vulnerability](https://github.com/koustagh/awake-and-online/security/advisories/new). Don't open a public issue. If you can't use GitHub, write to hello@awakeand.online.

Helpful: the version, your macOS version, what an attacker could do, and steps to reproduce it. This is a one-person project in spare time. I aim to answer within a week.

Only the latest release gets fixes.

## What the app can do

- It runs with your user rights, not sandboxed, with the hardened runtime and without entitlements.
- With the Accessibility permission, macOS would allow it to control other apps. It only reads the pointer position and posts mouse-moved events: [`MouseJiggler.swift`](Sources/AwakeAndOnlineCore/MouseJiggler.swift). Grant it only if you use Mouse Jiggler.
- It connects only to the HTTPS address you choose, checks certificates as macOS does, doesn't follow redirects, limits the response size and discards it.
- Settings and history are plain files in your user folder, readable by other software that runs as you.

## Known limits

- Builds are signed ad hoc and not notarized: [docs/DISTRIBUTION.md](docs/DISTRIBUTION.md). Building from source avoids trusting a binary.
- Copied reports leave out IP addresses and custom endpoints by default. Session names are included.
