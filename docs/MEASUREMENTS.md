# How it measures, and what the results mean

The app would rather say "not known" than guess. This page explains every figure it shows.

## Network counters

- Counters come from `sysctl(NET_RT_IFLIST2)`: 64-bit per-interface byte counters for all apps, including protocol overhead.
- Counting starts at the first sample after Start. Earlier traffic and time while paused are not counted. Values that haven't been measured are shown as —, not 0.
- **Totals** include standard interfaces only (Wi-Fi, Ethernet, …). Tunnel (utun, ipsec, ppp, …), bridge and loopback interfaces are listed separately and not added, because their traffic normally also crosses a physical interface and would otherwise be counted twice.
- An interface that disappears keeps its totals. When it returns, or its counters reset, counting restarts from a new baseline. Only that one sample interval is lost.
- **Application HTTP transfer** covers only this app's checks (from URLSession metrics) and is never mixed with system figures.

## Session timeline

- The timeline uses what the session measures anyway: checks, Network Monitor samples, sleep and network notifications, and a sign of life once a minute. It sends nothing and adds no other timer.
- **Resolution and retention:** at most 360 steps. They start at 10 seconds and double when a session outgrows them (80 s for 8 hours, 160 s for 16 hours). History keeps the same 360 steps, up to 480 single checks and 60 events per session; when there are more events, network changes are dropped first. Merging steps keeps every total.
- **Unknown is not zero.** Time without a sign of life, a missing check or missing samples is shaded. *Asleep* and *Another user active* need a macOS notification.
- A check result is drawn until the next check is due. Rates are averages over one step for the whole Mac. If samples are late, their bytes are in the totals but not in the timeline, because it isn't known when they moved.
- Network changes while the Mac sleeps are counted under Network changes, but not listed as events.
- Times count from the start of the session. If the clock is changed, an event says so.

## Transfer Watch

Not the Transfer Test: that one sends its own requests, Transfer Watch only looks at the traffic that is there.

- **Armed** after 60 seconds above the threshold (time below it counts back). Until then nothing is reported, so an idle Mac is quiet.
- **Low** after the whole inactivity time (default 5 minutes) below the threshold (default 50 KB/s). Rates are judged over windows of about 10 seconds, so short pauses between chunks don't count.
- **One alert** per stop, and one when 60 seconds of activity return.
- Sleep and missing samples are never low activity: the inactivity time starts again after them.
- **What it can't know.** The figures are the total of the Mac: other apps can hide a transfer that has stopped, and protocol overhead counts too. Low activity can mean finished, paused, stalled or failed. If macOS reported no network, or the endpoint didn't respond, around the start, the app says so, as an observation and not as the reason.
- It never sends traffic, and never stops a session.

## VPN and route diagnostics: what can and can't be known

For each check, the app records the local address URLSession used and the interface that owns it (`getifaddrs`). It cross-checks this with the kernel's source-address choice for the destination, and labels the result **tunnel interface**, **non-tunnel interface**, **proxy** or **unknown** (with the reason and interface names).

- It describes only **this app's** connection to **that endpoint**. With split tunnels, per-app VPNs or proxies, other apps and destinations may take other routes.
- macOS creates several `utun` interfaces for its own services. A tunnel interface is **not** proof of an active VPN, and a successful check is **not** proof that a VPN is connected.
- Interface names say nothing about encryption.
- The app never changes routes or VPN settings, needs no admin rights, and does not try to influence VPN timeouts or security policies.
- After a network change, pooled connections are dropped (so no stale metrics are kept), the change is counted (also while the session is paused: a sleeping Mac wakes briefly in the background, and its network then comes and goes, so a night can add a hundred or more), and the endpoint is re-checked about 2 s later. After a wake, checks wait for a network for at most 15 s, because Wi-Fi reconnects then.
- **Availability** is the share of checks with a successful response (HTTP 2xx). **Unreachable** means no HTTP response at all, so a 503 lowers availability but is no interruption. Interruptions are built from separate checks: their times are approximate, and short drops or recoveries between checks can't be seen. A silence of more than two check intervals without a known reason is listed as an unknown gap.

## Session behavior

| Situation | Behavior |
|---|---|
| Sleep / wake | The session pauses and Keep Awake is released. Any Transfer Test is cancelled. On wake, the timer and schedule are re-checked: a timed session whose end passed during sleep stops at once. |
| Fast user switching | Like sleep: paused while another user is active. |
| Locked screen (system awake) | Not detected; the session keeps running. |
| Timed session | Ends at the wall-clock time shown when it started, including any paused time. |
| Schedule window starts | If no session is running, a *scheduled* session starts and ignores the duration setting. A running manual session is left alone. |
| Schedule window ends | A scheduled session stops. A manual session never stops because of the schedule. |
| Manual Stop during a window | That window does not restart, even after an app restart. The next window does. |
| Crash, forced quit, power loss | The next launch adds the session to History as *Ended unexpectedly*, up to the last saved state (at most about a minute earlier; for a crash during sleep, the start of the sleep). After a power loss the last save can be missing or damaged. Nothing is resumed. |
| App restart | A manual session is never resumed. If the schedule is on and a window is active that hasn't been handled yet, it starts. |
| Midnight, time zone or clock changes | Re-evaluated at once (overnight windows belong to the day they start). |
| Window missed entirely while asleep or quit | Skipped. |
