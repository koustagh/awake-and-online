import Foundation

/// What URLSessionTaskTransactionMetrics told us about one HTTP connection.
/// Every field is optional or defaulted because metrics can be partial.
public struct ConnectionObservation: Equatable, Sendable {
    public var localAddress: IPAddress?
    public var localPort: Int?
    public var remoteAddress: IPAddress?
    public var remotePort: Int?
    public var isProxyConnection = false
    public var isReusedConnection = false
    public var networkProtocol: String?
    public var requestBytesSent: Int64 = 0
    public var responseBytesReceived: Int64 = 0
    public var connectDuration: TimeInterval?
    public var isCellular = false
    public var isExpensive = false
    public var isConstrained = false

    public init(localAddress: IPAddress? = nil, localPort: Int? = nil,
                remoteAddress: IPAddress? = nil, remotePort: Int? = nil,
                isProxyConnection: Bool = false, isReusedConnection: Bool = false,
                networkProtocol: String? = nil) {
        self.localAddress = localAddress
        self.localPort = localPort
        self.remoteAddress = remoteAddress
        self.remotePort = remotePort
        self.isProxyConnection = isProxyConnection
        self.isReusedConnection = isReusedConnection
        self.networkProtocol = networkProtocol
    }
}

/// A Sendable copy of one transaction, so selection logic is testable
/// without constructing URLSessionTaskTransactionMetrics.
public struct TransactionSnapshot: Equatable, Sendable {
    public enum FetchType: Sendable { case networkLoad, localCache, serverPush, unknown }

    public var fetchType: FetchType
    public var observation: ConnectionObservation

    public init(fetchType: FetchType, observation: ConnectionObservation) {
        self.fetchType = fetchType
        self.observation = observation
    }

    public init(_ m: URLSessionTaskTransactionMetrics) {
        switch m.resourceFetchType {
        case .networkLoad: fetchType = .networkLoad
        case .localCache: fetchType = .localCache
        case .serverPush: fetchType = .serverPush
        default: fetchType = .unknown
        }
        var o = ConnectionObservation(
            localAddress: m.localAddress.flatMap(IPAddress.init(string:)),
            localPort: m.localPort,
            remoteAddress: m.remoteAddress.flatMap(IPAddress.init(string:)),
            remotePort: m.remotePort,
            isProxyConnection: m.isProxyConnection,
            isReusedConnection: m.isReusedConnection,
            networkProtocol: m.networkProtocolName
        )
        o.requestBytesSent = m.countOfRequestHeaderBytesSent + m.countOfRequestBodyBytesSent
        o.responseBytesReceived = m.countOfResponseHeaderBytesReceived + m.countOfResponseBodyBytesReceived
        if let start = m.connectStartDate, let end = m.connectEndDate {
            o.connectDuration = end.timeIntervalSince(start)
        }
        o.isCellular = m.isCellular
        o.isExpensive = m.isExpensive
        o.isConstrained = m.isConstrained
        observation = o
    }

    /// The connection that served the final response: the last transaction
    /// that actually went to the network (redirects create earlier ones;
    /// cache hits have no connection at all).
    public static func observedConnection(in transactions: [TransactionSnapshot]) -> ConnectionObservation? {
        transactions.last(where: { $0.fetchType == .networkLoad })?.observation
    }
}
