import AwakeAndOnlineCore
import SwiftUI

/// What the report shows of a session's course: the visible part, the pinned time and the issue in
/// focus. Shared by the chart, the event list and the issue buttons, so they always agree.
@MainActor @Observable
final class TimelineModel {
    /// The visible part; nil shows everything, also while the session grows.
    var zoom: ClosedRange<TimeInterval>?
    var pinned: TimeInterval?
    var hover: TimeInterval?
    /// Index of the issue in focus.
    var issue: Int?
    var isPlaying = false

    var position: TimeInterval? { hover ?? pinned }

    func range(_ t: SessionTimeline) -> ClosedRange<TimeInterval> { zoom ?? t.fullRange }

    func set(_ range: ClosedRange<TimeInterval>, _ t: SessionTimeline) { zoom = range == t.fullRange ? nil : range }

    func show(_ index: Int, of issues: [SessionIssue], in t: SessionTimeline) {
        guard issues.indices.contains(index) else { return }
        isPlaying = false
        issue = index
        pinned = issues[index].start
        set(issues[index].range(in: t), t)
    }

    func showAll() {
        zoom = nil
        issue = nil
    }

    /// Pins a moment; an event of an issue also brings the issue into view.
    func select(_ offset: TimeInterval, issues: [SessionIssue], in t: SessionTimeline) {
        if let index = issues.firstIndex(where: { ($0.start - 1...$0.end + 1).contains(offset) }), issue != index { show(index, of: issues, in: t) }
        pinned = offset
        reveal(offset, in: t)
    }

    func reveal(_ offset: TimeInterval, in t: SessionTimeline) {
        let r = range(t), span = r.upperBound - r.lowerBound
        if !r.contains(offset) { set(t.clamped(offset - span / 2, offset + span / 2), t) }
    }

    func scale(_ factor: Double, in t: SessionTimeline) {
        issue = nil
        set(t.zoomed(range(t), by: factor, around: pinned), t)
    }

    /// Escape: first the pinned time, then the zoom.
    func escape() {
        isPlaying = false
        if pinned != nil { pinned = nil } else { showAll() }
    }

    func step(_ direction: Int, in t: SessionTimeline) {
        guard !t.buckets.isEmpty else { return }
        let r = range(t), last = t.buckets.count - 1
        let index = pinned.map { min(last, max(0, Int($0 / t.bucketLength) + direction)) }
            ?? (direction > 0 ? Int(r.lowerBound / t.bucketLength) : min(last, Int(r.upperBound / t.bucketLength)))
        let offset = min(t.length, (Double(index) + 0.5) * t.bucketLength)
        pinned = offset
        reveal(offset, in: t)
    }
}

/// The session on one time axis: what the Mac did, whether the endpoint answered and how much
/// moved. Lanes that weren't measured say so instead of showing zero.
struct SessionTimelineCard: View {
    let timeline: SessionTimeline
    let issues: [SessionIssue]
    let isRunning: Bool
    @Bindable var model: TimelineModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isVisible = true

