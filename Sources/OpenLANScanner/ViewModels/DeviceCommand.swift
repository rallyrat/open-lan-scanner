import OpenLANScannerCore

/// Every connection a person can start for a device. Menus, the inspector, and the table share
/// this list so titles, availability, and behaviour cannot drift apart.
enum DeviceCommand: CaseIterable, Identifiable {
    case smb, https, http, ssh, vnc, rdp, wake, ping, traceroute

    var id: Self { self }

    static let connections: [DeviceCommand] = [.smb, .https, .http, .ssh, .vnc, .rdp]
    static let tools: [DeviceCommand] = [.wake, .ping, .traceroute]

    var title: String {
        switch self {
        case .smb: return "Open File Sharing (SMB)"
        case .https: return "Open Website (HTTPS)"
        case .http: return "Open Website (HTTP)"
        case .ssh: return "Connect with SSH"
        case .vnc: return "Screen Sharing (VNC)"
        case .rdp: return "Remote Desktop (RDP)"
        case .wake: return "Send Wake-on-LAN"
        case .ping: return "Ping in Terminal"
        case .traceroute: return "Traceroute in Terminal"
        }
    }

    var symbol: String {
        switch self {
        case .smb: return "folder"
        case .https, .http: return "globe"
        case .ssh: return "terminal"
        case .vnc: return "rectangle.on.rectangle"
        case .rdp: return "desktopcomputer"
        case .wake: return "power"
        case .ping: return "waveform.path"
        case .traceroute: return "point.topleft.down.to.point.bottomright.curvepath"
        }
    }

    private var port: UInt16? {
        switch self {
        case .smb: return 445
        case .https: return 443
        case .http: return 80
        case .ssh: return 22
        case .vnc: return 5900
        case .rdp: return 3389
        case .wake, .ping, .traceroute: return nil
        }
    }

    func isAvailable(for host: HostRecord) -> Bool {
        self != .wake || host.macAddress != nil
    }

    /// Commands matching services that answered, most useful first. HTTP is dropped beside HTTPS.
    static func suggested(for host: HostRecord) -> [DeviceCommand] {
        let ports = Set(host.services.map(\.port))
        return connections.filter { command in
            guard let port = command.port, ports.contains(port) else { return false }
            return command != .http || !ports.contains(443)
        }
    }
}

extension ScanSessionViewModel {
    /// Runs a command the person chose. Nothing here is ever called automatically.
    func perform(_ command: DeviceCommand, on host: HostRecord) {
        guard !isDemo else {
            showAction("Demo: “\(command.title)” would run for \(host.ip.dotted). Nothing was opened.")
            return
        }
        switch command {
        case .smb: DeviceActions.openSMB(ip: host.ip)
        case .https: DeviceActions.openHTTP(ip: host.ip, secure: true)
        case .http: DeviceActions.openHTTP(ip: host.ip, secure: false)
        case .ssh: DeviceActions.openSSH(ip: host.ip)
        case .vnc: DeviceActions.openVNC(ip: host.ip)
        case .rdp:
            do { try DeviceActions.openRDP(ip: host.ip) } catch { errorMessage = error.localizedDescription }
        case .wake:
            Task {
                do {
                    try await DeviceActions.wakeOnLAN(mac: host.macAddress)
                    showAction("Sent Wake-on-LAN to \(host.macAddress ?? host.displayName)")
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        case .ping: DeviceActions.ping(ip: host.ip)
        case .traceroute: DeviceActions.traceroute(ip: host.ip)
        }
    }

    /// Double-click and Command-O: SMB, then the web page, otherwise copy the address.
    func openPreferred(_ host: HostRecord) {
        let preferred = DeviceCommand.suggested(for: host).first { [.smb, .https, .http].contains($0) }
        if let preferred { perform(preferred, on: host) } else { copyIP(of: host) }
    }

    func copyIP(of host: HostRecord) {
        DeviceActions.copyToPasteboard([host.ip.dotted])
        showAction("Copied \(host.ip.dotted)")
    }
}
