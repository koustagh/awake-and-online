# Manual tests

What automated tests can't show, and whether anyone has seen it work. "Open" means there is no evidence yet, not that it fails.

Everything so far was tested on one Mac: a MacBook with an M5 and macOS 26.7.

## Status for 1.0.0

| Check | Status |
|---|---|
| Automated tests, thread and address sanitizers, crash recovery | Passed for this version |
| An uninterrupted session of eight hours | **Open.** The longest run, with 0.4.2, was active for 4 h 35 min and asleep for the rest |
| Sleep and wake | Paused and resumed correctly in five real sleeps with 0.4.2. **Open** for the changes since, among them the fix for a false failure right after waking |
| Pointer movement with permission | Seen with 0.4.2. The code that moves the pointer hasn't changed since |
| Wi-Fi off and on | **Open**, automated tests only |
| VPN: full tunnel, split tunnel, per app, proxy | **Open**, simulated interfaces only |
| macOS 15 | **Open.** Built for it, never run on it |
| Building and installing on another Mac | **Open** |
| VoiceOver, Increase Contrast, Reduce Motion | **Open** for the 1.0.0 design |
| Battery use | **Open**, measured on AC power only |

If you can close one of these, please say so in an issue, with your Mac and macOS version.

## Before a release

`scripts/build-app.sh --test` installs a separate copy in `~/Applications`, with its own settings, history and permission.

1. **First launch.** The Welcome window appears once. The menu bar icon is a ring.
2. **Keep Awake.** Start a session. `pmset -g assertions | grep "Awake & Online"` shows `PreventUserIdleSystemSleep`. After Stop it shows nothing.
3. **Timed session.** Start with 0 h 2 min and press *+15 min*. The end moves by exactly 15 minutes.
4. **Sleep.** Sleep for two minutes during a session, then wake the Mac. The session continues, the report shows the sleep, and no failure appears right after waking.
5. **End during sleep.** A timed session whose end passes during sleep stops right after waking.
6. **Wi-Fi.** Turn it off for three minutes, then on. The report names the missing network and the silent endpoint separately. *Jump to issue* opens at that time.
7. **Transfer Watch.** Watch upload activity, 50 KB/s for one minute, notifications on. Upload for two minutes, then cancel. One notification arrives, and nothing claims that the upload finished.
8. **Mouse Jiggler.** Without permission the menu explains it. With permission, leave the mouse alone for two intervals: the pointer moves and returns, and Diagnostics counts two moves.
9. **Timeline.** Point, click, drag, pinch, ← →, Escape and play. Times match your clock.
10. **History.** Search, rename, compare, export as CSV.
11. **Copy Summary and Copy Full Report.** Both contain no IP address and no custom endpoint.
12. **Quit during a session.** No assertion remains, and History says *App quit*.
13. **Accessibility.** VoiceOver through menu, report and timeline; Increase Contrast; Reduce Motion.
14. **Overnight.** At least eight hours, lid open. In the morning the first line tells you what happened, and memory in Activity Monitor hasn't kept growing.