    var body: some View {
        let cells = timeline.cells
        let evidence = model.position.flatMap { timeline.evidence(at: $0, cells: cells) }
        Card {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Brand.Space.m) { title; Spacer(minLength: Brand.Space.s); controls }
                VStack(alignment: .leading, spacing: Brand.Space.s) { title; controls }
            }
            SessionTimelineChart(timeline: timeline, cells: cells, issues: issues, evidence: evidence, model: model)
            if !isRunning { playback }
            EvidenceView(timeline: timeline, evidence: evidence)
            TimelineLegend(timeline: timeline, cells: cells)
        }
        .background(WindowVisibilityReader(isVisible: $isVisible))
        .onChange(of: isVisible) { _, visible in if !visible { model.isPlaying = false } }
        .task(id: model.isPlaying) { await play() }
    }

    // MARK: Header

    private var title: some View {
        Text(headline).font(.system(size: 15, weight: .semibold)).monospacedDigit().lineLimit(1).accessibilityAddTraits(.isHeader)
    }

    private var headline: String {
        guard let position = model.position else { return "Session timeline" }
        let time = TimelineTime.text(timeline.date(position), in: timeline, precise: timeline.bucketLength < 60 || model.zoom != nil)
        // The nearest event within one step.
        let near = timeline.events.filter { abs($0.offset - position) <= timeline.bucketLength / 2 }.min { abs($0.offset - position) < abs($1.offset - position) }
        return near.map { "\(time) · \($0.title)" } ?? time
    }

    private var controls: some View {
        HStack(spacing: Brand.Space.xs) {
            if let issue = model.issue {
                Button("Previous issue", systemImage: "chevron.left") { model.show(issue - 1, of: issues, in: timeline) }
                    .keyboardShortcut("[").disabled(issue == 0).help("Previous issue (⌘[)")
                Text("Issue \(issue + 1) of \(issues.count)").font(.system(size: 12)).monospacedDigit().foregroundStyle(Brand.text2)
                Button("Next issue", systemImage: "chevron.right") { model.show(issue + 1, of: issues, in: timeline) }
                    .keyboardShortcut("]").disabled(issue + 1 >= issues.count).help("Next issue (⌘])")
            } else {
                Button("Zoom out", systemImage: "minus.magnifyingglass") { model.scale(2, in: timeline) }
                    .disabled(model.zoom == nil).help("Show more of the session")
                Button("Zoom in", systemImage: "plus.magnifyingglass") { model.scale(0.5, in: timeline) }
                    .disabled(model.range(timeline).upperBound - model.range(timeline).lowerBound <= timeline.shortestRange).help("Show less, in more detail")
            }
            if model.zoom != nil || model.issue != nil {
                Button("Show full session") { model.showAll() }
                    .buttonStyle(ChipButtonStyle(accented: true, fills: false)).padding(.leading, Brand.Space.xs)
            } else if !issues.isEmpty {
                Button { model.show(0, of: issues, in: timeline) } label: {
                    HStack(spacing: 5) { Text("Jump to issue"); Image(systemName: "arrow.up.right").accessibilityHidden(true) }
                }
                .buttonStyle(ChipButtonStyle(accented: true, fills: false)).padding(.leading, Brand.Space.xs)
                .help(issues.count == 1 ? "1 issue in this session" : "\(issues.count) issues in this session")
            }
        }
        .labelStyle(.iconOnly).buttonStyle(.borderless).fixedSize()
    }

    // MARK: Playback

    /// Moves through the recorded figures. Nothing was filmed, so there is nothing else to show.
    private var playback: some View {
        let range = model.range(timeline)
        return HStack(spacing: Brand.Space.s) {
            Button(model.isPlaying ? "Pause" : "Play recorded data", systemImage: model.isPlaying ? "pause.fill" : "play.fill") { model.isPlaying.toggle() }
                .labelStyle(.iconOnly).buttonStyle(.borderless).frame(width: 18)
                .help("Moves through the recorded data of the visible part in about 20 seconds")
            Slider(value: Binding { min(range.upperBound, max(range.lowerBound, model.pinned ?? range.lowerBound)) } set: { model.pinned = $0 }, in: range) { Text("Position") }
                .labelsHidden().controlSize(.mini)
                .accessibilityValue(TimelineTime.text(timeline.date(model.pinned ?? range.lowerBound), in: timeline, precise: true))
        }
    }

    private func play() async {
        guard model.isPlaying else { return }
        let pause = reduceMotion ? 0.5 : 0.1
        if model.pinned.map({ $0 >= model.range(timeline).upperBound - 0.5 }) ?? true { model.pinned = model.range(timeline).lowerBound }
        while model.isPlaying, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(pause))
            guard model.isPlaying, !Task.isCancelled else { return }
            let range = model.range(timeline), next = (model.pinned ?? range.lowerBound) + (range.upperBound - range.lowerBound) / 20 * pause
            model.pinned = min(next, range.upperBound)
            if next >= range.upperBound { model.isPlaying = false }
        }
    }
}

enum TimelineTime {
    /// A session of a day or more also needs the weekday.
    static func text(_ date: Date, in timeline: SessionTimeline, precise: Bool = false) -> String {
        let clock = date.formatted(date: .omitted, time: precise ? .standard : .shortened)
        return timeline.length < 86_400 ? clock : date.formatted(.dateTime.weekday(.abbreviated)) + " " + clock
    }
}

// MARK: - Evidence

