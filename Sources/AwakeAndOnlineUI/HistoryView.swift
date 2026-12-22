import AppKit
import AwakeAndOnlineCore
import SwiftUI
import UniformTypeIdentifiers

/// Completed sessions (local JSON file, newest first, at most 100): a compact list next to the
/// report of the selected one. The sortable table and the comparison are other views of the same list.
public struct HistoryView: View {
    public enum Mode: Hashable, Sendable { case list, table, compare }

    let controller: SessionController
    @State private var selection: SessionSummary.ID?
    @State private var other: SessionSummary.ID?
    @State private var mode: Mode
    @State private var query: String
    @State private var sortOrder = [KeyPathComparator(\SessionSummary.start, order: .reverse)]
    @State private var confirmDelete = false
    @State private var tab = SessionReportView.Tab.report
    @FocusState private var focus: Field?
    private let issue: Int?

    private enum Field { case search, list }

    /// The chosen session, or the newest one.
    private var selected: SessionSummary? { controller.history.first { $0.id == selection } ?? controller.history.first }
    private var shown: [SessionSummary] { HistoryList.matching(query, in: controller.history) }

    public init(controller: SessionController, selection: SessionSummary.ID? = nil, mode: Mode = .list, compareWith other: SessionSummary.ID? = nil,
                issue: Int? = nil, query: String = "") {
        self.controller = controller
        self.issue = issue
        _selection = State(initialValue: selection)
        _other = State(initialValue: other)
        _mode = State(initialValue: mode)
        _query = State(initialValue: query)
    }

