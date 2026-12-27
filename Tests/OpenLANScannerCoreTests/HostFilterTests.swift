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

    func testEveryCriterionAndTheirCombination() {
        var phone = HostRecord(ip: IPv4Address(string: "203.0.113.7")!, status: .online, hostname: "x-phone", macAddress: "06:00:00:00:00:01")
        phone.isFavorite = true
        let all = [router, quiet, phone]
        func ips(_ filter: HostFilter) -> [Int] { filter.apply(to: all).map { Int($0.ip.rawValue & 0xFF) } }
        XCTAssertEqual(ips(HostFilter(status: .online)), [1, 7])
        XCTAssertEqual(ips(HostFilter(status: .offline)), [])
        XCTAssertEqual(ips(HostFilter(responded: false)), [200])
        XCTAssertEqual(ips(HostFilter(hasHostname: true)), [1, 7])
        XCTAssertEqual(ips(HostFilter(hasHostname: false)), [200])
        XCTAssertEqual(ips(HostFilter(hasMAC: false)), [200])
        XCTAssertEqual(ips(HostFilter(vendor: "Acme Networks")), [1])
        XCTAssertEqual(ips(HostFilter(vendor: VendorName.privateAddress)), [7])
        XCTAssertEqual(ips(HostFilter(vendor: VendorName.unknown)), [200])
        XCTAssertEqual(ips(HostFilter(category: .smartphone)), [7])
        XCTAssertEqual(ips(HostFilter(searchText: "203", status: .online, favoritesOnly: true, vendor: "Acme Networks")), [1])
    }

    func testRemovingOneCriterionKeepsTheRest() {
        let filter = HostFilter(searchText: "nas", status: .offline, responded: false, hasMAC: true)
        XCTAssertEqual(filter.criteria.map(\.label), ["Offline", "No response", "Has MAC address"])
        XCTAssertEqual(filter.criteria[1].remaining, HostFilter(searchText: "nas", status: .offline, hasMAC: true))
        XCTAssertTrue(filter.accessibilityDescription.contains("nas"))
        XCTAssertEqual(HostFilter().accessibilityDescription, "All devices")
    }

    func testSavedFilterLeavesOutTheSearch() throws {
        let filter = HostFilter(
            searchText: "nas", status: .unknown, responded: true, favoritesOnly: true, vendor: "Acme",
            category: .nas, hasHostname: false, hasMAC: true
        )
        var expected = filter
        expected.searchText = ""
        XCTAssertEqual(try JSONDecoder().decode(HostFilter.self, from: JSONEncoder().encode(filter)), expected)
        XCTAssertEqual(try JSONDecoder().decode(HostFilter.self, from: Data("{}".utf8)), .showAll)
    }

    func testCountsAndSummary() {
        let counts = ResultCounts([router, quiet])
        XCTAssertEqual(counts.summary, "2 devices • 1 online • 1 unknown")
        XCTAssertEqual([counts.responded, counts.favorites, counts.withHostname, counts.withMAC], [1, 2, 1, 1])
        XCTAssertEqual(counts.vendors.map(\.value), ["Acme Networks", VendorName.unknown])
        XCTAssertEqual(ResultCounts([router]).summary, "1 device • 1 online")
        XCTAssertEqual(ResultCounts([]).summary, "No devices")
    }
}