/// Everything recorded about the selected moment, or how to select one. Keeps its height.
private struct EvidenceView: View {
    let timeline: SessionTimeline
    let evidence: TimelineEvidence?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let e = evidence {
                HStack(alignment: .top, spacing: Brand.Space.m) {
                    figure("Mac", e.mac.title)
                    if let endpoint = e.endpoint { figure("Endpoint", e.check.map(TimelineEvidence.text) ?? endpoint, e.check == nil ? nil : "at " + TimelineTime.text(timeline.date(e.check!.offset), in: timeline, precise: true)) }
                    if timeline.hasTraffic {
                        figure("Upload", e.up.map(StatFormat.rate) ?? "Not measured")
                        figure("Download", e.down.map(StatFormat.rate) ?? "Not measured")
                    }
                }
                Text((e.events.isEmpty ? "No events nearby. " : "Nearby: " + e.events.prefix(3).map { "\($0.title) \(TimelineTime.text(timeline.date($0.offset), in: timeline))" }.joined(separator: " · ") + ". ") + e.uncertainty)
                    .font(.system(size: 11)).foregroundStyle(Brand.text2).lineLimit(2)
            } else {
                Text("Drag to zoom  ·  Click to pin a time  ·  ← → Step through samples")
                    .font(.system(size: 12)).foregroundStyle(Brand.text2)
                Text("Each step covers \(StatFormat.compactDuration(timeline.bucketLength))." + (timeline.hasTraffic ? " Traffic is the average of a step, for all apps on this Mac." : ""))
                    .font(.system(size: 11)).foregroundStyle(Brand.text2)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    private func figure(_ title: String, _ value: String, _ detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title + (detail.map { " " + $0 } ?? "")).font(.system(size: 11)).foregroundStyle(Brand.text2)
            Text(value).font(.system(size: 12, weight: .medium)).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Marks

/// Every state has its own shape, so none depends on colour.
private enum TimelineMark {
    static let hatch: CGFloat = 5

    static func fill(_ rect: CGRect, _ color: Color, height: CGFloat, in ctx: GraphicsContext) {
        let h = rect.height * height
        ctx.fill(Path(roundedRect: CGRect(x: rect.minX, y: rect.midY - h / 2, width: rect.width, height: h), cornerRadius: min(2, h / 2)), with: .color(color))
    }

    /// Diagonal lines on a fixed grid, so neighbouring stretches join up.
    static func unknown(_ rect: CGRect, in ctx: GraphicsContext) {
        var ctx = ctx
        ctx.clip(to: Path(rect))
        ctx.fill(Path(rect), with: .color(Brand.text2.opacity(0.08)))
        var lines = Path()
        var x = (rect.minX / hatch).rounded(.down) * hatch - (rect.height / hatch).rounded(.up) * hatch
        while x < rect.maxX {
            lines.move(to: CGPoint(x: x, y: rect.maxY))
            lines.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += hatch
        }
        ctx.stroke(lines, with: .color(Brand.text2.opacity(0.4)), lineWidth: 0.75)
    }

    static func dots(_ rect: CGRect, _ color: Color, y: CGFloat, in ctx: GraphicsContext) {
        guard rect.width > 0 else { return }
        var line = Path()
        line.move(to: CGPoint(x: rect.minX, y: y))
        line.addLine(to: CGPoint(x: rect.maxX, y: y))
        ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.5, dash: [2, 2]))
    }

    static func draw(_ mac: TimelineCell.Mac, _ rect: CGRect, in ctx: GraphicsContext) {
        switch mac {
        case .awake: fill(rect, Brand.series2, height: 0.5, in: ctx)
        case .asleep: dots(rect, Brand.text2, y: rect.midY, in: ctx)
        case .inactive: fill(rect, Brand.text2.opacity(0.6), height: 0.25, in: ctx)
        case .unknown: unknown(rect, in: ctx)
        }
    }

    static func draw(_ endpoint: TimelineCell.Endpoint, _ rect: CGRect, in ctx: GraphicsContext) {
        switch endpoint {
        case .reachable: fill(rect, Brand.accent, height: 0.4, in: ctx)
        case .httpError: fill(rect, Brand.warning, height: 0.6, in: ctx)
        case .noResponse: fill(wide(rect), Brand.warning, height: 1, in: ctx)
        case .noNetwork:
            // Two bars with a gap: no response, and nothing to send it over.
            let bar = rect.height * 0.35, rect = wide(rect)
            ctx.fill(Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: bar)), with: .color(Brand.warning))
            ctx.fill(Path(CGRect(x: rect.minX, y: rect.maxY - bar, width: rect.width, height: bar)), with: .color(Brand.warning))
        case .betweenChecks: dots(rect, Brand.text2, y: rect.midY, in: ctx)
        case .notMonitored: unknown(rect, in: ctx)
        }
    }

    /// One failure must be visible in a long session.
    private static func wide(_ rect: CGRect) -> CGRect {
        rect.width >= 6 ? rect : CGRect(x: max(0, rect.midX - 3), y: rect.minY, width: 6, height: rect.height)
    }
}

