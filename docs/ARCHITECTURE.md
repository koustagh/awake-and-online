# Architecture

A SwiftPM package for macOS 15 or later, in Swift 6 language mode, without third-party dependencies. Each layer knows only the ones below it.

| Target | Contains | Never contains |
|---|---|---|
| `NetworkAwareness` | HTTPS checks, interface inventory and counters, route classification, network change observer | UI, settings |
| `AwakeAndOnlineCore` | Session lifecycle, settings, power assertion, pointer, statistics, timeline, history, display wording | Views |
| `AwakeAndOnlineUI` | SwiftUI views, design tokens, components | Decisions |
| `AwakeAndOnline` | `MenuBarExtra`, windows, sleep, wake and clock events | Logic |
| `DesignSnapshots` | Development tool: renders the real views with simulated data. Never bundled | |

## One session

`SessionController` owns the lifecycle.

- `start()` and `stop()` can be called repeatedly without harm. Every module is switched on or off in one place, `applyComponents()`.
- Checks run one after the other in a single loop. A token discards results that belong to an earlier loop or session, and a new loop waits for the cancelled one, so requests never overlap.
- Sleep and fast user switching call `suspend`; waking calls `resume`. After a wake, checks wait up to 15 seconds for a network, because Wi-Fi typically drops briefly and comes back.
- Whether a session runs is never saved, so a launch never resumes one. Only the optional schedule can start a session at launch.
- `Session Rules` are conditions on values the session has anyway, not a system of their own: the end time, `TransferWatch.quiet(at:)` and `PowerStatus`. The controller ends the session and stores an `AutomaticEnd`.
- While a session runs, its summary is saved about once a minute. After a crash the next launch adds it to History as incomplete.

A session can follow one process (`SessionTask`). `SystemProcesses` watches it, `SessionController` turns the exit into an event, `TaskLog` and, if the rule is on, `AutomaticEnd.taskExited`. The rules are conditions in the controller, not an engine of their own: time (`checkExpiry`), task (`endIfTaskIsDone`), low activity (`checkAutoStop`), battery (`endIfBatteryIsLow`). All of them end in `end(_:automatic:)`.

The executable is also the command line tool (`CommandLineTool`): with `start`, `status`, `stop` or `run` as the first argument it never becomes an app, but asks the running one over `ControlPort`. `SupervisedCommand` launches the command of `run` suspended, so that it starts only after the session.

## macOS interfaces

| Purpose | API |
|---|---|
| Keep Awake | `IOPMAssertionCreateWithName`: `PreventUserIdleSystemSleep`, or `PreventUserIdleDisplaySleep` |
| Mouse Jiggler | `CGEvent` mouse-moved events, `AXIsProcessTrusted` for the permission |
| Checks | An ephemeral `URLSession` with a timeout, a body limit and no redirects; bytes from `URLSessionTaskMetrics` |
| Network Monitor | `sysctl(NET_RT_IFLIST2)` and exact 64-bit interface counters |
| Interfaces and route | `getifaddrs`, and the source address a UDP `connect` selects (nothing is sent) |
| Network changes | `NWPathMonitor` |
| Battery and adapter | `IOPSCopyPowerSourcesInfo`, and `IOPSNotificationCreateRunLoopSource` for changes |

Only public APIs, and no administrator rights.

## Data

`SessionStatistics`, `NetworkMonitorStatistics`, `ConnectivityTimeline` and `TimelineRecorder` are plain value types fed by events. `SessionReport` and `SessionIssue` turn a finished `SessionSummary` into sentences. They are pure functions, so the wording is tested like any other code.

- A value that wasn't measured is `nil` and shown as "—", never as 0.
- New fields in `history.json` are optional. Older files stay readable, and `AppSettings` decodes missing keys as defaults.
- An enum that is stored in a required field can't get new values: an older version would lose the whole history. That is why `AutomaticEnd` is a field of its own next to `SessionEndReason`, and why its decoding never fails.
- Views that aren't visible don't refresh. A closed SwiftUI window keeps its views alive, so nothing outside the visibility check may read live values.

## Tests

System access is behind small protocols: `HTTPProbing`, `KeepAwakeControlling`, `JiggleControlling`, `CursorSystem`, `InterfaceCounterReading`, `Notifying`. Tests inject fakes and a clock. Wait with `until { … }` for something that must happen, and use `settle` only before checking that something did not.

`AWAKE_LIVE_TESTS=1 scripts/test.sh --filter LiveProbe` contacts a real address (`AWAKE_ENDPOINT`, or Apple's connectivity check). It's off by default. Its output contains your IP addresses, so don't paste it into an issue unedited.
