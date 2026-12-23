import Foundation
import Testing
@testable import NetworkAwareness

@Suite struct ConnectionTimingsTests {
    private func at(_ ms: Double) -> Date { Date(timeIntervalSinceReferenceDate: 1_000 + ms / 1_000) }
    private func ms(_ value: TimeInterval?) -> Int? { value.map { Int(($0 * 1_000).rounded()) } }

    @Test func aNewConnectionHasEveryStep() {
        let t = ConnectionTimings(isReused: false, domainLookup: (at(0), at(12)), connect: (at(12), at(54)), secureConnection: (at(30), at(54)), requestEnd: at(55), responseStart: at(80))
        #expect([ms(t.domainLookup), ms(t.tcp), ms(t.tls), ms(t.firstByte)] == [12, 18, 24, 25])
    }

    @Test func aReusedConnectionHasNone() {
        let t = ConnectionTimings(isReused: true, domainLookup: (at(0), at(0)), connect: (at(0), at(0)), secureConnection: (at(0), at(0)), requestEnd: at(1), responseStart: at(20))
        #expect(t.domainLookup == nil && t.tcp == nil && t.tls == nil && ms(t.firstByte) == 19)
    }

    @Test func missingOrReversedTimesAreUnknown() {
        let t = ConnectionTimings(isReused: false, domainLookup: (nil, at(3)), connect: (at(9), at(5)), secureConnection: (nil, nil), requestEnd: at(9), responseStart: nil)
        #expect(t == ConnectionTimings())
    }
}