// MARK: - Chart

private enum Layout {
    static let top: CGFloat = 24, label: CGFloat = 17, state: CGFloat = 12, traffic: CGFloat = 58, gap: CGFloat = 10, axis: CGFloat = 20

    struct Lanes {
        var mac: CGRect, endpoint: CGRect, up: CGRect, down: CGRect
        var bottom: CGFloat
    }

    static func lanes(_ width: CGFloat, hasChecks: Bool, hasTraffic: Bool) -> Lanes {
        var y = top
        func next(_ height: CGFloat) -> CGRect {
            let rect = CGRect(x: 0, y: y + label, width: width, height: height)
            y = rect.maxY + gap
            return rect
        }
        let missing: CGFloat = 0
        let mac = next(state), endpoint = next(hasChecks ? state : missing), up = next(hasTraffic ? traffic : missing)
        let down = hasTraffic ? next(traffic) : up
        return Lanes(mac: mac, endpoint: endpoint, up: up, down: down, bottom: y - gap)
    }

    static func height(hasChecks: Bool, hasTraffic: Bool) -> CGFloat { lanes(1, hasChecks: hasChecks, hasTraffic: hasTraffic).bottom + axis }

    static func x(_ offset: TimeInterval, _ range: ClosedRange<TimeInterval>, _ width: CGFloat) -> CGFloat {
        (offset - range.lowerBound) / (range.upperBound - range.lowerBound) * width
    }
}

private struct SessionTimelineChart: View {
    let timeline: SessionTimeline
    let cells: [TimelineCell]
    let issues: [SessionIssue]
    let evidence: TimelineEvidence?
    let model: TimelineModel
    @State private var drag: ClosedRange<CGFloat>?
    @State private var pinch: ClosedRange<TimeInterval>?
    @FocusState private var isFocused: Bool

    private var range: ClosedRange<TimeInterval> { model.range(timeline) }
    private var span: TimeInterval { range.upperBound - range.lowerBound }

    var body: some View {
        interactiveLanes
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Session timeline")
            .accessibilityValue(evidence.map(spoken) ?? timeline.summary)
            .accessibilityHint("Adjust to move through the session")
            .accessibilityAdjustableAction { model.step($0 == .increment ? 1 : -1, in: timeline) }
            .accessibilityAction(named: "Zoom in") { model.scale(0.5, in: timeline) }
            .accessibilityAction(named: "Zoom out") { model.scale(2, in: timeline) }
            .accessibilityAction(named: "Show full session") { model.showAll() }
    }

    /// Apart from `body`, because Swift 6.2 can't type-check both chains as one expression.
    private var interactiveLanes: some View {
        TimelineLanes(timeline: timeline, cells: cells, issues: issues, focus: model.issue, range: range)
            .equatable()
            .overlay { crosshair }
            .overlay { pointerArea }
            .frame(height: Layout.height(hasChecks: timeline.hasChecks, hasTraffic: timeline.hasTraffic))
            .focusable()
            .focused($isFocused)
            .onMoveCommand { if $0 == .left || $0 == .right { model.step($0 == .left ? -1 : 1, in: timeline) } }
            .onExitCommand { model.escape() }
            .onKeyPress(characters: ["+", "=", "-"]) { key in
                model.scale(key.characters == "-" ? 2 : 0.5, in: timeline)
                return .handled
            }
            .onKeyPress(.space) {
                model.isPlaying.toggle()
                return .handled
            }
    }

