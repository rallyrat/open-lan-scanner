import AppKit
import OpenLANScannerCore
import SwiftUI

struct ResultsTableView: NSViewRepresentable {
    typealias Column = ResultsTableLayout.Column

    /// Filtered rows. Sorting happens here.
    var hosts: [HostRecord]
    var model: ScanSessionViewModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView {
        let coordinator = context.coordinator
        let table = ResultsNSTableView()
        table.delegate = coordinator
        table.dataSource = coordinator
        table.allowsMultipleSelection = true
        table.allowsColumnResizing = true
        table.allowsColumnReordering = true
        table.usesAlternatingRowBackgroundColors = true
        // Widths come from ResultsTableLayout, which knows which columns should absorb space.
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.style = .inset
        table.target = coordinator
        table.doubleAction = #selector(Coordinator.doubleClicked(_:))
        table.onCopy = { [weak model] in model?.copySelectedRows() }
        table.setAccessibilityLabel("Scan results")

        let header = ResultsHeaderView()
        header.onResizeEnded = { [weak coordinator] in coordinator?.fitColumns() }
        table.headerView = header

        for column in model.tableLayout.order { table.addTableColumn(Coordinator.makeColumn(column)) }

        let rowMenu = NSMenu(title: "Device")
        rowMenu.delegate = coordinator
        table.menu = rowMenu
        let headerMenu = NSMenu(title: "Columns")
        headerMenu.delegate = coordinator
        header.menu = headerMenu

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.documentView = table
        coordinator.attach(table: table, scroll: scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(
            hosts: hosts,
            sortColumn: Column(rawValue: model.sortColumn) ?? .hostname,
            ascending: model.sortAscending,
            layout: model.tableLayout,
            compact: model.compactTableDensity,
            icons: model.iconAppearance,
            primary: model.selectedHostID,
            selected: model.selectedHostIDs
        )
    }

    static func sorted(_ hosts: [HostRecord], column: Column, ascending: Bool) -> [HostRecord] {
        // Named manufacturers come first; private, unknown, and missing ones follow in that order.
        func vendorOrder(_ label: String?) -> String {
            switch label {
            case nil: return "\u{10FFFF}3"
            case VendorName.unknown?: return "\u{10FFFF}2"
            case VendorName.privateAddress?: return "\u{10FFFF}1"
            case let label?: return label
            }
        }
        func order(_ lhs: HostRecord, _ rhs: HostRecord) -> ComparisonResult {
            func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
                a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
            }
            switch column {
            case .status: return compare(lhs.status.sortRank, rhs.status.sortRank)
            case .ip: return compare(lhs.ip, rhs.ip)
            case .hostname: return lhs.displayName.localizedStandardCompare(rhs.displayName)
            case .mac: return compare(lhs.macAddress ?? "", rhs.macAddress ?? "")
            case .vendor: return vendorOrder(lhs.vendorLabel).localizedCaseInsensitiveCompare(vendorOrder(rhs.vendorLabel))
            case .latency:
                return compare(lhs.responseTimeMs ?? .greatestFiniteMagnitude, rhs.responseTimeMs ?? .greatestFiniteMagnitude)
            case .services:
                return compare(lhs.services.map(\.name).joined(), rhs.services.map(\.name).joined())
            }
        }
        return hosts.sorted { lhs, rhs in
            switch order(lhs, rhs) {
            case .orderedAscending: return ascending
            case .orderedDescending: return !ascending
            case .orderedSame: return lhs.ip < rhs.ip
            }
        }
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource, NSMenuDelegate {
        private let model: ScanSessionViewModel
        private var input: [HostRecord] = []
        private(set) var rows: [HostRecord] = []
        private var appliedSort: NSSortDescriptor?
        private var layout: ResultsTableLayout?
        private var compact: Bool?
        private var icons = IconAppearance()
        private var lastPrimary: String?
        private var isApplying = false
        private weak var table: ResultsNSTableView?

        init(model: ScanSessionViewModel) {
            self.model = model
        }

        static func makeColumn(_ column: Column) -> NSTableColumn {
            let result = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
            result.title = column.title
            result.minWidth = column.minimumWidth
            result.maxWidth = ResultsTableLayout.maximumWidth
            result.resizingMask = .userResizingMask
            result.headerCell.alignment = column == .latency ? .right : .left
            result.sortDescriptorPrototype = NSSortDescriptor(key: column.rawValue, ascending: true)
            return result
        }

        func attach(table: ResultsNSTableView, scroll: NSScrollView) {
            self.table = table
            scroll.contentView.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(clipViewResized(_:)),
                name: NSView.frameDidChangeNotification, object: scroll.contentView
            )
        }

        @objc private func clipViewResized(_ notification: Notification) { fitColumns() }

        func update(
            hosts: [HostRecord], sortColumn: Column, ascending: Bool, layout newLayout: ResultsTableLayout,
            compact newCompact: Bool, icons newIcons: IconAppearance = IconAppearance(), primary: String?, selected: Set<String>
        ) {
            guard let table else { return }
            isApplying = true
            defer { isApplying = false }

            let descriptor = NSSortDescriptor(key: sortColumn.rawValue, ascending: ascending)
            if table.sortDescriptors.first != descriptor { table.sortDescriptors = [descriptor] }
            // Compared with the rows, not the table: a header click changes the table's descriptor first.
            let sortChanged = appliedSort != descriptor
            appliedSort = descriptor

            if compact != newCompact || icons != newIcons {
                compact = newCompact
                icons = newIcons
                table.rowHeight = newCompact ? OLSTheme.tableRowHeightCompact : OLSTheme.tableRowHeight
                table.reloadData()
            }
            if layout != newLayout {
                layout = newLayout
                apply(newLayout, to: table)
            }
            if sortChanged || input != hosts {
                let oldIDs = rows.map(\.id)
                input = hosts
                rows = ResultsTableView.sorted(hosts, column: sortColumn, ascending: ascending)
                if oldIDs == rows.map(\.id) {
                    // Same rows: refresh visible cells in place so scrolling stays smooth mid-scan.
                    let range = table.rows(in: table.visibleRect)
                    if let visible = Range(range) {
                        table.reloadData(
                            forRowIndexes: IndexSet(integersIn: visible),
                            columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns)
                        )
                    }
                } else {
                    table.reloadData()
                }
            }

            let ids = selected.isEmpty ? Set([primary].compactMap { $0 }) : selected
            let indexes = IndexSet(rows.indices.filter { ids.contains(rows[$0].id) })
            if table.selectedRowIndexes != indexes {
                table.selectRowIndexes(indexes, byExtendingSelection: false)
            }
            // Reveal a newly chosen device, but never pull the table back while someone scrolls.
            if primary != lastPrimary {
                lastPrimary = primary
                if let row = rows.firstIndex(where: { $0.id == primary }) { table.scrollRowToVisible(row) }
            }
        }

