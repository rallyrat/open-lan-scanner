import AppKit
import SwiftUI
import XCTest
@testable import OpenLANScanner
@testable import OpenLANScannerCore

/// Drives the real NSTableView in an off-screen window with fictional rows.
@MainActor
final class ResultsTableTests: XCTestCase {
    private struct Harness: View {
        let model: ScanSessionViewModel
        var body: some View { ResultsTableView(hosts: model.filteredHosts, model: model) }
    }

    private var model: ScanSessionViewModel!
    private var window: NSWindow!
    private var table: ResultsNSTableView!

    override func setUp() async throws {
        model = DemoScreenshotCatalog.makeModel()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 400),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Harness(model: model))
        try await settle()
        table = try XCTUnwrap(find(ResultsNSTableView.self, in: window.contentView))
    }

    override func tearDown() async throws {
        window.close()
        window = nil
        table = nil
        model = nil
    }

    private func settle() async throws {
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    private func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        if let match = view as? T { return match }
        return view.subviews.lazy.compactMap { self.find(type, in: $0) }.first
    }

    private func findAll<T: NSView>(_ type: T.Type, in view: NSView?) -> [T] {
        guard let view else { return [] }
        return (view as? T).map { [$0] } ?? view.subviews.flatMap { findAll(type, in: $0) }
    }

    private func column(_ column: ResultsTableLayout.Column) -> Int {
        table.column(withIdentifier: NSUserInterfaceItemIdentifier(column.rawValue))
    }

    private func text(_ id: ResultsTableLayout.Column, row: Int) -> String? {
        (table.view(atColumn: column(id), row: row, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue
    }

    private func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = []) throws {
        table.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        )))
    }

    func testColumnsFillTheWindowAndResponseLinesUpWithItsHeader() async throws {
        let clip = try XCTUnwrap(table.enclosingScrollView?.contentView)
        let last = table.rect(ofColumn: column(.latency))
        XCTAssertEqual(last.maxX, clip.bounds.width, accuracy: 24)
        XCTAssertEqual(table.tableColumns[column(.latency)].headerCell.alignment, .right)
        let cell = table.view(atColumn: column(.latency), row: 1, makeIfNecessary: true) as? NSTableCellView
        XCTAssertEqual(cell?.textField?.alignment, .right)

        let before = table.tableColumns[column(.hostname)].width
        window.setContentSize(NSSize(width: 1600, height: 400))
        try await settle()
        XCTAssertGreaterThan(table.tableColumns[column(.hostname)].width, before)
        XCTAssertEqual(table.tableColumns[column(.latency)].width, ResultsTableLayout.Column.latency.defaultWidth)
    }

    func testHeaderSortChangesOrderAndKeepsSelection() async throws {
        table.sortDescriptors = [NSSortDescriptor(key: "ip", ascending: false)]
        for _ in 0..<50 where text(.ip, row: 0) != "203.0.113.200" { try await settle() }
        XCTAssertEqual(model.sortColumn, "ip")
        XCTAssertEqual(text(.ip, row: 0), "203.0.113.200")
        XCTAssertEqual(text(.ip, row: table.selectedRow), "203.0.113.20")
    }

    func testArrowKeysAndSelectAllDriveTheModel() async throws {
        window.makeFirstResponder(table)
        table.selectRowIndexes([0], byExtendingSelection: false)
        try key(125, "\u{F701}", [.function, .numericPad])
        try await settle()
        XCTAssertEqual(table.selectedRow, 1)
        XCTAssertEqual(model.selectedHost?.ip.dotted, text(.ip, row: 1))
        table.selectAll(nil)
        try await settle()
        XCTAssertEqual(model.selectedHosts.count, model.hosts.count)
    }

    func testFilteringOutSelectedRowClearsHighlightAndInspector() async throws {
        model.filter.searchText = "printer"
        try await settle()
        XCTAssertEqual(table.numberOfRows, 1)
        XCTAssertEqual(table.selectedRow, -1)
        XCTAssertNil(model.selectedHost)
        model.clearFilters()
        try await settle()
        XCTAssertEqual(text(.ip, row: table.selectedRow), "203.0.113.20")
    }

    func testColumnChooserHidesShowsAndRestores() async throws {
        let menu = try XCTUnwrap(table.headerView?.menu)
        menu.delegate?.menuNeedsUpdate?(menu)
        XCTAssertFalse(try XCTUnwrap(menu.item(withTitle: "Name")).isEnabled)
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Vendor"))
        try await settle()
        XCTAssertTrue(table.tableColumns[column(.vendor)].isHidden)
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Restore Default Columns"))
        try await settle()
        XCTAssertFalse(table.tableColumns[column(.vendor)].isHidden)
    }

    func testReorderedColumnsPersist() async throws {
        table.moveColumn(column(.status), toColumn: 0)
        try await settle()
        XCTAssertEqual(model.tableLayout.order.first, .status)
    }

    func testScanUpdatesDoNotPullTheScrollPositionBack() async throws {
        window.setContentSize(NSSize(width: 1200, height: 160))
        model.loadDemoResults((1...200).map {
            HostRecord(ip: IPv4Address(string: "203.0.113.\($0)")!, status: .online)
        })
        model.select(ip: "203.0.113.1")
        try await settle()
        table.scrollRowToVisible(150)
        let offset = table.visibleRect.minY
        XCTAssertGreaterThan(offset, 1000)
        model.hosts[0].hostname = "changed.example"
        model.hosts.append(HostRecord(ip: IPv4Address(string: "203.0.113.254")!, status: .online))
        try await settle()
        XCTAssertEqual(table.visibleRect.minY, offset, accuracy: 1)
    }

    func testCopyIsAvailableOnlyWithASelection() {
        let item = NSMenuItem(title: "Copy", action: #selector(ResultsNSTableView.copy(_:)), keyEquivalent: "c")
        XCTAssertTrue(table.validateUserInterfaceItem(item))
        table.deselectAll(nil)
        XCTAssertFalse(table.validateUserInterfaceItem(item))
    }

    func testAccessibilityDescribesMissingValuesAndFavorites() async throws {
        XCTAssertEqual(table.accessibilityLabel(), "Scan results")
        model.hosts.append(HostRecord(ip: IPv4Address(string: "203.0.113.201")!))
        try await settle()
        let silent = try XCTUnwrap((0..<model.hosts.count).first { text(.ip, row: $0) == "203.0.113.201" })
        let mac = table.view(atColumn: column(.mac), row: silent, makeIfNecessary: true) as? NSTableCellView
        XCTAssertEqual(mac?.textField?.accessibilityLabel(), "MAC Address not available")
        XCTAssertEqual(text(.status, row: silent), "Unknown")
        let name = table.view(atColumn: column(.hostname), row: table.selectedRow, makeIfNecessary: true)
        let star = findAll(NSImageView.self, in: name).first { $0.image?.accessibilityDescription == "Favorite" }
        XCTAssertEqual(star?.isHidden, false)
    }
}