    /// Drawn on its own, so that pointing doesn't redraw the lanes.
    private var crosshair: some View {
        let range = range, position = model.position, timeline = timeline, precise = span < 1_800 || timeline.bucketLength < 60
        let state = evidence?.endpointState
        return Canvas { ctx, size in
            guard let position, range.contains(position) else { return }
            let lanes = Layout.lanes(size.width, hasChecks: timeline.hasChecks, hasTraffic: timeline.hasTraffic)
            let x = min(size.width - 0.5, max(0.5, Layout.x(position, range, size.width)))
            ctx.fill(Path(CGRect(x: x - 0.5, y: 20, width: 1, height: lanes.bottom - 20)), with: .color(Brand.text))
            if timeline.hasChecks, state != .notMonitored {
                ctx.fill(Path(ellipseIn: CGRect(x: x - 5, y: lanes.endpoint.midY - 5, width: 10, height: 10)), with: .color(Brand.text))
            }
            let text = ctx.resolve(Text(TimelineTime.text(timeline.date(position), in: timeline, precise: precise))
                .font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(Brand.background))
            let width = text.measure(in: size).width + 14, left = min(size.width - width, max(0, x - width / 2))
            ctx.fill(Path(roundedRect: CGRect(x: left, y: 0, width: width, height: 20), cornerRadius: 5), with: .color(Brand.text))
            ctx.draw(text, at: CGPoint(x: left + width / 2, y: 10))
        }
        .allowsHitTesting(false)
    }

    private var pointerArea: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let offset = { (x: CGFloat) in min(range.upperBound, max(range.lowerBound, range.lowerBound + x / width * span)) }
            ZStack(alignment: .leading) {
                Color.clear.contentShape(Rectangle())
                if let drag {
                    RoundedRectangle(cornerRadius: 4).fill(Brand.accent.opacity(0.15))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Brand.accent))
                        .frame(width: max(1, drag.upperBound - drag.lowerBound)).offset(x: drag.lowerBound)
                }
            }
            .onContinuousHover { phase in
                if case .active(let point) = phase, !model.isPlaying { model.hover = offset(point.x) } else { model.hover = nil }
            }
            .gesture(SpatialTapGesture().onEnded { tap in
                isFocused = true
                model.isPlaying = false
                model.pinned = offset(tap.location.x)
            })
            .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { value in
                let a = min(width, max(0, value.startLocation.x)), b = min(width, max(0, value.location.x))
                drag = min(a, b)...max(a, b)
            }.onEnded { _ in
                if let drag {
                    model.issue = nil
                    model.set(timeline.clamped(offset(drag.lowerBound), offset(drag.upperBound)), timeline)
                }
                drag = nil
            })
            .simultaneousGesture(MagnifyGesture().onChanged { value in
                let base = pinch ?? range
                pinch = base
                model.issue = nil
                let anchor = base.lowerBound + value.startAnchor.x * (base.upperBound - base.lowerBound)
                model.set(timeline.zoomed(base, by: 1 / max(0.05, value.magnification), around: anchor), timeline)
            }.onEnded { _ in pinch = nil })
        }
    }

    private func spoken(_ e: TimelineEvidence) -> String {
        var parts = [TimelineTime.text(timeline.date(e.offset), in: timeline, precise: true), e.mac.title]
        if let endpoint = e.endpoint { parts.append("Endpoint: " + (e.check.map(TimelineEvidence.text) ?? endpoint)) }
        if timeline.hasTraffic {
            parts.append("Upload: \(e.up.map(StatFormat.rate) ?? "not measured")")
            parts.append("Download: \(e.down.map(StatFormat.rate) ?? "not measured")")
        }
        return (parts + e.events.map(\.title)).joined(separator: ". ")
    }
}

