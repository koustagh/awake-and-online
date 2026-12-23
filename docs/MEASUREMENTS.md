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
- It never sends traffic. Only the session rule below ends a session.

### The low-activity rule

Off by default. It uses the same samples and the same rate as Transfer Watch, but is stricter, because it ends something.

- At least one watched direction must have been **armed** first: a minute above the rate.
- **Every** watched direction must have been quiet for the whole time. Quiet means that its average since it became quiet is below the rate. A transfer in chunks is therefore not quiet, and a short burst of another app doesn't start the time again.
- For a minute after any window above the rate the session never ends.
- The time starts again after sleep, missing or late samples, while macOS reports no network, and with every check that gets no response. If Connectivity is on, a check has to be answered during the quiet time before the session ends. An endpoint that never responds therefore keeps the session running.
- It means "this Mac moved little data for this long", nothing more.

### Still low after a recovery

Reported only when all of this was measured, in this order:

1. sustained activity, still there at the last response before the silence (a drop up to 10 seconds earlier counts, because that is how precise the windows are);
2. a check without a response;
3. a response;
4. an average below the rate for the whole inactivity time after that response.

If a check fails again in between, the time counts from the next response. A minute of activity, sleep or missing samples ends the observation without a result. Traffic that stopped while the endpoint still answered is ordinary low activity. The order suggests a connection between the events but doesn't prove one.

## Battery and power

- The charge and the power supply are what macOS reports (`IOPowerSources`). The app is told about changes and never asks on a timer.
- Only the built-in battery counts. A Mac without one, a UPS or an answer without a charge means *unknown*: nothing is shown, and the battery rule never applies.
- Events: adapter connected or disconnected, and the battery reaching 20% and 10%, once per discharge. A change during sleep is noted when the Mac next tells the app, usually at the next wake.
- The battery rule applies only without a power adapter. If an adapter is too weak and the charge falls anyway, macOS still reports adapter power, and the rule doesn't apply.
- A paused session keeps nothing awake, so the rule is checked when it goes on.

## Tasks

A session can follow **one** process: an app or a command chosen by hand, or the command of `awake-and-online run`.

- **Which process.** A process number alone means little, because macOS reuses it. The app remembers the number *and* the start time, and compares both when the session starts and when the kernel begins to watch.
- **The exit** comes from the kernel (`DispatchSourceProcess`): there is no polling, no permission is needed, and nothing is ever sent to the process. It means "this process ended", not that its work succeeded.
- **Exit status.** macOS tells it only to the parent of a process, so it is known only with `run`. For anything else the report says that it isn't known.
- **Launchers.** A script may end while what it started goes on. If a followed command began its own process group, as everything typed at a shell prompt does, the app also waits for the rest of that group and says so. Work handed to a service, or a program that leaves the group, isn't seen.
- **Apps** exit when you quit them. An app that stays open after its work never ends the session.
- **During sleep** nothing runs, so nothing exits. While a session is paused, an exit is noted, and the rule is applied when the session goes on.
- **After a restart or a crash** nothing is followed until you choose again. The report of the interrupted session says that it isn't known what became of the task.

### What ends a session, and in which order

Each condition is checked when something it depends on happens, and the first one that is met ends the session. After a pause several can be met at once. Then the order is: battery, time, task. The report names the one that ended it. Low activity has to be measured again after a pause.

A session of `run` lasts as long as its command: the duration and the low-activity rule don't apply, the battery limit does.

### `awake-and-online run`

- The command gets its arguments byte for byte, and the folder, environment, terminal, input and output as they are. Its name is stored, nothing else.
- It starts only after the session has. If there is a session already, or the app doesn't answer, the command doesn't run, and the exit status is 125.
- Control-C and Control-Z reach the command as usual. SIGTERM to `awake-and-online` is passed on to it.
- It ends when the command itself does. Work that the command leaves in the background isn't waited for, as with `caffeinate`.
- If the command is ended by a signal, `run` ends with the same signal.
- Stopping the session, quitting the app or a crash of the app doesn't touch the command, and `run` still returns its status.
- The tool talks to the app over a named Mach port of your login session. There is no network socket. A program that runs as you can use it too, to start, stop or describe a session, but never to make the app run something.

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
| The task exits while the session is paused | It is noted. With the rule on, the session ends when it goes on. |
| Schedule window starts | If no session is running, a *scheduled* session starts and ignores the duration setting. A running manual session is left alone. |
| Schedule window ends | A scheduled session stops. A manual session never stops because of the schedule. |
| A session rule ends the session | Like Stop: nothing is kept awake, and the session doesn't start again by itself, also not in the same schedule window. The next window can start a new one. |
| Start below the battery limit | The session doesn't start, and the menu says why. For a schedule, a notification does, if they are on. |
| Manual Stop during a window | That window does not restart, even after an app restart. The next window does. |
| Crash, forced quit, power loss | The next launch adds the session to History as *Ended unexpectedly*, up to the last saved state (at most about a minute earlier; for a crash during sleep, the start of the sleep). After a power loss the last save can be missing or damaged. Nothing is resumed. |
| App restart | A manual session is never resumed. If the schedule is on and a window is active that hasn't been handled yet, it starts. |
| Midnight, time zone or clock changes | Re-evaluated at once (overnight windows belong to the day they start). |
| Window missed entirely while asleep or quit | Skipped. |