        // MARK: Layout

        private func apply(_ layout: ResultsTableLayout, to table: NSTableView) {
            for (target, column) in layout.order.enumerated() {
                let current = table.column(withIdentifier: NSUserInterfaceItemIdentifier(column.rawValue))
                guard current >= 0 else { continue }
                if current != target { table.moveColumn(current, toColumn: target) }
                table.tableColumns[target].isHidden = !layout.isVisible(column)
            }
            fitColumns()
        }

        func fitColumns() {
            guard let table, let layout, let clip = table.enclosingScrollView?.contentView, clip.bounds.width > 0,
                  (table.headerView?.resizedColumn ?? -1) < 0
            else { return }
            let visible = table.tableColumns.indices.filter { !table.tableColumns[$0].isHidden }
            guard let first = visible.first, let last = visible.last else { return }
            let wasApplying = isApplying
            isApplying = true
            defer { isApplying = wasApplying }

            // Insets and spacing that the table style adds around the columns themselves.
            let columnTotal = visible.reduce(0) { $0 + table.tableColumns[$1].width }
            let chrome = table.rect(ofColumn: last).maxX + table.rect(ofColumn: first).minX - columnTotal
            let widths = layout.fittedWidths(available: clip.bounds.width - chrome)
            for index in visible {
                let column = table.tableColumns[index]
                guard let id = Column(rawValue: column.identifier.rawValue), let width = widths[id],
                      column.width != width else { continue }
                column.width = width
            }
        }

        func tableViewColumnDidResize(_ notification: Notification) {
            guard !isApplying, let table, (table.headerView?.resizedColumn ?? -1) >= 0,
                  let column = notification.userInfo?["NSTableColumn"] as? NSTableColumn,
                  let id = Column(rawValue: column.identifier.rawValue)
            else { return }
            layout?.setUserWidth(column.width, for: id)
            if let layout { model.tableLayout = layout }
        }

        func tableViewColumnDidMove(_ notification: Notification) {
            guard !isApplying, let table else { return }
            layout?.setOrder(table.tableColumns.compactMap { Column(rawValue: $0.identifier.rawValue) })
            if let layout { model.tableLayout = layout }
        }

