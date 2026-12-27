import Foundation

/// Distinct TCP (or similar) probe outcomes. A refusal proves a stack answered; a timeout does not.
public enum ProbeOutcomeKind: String, Sendable, Codable, Equatable {
    case open
    case refused
    case timeout
    case localNetworkDenied
    case cancelled
    case error
}

public struct ProbeOutcome: Sendable, Equatable {
    public var kind: ProbeOutcomeKind
    public var latencyMs: Double?
    public var detail: String?

    public init(kind: ProbeOutcomeKind, latencyMs: Double? = nil, detail: String? = nil) {
        self.kind = kind
        self.latencyMs = latencyMs
        self.detail = detail
    }

    public var localNetworkDenied: Bool { kind == .localNetworkDenied }
}

public struct DiscoveryEvidence: Hashable, Sendable, Codable, Equatable {
    public enum Kind: String, Sendable, Codable {
        case tcpOpen
        case tcpRefused
        case icmpEcho
        case bonjour
        /// Listed in this Mac's neighbor table without answering a probe. Suggests presence, proves nothing.
        case neighborEntry

        public var displayLabel: String {
            switch self {
            case .tcpOpen: return "Open TCP port"
            case .tcpRefused: return "TCP connection refused"
            case .icmpEcho: return "ICMP echo reply"
            case .bonjour: return "Bonjour"
            case .neighborEntry: return "Listed in this Mac’s neighbor table"
            }
        }
    }

    public var kind: Kind
    public var detail: String
    public var observedAt: Date
    public var latencyMs: Double?

    public init(kind: Kind, detail: String, observedAt: Date = Date(), latencyMs: Double? = nil) {
        self.kind = kind
        self.detail = detail
        self.observedAt = observedAt
        self.latencyMs = latencyMs
    }

    public var displaySummary: String {
        if detail.isEmpty { return kind.displayLabel }
        return "\(kind.displayLabel) · \(detail)"
    }
}
