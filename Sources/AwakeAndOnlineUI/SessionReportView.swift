import AppKit
import AwakeAndOnlineCore
import SwiftUI

/// Which session should open at its first issue: set by the menu, read by the report.
@MainActor @Observable
public final class ReportNavigation {
    public static let shared = ReportNavigation()
    public var issueSession: SessionSummary.ID?
}

/// The report of one session: the answer first, then its course, the events and the figures.
/// Used for the running or last session in Session Report and for a saved one in History.
struct SessionReportView: View {
    enum Tab: String, CaseIterable { case report = "Report", details = "Details" }

    let summary: SessionSummary
    var isRunning = false
    /// Without it there is no Details tab.
    var tab: Binding<Tab>?
    let rename: (String) -> Void
    @State private var model = TimelineModel()
    @State private var isRenaming = false
    @State private var name = ""
    @State private var showsAll = false
    @State private var showsNotes = false

    init(summary: SessionSummary, isRunning: Bool = false, tab: Binding<Tab>? = nil, issue: Int? = nil, rename: @escaping (String) -> Void) {
        self.summary = summary
        self.isRunning = isRunning
        self.tab = tab
        self.rename = rename
        let model = TimelineModel()
        if let issue, let timeline = summary.timeline { model.show(issue, of: SessionIssue.find(in: summary), in: timeline) }
        _model = State(initialValue: model)
    }

    var body: some View {
        let report = SessionReport(summary, isRunning: isRunning)
        VStack(spacing: 0) {
            header(report).padding(.horizontal, Brand.Space.xl).padding(.top, Brand.Space.l).padding(.bottom, Brand.Space.m)
            if tab?.wrappedValue == .details {
                SessionDetailsView(entry: summary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Brand.Space.l) {
                        outcome(report)
                        facts(report)
                        if let timeline = summary.timeline, timeline.length >= 1 {
                            SessionTimelineCard(timeline: timeline, issues: report.issues, isRunning: isRunning, model: model)
                            events(report, timeline)
                        } else if report.findings.count > 1 {
                            findings(report)
                        }
                        notes(report)
                    }
                    .padding(.horizontal, Brand.Space.xl).padding(.bottom, Brand.Space.xl)
                }
            }
        }
        .brandSurface()
        .onChange(of: ReportNavigation.shared.issueSession, initial: true) { _, id in
            guard id == summary.id else { return }
            ReportNavigation.shared.issueSession = nil
            tab?.wrappedValue = .report
            if let timeline = summary.timeline { model.show(0, of: report.issues, in: timeline) }
        }
        .alert("Session name", isPresented: $isRenaming) {
            TextField("Overnight backup", text: $name)
            Button("Save") { rename(name) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leave it empty to remove the name.")
        }
    }

    // MARK: Parts

    private func header(_ report: SessionReport) -> some View {
        HStack(alignment: .top, spacing: Brand.Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(report.title).font(.system(size: 22, weight: .semibold)).lineLimit(2).textSelection(.enabled).accessibilityAddTraits(.isHeader)
                    Button("Rename session", systemImage: "pencil") {
                        name = summary.name ?? ""
                        isRenaming = true
                    }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Rename this session")
                }
                Text("\(report.period)  ·  \(StatFormat.compactDuration(report.duration))")
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(Brand.text2)
            }
            Spacer(minLength: 0)
            if let tab {
                Picker("View", selection: tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        }
    }