        // MARK: Rows and selection

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !isApplying, let descriptor = tableView.sortDescriptors.first, let key = descriptor.key else { return }
            model.sortColumn = key
            model.sortAscending = descriptor.ascending
        }

        func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
            tableColumn?.identifier.rawValue == Column.hostname.rawValue && rows.indices.contains(row)
                ? rows[row].displayName : nil
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard let table, !isApplying else { return }
            model.selectedHostIDs = Set(table.selectedRowIndexes.filter(rows.indices.contains).map { rows[$0].id })
            let primary = rows.indices.contains(table.selectedRow) ? rows[table.selectedRow].id : nil
            lastPrimary = primary
            model.selectedHostID = primary
        }

        @objc func doubleClicked(_ sender: Any?) {
            guard let table, rows.indices.contains(table.clickedRow) else { return }
            model.openPreferred(rows[table.clickedRow])
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard rows.indices.contains(row), let tableColumn,
                  let column = Column(rawValue: tableColumn.identifier.rawValue) else { return nil }
            let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil) as? ResultCellView
                ?? ResultCellView(column: column)
            cell.show(rows[row], compact: compact ?? false, icons: icons)
            return cell
        }

        // MARK: Menus

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            menu.autoenablesItems = false
            if menu === table?.headerView?.menu { buildColumnMenu(menu) } else { buildRowMenu(menu) }
        }

        private func buildColumnMenu(_ menu: NSMenu) {
            for column in Column.allCases {
                let item = ClosureMenuItem(column.title) { [model] in
                    model.tableLayout.setVisible(column, !model.tableLayout.isVisible(column))
                }
                item.state = model.tableLayout.isVisible(column) ? .on : .off
                item.isEnabled = column.canHide
                menu.addItem(item)
            }
            menu.addItem(.separator())
            menu.addItem(ClosureMenuItem("Restore Default Columns") { [model] in model.tableLayout = .standard })
        }

        private func buildRowMenu(_ menu: NSMenu) {
            guard let table, rows.indices.contains(table.clickedRow) else { return }
            let host = rows[table.clickedRow]
            // Right-clicking inside a multiple selection acts on all of it, like Finder.
            if !table.selectedRowIndexes.contains(table.clickedRow) {
                table.selectRowIndexes(IndexSet(integer: table.clickedRow), byExtendingSelection: false)
            }
            let count = table.selectedRowIndexes.count
            menu.addItem(ClosureMenuItem(count > 1 ? "Copy \(count) IP Addresses" : "Copy IP Address") { [model] in
                model.copySelectedIPs()
            })
            menu.addItem(ClosureMenuItem(count > 1 ? "Copy \(count) Rows" : "Copy Row") { [model] in
                model.copySelectedRows()
            })
            guard count == 1 else { return }

            menu.addItem(.separator())
            menu.addItem(ClosureMenuItem(host.isFavorite ? "Remove from Favorites" : "Add to Favorites") { [model] in
                model.toggleFavorite(host)
            })
            menu.addItem(ClosureMenuItem("Edit Name and Notes…") { [model] in model.favoriteBeingEdited = host })
            for group in [DeviceCommand.connections, DeviceCommand.tools] {
                menu.addItem(.separator())
                for command in group {
                    let item = ClosureMenuItem(command.title) { [model] in model.perform(command, on: host) }
                    item.image = NSImage(systemSymbolName: command.symbol, accessibilityDescription: nil)
                    item.isEnabled = command.isAvailable(for: host)
                    menu.addItem(item)
                }
            }
        }
    }
}

// MARK: - AppKit pieces

/// Stripes only real rows, and copies rows through the standard Edit > Copy command.
final class ResultsNSTableView: NSTableView {
    var onCopy: (() -> Void)?

    override func drawBackground(inClipRect clipRect: NSRect) {
        // Row views draw their own stripes. The default would continue them below the last row.
        backgroundColor.setFill()
        clipRect.fill()
    }

    @objc func copy(_ sender: Any?) { onCopy?() }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)) { return numberOfSelectedRows > 0 }
        return super.validateUserInterfaceItem(item)
    }
}

/// Reports when a column drag finishes so spare width can be redistributed once.
private final class ResultsHeaderView: NSTableHeaderView {
    var onResizeEnded: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event) // Returns when tracking ends.
        onResizeEnded?()
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func run() { handler() }
}

private extension HostReachability {
    var sortRank: Int {
        switch self {
        case .online: return 0
        case .scanning: return 1
        case .unknown: return 2
        case .offline: return 3
        }
    }
}

/// One table cell: text, with a leading icon and, for favorites, a trailing star.
private final class ResultCellView: NSTableCellView {
    private let column: ResultsTableLayout.Column
    private let label = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let star = NSImageView()
    private var logo: VendorMark?
    private var icons = IconAppearance()
    private static let logoSize = NSSize(width: 26, height: 16)
    private var normalColor: NSColor = .labelColor
    private var iconColor: NSColor = .secondaryLabelColor

