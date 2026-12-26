# Manual tests

What automated tests can't show, and whether anyone has seen it work. "Open" means there is no evidence yet, not that it fails.

Everything so far was tested by hand on one Mac: a MacBook with an M5 and macOS 26.7. Other systems have only run on [virtual machines](https://github.com/koustagh/awake-and-online/actions/runs/51443356625), which can't show sleep, a battery, permissions or how the windows look.

## Status for 1.2.0

1.2.0 was released on 26 December 2026 with the open rows below still open. None of them is known to fail; nobody has seen them work.

| Check | Status |
|---|---|
| Automated tests, thread and address sanitizers, crash recovery | Passed for this version |
| An uninterrupted session of eight hours | **Open.** The longest run, with 0.4.2, was active for 4 h 35 min and asleep for the rest |
| Sleep and wake | One night with the lid closed, version 1.0.0: the paused time matched the power log of macOS within two seconds over 12 h 55 min, and the session went on after waking. Connectivity and Network Monitor were off. **Open** with them on, with a task, and for this version |
| Pointer movement with permission | Seen with 0.4.2. The code that moves the pointer hasn't changed since |
| Wi-Fi off and on | **Open**, automated tests only |
| VPN: full tunnel, split tunnel, per app, proxy | **Open**, simulated interfaces only |
| macOS 15, Apple silicon and Intel | **Open** on a real Mac: [how to try it](TEST_ON_ANOTHER_MAC.md). On virtual machines this version builds with Xcode 26.3, passes all tests, starts and recovers after a crash |
| macOS 26 on Intel | **Open** on a real Mac. The same passed on a virtual machine with Xcode 26.6 |
| Low-activity rule with a real transfer | Passed: a session ended 5 minutes after a real download stopped. **Open** with sleep in between |
| Battery rule on a real discharge | Passed: the session ended when the charge fell to the limit, and released the assertion |
| Task sessions with real processes | Passed on one Mac: exit, a launcher that ends first, `run` with arguments, input, status, Control-C, Control-Z, SIGTERM, stop during the command, the tool killed, the app crashed. **Open:** the menu by hand, a real night, sleep in between, a real Mac with macOS 15 or Intel |
| Power adapter events | **Open**, simulated only |
| Activity that stays low after a recovery | **Open**, simulated only |
| Older history | 1.0.0 in 1.1.0 passed with a copy of a real history: every session kept. 1.1.0 in this version, and back, passed |
| A Mac without a battery | **Open**, simulated only |
| Display of a locked Mac with *Also keep the display awake* | **Open** |
| Homebrew: install, and upgrade from 1.1.0 | Passed on one Mac with macOS 26.7, from the published archive |
| Building and installing on another Mac | **Open** |
| Prebuilt Homebrew package | Install, upgrade from a source build, start and removal passed in a separate tap, with the developer tools reported as missing. **Open:** a Mac that really has none |
| Gatekeeper | **Open.** It was switched off on the test Mac, so a start there proves nothing |
| Accessibility permission after an upgrade | **Open** for this version |
| VoiceOver | **Open** by ear. The controls have names, checked by a script through macOS accessibility |
| Increase Contrast, Reduce Motion | **Open** |
| Battery use | **Open**, measured on AC power only |

If you can close one of these, please say so in an issue, with your Mac and macOS version.

## Before a release

`scripts/build-app.sh --test` installs a separate copy in `~/Applications`, with its own settings, history and permission.

Gatekeeper must be on: `spctl --status` says `assessments enabled`. If not, choose *App Store & Known Developers* in System Settings › Privacy & Security.

1. **First launch.** The Welcome window appears once. The menu bar icon is a ring.
2. **Keep Awake.** Start a session. `pmset -g assertions | grep "Awake & Online"` shows `PreventUserIdleSystemSleep`. After Stop it shows nothing.
3. **Timed session.** Start with 0 h 2 min and press *+15 min*. The end moves by exactly 15 minutes.
4. **Sleep.** Sleep for two minutes during a session, then wake the Mac. The session continues, the report shows the sleep, and no failure appears right after waking.
5. **End during sleep.** A timed session whose end passes during sleep stops right after waking.
6. **Wi-Fi.** Turn it off for three minutes, then on. The report names the missing network and the silent endpoint separately. *Jump to issue* opens at that time.
7. **Transfer Watch.** Watch upload activity, 50 KB/s for one minute, notifications on. Upload for two minutes, then cancel. One notification arrives, and nothing claims that the upload finished.
8. **Low-activity rule.** Settings › General: end after low network activity, *Download*, 5 minutes. Start, download something large for two minutes, then let it finish. The menu counts down, the session ends about five minutes later, and the report says why. Do it again and put the Mac to sleep for a minute during the countdown: the time starts again.
9. **Battery rule.** Set the limit two percent below the current charge, unplug, start. The report shows the adapter being disconnected if you unplug during the session. At the limit the session ends, `pmset -g assertions` no longer shows the app, and plugging in doesn't start it again.
10. **Recovery.** Watch upload activity, one minute. Upload, switch Wi-Fi off until a check fails, cancel the upload, switch Wi-Fi on. The report says that the endpoint responded again and activity remained low.
11. **Mouse Jiggler.** Without permission the menu explains it. With permission, leave the mouse alone for two intervals: the pointer moves and returns, and Diagnostics counts two moves. Run `scripts/build-app.sh --test` again and start the new copy: Settings › Mouse says that the permission is missing. After removing the app from the list with **−** and adding it again, the pointer moves.
12. **Timeline.** Point, click, drag, pinch, ← →, Escape and play. Times match your clock.
13. **History.** Search, rename, compare, export as CSV.
14. **Copy Summary and Copy Full Report.** Both contain no IP address and no custom endpoint.
15. **Quit during a session.** No assertion remains, and History says *App quit*.
16. **Accessibility.** VoiceOver through menu, report and timeline; Increase Contrast; Reduce Motion.
17. **Overnight.** At least eight hours, lid open. In the morning the first line tells you what happened, and memory in Activity Monitor hasn't kept growing.

### Tasks

1. **Follow a command.** In Terminal: `sleep 120`. In the menu choose *Task* and then the command, start. The menu names the task. When it exits, the session ends, and the report and History say why and that the exit status isn't known.
2. **Follow an app.** Choose TextEdit without the end rule, start, quit TextEdit. The exit is on the timeline and the session goes on.
3. **Sleep in between.** `awake-and-online run -- sleep 300`, then *Apple menu › Sleep* for two minutes. The report shows the sleep and the exit after it.
4. **Time left.** Switch it on in Settings and start 10 minutes. The menu bar counts down by minutes and is empty without a session.
5. **A real night.** `awake-and-online run -- sleep 28800`, lid open. In the morning compare the report with `pmset -g log | grep -E "Sleep|Wake"`.
6. **VoiceOver** through the task list and the end rule.
