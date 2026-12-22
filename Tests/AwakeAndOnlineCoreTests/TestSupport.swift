import Foundation
import Testing

/// Waits until `condition` holds, checking every few milliseconds. Use this for
/// anything that must happen: the test takes only as long as needed, and a slow
/// machine doesn't fail it. Records an issue after `timeout`.
@MainActor
func until(_ what: Comment? = nil, timeout: Duration = .seconds(20), sourceLocation: SourceLocation = #_sourceLocation,
           _ condition: @MainActor () -> Bool) async {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record(what ?? "Condition not met in time", sourceLocation: sourceLocation)
            return
        }
        try? await Task.sleep(for: .milliseconds(2))
    }
}

/// Fixed pause, only to give something that must *not* happen a chance to happen.
func settle(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