    init(column: ResultsTableLayout.Column) {
        self.column = column
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(column.rawValue)
        label.lineBreakMode = column == .mac || column == .ip ? .byTruncatingMiddle : .byTruncatingTail
        label.alignment = column == .latency ? .right : .left
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        textField = label

        icon.setAccessibilityElement(false)
        icon.imageScaling = .scaleNone
        star.contentTintColor = .secondaryLabelColor
        let views: [NSView]
        switch column {
        case .status: views = [icon, label]
        case .vendor: views = [icon, label]
        case .hostname: views = [icon, label, star]
        default: views = [label]
        }
        // One width for every icon keeps the names in line.
        if column != .status, views.contains(icon) {
            icon.widthAnchor.constraint(equalToConstant: column == .vendor ? Self.logoSize.width : 20).isActive = true
        }
        let stack = NSStackView(views: views)
        stack.spacing = 5
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            // Right-aligned text fills the cell; other content hugs the leading edge.
            column == .latency
                ? stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2)
                : stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2)
        ])
        if column == .latency { label.setContentHuggingPriority(.init(1), for: .horizontal) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    func show(_ host: HostRecord, compact: Bool, icons: IconAppearance) {
        self.icons = icons
        let size = compact ? OLSTheme.tableFontSizeCompact : OLSTheme.tableFontSize
        let numeric = [.ip, .mac, .latency].contains(column)
        label.font = numeric
            ? .monospacedDigitSystemFont(ofSize: size, weight: .regular)
            : .systemFont(ofSize: size, weight: column == .hostname ? .medium : .regular)

        let value = text(for: host)
        label.stringValue = value ?? "—"
        toolTip = switch column {
        case .latency: value == nil ? nil : host.responseSummary
        case .status: host.statusExplanation ?? value
        case .vendor: VendorName.explanation(vendor: host.vendor, macAddress: host.macAddress)
        default: value
        }
        label.setAccessibilityLabel(value == nil ? "\(column.title) not available" : nil)
        normalColor = value == nil ? .secondaryLabelColor : .labelColor

        let symbols = NSImage.SymbolConfiguration(pointSize: size - 1, weight: .medium)
        switch column {
        case .status:
            normalColor = switch host.status {
            case .online: OLSTheme.statusRespondedNSColor
            case .offline: NSColor(OLSTheme.warning)
            case .unknown, .scanning: .secondaryLabelColor
            }
            iconColor = normalColor
            icon.image = NSImage(systemSymbolName: OLSTheme.statusSymbol(host.status), accessibilityDescription: nil)?
                .withSymbolConfiguration(symbols)
        case .hostname:
            iconColor = .secondaryLabelColor
            icon.isHidden = !icons.showDeviceTypes
            let assessment = host.categoryAssessment
            icon.toolTip = assessment.category.label
            icon.image = NSImage(systemSymbolName: host.categorySymbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(symbols)
            if icons.showDeviceTypes, assessment.category != .unknown {
                label.setAccessibilityLabel("\(host.displayName), \(assessment.category.label)")
            }
            star.isHidden = !host.isFavorite
            star.image = NSImage(systemSymbolName: "star.fill", accessibilityDescription: "Favorite")?
                .withSymbolConfiguration(symbols)
        case .vendor:
            logo = VendorMark(host)
            iconColor = .secondaryLabelColor
            icon.isHidden = !icons.showLogos || logo == nil
            if host.vendor == nil { normalColor = .secondaryLabelColor }
        default:
            break
        }
        applyColors()
    }

    private func applyColors() {
        let emphasized = backgroundStyle == .emphasized
        label.textColor = emphasized ? .alternateSelectedControlTextColor : normalColor
        icon.contentTintColor = emphasized ? .alternateSelectedControlTextColor : iconColor
        star.contentTintColor = icon.contentTintColor
        if column == .vendor, !icon.isHidden {
            // Brand colors clash with the selection color, so a selected row uses the plain version.
            var style = icons
            if emphasized { style.monochrome = true }
            icon.image = logo?.image(fitting: Self.logoSize, appearance: style)
        }
    }

    private func text(for host: HostRecord) -> String? {
        switch column {
        case .hostname: return host.displayName
        case .ip: return host.ip.dotted
        case .mac: return host.macAddress
        case .status: return host.status.displayLabel
        case .services: return host.services.isEmpty ? nil : host.services.map { $0.name.uppercased() }.joined(separator: ", ")
        case .latency: return host.responseTimeMs.map { String(format: "%.0f ms", $0) }
        case .vendor: return host.vendorLabel
        }
    }
}
