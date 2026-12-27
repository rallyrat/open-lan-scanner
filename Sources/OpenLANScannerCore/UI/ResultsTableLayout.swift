import Foundation

/// Persisted layout of the results table: column order, visibility, and widths the user chose.
///
/// Only widths set by dragging are stored. Everything else is derived for the current window,
/// so an autosized width can never leak into the next launch.
public struct ResultsTableLayout: Equatable, Sendable {
    public enum Column: String, CaseIterable, Sendable {
        case hostname, ip, status, vendor, mac, services, latency

        public var title: String {
            switch self {
            case .hostname: return "Name"
            case .ip: return "IP Address"
            case .mac: return "MAC Address"
            case .status: return "Status"
            case .services: return "Services"
            case .latency: return "Response"
            case .vendor: return "Vendor"
            }
        }

        public var defaultWidth: Double {
            switch self {
            case .hostname: return 190
            case .ip: return 106
            case .mac: return 130
            case .status: return 98
            case .services: return 130
            case .latency: return 80
            case .vendor: return 146
            }
        }

        public var minimumWidth: Double {
            switch self {
            case .hostname: return 150
            case .ip: return 100
            case .mac: return 120
            case .status: return 92
            case .services: return 80
            case .latency: return 74
            case .vendor: return 110
            }
        }

        /// Name identifies the row, so it stays visible.
        public var canHide: Bool { self != .hostname }

        /// Columns that absorb spare width or give it back when space is tight.
        var isFlexible: Bool { self == .hostname || self == .services }
    }

    public static let maximumWidth: Double = 900

    public private(set) var order: [Column]
    public private(set) var hidden: Set<Column>
    public private(set) var userWidths: [Column: Double]

    public static let standard = ResultsTableLayout(
        order: Column.allCases, hidden: [], userWidths: [:]
    )

    public init(order: [Column], hidden: Set<Column>, userWidths: [Column: Double]) {
        var seen = Set<Column>()
        let unique = order.filter { seen.insert($0).inserted }
        self.order = unique + Column.allCases.filter { !seen.contains($0) }
        self.hidden = hidden.filter(\.canHide)
        self.userWidths = userWidths.filter { column, width in
            width.isFinite && width >= column.minimumWidth && width <= Self.maximumWidth
        }
    }

    public var visibleColumns: [Column] { order.filter { !hidden.contains($0) } }

    public func isVisible(_ column: Column) -> Bool { !hidden.contains(column) }

    public mutating func setVisible(_ column: Column, _ visible: Bool) {
        guard column.canHide else { return }
        if visible { hidden.remove(column) } else { hidden.insert(column) }
    }

    public mutating func setOrder(_ newOrder: [Column]) {
        self = ResultsTableLayout(order: newOrder, hidden: hidden, userWidths: userWidths)
    }

    public mutating func setUserWidth(_ width: Double, for column: Column) {
        guard width.isFinite else { return }
        userWidths[column] = min(max(width, column.minimumWidth), Self.maximumWidth)
    }

    /// Widths for the visible columns given the space they may occupy. Spare width goes to
    /// Name and Services unless the user sized them; a shortage shrinks those two first,
    /// then the other columns, each down to its minimum.
    public func fittedWidths(available: Double) -> [Column: Double] {
        let visible = visibleColumns
        var widths = Dictionary(uniqueKeysWithValues: visible.map { ($0, userWidths[$0] ?? $0.defaultWidth) })
        let flexible = visible.filter { $0.isFlexible && userWidths[$0] == nil }
        guard available > 0, !flexible.isEmpty else { return widths }

        var remaining = available - widths.values.reduce(0, +)
        for (index, column) in flexible.enumerated() {
            let share = remaining / Double(flexible.count - index)
            let current = widths[column] ?? column.defaultWidth
            let next = min(max((current + share).rounded(.down), column.minimumWidth), Self.maximumWidth)
            widths[column] = next
            remaining -= next - current
        }
        let rigid = visible.filter { !$0.isFlexible && userWidths[$0] == nil }
        let slack = rigid.reduce(0) { $0 + $1.defaultWidth - $1.minimumWidth }
        if remaining < 0, slack > 0 {
            let part = min(1, -remaining / slack)
            for column in rigid {
                widths[column] = (column.defaultWidth - part * (column.defaultWidth - column.minimumWidth)).rounded(.down)
            }
        }
        return widths
    }
}

extension ResultsTableLayout: Codable {
    private enum CodingKeys: String, CodingKey { case order, hidden, widths }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Decode as strings so a column added or removed in another version is ignored.
        let order = try container.decodeIfPresent([String].self, forKey: .order) ?? []
        let hidden = try container.decodeIfPresent([String].self, forKey: .hidden) ?? []
        let widths = try container.decodeIfPresent([String: Double].self, forKey: .widths) ?? [:]
        self.init(
            order: order.compactMap(Column.init(rawValue:)),
            hidden: Set(hidden.compactMap(Column.init(rawValue:))),
            userWidths: Dictionary(uniqueKeysWithValues: widths.compactMap { key, value in
                Column(rawValue: key).map { ($0, value) }
            })
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(order.map(\.rawValue), forKey: .order)
        try container.encode(hidden.map(\.rawValue).sorted(), forKey: .hidden)
        try container.encode(
            Dictionary(uniqueKeysWithValues: userWidths.map { ($0.key.rawValue, $0.value) }),
            forKey: .widths
        )
    }
}

public extension ResultsTableLayout {
    static let defaultsKey = "ols.table.layout"

    /// Loads the saved layout. Before 0.2.0 only column visibility was a deliberate choice, so
    /// that is carried over; old widths were often written by autosizing and are left behind.
    static func load(from defaults: UserDefaults) -> ResultsTableLayout {
        if let data = defaults.data(forKey: defaultsKey),
           let saved = try? JSONDecoder().decode(ResultsTableLayout.self, from: data) {
            return saved
        }
        var layout = ResultsTableLayout.standard
        if let mac = defaults.object(forKey: "ols.column.visible.mac") as? Bool { layout.setVisible(.mac, mac) }
        if let vendor = defaults.object(forKey: "ols.column.visible.vendor") as? Bool { layout.setVisible(.vendor, vendor) }
        return layout
    }

    func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}
