import Foundation

/// The History list: search and date groups. Pure.
public enum HistoryList {
    public struct Section: Equatable, Sendable, Identifiable {
        public var title: String
        public var sessions: [SessionSummary]
        public var id: String { title }
    }

    /// Sessions whose title contains the text; case and accents don't matter.
    public static func matching(_ query: String, in sessions: [SessionSummary]) -> [SessionSummary] {
        let text = query.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? sessions : sessions.filter { $0.title.localizedStandardContains(text) }
    }

    /// Today, Yesterday, Previous 7 days, then months; by the day a session started.
    public static func sections(_ sessions: [SessionSummary], now: Date = Date(), calendar: Calendar = .current) -> [Section] {
        var sections: [Section] = []
        let today = calendar.startOfDay(for: now)
        for session in sessions {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: session.start), to: today).day ?? 0
            let title = days <= 0 ? "Today" : days == 1 ? "Yesterday" : days <= 7 ? "Previous 7 days"
                : session.start.formatted(.dateTime.month(.wide).year())
            if let index = sections.firstIndex(where: { $0.title == title }) { sections[index].sessions.append(session) }
            else { sections.append(Section(title: title, sessions: [session])) }
        }
        return sections
    }
}
