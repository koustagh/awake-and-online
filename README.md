<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
    <img src="docs/images/hero-light.png" alt="Awake & Online: the menu of a running session next to the report of a simulated night" width="100%">
  </picture>
</p>

# Awake & Online

**Keep your Mac working. Know what happened.** A free, open-source menu bar app for macOS. Start a session and walk away: it keeps your Mac awake, and afterwards a report shows when the Mac slept, when an address you chose stopped answering, how much data moved, and when your task ended.

[Install](#install) · [Build from source](#build-from-source) · [How it measures](docs/MEASUREMENTS.md) · [Website](https://awakeand.online) · MIT license

> **Version 1.2.0.** It has 305 automated tests, but only one real Mac has run it so far. A full uninterrupted night, macOS 15 on a real Mac and real VPNs are [still untested](docs/MANUAL_TESTS.md). It's built on your own Mac, by Homebrew or by you: there is no ready-made download, because I can't notarize one.

## Why it exists

I work with monitoring tools for a living and wanted something similar for my own Mac. Keeping a Mac awake is a solved problem. What I missed was knowing what happened while I was away: did the Mac sleep, when did the connection go quiet, how much data moved.

If you only need your Mac to stay awake, [Amphetamine](https://apps.apple.com/app/amphetamine/id937984704), [KeepingYouAwake](https://github.com/newmarcel/KeepingYouAwake) and the built-in `caffeinate` command do that well. This app is for the question that comes after.

## What it's for

- **A large upload or backup overnight.** The report says whether the Mac stayed awake, when the endpoint was silent, and when traffic dropped and came back.
- **A long render, build or remote session.** Keep Awake holds the Mac for a set time, until a time of day, on a schedule, or until you stop it.
- **A night on battery, or a download that ends at 2 AM.** Session Rules can end the session at a low battery, or once traffic has been quiet for a while, so the Mac can sleep.
- **A connection you don't trust.** One small HTTPS check a minute gives you times and response codes instead of a feeling.
- **How much data moved.** Session totals for the whole Mac, per network interface.

## See it

![Demo in four steps: choose what the session does, walk away with the lid open, read what happened, jump to the moment that matters. Simulated sessions.](docs/images/demo.gif)

| Before a session | During a session |
|---|---|
| <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/menu-start-dark.png"><img src="docs/images/menu-start-light.png" alt="The menu before a session: the kind of session, what it does, name, duration and what it records" width="360"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/menu-running-dark.png"><img src="docs/images/menu-running-light.png" alt="The menu during a session: time left, upload activity, endpoint and events to review" width="360"></picture> |

**The timeline** puts the Mac, the endpoint, upload and download on one axis. Point, click to pin a time, drag or pinch to zoom, or play it back.

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/timeline-dark.png"><img src="docs/images/timeline-light.png" alt="The session report with the timeline of a simulated eight-hour night" width="820"></picture>

**Jump to issue** zooms to what needs attention, with some time before it and the recovery.

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/jump-to-issue-dark.png"><img src="docs/images/jump-to-issue-light.png" alt="Jump to issue: eight unanswered checks between 3:14 and 3:22 AM and the drop in upload activity" width="820"></picture>

A transfer that stays quiet after the endpoint is back:

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/recovery-dark.png"><img src="docs/images/recovery-light.png" alt="A report that starts with: Endpoint responded again at 3:22 AM. Upload activity remained low for the following 14 min." width="820"></picture>

<sub>All pictures show the real app, versions 1.0.0 to 1.2.0, with **simulated sessions**. They are made by [`scripts/design-snapshots.sh`](scripts/design-snapshots.sh).</sub>

## Four modules

They are independent. Nothing runs, and nothing is contacted, until you switch a module on and press **Start Session**.

| Module | What it does | Network traffic |
|---|---|---|
| **Keep Awake** | Prevents idle system sleep. Optionally keeps the display on too | none |
| **Connectivity** | One small HTTPS request to an address you choose, every 60 seconds by default | yes, only to that address |
| **Network Monitor** | Reads the byte counters macOS keeps for each network interface | none |
| **Mouse Jiggler** | Moves the pointer 2 points and back every 30 seconds. Off by default. Never clicks or types, and skips a turn while you use the mouse | none |

**Session Rules** decide when a session ends: after a time, when an app or command you chose exits, when network activity has stayed low, or at a low battery. Low activity and the battery are off until you switch them on, and a task counts only when you choose one. The report says which one it was.

Also: ready-made kinds of sessions, timed sessions you can extend, a daily schedule, a history of the last 100 sessions with search, comparison and CSV export, optional notifications, and **Transfer Watch**, which notices when a busy upload or download goes quiet, and whether it stays quiet after the endpoint responds again.

## Follow a task

Choose **Task** in the menu and then one running app or command. The session notes on its timeline when that process exits and ends then, so the Mac may sleep again. You can switch the ending off. From a terminal:

```sh
awake-and-online run -- make release              # a session for as long as the command runs, with its real exit status
awake-and-online start --name "overnight work"    # a session with the settings of the app
awake-and-online status
awake-and-online stop                             # ends the session, never the command
```

An exit is only an exit: the app doesn't know whether the work succeeded. More examples and exit codes: [The command line](docs/COMMAND_LINE.md). Limits: [How it measures](docs/MEASUREMENTS.md#tasks).

## What it can't do

- **Keep a closed MacBook awake.** Closing the lid, choosing Sleep and administrator policies still win.
- **Tell you whether a task succeeded.** It sees that a process ended. Only `run` also knows the exit status.
- **Tell you whether one file arrived.** It sees the traffic of the whole Mac, not of an app or a file.
- **Prove that your internet was down.** It knows only that one address didn't answer. A drop between two checks goes unnoticed.
- **Prove that a VPN is connected.** The route shown under Diagnostics is a best guess about this app's own request. Real VPN setups haven't been tested systematically.
- **Keep a VPN or remote session alive**, or get around a policy of your organization. Use it on a Mac you are allowed to configure.

## Requirements

| | |
|---|---|
| To run it | macOS 15 Sequoia or later. Developed on macOS 26; **on macOS 15 it has run only on virtual machines** |
| Mac | Apple silicon. **Intel is experimental:** build it from source, because Homebrew installs it only on Apple silicon. No real Intel Mac has run it yet |
| To build it | Swift 6.4 is what it is developed with: Xcode 27 or just its Command Line Tools, on macOS 26.6 or later. Full Xcode isn't needed. Older versions: see below |
| With Homebrew | Apple silicon, macOS 26.6 and Swift 6.4, because the formula builds the app on your Mac |

What has really been tried. *Real Mac* is one MacBook (M5, macOS 26.7). *Virtual machine* means [GitHub's test machines](https://github.com/koustagh/awake-and-online/actions/runs/51451383721): the app builds, passes all tests, starts and recovers after a crash. They can't show sleep, the battery, permissions or how the windows look.

| | Status |
|---|---|
| Build, all tests and start with Swift 6.4 | **Verified** on a real Mac |
| Build, all tests and start with Swift 6.2.4 from swift.org | **Verified.** On macOS 26 the controls then have the newer system look |
| macOS 15 on Apple silicon and on Intel, Xcode 26.3 | Virtual machine only |
| macOS 26 on Intel, Xcode 26.6 | Virtual machine only |
| macOS 15 or Intel on a real Mac, or a Mac without a battery | **Not tried** |

macOS 26 is the last version for Intel Macs, so Intel support will end with it. If you can try one of these, here is [a guide of 30 minutes](docs/TEST_ON_ANOTHER_MAC.md).

## Install

**Can this Mac install it?** Look under Apple menu › About This Mac.

| Your Mac | Homebrew |
|---|---|
| Apple silicon, macOS 26.6 or later | **Yes**, with the Command Line Tools 27 or Xcode 27. Both are free |
| Apple silicon, older macOS | Not yet. Building from source worked on macOS 15, on virtual machines only |
| Intel | No. From source it's an experiment |

With [Homebrew](https://brew.sh):

```sh
brew install koustagh/tap/awake-and-online
awake-and-online                # starts the app; its icon appears in the menu bar
```

Homebrew downloads the source of the release, checks it and builds the app on your Mac. That usually takes a minute or two, and you don't need an Apple account.

| To | Do this |
|---|---|
| See it in Applications | `ln -s "$(brew --prefix)/opt/awake-and-online/AwakeAndOnline.app" /Applications/` |
| Update | Quit the app, then `brew update && brew upgrade awake-and-online` |
| Uninstall | Quit the app, then `brew uninstall awake-and-online`, and delete the link in Applications if you made one. Settings and history stay: see [Privacy](#privacy) |

There's no ready-made download, because without an Apple Developer membership I can't have a build notarized. macOS would block it, and you'd have to trust a file that Apple hasn't checked. A copy built on your own Mac doesn't have that problem. A way without developer tools is [postponed](https://github.com/koustagh/awake-and-online/issues/3). More: [docs/DISTRIBUTION.md](docs/DISTRIBUTION.md).

If it doesn't work, see [Troubleshooting](#troubleshooting).

### Your first session

1. The first window asks what to record. The recommended choice also asks one address of Apple every 60 seconds, so the report can say whether your connection dropped. The other one contacts nothing.
2. Press **Start First Session** and walk away. Leave the lid open.
3. Come back, click the icon at the top right of the screen, stop the session and choose **Report**. There is no Dock icon.

Later, choose **Keep Awake**, **Monitored** or **Task** in the menu and press **Start Session**.

### Build from source

No Apple account, certificate, API key or third-party package is needed.

```sh
xcode-select --install          # only if you have neither Xcode nor the Command Line Tools
git clone https://github.com/koustagh/awake-and-online.git
cd awake-and-online
scripts/build-app.sh            # makes build/AwakeAndOnline.app, signed for this Mac only
ditto build/AwakeAndOnline.app /Applications/AwakeAndOnline.app
open /Applications/AwakeAndOnline.app
```

Quit a running copy before you replace it. `swift run AwakeAndOnline` also works for a quick look, without notifications.

## Permissions

| Permission | Needed for | Without it |
|---|---|---|
| **Accessibility** | Mouse Jiggler only, because macOS requires it for moving the pointer | Everything else works |
| **Notifications** | Only if you turn them on in Settings | The report still shows everything |

The app never asks for an administrator password and never changes routes, VPN or security settings.

macOS ties the Accessibility permission to one exact build. After an update of an app that isn't signed with an Apple certificate you have to grant it again: see [Troubleshooting](#troubleshooting).

## Privacy

- No account, telemetry, analytics, ads, crash reports or update checks.
- The only requests are the ones you switch on: Connectivity contacts the address shown in Settings, and a Transfer Test contacts a server you enter. That server sees your IP address, as with any request.
- The app looks at running processes only when you open the list under Task, and then follows only the one you choose. It keeps that name and the times, never arguments, folders, environment variables or output.
- Responses are size-limited and discarded. Network Monitor can't see packets or content.

Everything is stored on your Mac:

| What | Where |
|---|---|
| Settings | `defaults read online.awakeand.app` |
| Last 100 sessions: times, counters, check results, names you gave them | `~/Library/Application Support/online.awakeand.app/history.json` |
| The running session, saved about once a minute in case of a crash | `session.json` in the same folder, removed when the session ends |

The files aren't encrypted by the app. To remove everything, quit the app, [uninstall it](#install) (or move your own build to the Trash), delete that folder, run `defaults delete online.awakeand.app`, and remove the app under Privacy & Security › Accessibility.

## Architecture

Swift 6 and SwiftUI, public macOS APIs, no third-party dependencies.

```
NetworkAwareness      HTTPS checks, interface counters, route classification
        ↑
AwakeAndOnlineCore    session lifecycle, power assertion, pointer, timeline, history, wording
        ↑
AwakeAndOnlineUI      SwiftUI views and the design tokens
        ↑
AwakeAndOnline        the menu bar app: scenes and system events
```

Logic lives in the two lower layers, where it can be tested without a window. More: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/DESIGN.md](docs/DESIGN.md).

## Tests

```sh
scripts/test.sh                 # 301 tests, about half a minute with the build; no internet access
scripts/check.sh all            # also the bundle, crash recovery, thread and address sanitizers
```

The tests use fakes for the network, the clock, the pointer, the battery and the counters. What only a person can check, such as real sleep and wake, is in [docs/MANUAL_TESTS.md](docs/MANUAL_TESTS.md), with an honest status.

## Troubleshooting

**Homebrew says it needs Swift 6.4.** Apple's tools are too old. Install the Command Line Tools 27 in System Settings › General › Software Update. If they aren't offered, update macOS to 26.6 or later first.

**Homebrew says it needs a newer macOS or the arm64 architecture.** Homebrew can't install it on this Mac yet, and nothing was installed. See [Requirements](#requirements).

**It starts, but no window opens.** That's normal: look for the icon at the top right. On a MacBook with a notch, a full menu bar can hide it. Quit another menu bar app and look again.

**macOS says the app can't be opened.** That happens to a copy that was downloaded or sent from another Mac. I don't publish ready-made builds, so [build your own](#build-from-source).

**Mouse Jiggler asks for Accessibility although the switch is on.** The switch belongs to an earlier build. In System Settings › Privacy & Security › Accessibility, select the app, remove it with **−** and add it again with **+**. `open "$(brew --prefix)/opt/awake-and-online"` shows the copy from Homebrew. Settings › Mouse shows which copy is running. If you build often, use a [stable local signature](docs/DISTRIBUTION.md#a-stable-signature-for-development).

**Is Keep Awake working?** During a session, `pmset -g assertions | grep "Awake & Online"` shows the assertion. After Stop, it's gone.

**The Mac slept anyway.** Closing the lid, choosing Sleep, an empty battery or a policy can do that. The report shows when.

**The numbers differ from my router's.** Network Monitor counts all traffic on the Mac's standard interfaces during the session, with protocol overhead. Tunnels are listed separately. See [docs/MEASUREMENTS.md](docs/MEASUREMENTS.md).

**The session ended earlier than I expected.** The last line under *What happened* names the reason. Low activity and low battery are set in Settings › General › Session Rules.

**The build fails.** Check `swift --version`. 6.4 and 6.2.4 are known to work. For another one, please open an issue with the first error.

## Made with AI assistance

I built this with [Claude Code](https://claude.com/claude-code) and Codex. Most of the code, tests and documentation, this page included, was written by these tools from my instructions. I decide what the app does, try the builds on my own Mac and answer for the result.

I mention it so you can judge the code with that in mind. The tests, the sanitizer runs and the list of [what hasn't been tested](docs/MANUAL_TESTS.md) are there for the same reason. If you find something that looks wrong, please [open an issue](https://github.com/koustagh/awake-and-online/issues).

## Contributing and contact

Bug reports from Macs, networks and VPNs I don't have are the most useful thing right now. See [CONTRIBUTING.md](CONTRIBUTING.md), the [roadmap](ROADMAP.md) and the [changelog](CHANGELOG.md). Report security problems [privately](SECURITY.md).

I'm Kamil. Write to hello@awakeand.online, or open an issue.

## License

[MIT](LICENSE) © 2026 Kamil Ousta
