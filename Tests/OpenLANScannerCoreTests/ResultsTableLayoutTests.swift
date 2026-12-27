import XCTest
@testable import OpenLANScannerCore

final class ResultsTableLayoutTests: XCTestCase {
    func testSpareWidthGoesToNameAndServices() {
        let layout = ResultsTableLayout.standard
        let widths = layout.fittedWidths(available: 1600)
        XCTAssertEqual(widths.values.reduce(0, +), 1600, accuracy: 2)
        XCTAssertGreaterThan(widths[.hostname]!, 300)
        XCTAssertGreaterThan(widths[.services]!, 300)
        XCTAssertEqual(widths[.latency], ResultsTableLayout.Column.latency.defaultWidth)
        XCTAssertEqual(widths[.vendor], ResultsTableLayout.Column.vendor.defaultWidth)
    }

    func testNarrowWindowNeverGoesBelowMinimums() {
        for (column, width) in ResultsTableLayout.standard.fittedWidths(available: 200) {
            XCTAssertGreaterThanOrEqual(width, column.minimumWidth)
        }
    }

    func testOtherColumnsShrinkBeforeOneIsCutOff() {
        // The default window with the inspector open leaves about this much for the columns.
        let widths = ResultsTableLayout.standard.fittedWidths(available: 730)
        XCTAssertLessThanOrEqual(widths.values.reduce(0, +), 730)
        for (column, width) in widths { XCTAssertGreaterThanOrEqual(width, column.minimumWidth) }
    }

    func testUserWidthIsKeptAndOtherFlexibleColumnFills() {
        var layout = ResultsTableLayout.standard
        layout.setUserWidth(260, for: .hostname)
        let widths = layout.fittedWidths(available: 1400)
        XCTAssertEqual(widths[.hostname], 260)
        XCTAssertGreaterThan(widths[.services]!, 350)
    }

    func testRoundTripAndHostileInput() throws {
        var layout = ResultsTableLayout.standard
        layout.setVisible(.vendor, false)
        layout.setVisible(.hostname, false)
        layout.setOrder([.ip, .hostname])
        layout.setUserWidth(5, for: .ip)
        XCTAssertTrue(layout.isVisible(.hostname))
        XCTAssertEqual(layout.order.count, ResultsTableLayout.Column.allCases.count)
        XCTAssertEqual(layout.userWidths[.ip], ResultsTableLayout.Column.ip.minimumWidth)
        XCTAssertEqual(try JSONDecoder().decode(ResultsTableLayout.self, from: JSONEncoder().encode(layout)), layout)

        let odd = Data(#"{"order":["ip","ip","gone"],"hidden":["hostname","mac"],"widths":{"ip":-4,"mac":99999}}"#.utf8)
        let decoded = try JSONDecoder().decode(ResultsTableLayout.self, from: odd)
        XCTAssertEqual(decoded.order.first, .ip)
        XCTAssertEqual(decoded.hidden, [.mac])
        XCTAssertTrue(decoded.userWidths.isEmpty)
    }

    func testMigratesVisibilityButNotAutosizedWidths() {
        let name = "ols-layout-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(false, forKey: "ols.column.visible.mac")
        defaults.set(true, forKey: "ols.column.visible.vendor")
        defaults.set(789.0, forKey: "ols.column.width.services")
        let layout = ResultsTableLayout.load(from: defaults)
        XCTAssertFalse(layout.isVisible(.mac))
        XCTAssertTrue(layout.isVisible(.vendor))
        XCTAssertTrue(layout.userWidths.isEmpty)
        layout.save(to: defaults)
        XCTAssertEqual(ResultsTableLayout.load(from: defaults), layout)
        XCTAssertEqual(defaults.double(forKey: "ols.column.width.services"), 789)
    }
}
