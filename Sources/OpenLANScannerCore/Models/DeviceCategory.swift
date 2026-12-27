import Foundation

/// What kind of device something is. Separate from its manufacturer, which never decides it.
public enum DeviceCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case desktop, laptop, mac, smartphone, tablet
    case router, networkSwitch, accessPoint
    case server, nas, virtualMachine, raspberryPi
    case printer, tv, camera, gameConsole, smartHome
    case unknown

    public var id: Self { self }

    public var label: String {
        switch self {
        case .desktop: return "Desktop computer"
        case .laptop: return "Laptop"
        case .mac: return "Mac"
        case .smartphone: return "Smartphone"
        case .tablet: return "Tablet"
        case .router: return "Router"
        case .networkSwitch: return "Network switch"
        case .accessPoint: return "Wireless access point"
        case .server: return "Server"
        case .nas: return "Network storage (NAS)"
        case .virtualMachine: return "Virtual machine"
        case .raspberryPi: return "Raspberry Pi"
        case .printer: return "Printer"
        case .tv: return "Smart TV"
        case .camera: return "Security camera"
        case .gameConsole: return "Game console"
        case .smartHome: return "Smart home device"
        case .unknown: return "Unknown device"
        }
    }

    /// SF Symbol, chosen from those in macOS 14.
    public var symbol: String {
        switch self {
        case .desktop: return "desktopcomputer"
        case .laptop: return "laptopcomputer"
        case .mac: return "macmini"
        case .smartphone: return "iphone"
        case .tablet: return "ipad"
        case .router: return "wifi.router"
        case .networkSwitch: return "rectangle.connected.to.line.below"
        case .accessPoint: return "antenna.radiowaves.left.and.right"
        case .server: return "server.rack"
        case .nas: return "externaldrive.connected.to.line.below"
        case .virtualMachine: return "square.stack.3d.up"
        case .raspberryPi: return "cpu"
        case .printer: return "printer"
        case .tv: return "tv"
        case .camera: return "web.camera"
        case .gameConsole: return "gamecontroller"
        case .smartHome: return "house"
        case .unknown: return "questionmark.square.dashed"
        }
    }

    public static var known: [DeviceCategory] { allCases.filter { $0 != .unknown } }
}

/// A choice the user made for one device. It always wins over what the app would work out.
public struct DeviceClassification: Codable, Hashable, Sendable {
    public var category: DeviceCategory
    /// Category whose icon to show instead of the usual one.
    public var icon: DeviceCategory?

    public init(category: DeviceCategory, icon: DeviceCategory? = nil) {
        self.category = category
        self.icon = icon == category ? nil : icon
    }

    public var symbol: String { (icon ?? category).symbol }
}

public struct DeviceCategoryAssessment: Equatable, Sendable {
    public var category: DeviceCategory
    /// Why, in words for the user.
    public var reason: String
}

public extension HostRecord {
    /// The user's choice, or what the device itself revealed. The manufacturer alone is never enough:
    /// Apple makes phones, computers, and televisions.
    var categoryAssessment: DeviceCategoryAssessment {
        if let classification {
            return DeviceCategoryAssessment(category: classification.category, reason: "You chose this type.")
        }
        return DeviceCategoryClassifier.assess(self)
    }

    var categorySymbol: String { classification?.symbol ?? categoryAssessment.category.symbol }
}

enum DeviceCategoryClassifier {
    /// Whole words in a hostname. Matching parts of words would turn "Cameron" into a camera.
    private static let words: [(DeviceCategory, Set<String>)] = [
        (.raspberryPi, ["raspberrypi", "raspberry", "rpi"]),
        (.nas, ["nas", "diskstation", "synology", "qnap", "truenas", "freenas", "timecapsule"]),
        (.printer, ["printer", "laserjet", "officejet", "deskjet", "pixma", "ecotank"]),
        (.accessPoint, ["accesspoint", "ap", "wap"]),
        (.networkSwitch, ["switch"]),
        (.router, ["router", "gateway", "firewall", "openwrt", "opnsense", "pfsense"]),
        (.camera, ["camera", "cam", "ipcam", "webcam", "doorbell", "nvr"]),
        (.gameConsole, ["xbox", "playstation", "ps4", "ps5", "nintendo", "steamdeck"]),
        (.tv, ["tv", "appletv", "chromecast", "roku", "firetv", "bravia"]),
        (.tablet, ["ipad", "tablet"]),
        (.smartphone, ["iphone", "android", "pixel", "galaxy", "phone"]),
        (.laptop, ["laptop", "macbook", "notebook", "thinkpad"]),
        (.mac, ["mac", "imac", "macmini", "macstudio", "macpro"]),
        (.virtualMachine, ["vm", "virtualbox"]),
        (.server, ["server", "srv", "proxmox", "esxi"]),
        (.desktop, ["desktop", "workstation", "pc"]),
        (.smartHome, ["thermostat", "hue", "homepod", "plug", "bulb", "bridge", "sensor"])
    ]