/// The lanes themselves: redrawn only when the data or the visible part changes.
private struct TimelineLanes: View, Equatable {
    let timeline: SessionTimeline
    let cells: [TimelineCell]
    let issues: [SessionIssue]
    let focus: Int?
    let range: ClosedRange<TimeInterval>
    @Environment(\.colorScheme) private var scheme

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.timeline == b.timeline && a.issues == b.issues && a.focus == b.focus && a.range == b.range
    }

    var body: some View {
        let _ = scheme  // the colours follow it
        Canvas { ctx, size in
            let lanes = Layout.lanes(size.width, hasChecks: timeline.hasChecks, hasTraffic: timeline.hasTraffic)
            axis(ctx, size, lanes.bottom)
            for issue in issues {
                let left = max(0, x(issue.start, size)), right = min(size.width, max(x(issue.end, size), left + 3))
                guard right > 0, left < size.width else { continue }
                ctx.fill(Path(CGRect(x: left, y: Layout.top, width: right - left, height: lanes.bottom - Layout.top)),
                         with: .color(Brand.warning.opacity(issue.id == focus ? 0.13 : 0.08)))
            }

            label("Mac", nil, lanes.mac, ctx, size)
            runs(cells.map(\.mac), lanes.mac, size) { TimelineMark.draw($0, $1, in: ctx) }

            label("Endpoint", timeline.hasChecks ? nil : "Connectivity was off", lanes.endpoint, ctx, size)
            if timeline.hasChecks {
                // Failures last: a narrow one is drawn wider than its time.
                runs(cells.map(\.endpoint), lanes.endpoint, size) { if !$0.isFailure { TimelineMark.draw($0, $1, in: ctx) } }
                runs(cells.map(\.endpoint), lanes.endpoint, size) { if $0.isFailure { TimelineMark.draw($0, $1, in: ctx) } }
                singleChecks(lanes.endpoint, ctx, size)
            }
            if timeline.hasTraffic {
                traffic("Upload", cells.map(\.up), Brand.accent, lanes.up, ctx, size)
                traffic("Download", cells.map(\.down), Brand.series2, lanes.down, ctx, size)
            } else {
                label("Traffic", "Network Monitor was off, so nothing was measured", lanes.up, ctx, size)
            }
        }
    }

    private func x(_ offset: TimeInterval, _ size: CGSize) -> CGFloat { Layout.x(offset, range, size.width) }

    private func label(_ title: String, _ value: String?, _ lane: CGRect, _ ctx: GraphicsContext, _ size: CGSize) {
        let y = lane.minY - Layout.label / 2 - 1
        ctx.draw(Text(title).font(.system(size: 11)).foregroundStyle(Brand.text2), at: CGPoint(x: 0, y: y), anchor: .leading)
        if let value { ctx.draw(Text(value).font(.system(size: 11)).monospacedDigit().foregroundStyle(Brand.text2), at: CGPoint(x: size.width, y: y), anchor: .trailing) }
    }

    /// Single checks, once there is room for them.
    private func singleChecks(_ lane: CGRect, _ ctx: GraphicsContext, _ size: CGSize) {
        let interval = timeline.checkInterval ?? 60
        guard interval / (range.upperBound - range.lowerBound) * size.width >= 9 else { return }
        for check in timeline.checks where range.contains(check.offset) {
            let c = CGPoint(x: x(check.offset, size), y: lane.midY), r: CGFloat = 3
            let box = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
            ctx.fill(check.status == nil ? Path(box) : Path(ellipseIn: box), with: .color(Brand.surface))
            ctx.stroke(check.status == nil ? Path(box) : Path(ellipseIn: box), with: .color(check.isSuccess ? Brand.accent : Brand.warning), lineWidth: 1.5)
        }
    }

    private func traffic(_ title: String, _ rates: [Double?], _ color: Color, _ lane: CGRect, _ ctx: GraphicsContext, _ size: CGSize) {
        let first = max(0, Int(range.lowerBound / timeline.bucketLength)), last = min(rates.count, Int((range.upperBound / timeline.bucketLength).rounded(.up)))
        let visible = first < last ? Array(rates[first..<last]) : []
        let scale = StatFormat.scale(visible.compactMap(\.self).max() ?? 0)
        label("\(title) · Whole Mac", visible.contains { $0 != nil } ? scale.label : "Not measured", lane, ctx, size)
        runs(rates.map { $0 == nil }, lane, size) { missing, rect in
            if missing { TimelineMark.unknown(rect, in: ctx) } else { TimelineMark.dots(rect, color.opacity(0.7), y: lane.maxY - 0.75, in: ctx) }
        }
        var bars = Path()
        for (n, rate) in visible.enumerated() {
            guard let rate, rate > 0 else { continue }
            let left = x(Double(first + n) * timeline.bucketLength, size), width = x(Double(first + n + 1) * timeline.bucketLength, size) - left
            let h = rate / scale.top * lane.height, inset = width > 3 ? 0.5 : 0
            guard h >= 1 else { continue }  // the dotted line stands for "almost nothing"
            bars.addRect(CGRect(x: left + inset, y: lane.maxY - h, width: width - 2 * inset, height: h).intersection(lane))
        }
        ctx.fill(bars, with: .color(color.opacity(0.85)))
    }

    /// Draws equal neighbours as one rectangle, without seams.
    private func runs<Value: Equatable>(_ values: [Value], _ lane: CGRect, _ size: CGSize, _ draw: (Value, CGRect) -> Void) {
        var first = 0
        for i in values.indices where i + 1 == values.count || values[i + 1] != values[first] {
            let left = max(0, x(Double(first) * timeline.bucketLength, size))
            let end = min(size.width, x(min(timeline.length, Double(i + 1) * timeline.bucketLength), size))
            if end > left { draw(values[first], CGRect(x: left, y: lane.minY, width: end - left, height: lane.height)) }
            first = i + 1
        }
    }

    /// Vertical lines and labels at round local times.
    private func axis(_ ctx: GraphicsContext, _ size: CGSize, _ bottom: CGFloat) {
        let span = range.upperBound - range.lowerBound, precise = span < 300
        func line(_ offset: TimeInterval) {
            ctx.fill(Path(CGRect(x: min(size.width - 1, x(offset, size)), y: Layout.top, width: 1, height: bottom - Layout.top + 4)), with: .color(Brand.separator))
        }
        func label(_ offset: TimeInterval, _ anchor: UnitPoint) -> CGRect {
            let text = ctx.resolve(Text(TimelineTime.text(timeline.date(offset), in: timeline, precise: precise))
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(Brand.text2))
            let x = x(offset, size), width = text.measure(in: size).width
            ctx.draw(text, at: CGPoint(x: x, y: bottom + 7), anchor: UnitPoint(x: anchor.x, y: 0))
            return CGRect(x: x - width * anchor.x, y: 0, width: width, height: 1)
        }
        line(range.lowerBound)
        line(range.upperBound)
        let start = label(range.lowerBound, .leading), end = timeline.length >= 60 ? label(range.upperBound, .trailing) : start
        let step = timeline.axisStep(for: span)
        var free = start.maxX + 12, offset = nextTick(after: range.lowerBound, step)
        while offset < range.upperBound {
            line(offset)
            let x = x(offset, size)
            if x - 30 > free, x + 30 < end.minX - 12 { free = label(offset, .center).maxX + 12 }
            offset += step
        }
    }

    /// Ticks lie on round local times, not on round distances from the start.
    private func nextTick(after offset: TimeInterval, _ step: TimeInterval) -> TimeInterval {
        let since = timeline.start.timeIntervalSince(Calendar.current.startOfDay(for: timeline.start)) + offset
        return ((since / step).rounded(.down) + 1) * step - since + offset
    }
}

