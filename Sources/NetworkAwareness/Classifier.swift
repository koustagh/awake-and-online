/// Best-effort classification of an observed connection. Never proof of
/// encryption, and never identifies a VPN product.
public enum ConnectionClassification: Equatable, Sendable {
    case tunnelInterface(name: String)
    case nonTunnelInterface(name: String)
    case proxy
    case unknown(UnknownReason)

    public enum UnknownReason: Equatable, Sendable {
        case noConnectionMetrics
        case noLocalAddress
        case loopback
        case addressNotOnAnyInterface(IPAddress)
        case ambiguousInterfaces([String])
    }
}

public struct ClassificationResult: Equatable, Sendable {
    public enum AddressSource: String, Sendable {
        case connectionMetrics = "connection metrics"
        case routeLookup = "route lookup"
    }

    public var classification: ConnectionClassification
    public var localAddress: IPAddress?
    public var addressSource: AddressSource?
    public var notes: [String] = []
    /// Local interfaces that carry the local address (may be empty).
    public var interfaceNames: [String] = []
}

public enum Classifier {
    /// - Parameters:
    ///   - observation: the connection from URLSessionTaskTransactionMetrics, if any.
    ///   - routeSource: source address the kernel would pick for the remote
    ///     address (RouteLookup), used as fallback and cross-check.
    ///   - interfaces: getifaddrs() snapshot taken right after the probe.
    public static func classify(observation: ConnectionObservation?,
                                routeSource: IPAddress?,
                                interfaces: [InterfaceAddress]) -> ClassificationResult {
        var result = ClassificationResult(classification: .unknown(.noConnectionMetrics))

        guard let observation else {
            if let routeSource { result.notes.append("No connection metrics; route lookup would use \(routeSource).") }
            return result
        }
        if observation.isReusedConnection {
            result.notes.append("Connection was reused; it may predate the latest network change.")
        }

        // Pick the local address: metrics first, route lookup as fallback.
        let local: IPAddress
        if let fromMetrics = observation.localAddress {
            local = fromMetrics
            result.addressSource = .connectionMetrics
            if let routeSource, routeSource != fromMetrics, !observation.isProxyConnection {
                result.notes.append("Route lookup now selects \(routeSource), but the connection used \(fromMetrics).")
            }
        } else if let routeSource, !observation.isProxyConnection {
            local = routeSource
            result.addressSource = .routeLookup
            result.notes.append("Metrics had no local address; used destination route lookup instead.")
        } else {
            result.classification = observation.isProxyConnection ? .proxy : .unknown(.noLocalAddress)
            return result
        }
        result.localAddress = local

        // Correlate the local address with interfaces.
        let matches = interfaces.filter { $0.address == local }
        let names = Array(Set(matches.map(\.name))).sorted()
        result.interfaceNames = names
        let kinds = Set(matches.map(\.kind))

        if observation.isProxyConnection {
            // Proxy wins: the interface only describes the hop to the proxy.
            result.classification = .proxy
            if let name = names.first { result.notes.append("Hop to the proxy left via \(name).") }
            return result
        }
        if local.isLoopback || kinds == [.loopback] {
            result.classification = .unknown(.loopback)
            result.notes.append("Traffic went to a local process (possibly a local proxy or filter).")
            return result
        }
        guard !matches.isEmpty else {
            result.classification = .unknown(.addressNotOnAnyInterface(local))
            return result
        }
        guard kinds.count == 1, let kind = kinds.first else {
            result.classification = .unknown(.ambiguousInterfaces(names))
            return result
        }
        let name = names.joined(separator: ", ")
        result.classification = kind == .tunnel ? .tunnelInterface(name: name) : .nonTunnelInterface(name: name)
        return result
    }
}
