import XCTest
@testable import OpenLANScannerCore

final class HostFilterTests: XCTestCase {
    private let router = HostRecord(
        ip: IPv4Address(string: "203.0.113.1")!, status: .online, hostname: "Router",
        macAddress: "02:DE:00:11:22:33", vendor: "Acme Networks",
        services: [DiscoveredService(name: "SMB", port: 445)], isFavorite: true
    )
    private let quiet = HostRecord(
        ip: IPv4Address(string: "203.0.113.200")!, status: .unknown, isFavorite: true, customName: "Office Printer"
    )

    private func matches(_ query: String) -> Bool {
        !HostFilter(searchText: query).apply(to: [router]).isEmpty
    }

    func testWordsAreNeverReducedToHex() {
        for query in ["demo", "decoy", "office 22", "x02de", "de!", "00zz11"] {
            XCTAssertFalse(matches(query), query)
        }
    }

    func testMACVariants() {
        for query in ["02:de:00", "02-DE-00-11", "02de0011", "02DE00112233", "02de.0011", "02de.0011.2233",
                      "2:de:0:11", "11:22:33", "22:", ":22", "de:0", "2233"] {
            XCTAssertTrue(matches(query), query)
        }
        for query in ["02:de:01", "02ff", "02de.0012", "e0:01", "::", "-", "02:de:00:11:22:33:44:55"] {
            XCTAssertFalse(matches(query), query)
        }
    }

    func testIPv4TextIsNotAMACQuery() {
        XCTAssertNil(MACQuery("203.0.113"))
        XCTAssertNil(MACQuery("10.0"))
        XCTAssertTrue(matches("203.0.113"))
        XCTAssertFalse(matches("203.0.114"))
    }

    func testNamesVendorsAndServices() {
        XCTAssertTrue(matches("rout"))
        XCTAssertTrue(matches("  ACME "))
        XCTAssertTrue(matches("smb"))
        XCTAssertFalse(matches("https"))
        XCTAssertEqual(HostFilter(searchText: "printer").apply(to: [router, quiet]).map(\.ip), [quiet.ip])
    }

    func testShowAllIsLiteral() {
        XCTAssertFalse(HostFilter.showAll.isActive)
        XCTAssertEqual(HostFilter.showAll.apply(to: [quiet, router]).count, 2)
        XCTAssertFalse(HostFilter(searchText: "   ").isActive)
    }

    func testLabelsForEveryCombination() {
        XCTAssertEqual(HostFilter().label, "All devices")
        XCTAssertEqual(HostFilter(respondedOnly: true).label, "Responded only")
        XCTAssertEqual(HostFilter(favoritesOnly: true).label, "Favorites")
        XCTAssertEqual(HostFilter(respondedOnly: true, favoritesOnly: true).label, "Favorites that responded")
        XCTAssertTrue(HostFilter(searchText: "nas").accessibilityDescription.contains("nas"))
    }

    func testCountsSeparateVisibleFromResponded() {
        let counts = ResultCounts(all: [router, quiet], visible: [quiet])
        XCTAssertEqual(counts.summary, "Showing 1 of 2 · 1 responded")
        XCTAssertEqual(counts.hidden, 1)
    }
}
