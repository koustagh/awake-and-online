import AwakeAndOnlineCore
import SwiftUI

/// Two sessions side by side, both starting at zero.
struct ComparisonView: View {
    let first: SessionSummary
    let second: SessionSummary
    let sessions: [SessionSummary]
    let choose: (SessionSummary.ID) -> Void
    @State private var direction = TransferDirection.upload

    var body: some View {
        let comparison = SessionComparison(first, second)
        ScrollView {
            VStack(alignment: .leading, spacing: Brand.Space.l) {
                Text("Compare sessions").font(.system(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
                HStack(alignment: .top, spacing: Brand.Space.l) {
                    name("A", first, "Chosen in the list")
                    VStack(alignment: .leading, spacing: 2) {
                        Picker("B", selection: Binding { second.id } set: { choose($0) }) {
                            ForEach(sessions.filter { $0.id != first.id }) { Text("\($0.title), \(Self.date($0))").tag($0.id) }
                        }
                        .font(.system(size: 13, weight: .semibold))
                        Text(Self.date(second)).font(.system(size: 11)).foregroundStyle(Brand.text2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if first.timeline != nil || second.timeline != nil { chart(comparison) }
                Card(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(comparison.rows) { row in
                            if row.id != comparison.rows.first?.id { Rectangle().fill(Brand.separator).frame(height: 1).padding(.horizontal, Brand.Space.l) }
                            HStack(alignment: .firstTextBaseline, spacing: Brand.Space.m) {
                                Text(row.title).foregroundStyle(Brand.text2).frame(maxWidth: .infinity, alignment: .leading)
                                value(row.first).accessibilityLabel("A: \(row.first ?? "not recorded")")
                                value(row.second).accessibilityLabel("B: \(row.second ?? "not recorded")")
                            }
                            .font(.system(size: 13)).padding(.horizontal, Brand.Space.l).padding(.vertical, Brand.Space.s)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.vertical, Brand.Space.xs)
                }
                if !comparison.caveats.isEmpty {
                    VStack(alignment: .leading, spacing: Brand.Space.xs) {
                        Label("What makes them hard to compare", systemImage: "info.circle").font(.system(size: 12, weight: .medium))
                        ForEach(comparison.caveats, id: \.self) { Footnote($0) }
                    }
                }
            }
            .padding(Brand.Space.xl)
        }
        .brandSurface()
    }

    private static func date(_ s: SessionSummary) -> String {
        s.start.formatted(.dateTime.day().month(.abbreviated).hour().minute()) + " · " + StatFormat.compactDuration(s.duration)
    }

    private func name(_ letter: String, _ s: SessionSummary, _ help: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(letter)  \(s.title)").font(.system(size: 13, weight: .semibold)).lineLimit(1).frame(minHeight: 22)
            Text(Self.date(s)).font(.system(size: 11)).foregroundStyle(Brand.text2)
        }
        .help(help)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func value(_ text: String?) -> some View {
        Text(text ?? "Not recorded").foregroundStyle(text == nil ? Brand.text2 : Brand.text).monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Chart

    private func chart(_ comparison: SessionComparison) -> some View {
        let both = [first, second].map { $0.timeline?.cells ?? [] }
        let peak = both.flatMap { $0 }.compactMap { direction == .upload ? $0.up : $0.down }.max() ?? 0
        let scale = StatFormat.scale(peak)
        return Card {
            HStack {
                Text("From the start of each session").font(.system(size: 13, weight: .semibold))
                Spacer()
                Picker("Direction", selection: $direction) { ForEach([TransferDirection.upload, .download]) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            lane("A", first, both[0], comparison.span, scale)
            lane("B", second, both[1], comparison.span, scale)
            HStack {
                Text("0")
                Spacer()
                Text(StatFormat.compactDuration(comparison.span / 2))
                Spacer()
                Text(StatFormat.compactDuration(comparison.span))
            }
            .font(.system(size: 11)).monospacedDigit().foregroundStyle(Brand.text2)
        }
    }

    private func lane(_ letter: String, _ s: SessionSummary, _ cells: [TimelineCell], _ span: TimeInterval, _ scale: (top: Double, label: String)) -> some View {
        let color = letter == "A" ? Brand.accent : Brand.series2, upload = direction == .upload
        let measured = cells.contains { $0.up != nil }
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("\(letter)  \(s.title)").lineLimit(1)
                Spacer()
                Text(measured ? scale.label : s.timeline == nil ? "Course not recorded" : "Traffic not measured")
            }
            .font(.system(size: 11)).foregroundStyle(Brand.text2)
            Canvas { ctx, size in
                guard let t = s.timeline else { return }
                var bars = Path(), missing = Path(), failed = Path()
                for (i, cell) in cells.enumerated() {
                    let left = Double(i) * t.bucketLength / span * size.width, width = t.covered(i) / span * size.width
                    if let rate = upload ? cell.up : cell.down {
                        let h = max(1, rate / scale.top * (size.height - 8))
                        bars.addRect(CGRect(x: left, y: size.height - 8 - h, width: width, height: h))
                    } else {
                        missing.addRect(CGRect(x: left, y: size.height - 9, width: width, height: 1))
                    }
                    if cell.endpoint == .noResponse || cell.endpoint == .noNetwork { failed.addRect(CGRect(x: left, y: size.height - 5, width: max(2, width), height: 5)) }
                }
                ctx.fill(bars, with: .color(color.opacity(0.85)))
                ctx.fill(missing, with: .color(Brand.text2.opacity(0.6)))
                ctx.fill(failed, with: .color(Brand.warning))
            }
            .frame(height: 56)
            .accessibilityLabel("\(direction.title) of \(s.title), up to \(measured ? scale.label : "not measured")")
        }
    }
}