    public var body: some View {
        Group {
            if controller.history.isEmpty {
                EmptyStateView(title: "No sessions yet", symbol: "clock.arrow.circlepath",
                               message: "Start a session from the menu bar. When it ends, its report appears here. The last \(HistoryStore.maximumEntries) are kept, on this Mac only.")
            } else if mode == .table {
                table
            } else {
                HSplitView {
                    sidebar.frame(minWidth: 190, idealWidth: 230, maxWidth: 360)
                    Group {
                        if mode == .compare { comparison } else { report }
                    }
                    .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 680, minHeight: 420)
        .brandSurface()
        .toolbar { toolbar }
        .onAppear { if selection == nil { selection = controller.history.first?.id } }
        .onChange(of: ReportNavigation.shared.issueSession, initial: true) { _, id in
            guard let id, controller.history.contains(where: { $0.id == id }) else { return }
            (selection, mode, query) = (id, .list, "")
        }
        .confirmationDialog("Delete all session history?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { controller.clearHistory() }
        } message: {
            Text("This removes all \(controller.history.count) sessions from this Mac. It can't be undone.")
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Picker("View", selection: $mode) {
                Label("Report", systemImage: "list.bullet.rectangle").tag(Mode.list)
                Label("Table", systemImage: "tablecells").tag(Mode.table)
                Label("Compare", systemImage: "rectangle.split.2x1").tag(Mode.compare)
            }
            .pickerStyle(.segmented).labelStyle(.iconOnly)
            .disabled(controller.history.isEmpty)
            .help("Report, table of all sessions, or comparison of two")
            CopyReportMenu { selected.map { SessionReport($0) } }.disabled(controller.history.isEmpty)
            Menu("More", systemImage: "ellipsis.circle") {
                Button("Export All as CSV…", action: exportCSV)
                Divider()
                Button("Delete History…", role: .destructive) { confirmDelete = true }
            }
            .menuIndicator(.hidden)
            .disabled(controller.history.isEmpty)
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Brand.text2).accessibilityHidden(true)
                TextField("Search sessions", text: $query, prompt: Text("Search")).textFieldStyle(.plain).focused($focus, equals: .search)
                    .onExitCommand { query = "" }
                if !query.isEmpty {
                    Button("Clear search", systemImage: "xmark.circle.fill") { query = "" }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Brand.text2)
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, Brand.Space.s).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Brand.surface2.opacity(0.65)))
            .padding(Brand.Space.m)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(HistoryList.sections(shown)) { section in
                            Text(section.title).font(.system(size: 11, weight: .medium)).foregroundStyle(Brand.text2)
                                .padding(.horizontal, Brand.Space.s).padding(.top, Brand.Space.s).accessibilityAddTraits(.isHeader)
                            ForEach(section.sessions) { row($0) }
                        }
                    }
                    .padding(.horizontal, Brand.Space.s).padding(.bottom, Brand.Space.m)
                }
                .focusable().focused($focus, equals: .list).focusEffectDisabled()
                .onMoveCommand { direction in
                    guard direction == .up || direction == .down, !shown.isEmpty else { return }
                    let index = shown.firstIndex { $0.id == selected?.id } ?? 0
                    selection = shown[min(shown.count - 1, max(0, index + (direction == .up ? -1 : 1)))].id
                    proxy.scrollTo(selection)
                }
            }
            if shown.isEmpty { Text("No session with this name").font(.system(size: 12)).foregroundStyle(Brand.text2).padding() }
            Text("\(controller.history.count) of \(HistoryStore.maximumEntries) kept on this Mac").font(.system(size: 11)).foregroundStyle(Brand.text2)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Brand.Space.l).padding(.vertical, Brand.Space.s)
        }
        .background { Button("Search") { focus = .search }.keyboardShortcut("f").hidden() }
    }

    private func row(_ entry: SessionSummary) -> some View {
        let status = SessionReport.status(entry), isSelected = entry.id == selected?.id
        return Button {
            selection = entry.id
            focus = .list
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).font(.system(size: 13, weight: .medium)).foregroundStyle(isSelected ? Brand.accent : Brand.text).lineLimit(1)
                Text(entry.start.formatted(.dateTime.day().month(.abbreviated).hour().minute()) + "  ·  " + StatFormat.compactDuration(entry.duration))
                    .foregroundStyle(Brand.text2)
                HStack(spacing: 5) {
                    ToneSymbol(tone: status.tone)
                    Text(status.text).foregroundStyle(Brand.text2)
                }
            }
            .font(.system(size: 11)).monospacedDigit().lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(RowButtonStyle(isSelected: isSelected, padding: 8))
        .help(entry.title)
        .id(entry.id)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Panes

    @ViewBuilder
    private var report: some View {
        if let entry = selected {
            SessionReportView(summary: entry, tab: $tab, issue: issue) { controller.rename(entry.id, to: $0) }.id(entry.id)
        }
    }

    @ViewBuilder
    private var comparison: some View {
        if let first = selected, let second = controller.history.first(where: { $0.id == other && $0.id != first.id }) ?? controller.history.first(where: { $0.id != first.id }) {
            ComparisonView(first: first, second: second, sessions: controller.history) { other = $0 }
        } else {
            EmptyStateView(title: "Two sessions are needed", symbol: "rectangle.split.2x1", message: "A comparison is possible after your second session.")
        }
    }

    private var table: some View {
        Table(shown.sorted(using: sortOrder), selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Session", value: \.title) { entry in
                Text(entry.title).foregroundStyle(entry.name == nil ? .secondary : .primary).lineLimit(1)
            }
            .width(min: 90, ideal: 160)
            TableColumn("Result", value: \.end) { entry in
                let status = SessionReport.status(entry)
                HStack(spacing: 5) {
                    ToneSymbol(tone: status.tone)
                    Text(status.text).lineLimit(1)
                }
                .help(SessionReport.headline(entry).text)
                .accessibilityElement(children: .combine)
            }
            .width(min: 120, ideal: 200)
            TableColumn("Date", value: \.start) { Text($0.start.formatted(.dateTime.day().month(.abbreviated).hour().minute())) }
                .width(min: 95, ideal: 120)
            TableColumn("Duration", value: \.duration) { Text(StatFormat.compactDuration($0.duration)).monospacedDigit() }
                .width(min: 55, ideal: 65)
            TableColumn("Checks succeeded", value: \.availabilitySortKey) { Text($0.availability.map(StatFormat.percent) ?? "—").monospacedDigit() }
                .width(min: 70, ideal: 105)
            TableColumn("Mac transfer", value: \.macTransferSortKey) {
                Text($0.macTransfer.map { StatFormat.bytes($0.total) } ?? "—").monospacedDigit()
            }
            .width(min: 65, ideal: 80)
        }
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: SessionSummary.ID.self) { ids in
            Button("Show Report") { open(ids.first) }.disabled(ids.isEmpty)
        } primaryAction: { open($0.first) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                Text("Double-click a session for its report").font(.system(size: 11)).foregroundStyle(Brand.text2)
                Spacer()
                Button("Show Report") { open(selection) }.disabled(selection == nil)
            }
            .padding(.horizontal, Brand.Space.l).padding(.vertical, Brand.Space.s).background(Brand.background)
        }
    }

    private func open(_ id: SessionSummary.ID?) {
        guard let id else { return }
        (selection, mode, tab) = (id, .list, .report)
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "AwakeAndOnline-history.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try HistoryCSV.export(controller.history).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