    private func outcome(_ report: SessionReport) -> some View {
        VStack(alignment: .leading, spacing: Brand.Space.xs) {
            Text(report.headline).font(.system(size: 17, weight: .semibold))
            if let detail = report.detail { Text(detail).font(.system(size: 13)).foregroundStyle(Brand.text2) }
        }
        .monospacedDigit().textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func findings(_ report: SessionReport) -> some View {
        VStack(alignment: .leading, spacing: Brand.Space.s) {
            ForEach(report.findings) { finding in
                HStack(alignment: .firstTextBaseline, spacing: Brand.Space.s) {
                    ToneSymbol(tone: finding.tone).frame(width: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(finding.title).font(.system(size: 13))
                        if let detail = finding.detail { Text(detail).font(.system(size: 11)).foregroundStyle(Brand.text2) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func events(_ report: SessionReport, _ timeline: SessionTimeline) -> some View {
        let limit = 12, entries = showsAll ? report.entries : Array(report.entries.prefix(limit))
        let selected = model.pinned.flatMap { pinned in
            report.entries.filter { $0.offset.map { abs($0 - pinned) <= 1 } == true }.first?.id
        }
        return VStack(alignment: .leading, spacing: Brand.Space.xs) {
            Text("What happened").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader).padding(.bottom, 2)
            ForEach(entries) { entry in
                Button { if let offset = entry.offset { model.select(offset, issues: report.issues, in: timeline) } } label: { EventRow(entry: entry) }
                    .buttonStyle(RowButtonStyle(isSelected: entry.id == selected))
                    .disabled(entry.offset == nil)
                    .accessibilityHint(entry.offset == nil ? "" : "Shows this moment in the timeline")
                    .accessibilityAddTraits(entry.id == selected ? .isSelected : [])
            }
            .padding(.horizontal, -Brand.Space.s)
            if report.entries.count > limit {
                Button(showsAll ? "Show fewer" : "Show \(report.entries.count - limit) more") { showsAll.toggle() }.buttonStyle(.link).tint(Brand.accent)
            }
            if report.hiddenEntries > 0 { Footnote("\(report.hiddenEntries) less important events are not listed.") }
        }
    }

    /// The answers before the details: the same questions for every session.
    private func facts(_ report: SessionReport) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Brand.Space.m, verticalSpacing: 7) {
            ForEach(report.facts) { fact in
                GridRow {
                    Text(fact.kind.rawValue).font(.system(size: 12)).foregroundStyle(Brand.text2).accessibilityHidden(true)
                    HStack(alignment: .firstTextBaseline, spacing: Brand.Space.s) {
                        ToneSymbol(tone: fact.tone).font(.system(size: 12)).frame(width: 16).opacity(fact.isMissing || fact.tone == .neutral ? 0 : 1).accessibilityHidden(true)
                        Text(fact.value).font(.system(size: 13)).foregroundStyle(fact.isMissing ? Brand.text2 : Brand.text)
                        if let detail = fact.detail { Text(detail).font(.system(size: 12)).foregroundStyle(Brand.text2) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    // One sentence for VoiceOver: a grid row can't be combined.
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(([fact.kind.rawValue + ": " + fact.value, fact.detail] as [String?]).compactMap(\.self).joined(separator: ". "))
                }
            }
        }
        .monospacedDigit().textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Brand.Space.m)
        .overlay(alignment: .top) { Rectangle().fill(Brand.separator).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(Brand.separator).frame(height: 1) }
    }

    /// Explanations stay closed: the answers above already say what matters.
    @ViewBuilder
    private func notes(_ report: SessionReport) -> some View {
        if !report.limits.isEmpty {
            DisclosureGroup(isExpanded: $showsNotes) {
                VStack(alignment: .leading, spacing: Brand.Space.s) {
                    if summary.timeline != nil, report.findings.count > 1 { findings(report) }
                    ForEach(report.limits, id: \.self) { Footnote($0) }
                    if summary.timeline != nil { Footnote("≈ marks times found from an average or at the next check.") }
                }
                .padding(.top, Brand.Space.s)
            } label: {
                Text("About these measurements").font(.system(size: 12)).foregroundStyle(Brand.text2)
            }
        }
    }
}

private struct EventRow: View {
    let entry: SessionReport.Entry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Brand.Space.m) {
            Text(entry.time).font(.system(size: 12)).monospacedDigit().foregroundStyle(Brand.text2).frame(minWidth: 74, alignment: .leading)
            Image(systemName: entry.symbol).font(.system(size: 12)).foregroundStyle(color).frame(width: 16).accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text(entry.title).font(.system(size: 13)).fixedSize()
                    Spacer(minLength: Brand.Space.l)
                    if let detail = entry.detail { Text(detail).font(.system(size: 12)).foregroundStyle(Brand.text2).fixedSize() }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title).font(.system(size: 13))
                    if let detail = entry.detail { Text(detail).font(.system(size: 11)).foregroundStyle(Brand.text2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch entry.tone {
        case .problem, .attention: Brand.warning
        case .good: Brand.accent
        case .neutral: Brand.text2
        }
    }
}

/// A row that can be clicked, with the hover fill of the other quiet buttons.
struct RowButtonStyle: ButtonStyle {
    var isSelected = false
    var padding: CGFloat = 6
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration, isSelected: isSelected, padding: padding) }

    private struct Row: View {
        let configuration: Configuration
        let isSelected: Bool
        let padding: CGFloat
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .padding(.horizontal, Brand.Space.s).padding(.vertical, padding)
                .background(RoundedRectangle(cornerRadius: Brand.innerRadius, style: .continuous)
                    .fill(isSelected ? Brand.accentFill : Brand.surface2.opacity(isEnabled ? (configuration.isPressed ? 0.8 : hovering ? 0.45 : 0) : 0)))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// Copies the short or the complete text of a report.
struct CopyReportMenu: View {
    let report: () -> SessionReport?
    @State private var copied = false

    var body: some View {
        Menu {
            Button("Copy Summary") { copy(\.summaryText) }.keyboardShortcut("c", modifiers: [.command, .shift])
            Button("Copy Full Report") { copy(\.text) }.keyboardShortcut("c", modifiers: [.command, .option])
        } label: {
            Label(copied ? "Copied" : "Copy report", systemImage: copied ? "checkmark" : "doc.on.doc")
        }
        .labelStyle(.titleAndIcon).fixedSize()
        .help("Copy as text. It contains no addresses.")
    }

    private func copy(_ text: KeyPath<SessionReport, String>) {
        guard let report = report() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report[keyPath: text], forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}
