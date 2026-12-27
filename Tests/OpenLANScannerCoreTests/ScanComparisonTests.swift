import XCTest
@testable import OpenLANScannerCore

final class ScanComparisonTests: XCTestCase {
    private func host(_ ip: String, _ name: String? = nil, mac: String? = nil,
                      status: HostReachability = .online) -> ScanHostSnapshot {
        ScanHostSnapshot(ip: IPv4Address(string: ip)!, status: status, hostname: name, macAddress: mac)
    }

    private func scan(_ target: String, _ hosts: [ScanHostSnapshot], interface: String? = "en0",
                      probed: Int? = nil) -> ScanSnapshot {
        let count = (try? AddressRangeParser.parse(target).count) ?? 0
        return ScanSnapshot(targetExpression: target, interfaceNote: interface, onlineCount: hosts.count,
                            probedCount: probed ?? count, preferencesSummary: "same", hosts: hosts)
    }

    func testNewSilentAndRenamed() {
        let result = ScanHistory.compare(
            older: scan("203.0.113.0/24", [host("203.0.113.1", "gw"), host("203.0.113.2", "old.local")]),
            newer: scan("203.0.113.1-254", [host("203.0.113.2", "new"), host("203.0.113.3")])
        )
        XCTAssertEqual(result.scope, .identical)
        XCTAssertTrue(result.uncertainMatches.isEmpty)
        XCTAssertEqual(result.newlyObserved.map(\.ip.dotted), ["203.0.113.3"])
        XCTAssertEqual(result.previouslyObservedNoResponse.map(\.ip.dotted), ["203.0.113.1"])
        XCTAssertEqual(result.changedLabels.map(\.before), ["old"])
        XCTAssertEqual(result.changedLabels.map(\.after), ["new"])
    }

    func testNarrowerScanNeverImpliesRemoval() {
        let result = ScanHistory.compare(
            older: scan("203.0.113.0/24", [host("203.0.113.5"), host("203.0.113.90")]),
            newer: scan("203.0.113.1-10", [])
        )
        XCTAssertEqual(result.scope, .overlapping(sharedAddresses: 10))
        XCTAssertEqual(result.previouslyObservedNoResponse.map(\.ip.dotted), ["203.0.113.5"])
        XCTAssertEqual(result.outsideSharedRange.map(\.ip.dotted), ["203.0.113.90"])
        XCTAssertFalse(result.uncertainMatches.isEmpty)
    }

    func testDifferentHardwareAtSameIPIsAConflictNotARename() {
        let result = ScanHistory.compare(
            older: scan("203.0.113.0/24", [host("203.0.113.5", "a", mac: "02:00:00:00:00:01")]),
            newer: scan("203.0.113.0/24", [host("203.0.113.5", "b", mac: "02:00:00:00:00:02")])
        )
        XCTAssertEqual(result.identityConflicts.count, 1)
        XCTAssertTrue(result.changedLabels.isEmpty)
    }

    func testUniqueHardwareAddressLinksMoveButSharedOneDoesNot() {
        let mac = "02:00:00:00:00:01"
        let moved = ScanHistory.compare(
            older: scan("203.0.113.0/24", [host("203.0.113.5", mac: mac)]),
            newer: scan("203.0.113.0/24", [host("203.0.113.9", mac: "020000000001")])
        )
        XCTAssertEqual(moved.changedAddresses.count, 1)
        XCTAssertTrue(moved.newlyObserved.isEmpty)
        XCTAssertTrue(moved.previouslyObservedNoResponse.isEmpty)

        let shared = ScanHistory.compare(
            older: scan("203.0.113.0/24", [host("203.0.113.5", mac: mac)]),
            newer: scan("203.0.113.0/24", [host("203.0.113.9", mac: mac), host("203.0.113.10", mac: mac)])
        )
        XCTAssertTrue(shared.changedAddresses.isEmpty)
        XCTAssertEqual(shared.newlyObserved.count, 2)
    }

    func testFlagsInterfaceUnreadableRangeAndCountMismatch() {
        let result = ScanHistory.compare(
            older: scan("not a range", [host("203.0.113.5")]),
            newer: scan("203.0.113.0/24", [], interface: "en1", probed: 12)
        )
        XCTAssertEqual(result.scope, .unknown)
        XCTAssertEqual(result.uncertainMatches.count, 3)
    }

    func testFavoriteThatNeverRespondedIsNotReported() {
        let result = ScanHistory.compare(
            older: scan("203.0.113.0/24", [host("203.0.113.5", status: .unknown)]),
            newer: scan("203.0.113.0/24", [])
        )
        XCTAssertFalse(result.hasDifferences)
    }
}
