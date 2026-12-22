import Testing
@testable import NetworkAwareness

private func ip(_ s: String) -> IPAddress { IPAddress(string: s)! }

private let en0v4 = InterfaceAddress(name: "en0", address: ip("192.168.1.20"), flags: [.up, .running, .broadcast])
private let en0v6 = InterfaceAddress(name: "en0", address: ip("2001:db8::20"), flags: [.up, .running, .broadcast])
private let utunVPN = InterfaceAddress(name: "utun7", address: ip("10.8.0.2"), flags: [.up, .running, .pointToPoint])
private let utunSystem = InterfaceAddress(name: "utun0", address: ip("fe80::1234%utun0"), flags: [.up, .running, .pointToPoint])
private let lo0 = InterfaceAddress(name: "lo0", address: ip("127.0.0.1"), flags: [.up, .running, .loopback])
private let inventory = [lo0, en0v4, en0v6, utunVPN, utunSystem]

@Suite struct IPAddressTests {
    @Test func normalizesIPv6Forms() {
        #expect(ip("2001:DB8:0:0::1") == ip("2001:db8::1"))
        #expect(ip("[2001:db8::1]") == ip("2001:db8::1"))
        #expect(ip("fe80::1%en0") == ip("fe80::1"))
    }

    @Test func mapsIPv4MappedIPv6ToIPv4() {
        #expect(ip("::ffff:192.0.2.1") == ip("192.0.2.1"))
        #expect(ip("::ffff:192.0.2.1").isIPv4)
    }

    @Test func rejectsGarbage() {
        #expect(IPAddress(string: "") == nil)
        #expect(IPAddress(string: "example.com") == nil)
        #expect(IPAddress(string: "999.1.1.1") == nil)
    }

    @Test func scopes() {
        #expect(ip("127.0.0.1").isLoopback)
        #expect(ip("::1").isLoopback)
        #expect(ip("169.254.3.4").isLinkLocal)
        #expect(ip("fe80::1").isLinkLocal)
        #expect(!ip("2001:db8::1").isLinkLocal)
        #expect(ip("2001:db8::1").description == "2001:db8::1")
    }
}

@Suite struct InterfaceKindTests {
    @Test(arguments: ["utun0", "utun12", "ipsec3", "ppp0", "tun5", "wg0"])
    func tunnelFamiliesByName(name: String) {
        #expect(InterfaceInventory.kind(name: name, flags: [.up]) == .tunnel)
    }

    @Test func pointToPointWithoutBroadcastIsTunnel() {
        #expect(InterfaceInventory.kind(name: "vendorvpn9", flags: [.up, .pointToPoint]) == .tunnel)
    }

    @Test func ordinaryAndLoopback() {
        #expect(InterfaceInventory.kind(name: "en0", flags: [.up, .broadcast]) == .standard)
        #expect(InterfaceInventory.kind(name: "untrusted0", flags: [.up, .broadcast]) == .standard)
        #expect(InterfaceInventory.kind(name: "lo0", flags: [.up, .loopback]) == .loopback)
    }

    @Test func liveInventoryHasLoopback() {
        #expect(InterfaceInventory.current().contains { $0.address.isLoopback })
    }
}

@Suite struct ClassifierTests {
    private func classify(_ o: ConnectionObservation?, route: IPAddress? = nil,
                          _ interfaces: [InterfaceAddress] = inventory) -> ClassificationResult {
        Classifier.classify(observation: o, routeSource: route, interfaces: interfaces)
    }

    @Test func tunnelInterface() {
        let r = classify(ConnectionObservation(localAddress: ip("10.8.0.2"), remoteAddress: ip("203.0.113.5")))
        #expect(r.classification == .tunnelInterface(name: "utun7"))
        #expect(r.addressSource == .connectionMetrics)
    }

