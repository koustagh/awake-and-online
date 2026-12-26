import AwakeAndOnlineCore
import SwiftUI

/// The technical figures of a saved session.
struct SessionDetailsView: View {
    let entry: SessionSummary

    var body: some View {
        Form {
            Section {
                StatRow("Started", entry.start.formatted(date: .abbreviated, time: .standard))
                StatRow(entry.isIncomplete == true ? "Last saved" : "Ended", entry.end.formatted(date: .abbreviated, time: .standard))
                StatRow("Duration", StatFormat.duration(entry.duration))
                StatRow("Active (unpaused)", StatFormat.duration(entry.activeDuration))
                StatRow("Started by", entry.origin == .scheduled ? "Schedule" : "Manual")
                StatRow("End", entry.endTitle)
                if let task = entry.task { StatRow("Task", task.name + ". " + TaskDisplay.status(task, isRunning: false)) }
                if let power = entry.power { StatRow("Battery", power.text) }
                StatRow("Modules", entry.modules.isEmpty ? nil : entry.modules.joined(separator: ", "))
            } header: {
                Text("Session")
            } footer: {
                if entry.isIncomplete == true {
                    Footnote("The app ended without stopping this session, for example after a crash, a forced quit or a power loss. Everything here is from the last saved state. What happened after it is not known.")
                }
            }
            Section("Connectivity") {
                StatRow("Successful checks", "\(entry.checksSucceeded)")
                StatRow("Failed checks", "\(entry.checksFailed)")
                if let log = entry.connectivityLog { StatRow("Failed: no response", "\(log.unansweredChecks)") }
                StatRow("Cancelled checks", "\(entry.checksCancelled)")
                StatRow("Availability", entry.availability.map(StatFormat.percent))
                StatRow("Average response", entry.averageResponseTime.map(StatFormat.responseTime))
                if entry.connectivityLog == nil, entry.checksSucceeded + entry.checksFailed > 0 {
                    StatRow("Unreachable periods", "Not recorded")
                }
            }
            if let log = entry.connectivityLog {
                ConnectivityLogRows(log: log, completedChecks: entry.checksSucceeded + entry.checksFailed,
                                    sessionLength: entry.duration)
            }
            if let watch = entry.transferWatch {
                Section {
                    ForEach(watch.directions) { direction in
                        let result = TransferWatchDisplay.result(watch, direction, end: entry.end)
                        StatRow(direction.title, result.kind == .low ? "Became low" : result.kind == .notActive ? "No sustained activity" : "No low activity observed")
                    }
                    TransferWatchRows(log: watch)
                } header: {
                    Text("Transfer Watch")
                } footer: {
                    Footnote("Low is below \(watch.thresholdKB) KB/s for \(watch.inactivityMinutes) min after sustained activity. " + TransferWatchDisplay.footnote)
                }
            }
            Section("Transfer") {
                StatRow("App HTTP sent", StatFormat.bytes(entry.appBytesSent))
                StatRow("App HTTP received", StatFormat.bytes(entry.appBytesReceived))
                StatRow("Mac downloaded", entry.macTransfer.map { StatFormat.bytes($0.down) })
                StatRow("Mac uploaded", entry.macTransfer.map { StatFormat.bytes($0.up) })
                StatRow("Network changes", "\(entry.networkChanges)")
            }
        }
        .formStyle(CardFormStyle())
    }
}
