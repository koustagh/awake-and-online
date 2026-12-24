# Awake & Online: design

## Direction: Quiet Signal

A calm, native macOS utility. State is visible at a glance, nothing competes for attention, and nothing animates continuously. Standard controls come first; the brand appears only in the mark, the accent and the spacing.

Copy rules: a session is the app's state, never a sign that someone is present or working. *Reachable* means the endpoint answered; it proves neither a VPN nor encryption. A value that hasn't been measured is shown as —, never as 0. Checks are samples: interruptions have "about" lengths, one failed check has none, a missing start or end is "not observed", and time without checks is *Not monitored*, never a failure. Transfer Watch says *activity below* a rate, never that an upload failed, stalled or finished.

## Colours and appearance (1.0.0)

Semantic tokens in `Brand.swift`; views never use raw colours.

| Role | Light | Dark |
|---|---|---|
| Background | `#F6F8F8` | `#161B1E` |
| Surface | `#FFFFFF` | `#22282C` |
| Secondary surface | `#E5EAEB` | `#343B40` |
| Primary text | `#14191C` | `#F1F4F5` |
| Secondary text | `#4F5B62` | `#AFBBC2` |
| Accent | `#087F72` | `#73DEC5` |
| Secondary series | `#2F63C4` | `#92B8FF` |
| Warning | `#9A5300` | `#FFC17A` |

- Accent and warning have Increase Contrast variants, and so do secondary text and separators.
- Teal means measured and fine, or upload; blue is the second series (Mac, download); orange needs attention. Orange always comes with a symbol, text or shape.
- The app follows the system appearance and has no theme setting. No glass, blur, gradient or shadow.
- Brand constants (graphite, charcoal, soft white, muted grey) are for the icon and brand assets.

## Typography

System font only.

| Use | Size |
|---|---|
| Session timer | 38 semibold, monospaced digits |
| Title of a new session | 17 semibold |
| Menu title | 15 semibold |
| Body, module names | 13 |
| Details, captions | 11–12, secondary colour |

Changing numbers use monospaced digits. Report title 20 semibold, result 14 medium, card titles 13 semibold.

## Spacing

Scale: 4, 8, 12, 16, 24 pt (`Brand.Space`). A few optical adjustments inside small components (2, 6, 10 pt) are deliberate.

## Cards (1.0.0)

`Card`: corner radius 12 pt (`Brand.radius`), the surface colour, no outline, shadow or gradient. Things inside use 8 pt (`Brand.innerRadius`). No cards inside cards; the menu uses thin lines instead of cards. Settings keep the standard grouped form.

`ToneSymbol` shows how serious something is: check mark, info, triangle, octagon. It always stands next to text.

## Components (`Sources/AwakeAndOnlineUI/Components.swift`)

`ModuleToggleRow`, `SessionStateSymbol`, `ConnectivitySymbol`, `MetricView`, `StatRow`, `Footnote`, `ErrorText`, `QuietButtonStyle` (footer buttons with hover), `EmptyStateView`, `ConnectivityLogRows` (interruptions and gaps, in Statistics and History), `SessionReportView` and `SessionTimelineCard` (in the Session Report window and History), `TransferWatchState`, `TransferWatchRows`, `WindowVisibilityReader` (stops refreshes when a window isn't visible). Add a component only when a second view needs it.

## Layout patterns

- **Menu**, 360 pt wide. Stopped: kind of session, one line about what will happen, task (only for Task), name, duration with its end, Records with the folded switches, Start, last result. Running: name, elapsed time, time left, task, Extend, traffic, endpoint, modules (closed), Stop, latest issue. It scrolls only if the display is too small. The Accessibility callout appears only when Mouse Jiggler is on without permission.
- **Session Report**, 860 × 740: sidebar with Report, Connectivity, Network, Diagnostics. It refreshes once per second only while visible. Code outside the `isVisible` gate (toolbar, titles) must not read live values: use `hasLatestSession`, not `latestSession`.
- **Session Rules**: Settings › General holds every condition that ends a session. The menu has no switches for them, only one line, *Also ends after … or at …*, when a rule is active. It opens the settings, and during a session shows what is close. A new condition belongs there too, never as another switch in the menu. The one exception is the task: it is chosen in the menu for one session, so its switch is right below it and it isn't repeated in the line. The list of processes opens in place and is read only then.
- **Settings**: standard toolbar tabs with General, Mouse, Keep Awake, Connectivity, Network, About. Panes are locked during a session, with an explanation.
- **Report**: name and time, result in one or two sentences, timeline, events, figures, limits. Technical values are under *Details*. The reader can stop after the first line.
- **History**, 980 × 780: searchable list by date next to the report. Table and comparison are other views of the same window.
- **Welcome**: one window, shown once and never after an update. It explains one session, asks what to record, and starts it. No permission is asked for there.
- **Report**: outcome, then the facts in a fixed order (Mac, Connection, Traffic, Power, Task, End), then timeline, events and details. Something that wasn't recorded is said, never shown as zero.

## Session timeline (1.0.0)

One time axis, one lane per question: Mac, Endpoint, Upload, Download. States differ in shape as well as colour. Bars are averages of a step, never a line that suggests values in between; nothing is interpolated. A dotted line means *not known between checks*, hatching *nothing recorded*. An unmeasured lane says so.

- Point: crosshair. Click: pin. Drag or pinch: zoom. ← →: step. Escape: first the pin, then the zoom.
- An issue in focus is highlighted in the chart, the title and the event list. Related observations (failed checks and low traffic at the same time) are one issue; every observation stays in the event list.
- The step length is always visible under the chart. For VoiceOver the timeline is one adjustable element.
- Playback only moves the pinned time over recorded data. It stops when the window is hidden.

## Icon identity

Two open, offset concentric arcs and one solid dot: a quiet signal around a steady point. All forms come from one geometry in `Brand.swift` (`BrandMark`).

- App icon: soft white arcs and a teal dot on a graphite rounded square.
- Menu bar: an 18 pt monochrome template. The state is a shape: **dot** running, **ring** stopped, **two bars** paused, **exclamation mark** endpoint unreachable (only if switched on).
- Assets: `Assets/Brand` (PNG, SVG). SF Symbols are used for modules and actions, never as the logo.

Regenerate `Assets` with `scripts/design-snapshots.sh --assets`; don't edit the files by hand.

## Accessibility

- No state is shown by colour alone.
- Icon-only controls and figures have VoiceOver labels; decorative symbols are hidden from it.
- Start is the default button, Stop is Command-period, Quit is Command-Q. In Statistics, Command-A then Command-C copies the report.
- The accent has Increase Contrast variants. There is no custom motion or transparency to reduce.

## Visual review

`scripts/design-snapshots.sh --redesign DIR` captures the real views, light and dark, with simulated data. The menu is shown in a stand-in frame without the system menu material, so check the real menu by hand as well.
