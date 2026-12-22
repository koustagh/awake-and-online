import Foundation

/// An optional name for a session, such as "Overnight backup". Typed by the user and kept on this Mac.
public enum SessionName {
    public static let maximumLength = 60

    /// One line, trimmed and bounded; nil when nothing is left.
    public static func clean(_ text: String) -> String? {
        let line = text.components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: " ")
        let name = line.trimmingCharacters(in: .whitespaces).prefix(maximumLength).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }
}