    /// Ranges that hypervisors give to virtual network adapters. These identify the adapter, not
    /// merely the company.
    private static let virtualPrefixes: [String: String] = [
        "000C29": "VMware", "005056": "VMware", "080027": "VirtualBox",
        "00155D": "Hyper-V", "001C42": "Parallels", "525400": "QEMU"
    ]

    static func assess(_ host: HostRecord) -> DeviceCategoryAssessment {
        let bonjour = Set(host.evidence.filter { $0.kind == .bonjour }.map(\.detail))
        if !bonjour.isDisjoint(with: ["_ipp._tcp", "_printer._tcp"]) {
            return .init(category: .printer, reason: "It announces a printing service.")
        }
        if let name = HostNaming.cleaned(host.hostname), let match = category(named: name) {
            return .init(category: match, reason: "Its name, “\(HostNaming.friendlyDisplayName(name))”, suggests this.")
        }
        if let mac = host.macAddress.flatMap(MACAddressParsing.parse), let product = virtualPrefixes[String(mac.hex.prefix(6))] {
            return .init(category: .virtualMachine, reason: "Its MAC address is in a range for \(product) virtual network adapters.")
        }
        return .init(category: .unknown, reason: "Nothing the device revealed shows what kind it is. You can choose a type.")
    }

    static func category(named hostname: String) -> DeviceCategory? {
        // The first label names the device; the rest names the network.
        let label = hostname.lowercased().split(separator: ".").first ?? ""
        let parts = label.split { !($0.isLetter || $0.isNumber) }.map(String.init)
        // "Macbook-Pro" and "iPhone15" keep their meaning without the model number.
        let candidates = Set(parts + parts.map { String($0.reversed().drop(while: \.isNumber).reversed()) })
        // "mac-mini" and "apple-tv" are split in two.
        let joined = Set(zip(parts, parts.dropFirst()).map { $0 + $1 })
        return words.first { !$0.1.isDisjoint(with: joined) }?.0 ?? words.first { !$0.1.isDisjoint(with: candidates) }?.0
    }
}

/// Remembers the types a user chose. Keyed by hardware address, or by IP address for a device whose
/// hardware address is not known.
public struct DeviceClassificationStore: Sendable {
    public static let maximumByteCount = 2 * 1024 * 1024
    private let fileURL: URL?

    /// Pass nil to keep nothing, for demos and tests.
    public init(fileURL: URL?) { self.fileURL = fileURL }

    public static func applicationSupport() throws -> DeviceClassificationStore {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appendingPathComponent("OpenLANScanner", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return DeviceClassificationStore(fileURL: base.appendingPathComponent("device-types.json"))
    }

    public func load() throws -> [String: DeviceClassification] {
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else { return [:] }
        do {
            let size = try fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= Self.maximumByteCount else { throw CocoaError(.fileReadTooLarge) }
            return try JSONDecoder().decode([String: DeviceClassification].self, from: Data(contentsOf: fileURL))
        } catch {
            UnreadableFile.keepCopy(of: fileURL)
            throw error
        }
    }

    public func save(_ items: [String: DeviceClassification]) throws {
        guard let fileURL else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(items).write(to: fileURL, options: .atomic)
    }

    public static func key(ip: IPv4Address, macAddress: String?) -> String {
        macAddress.flatMap(MACAddressParsing.parse)?.normalized ?? ip.dotted
    }

    public static func find(_ items: [String: DeviceClassification], ip: IPv4Address, macAddress: String?) -> DeviceClassification? {
        items[key(ip: ip, macAddress: macAddress)] ?? items[ip.dotted]
    }
}
