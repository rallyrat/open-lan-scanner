import Foundation
import Network
import os

public struct BonjourHit: Sendable, Equatable {
    public var ip: IPv4Address
    public var hostname: String?
    public var serviceType: String

    public init(ip: IPv4Address, hostname: String?, serviceType: String) {
        self.ip = ip
        self.hostname = hostname
        self.serviceType = serviceType
    }
}

public protocol BonjourBrowsing: Sendable {
    func browse(timeoutMs: Int) async -> [BonjourHit]
}

public struct SystemBonjourBrowser: BonjourBrowsing {
    public var serviceTypes: [String]

    public init(serviceTypes: [String] = [
        "_ssh._tcp",
        "_http._tcp",
        "_https._tcp",
        "_smb._tcp",
        "_afpovertcp._tcp",
        "_rfb._tcp",
        "_device-info._tcp",
        "_companion-link._tcp",
        "_airplay._tcp",
        "_raop._tcp",
        "_printer._tcp",
        "_ipp._tcp"
    ]) {
        self.serviceTypes = serviceTypes
    }

    public func browse(timeoutMs: Int) async -> [BonjourHit] {
        await withTaskGroup(of: [BonjourHit].self) { group in
            for type in serviceTypes {
                group.addTask { await Self.browseOne(type: type, timeoutMs: timeoutMs) }
            }
            var all: [BonjourHit] = []
            for await chunk in group {
                all.append(contentsOf: chunk)
            }
            // Prefer a named hit when the same IP appears more than once.
            var best: [String: BonjourHit] = [:]
            for hit in all {
                let key = hit.ip.dotted
                if let existing = best[key] {
                    if (existing.hostname == nil || existing.hostname?.isEmpty == true),
                       let name = hit.hostname, !name.isEmpty {
                        best[key] = hit
                    }
                } else {
                    best[key] = hit
                }
            }
            return Array(best.values)
        }
    }

    private static func browseOne(type: String, timeoutMs: Int) async -> [BonjourHit] {
        let endpoints = await collectServiceEndpoints(type: type, timeoutMs: timeoutMs)
        guard !endpoints.isEmpty else { return [] }

        let perResolve = max(250, min(1_200, timeoutMs))
        return await withTaskGroup(of: BonjourHit?.self) { group in
            for endpoint in endpoints {
                group.addTask {
                    await resolveService(endpoint: endpoint, serviceType: type, timeoutMs: perResolve)
                }
            }
            var hits: [BonjourHit] = []
            for await hit in group {
                if let hit { hits.append(hit) }
            }
            return hits
        }
    }

    private static func collectServiceEndpoints(type: String, timeoutMs: Int) async -> [NWEndpoint] {
        await withCheckedContinuation { continuation in
            let descriptor = NWBrowser.Descriptor.bonjour(type: type, domain: nil)
            let browser = NWBrowser(for: descriptor, using: .tcp)
            let lock = OSAllocatedUnfairLock(initialState: [NWEndpoint]())
            let finished = OSAllocatedUnfairLock(initialState: false)

            let finish: @Sendable () -> Void = {
                let should = finished.withLock { done -> Bool in
                    if done { return false }
                    done = true
                    return true
                }
                guard should else { return }
                browser.cancel()
                continuation.resume(returning: lock.withLock { $0 })
            }

            browser.stateUpdateHandler = { state in
                if case .failed = state { finish() }
            }
            browser.browseResultsChangedHandler = { results, _ in
                let endpoints = results.map(\.endpoint).filter { endpoint in
                    switch endpoint {
                    case .service, .hostPort: return true
                    default: return false
                    }
                }
                lock.withLock { store in
                    for endpoint in endpoints where !store.contains(endpoint) {
                        store.append(endpoint)
                    }
                }
            }
            browser.start(queue: DispatchQueue.global(qos: .utility))
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(timeoutMs)) {
                finish()
            }
        }
    }

    /// Resolves a Bonjour service (or host) endpoint to an IPv4 address and friendly name.
    static func resolveService(endpoint: NWEndpoint, serviceType: String, timeoutMs: Int) async -> BonjourHit? {
        let serviceName = serviceInstanceName(from: endpoint)

        if case .hostPort(let host, _) = endpoint, let ip = ipv4(fromHost: host) {
            return BonjourHit(ip: ip, hostname: HostNaming.cleaned(serviceName), serviceType: serviceType)
        }

        return await withCheckedContinuation { continuation in
            let connection = NWConnection(to: endpoint, using: ipv4Parameters())
            let finished = OSAllocatedUnfairLock(initialState: false)

            let finish: @Sendable (BonjourHit?) -> Void = { hit in
                let should = finished.withLock { done -> Bool in
                    if done { return false }
                    done = true
                    return true
                }
                guard should else { return }
                connection.cancel()
                continuation.resume(returning: hit)
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    // Only the remote end identifies the device. The local end is this Mac.
                    guard case .hostPort(let host, _)? = connection.currentPath?.remoteEndpoint,
                          let ip = ipv4(fromHost: host)
                    else { return finish(nil) }
                    finish(BonjourHit(ip: ip, hostname: HostNaming.cleaned(serviceName), serviceType: serviceType))
                case .failed, .cancelled:
                    finish(nil)
                default:
                    break
                }
            }
            connection.start(queue: DispatchQueue.global(qos: .utility))
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(timeoutMs)) {
                finish(nil)
            }
        }
    }

    /// macOS prefers IPv6 for a device that offers both. Results are keyed by IPv4 address, so
    /// without this limit such a device resolved to an IPv6 address and its name was lost.
    private static func ipv4Parameters() -> NWParameters {
        let parameters = NWParameters.tcp
        if let options = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            options.version = .v4
        }
        return parameters
    }

    private static func serviceInstanceName(from endpoint: NWEndpoint) -> String? {
        if case .service(let name, _, _, _) = endpoint {
            return name
        }
        return nil
    }

    static func ipv4(fromHost host: NWEndpoint.Host) -> IPv4Address? {
        switch host {
        case .ipv4(let address):
            return IPv4Address(string: address.debugDescription)
        case .ipv6(let address):
            // Only "::ffff:a.b.c.d" carries an IPv4 address.
            return address.asIPv4.flatMap { IPv4Address(string: $0.debugDescription) }
        case .name(let name, _):
            // Reject unresolved DNS names here; only accept dotted IPv4.
            return IPv4Address(string: name)
        default:
            return nil
        }
    }
}

public struct NoOpBonjourBrowser: BonjourBrowsing {
    public init() {}
    public func browse(timeoutMs: Int) async -> [BonjourHit] {
        _ = timeoutMs
        return []
    }
}
