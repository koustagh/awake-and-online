import AwakeAndOnlineCore
import SwiftUI

/// Interruptions and periods without checks, for Statistics and History.
struct ConnectivityLogRows: View {
    let log: ConnectivityLog
    let completedChecks: Int
    let sessionLength: TimeInterval
    var ongoingSince: Date?

    var body: some View {
        let display = ConnectivityDisplay(sessionLength: sessionLength)
        Section {
            // A single one is its own summary.
            if log.interruptionCount != 1 {
                StatRow("Longest", display.longest(log, completedChecks: completedChecks, ongoingSince: ongoingSince))
            }
            if log.interruptionCount > 1 { StatRow("Observed", "\(log.interruptionCount)") }
            ForEach(Array(log.interruptions.enumerated()), id: \.offset) { _, i in
                let ongoing = i.firstFailure == ongoingSince
                LogRow(title: display.title(i, ongoing: ongoing),
                       details: [display.detail(i, ongoing: ongoing), ConnectivityDisplay.network(i), ConnectivityDisplay.failure(i)].compactMap(\.self))
            }
            if log.interruptionCount > log.interruptions.count {
                Footnote("The \(log.interruptions.count) longest are listed.")
            }
        } header: {
            Text("Checks without a response")
        } footer: {
            Footnote("Checked every \(StatFormat.seconds(log.checkInterval)). " + ConnectivityDisplay.footnote)
        }
        if log.gapCount > 0 {
            Section {
                if log.gapCount > 1 { StatRow("Total", ConnectivityDisplay.duration(log.unmonitoredDuration)) }
                ForEach(Array(log.gaps.enumerated()), id: \.offset) { _, gap in
                    LogRow(title: gap.cause.title, details: [display.range(gap)])
                }
                if log.gapCount > log.gaps.count { Footnote("The \(log.gaps.count) longest of \(log.gapCount) are listed.") }
            } header: {
                Text("Not monitored")
            } footer: {
                Footnote("No checks ran in these periods, so they count neither as reachable nor as unreachable.")
            }
        }
    }
}

/// One direction of Transfer Watch: the state and since when, or the result once the session has ended.
public struct TransferWatchState: View {
    let watch: TransferWatch
    let direction: TransferDirection
    let sessionEnd: Date?
    let isMonitoring: Bool

    public init(watch: TransferWatch, direction: TransferDirection, sessionEnd: Date?, isMonitoring: Bool) {
        self.watch = watch
        self.direction = direction
        self.sessionEnd = sessionEnd
        self.isMonitoring = isMonitoring
    }

    public var body: some View {
        let text = text
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(isLow ? Brand.warning : isMonitoring ? Brand.accent : Brand.text2)
                .frame(width: 16).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(text.title)
                if let detail = text.detail { Text(detail).font(.system(size: 11)).foregroundStyle(Brand.text2) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var isLow: Bool { if isMonitoring, case .low = watch.status(direction) { true } else { false } }

    private var symbol: String {
        guard isMonitoring else { return direction == .upload ? "arrow.up" : "arrow.down" }
        return switch watch.status(direction) {
        case .waiting: "hourglass"
        case .active: direction == .upload ? "arrow.up.circle.fill" : "arrow.down.circle.fill"
        case .slowing: "arrow.down.right.circle"
        case .low: "chart.line.downtrend.xyaxis"
        }
    }

    private var text: (title: String, detail: String?) {
        if let sessionEnd {
            let result = TransferWatchDisplay.result(watch.summary, direction, end: sessionEnd)
            return (result.title, result.detail)
        }
        guard isMonitoring else { return ("\(direction.title): not watched now", "The session is paused, or Network Monitor is off.") }
        let state = TransferWatchDisplay.state(watch, direction)
        return ("\(direction.title): \(state.title.prefix(1).lowercased() + state.title.dropFirst())", state.detail.map { $0.prefix(1).uppercased() + $0.dropFirst() })
    }
}

/// Periods of low activity, for Statistics and History.
struct TransferWatchRows: View {
    let log: TransferWatchLog

    var body: some View {
        ForEach(Array(log.periods.enumerated()), id: \.offset) { _, period in
            LogRow(title: TransferWatchDisplay.title(period), details: TransferWatchDisplay.context(period).map { [$0] } ?? [])
        }
        ForEach(Array((log.recoveries ?? []).enumerated()), id: \.offset) { _, recovery in
            LogRow(title: TransferWatchDisplay.sequence(recovery), details: [])
        }
        if log.periodCount > log.periods.count { Footnote("The \(log.periods.count) longest of \(log.periodCount) are listed.") }
    }
}

private struct LogRow: View {
    let title: String
    let details: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).monospacedDigit()
            ForEach(details, id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(Brand.text2).monospacedDigit() }
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
    }
}
