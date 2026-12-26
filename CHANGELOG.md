# Changelog

Versions before 1.0.0 were never published. Their source isn't in this repository; the entries are kept because they explain why the app works as it does.

## 1.2.0 (26 December 2026)

Starting a session is one choice now, the report answers the main questions first, and a session can belong to a task. This is my own idea of what was missing, not a request, so I'd like to hear whether it helps you.

### Added
- **Task**: a session can follow one running app or command. Its exit is an event on the timeline and in the report, and the session can end with it. Nothing is followed until you choose it. See [what it can and can't know](docs/MEASUREMENTS.md#tasks).
- **From the terminal**: `awake-and-online start`, `status`, `stop` and `run -- command`. Without arguments it still opens the app.
- **Time left** in the menu bar for sessions with an end time, as an option.

### Changed
- **The menu starts with the kind of session**: Keep Awake, Monitored or Task, and the other presets behind the three dots. One line says what will happen, and names the address the app asks. The switches are folded under *Records*.
- **The first window** offers to start a first session and lets you choose what it records. Nothing is chosen or contacted for you. It isn't shown after an update.
- **The report answers the same questions for every session**: did the Mac stay awake, how were the connection, traffic and power, what happened to the task, why did it end. What wasn't recorded says so. A session that only kept the Mac awake no longer says "Nothing unusual was observed", because it didn't look.
- *Overnight monitoring* is now *Monitored session*, and Keep Awake alone is a preset instead of *Custom*. Your switches and settings stay as they were.
- A session without a name takes the name of its task.

### Documentation
- Requirements say what ran on a real Mac and what only on virtual machines: macOS 15 and Intel build, pass all tests and start there. Intel is experimental and only from source.
- A guide for trying the app on macOS 15 or an Intel Mac.
- [The command line](docs/COMMAND_LINE.md), with examples.
- The README says which Macs can install the app, and what common installation errors mean.

### Storage
- A new optional field `task` in a session, a new reason for its end, new kinds of events, and four new columns at the end of the CSV export. History and settings from 1.1.0 open unchanged. 1.1.0 can read a history written by this version: it shows *Ended automatically* and *Other event*, and drops the new fields when it saves.

## 1.1.0 (23 December 2026)

Asked for by people who tried 1.0.0: see the [milestone](https://github.com/koustagh/awake-and-online/milestone/1). Everything new is off until you switch it on, except the events and the recovery line in the report.

### Added
- **Session Rules** in Settings › General: what ends a session, in one place. The duration as before, and two new rules. The menu says in one line which rules are active and how close they are. The report, History and CSV say which one ended the session.
  - **After low network activity.** Ends the session when upload, download or both have stayed below a rate for a time you choose (15 minutes at first), after at least a minute above it. Pauses, transfers in chunks and short bursts are handled. Sleep, missing measurements, a lost network and an endpoint that doesn't respond start the time again. It covers the whole Mac and doesn't show whether a transfer finished.
  - **At low battery.** Ends the session when the Mac runs on battery power at the limit you choose (20% at first). Keep Awake and Mouse Jiggler stop, so the Mac can sleep. A session below the limit doesn't start, by hand or by schedule.
- **Still low after a recovery.** When the endpoint was silent during a transfer, responds again and activity stays low, the report says so: "Endpoint responded again at 3:22 AM. Upload activity remained low for the following 10 min." One notification says it, instead of the one about low activity.
- **Power on the timeline:** adapter connected and disconnected, battery at 20% and 10%, and the charge at the start and end in Details. A Mac without a battery shows nothing.

A session that ended by itself never starts again on its own.

### Changed
- The build and the tests also work with Swift 6.2.4, tried on macOS 26 only: see [Requirements](README.md#requirements). `scripts/build-app.sh` and `scripts/test.sh` find the right SDK when only the Command Line Tools are installed.
- The notification settings mention sessions that end by themselves.

### Storage
- New optional fields in a session: why the app ended it, the battery, and recoveries in Transfer Watch. New kinds of timeline events. History from 1.0.0 opens unchanged. 1.0.0 can read a history written by 1.1.0: it shows such a session as *Stopped* and the new events as *Other event*, and drops the new fields when it saves.

## 1.0.0 (23 December 2026)

The first public release, as source code. See what is still [untested](docs/MANUAL_TESTS.md), and why there is no ready-made download: [Install](README.md#install).

### Added
- **Jump to issue**, in the menu, the report and the list of events: zooms to what needs attention, with some time before it and the recovery. Previous and next, *Show full session*.
- **Timeline to explore**: Mac, Endpoint, Upload and Download on one time axis. Point, click to pin a time, drag or pinch to zoom, arrow keys, Escape, playback. The pinned time shows the Mac, the check with its HTTP status and response time, traffic, nearby events and what isn't known.
- **Compare two sessions**, aligned at their start. Differences that make a comparison unfair are listed.
- **Extend** a running timed session by 15 min, 30 min or 1 hour.
- **Until a specific time**, and a custom duration in hours and minutes in the menu, with the calculated end before the start.
- Traffic of the last 30 minutes in the menu, from what Network Monitor measures anyway.
- History: search, groups by date, a list next to the report. The table is still there.
- *Copy Summary* and *Copy Full Report* are separate.

### Changed
- **Free and open source** under the MIT license. Before, this was a private project with a waitlist.
- About no longer says *Private Beta*.
- New look in light and dark: own background and surface colours, fewer cards and labels.
- History, Session Report, the menu and copied text use the same words. A single failed check is "One check timed out", never an outage with a length. Time after it is "not known between checks".
- One rule for lengths everywhere. The same session could be 48m in one place and 49 min in another.
- Notifications: *Endpoint check failed* and *Endpoint responded again*, instead of *Connectivity lost* and *restored*.
- The menu order is Keep Awake, Connectivity, Network Monitor, Mouse Jiggler.

### Fixed
- The menu window kept its old height when its content got shorter, for example after *Start*, with empty bands above and below. It now always fits.
- The session report and History say when Mouse Jiggler didn't move the pointer and why, and the report says when the display turned off. Before, a session in which the Mac had locked could read "The Mac stayed awake" and nothing else.
- During a session, a missing Accessibility permission is explained in the menu, with the button to fix it, instead of only a small symbol next to *Modules*.
- The hidden Session Report window kept working during a session: it rebuilt the report with every sample.

### Storage
- New optional fields in the timeline: up to 480 single checks (time, status, response time). Stored timelines keep up to 360 steps instead of 180. New optional fields in a session: attempts of Mouse Jiggler (moved, without permission, failed), when the display first turned off and for how long. Existing history opens unchanged; older versions ignore the new fields and drop them when they save.

## 0.6.0 (internal, 22 December 2026)

Includes everything from 0.4.3 and 0.5.0, which were never released on their own.

### Added
- **Session report.** The first pane of the Session Report window (before: Statistics) says in one sentence what happened, then shows the figures, the causes one by one, the timeline and the events in order. It works during a session, after it, and for every session in History. *Copy Report* copies it as text without addresses.
  - It keeps apart: no network connection, endpoint unreachable, answered with an HTTP error, Mac asleep, Connectivity switched off, a gap with an unknown cause, and low transfer activity.
  - It says what it can't know. An unreachable endpoint is never called an internet outage, and low activity never a finished upload. Sessions of older versions say that only totals were recorded.
- **Last session in the menu**: its result, name and length while no session runs. A click opens the report.
- **Session names** (optional): in the menu before the start, or later in the report. Each preset remembers its own name. They appear in the menu, report, History, Copy Report and CSV (new last column `name`).
- **Timeline**: drag over a part, or use the buttons, to zoom in; marks for what happened; the event under the pointer in words; times marked "about" where they are estimates.
- The kind of failure of a check, as macOS reports it: name lookup (DNS), timeout, refused, interrupted, secure connection.
- Optional **exclamation mark in the menu bar icon** while the endpoint doesn't respond (Settings › General, off by default).

### Changed
- The menu, every pane of the Session Report window and History use rounded cards with fewer lines and larger figures.
- History shows the name and the result, and the report next to the list. Technical figures are under *Details*.
- Transfer Watch says since when a direction has been active or low. After the session it shows a result instead of a state that looked as if it were still running.
- Low-activity notifications come at most every 30 minutes per session; all periods are still recorded.
- Session details (started, paused, Keep Awake held) moved to Diagnostics.
- Finder and the installer show **Awake & Online** instead of AwakeAndOnline. The file, bundle identifier and signing are unchanged.
- Local and signed disk images open in a branded installer window.

### Fixed
- **"Counter resets" on busy connections.** macOS cuts the counters in its interface list to 32 bits, so they start over every 4.3 GB. The app counted a reset and lost that sampling interval. It now reads the exact counters.

### Storage
- New optional fields in `history.json`: name, preset, kinds of failure, watched directions that were active. 0.5.0 reads the file, but drops them when it saves the next session.

## 0.5.0 (internal, 22 December 2026)

### Added
- **A crash no longer loses the session.** While a session runs, its summary is saved about once a minute, and when it starts, sleeps and resumes. After a crash, a forced quit or a power loss, the next launch adds it to History as *Ended unexpectedly*, up to the last saved state. The time after that is unknown and never counted. Nothing is resumed.

- **Session timeline** in Statistics › Overview and in History: when the Mac was awake or asleep, whether the endpoint answered, and download and upload, on one time axis. Point at it, or use the arrow keys, for the figures of one moment. Events (sleep, network lost or changed, module switched on or off) and the legend are one click away, and Copy Statistics lists the events. Time that wasn't observed is shaded, never drawn as zero.
- **Presets** in the menu: Overnight monitoring, Large upload, Large download, Network diagnostics and Custom. A preset only moves the module switches and Transfer Watch, and says which ones. It never switches Mouse Jiggler on, never starts anything, and leaves the duration, schedule and other settings alone. Choosing Custom brings your own switches back.
- **Transfer Watch** (off by default, Settings › Network): tells you when upload or download activity stops after at least a minute above a rate you choose, and when it resumes. By default it reports below 50 KB/s for 5 minutes. One alert per stop. It uses the Network Monitor's samples, sends nothing, and never stops a session. It sees the total traffic of the Mac, so it can't say whether a certain upload finished, paused or failed. Periods of low activity are in Statistics, History, the timeline and Copy Statistics, with whether the endpoint or the network was missing around the start.

### Fixed
- Changing the clock during a session distorted transfer rates, and setting it back lost the bytes of that interval. Intervals are now measured with a clock that ignores such changes.
- A failed read of the interface counters counted as an interval without traffic. It now counts as not measured.

### Storage
- Sessions in `history.json` have a new optional field with at most 180 time steps and 60 events: usually 3–7 KB, at most 20 KB. It holds states, check results, byte totals and interface types, no addresses. 0.4.2 can read the file, but drops the field when it saves the next session.
- Another optional field keeps at most 20 periods of low activity.
- `session.json` next to `history.json`, only while a session runs, with an empty lock file. A damaged file is kept as `session.unreadable.json`. Recovered sessions have one new optional field; 0.4.2 reads them as *App quit*.
- CSV: `end_reason` can be `incomplete`.

## 0.4.3 (internal, 21 December 2026)

Added connectivity interruption summaries and monitoring gap detection, suggested by a reader of the first Reddit post. Thank you!

### Added
- Statistics, History and Copy Statistics show the **longest unreachable period** with approximate times, and list the interruptions: failed checks in a row, the responses before and after, and whether macOS reported a network connection.
- **Not monitored**: periods without checks, with a reason only when there is evidence (Mac asleep, another user active, checks switched off). Otherwise the reason is unknown. They never count as failures, and an interruption never continues across one.
- 13 new columns at the end of the CSV export.
- Failed checks with an HTTP response (such as 503) are shown separately from those without one.

### Changed
- In Statistics, the connectivity summary comes before the session details, so the overnight result is visible without scrolling.
- The description of availability is now correct: the share of successful responses (HTTP 2xx). The calculation is unchanged.

### Fixed
- **False "Connectivity lost" after waking.** Wi-Fi typically drops about 2 s after a wake and is back after 7–10 s, and the re-check that follows a network change fell into that window. After a wake, checks now wait for a network, for at most 15 s. A network that stays away is still reported. Connections from before the sleep are no longer reused.

### Storage
- Sessions in `history.json` have one new optional field with at most 20 interruptions and 20 gaps each. Older sessions stay readable and show *Not recorded*. 0.4.2 can read the new file, but drops the new field when it saves the next session.

## 0.4.2 (internal, 21 December 2026)

Mouse Jiggler reliability.

### Fixed
- Mouse Jiggler could do nothing for hours without Statistics saying why. In the reported case macOS held the Accessibility permission for an earlier build, while System Settings showed the switch as on. Movement itself worked. Statistics › Diagnostics and Copy Statistics now show the permission, the last attempt, completed cycles, skipped attempts and the reason for the last skip.
- The permission message in the menu explains what to do when the switch is already on.
- An event that macOS accepts without moving the pointer is now a skipped attempt, not a completed cycle.

## 0.4.1 (internal, 21 December 2026)

Stabilization. No new features and no visual changes.

### Fixed
- After the menu had been opened once during a session, it kept redrawing while closed (0.64 % CPU instead of 0.13 %). A hidden Statistics window was also redrawn on every network sample. Hidden views now stay frozen.
- Switching on Mouse Jiggler during a session with an invalid interval, such as 0, ran it anyway, in a tight loop. The module now stays off and the error is shown. Network Monitor stayed off already, but without saying why.
- An error in the menu stayed after the setting that caused it was corrected.
- A history file that can't be read was overwritten by the next session. It is now kept as `history.unreadable.json`.
- A failed CSV export is now reported.
- One setting that can't be read, for example after going back to an older version, reset every setting. Now only that setting returns to its default.
- An error message still said "HTTP Probe" instead of "Connectivity".

## 0.4.0 (internal, 21 December 2026)

A design release ("Quiet Signal"). Session, connectivity, mouse, power, schedule, privacy and history behaviour is unchanged.

### Added
- App icon and brand mark, and menu bar icons that show running, stopped and paused by shape.
- One-time Welcome window.
- Settings › About, with version, app location, code signature and privacy.
- History details inspector and sortable columns.

### Changed
- Redesigned menu: session state and elapsed time first, a short status under each module, one Start/Stop button, and Quit in the ⋯ menu.
- Statistics has four panes: Overview, Connectivity, Network and Diagnostics. Every earlier figure is still there, and the Copy Statistics report is unchanged.
- Settings has six panes: General, Mouse, Keep Awake, Connectivity, Network and About.
- The Statistics window refreshes only while it is visible, so a closed or fully covered window does no work.
- Views moved to the `AwakeAndOnlineUI` library target.

## 0.3.1 (internal, 20 December 2026)

### Added
- **Copy Statistics** button in the Statistics window, also reachable with Cmd+A then Cmd+C. It copies a plain-text report of every section, including per-interface and Transfer Test results, with app version, macOS version and timestamp, and shows a brief "Copied" confirmation.
- By default the report redacts IP addresses and custom endpoints. *Include network details* adds them, but user info and URL parameter values are always redacted. Preset endpoints are shown by name.

## 0.3.0 (internal, 20 December 2026)

### Added
- Session durations: 15 min, 30 min, 1 h, 2 h, 4 h, 8 h, until stopped, or custom (1–1440 min), with a countdown and automatic stop that releases all resources.
- Opt-in daily schedule (weekdays, start and stop time, overnight windows). It never resumes or stops a manual session, and doesn't restart a window that was stopped manually.
- Local session history: last 100 sessions, view, delete, CSV export.
- Optional notifications: connectivity lost and restored (once per outage), timed session completed. Off by default; permission is requested only when switched on.
- Keep Awake option to also keep the display awake. The actual power assertion state is shown in Statistics.
- Connectivity status: Reachable / Unreachable / Checking, last successful check, and the endpoint that will be contacted.
- Re-check of the endpoint shortly after a network change (debounced).
- Statistics reorganized: Overview, Connectivity, Application Network Usage, Connection Diagnostics (with reasons for unknown results), Transfer Test, and System Network Usage (tunnel interfaces listed separately).
- History window. The menu now has module switches, connection status, session transfer, a duration selector, and Start/Stop, Statistics, History and Settings.
- `SIGN_IDENTITY` option for `scripts/build-app.sh`, for a stable local signing identity.

### Changed
- "HTTP Probe" is now called **Connectivity**. New installs default to the Apple Connectivity Check preset; saved endpoints, including empty ones, are kept. Requests remain opt-in.
- The running menu bar icon is now `sun.max.fill`.

### Fixed
- "Accessibility permission required" stayed visible after the permission was granted. The status was only re-read on the next jiggle cycle, and Settings read it only when drawing. It is now refreshed when the app becomes active and when the menu or Settings opens. Settings also shows the app's location and code signature, which identifies the other cause: a grant that belongs to another copy or an earlier ad hoc build.
- A timing-sensitive Mouse Jiggler test could fail under parallel test load.

## 0.2.0 (internal, 20 December 2026)

- Passive Network Monitor (64-bit interface counters, reset and interface-replacement handling, tunnel and bridge exclusion from totals).
- Endpoint presets (Apple, Google, Custom). Manual, bounded Transfer Test.
- Windows fit small displays.

## 0.1.0 (internal, 20 December 2026)

- First version: Mouse Jiggler, Keep Awake, HTTPS checks with route classification, session statistics.