    @Test func nonTunnelIPv4AndIPv6() {
        #expect(classify(ConnectionObservation(localAddress: ip("192.168.1.20"))).classification
                == .nonTunnelInterface(name: "en0"))
        #expect(classify(ConnectionObservation(localAddress: ip("2001:DB8::20"))).classification
                == .nonTunnelInterface(name: "en0"))
    }

    @Test func mappedLocalAddressMatchesIPv4Interface() {
        #expect(classify(ConnectionObservation(localAddress: ip("::ffff:192.168.1.20"))).classification
                == .nonTunnelInterface(name: "en0"))
    }

    @Test func proxyWinsOverInterface() {
        let r = classify(ConnectionObservation(localAddress: ip("10.8.0.2"), isProxyConnection: true))
        #expect(r.classification == .proxy)
    }

    @Test func proxyWithoutLocalAddress() {
        #expect(classify(ConnectionObservation(isProxyConnection: true)).classification == .proxy)
    }

    @Test func noMetrics() {
        #expect(classify(nil).classification == .unknown(.noConnectionMetrics))
    }

    @Test func noLocalAddressAndNoRoute() {
        #expect(classify(ConnectionObservation()).classification == .unknown(.noLocalAddress))
    }

    @Test func routeLookupFallback() {
        let r = classify(ConnectionObservation(remoteAddress: ip("203.0.113.5")), route: ip("10.8.0.2"))
        #expect(r.classification == .tunnelInterface(name: "utun7"))
        #expect(r.addressSource == .routeLookup)
    }

    @Test func routeDisagreementIsNoted() {
        let r = classify(ConnectionObservation(localAddress: ip("192.168.1.20"), isReusedConnection: true),
                         route: ip("10.8.0.2"))
        #expect(r.classification == .nonTunnelInterface(name: "en0"))
        #expect(r.notes.count == 2)
    }

    @Test func addressThatVanished() {
        let r = classify(ConnectionObservation(localAddress: ip("10.99.0.1")))
        #expect(r.classification == .unknown(.addressNotOnAnyInterface(ip("10.99.0.1"))))
    }

    @Test func loopbackIsUnknown() {
        #expect(classify(ConnectionObservation(localAddress: ip("127.0.0.1"))).classification == .unknown(.loopback))
    }

    @Test func sameAddressOnTunnelAndNonTunnelIsAmbiguous() {
        let dup = InterfaceAddress(name: "en5", address: ip("10.8.0.2"), flags: [.up, .broadcast])
        let r = classify(ConnectionObservation(localAddress: ip("10.8.0.2")), inventory + [dup])
        #expect(r.classification == .unknown(.ambiguousInterfaces(["en5", "utun7"])))
    }

    @Test func systemUtunLinkLocalDoesNotCaptureGlobalTraffic() {
        // Only link-local utun present (typical macOS system utun): a global
        // source address must not be attributed to it.
        let r = classify(ConnectionObservation(localAddress: ip("2001:db8::20")), [utunSystem, en0v6])
        #expect(r.classification == .nonTunnelInterface(name: "en0"))
    }
}

@Suite struct TransactionSelectionTests {
    @Test func picksLastNetworkLoad() {
        let redirect = TransactionSnapshot(fetchType: .networkLoad, observation: .init(localAddress: ip("192.168.1.20")))
        let final = TransactionSnapshot(fetchType: .networkLoad, observation: .init(localAddress: ip("10.8.0.2")))
        let cached = TransactionSnapshot(fetchType: .localCache, observation: .init())
        #expect(TransactionSnapshot.observedConnection(in: [redirect, final, cached])?.localAddress == ip("10.8.0.2"))
    }

    @Test func cacheOnlyYieldsNothing() {
        #expect(TransactionSnapshot.observedConnection(in: [.init(fetchType: .localCache, observation: .init())]) == nil)
        #expect(TransactionSnapshot.observedConnection(in: []) == nil)
    }
}

@Suite struct RouteLookupTests {
    @Test func loopbackRoutesViaLoopback() {
        #expect(RouteLookup.sourceAddress(toward: ip("127.0.0.1"))?.isLoopback == true)
    }
}