private extension TimelineCell.Endpoint {
    var isFailure: Bool { self == .noResponse || self == .noNetwork || self == .httpError }
}

/// Only the states of this session that aren't self-explanatory.
private struct TimelineLegend: View {
    let timeline: SessionTimeline
    let cells: [TimelineCell]

    var body: some View {
        let mac = [TimelineCell.Mac.asleep, .inactive].filter { state in cells.contains { $0.mac == state } }
        let endpoint = !timeline.hasChecks ? [] : [TimelineCell.Endpoint.httpError, .noResponse, .noNetwork, .betweenChecks].filter { state in cells.contains { $0.endpoint == state } }
        let missing = cells.contains { $0.mac == .unknown || timeline.hasChecks && $0.endpoint == .notMonitored || timeline.hasTraffic && $0.up == nil }
        if !mac.isEmpty || !endpoint.isEmpty || missing {
            FlowRow(spacing: Brand.Space.m) {
                ForEach(mac, id: \.self) { state in item(state.title) { TimelineMark.draw(state, $1, in: $0) } }
                ForEach(endpoint, id: \.self) { state in item(state.title) { TimelineMark.draw(state, $1, in: $0) } }
                if missing { item("Nothing recorded") { TimelineMark.unknown($1, in: $0) } }
            }
        }
    }

    private func item(_ title: String, _ draw: @escaping (GraphicsContext, CGRect) -> Void) -> some View {
        HStack(spacing: 6) {
            Canvas { ctx, size in draw(ctx, CGRect(origin: .zero, size: size)) }.frame(width: 18, height: 10).accessibilityHidden(true)
            Text(title).font(.system(size: 11)).foregroundStyle(Brand.text2)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// Places its items in rows, as many as fit.
struct FlowRow: SwiftUI.Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = arrange(subviews, proposal.width ?? .infinity)
        return CGSize(width: places.width, height: places.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, arrange(subviews, bounds.width).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func arrange(_ subviews: Subviews, _ limit: CGFloat) -> (points: [CGPoint], width: CGFloat, height: CGFloat) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, width: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > limit { (x, y, row) = (0, y + row + 4, 0) }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            row = max(row, size.height)
            width = max(width, x - spacing)
        }
        return (points, width, y + row)
    }
}
