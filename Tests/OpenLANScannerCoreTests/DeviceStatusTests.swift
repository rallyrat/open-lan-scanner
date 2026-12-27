import XCTest
@testable import OpenLANScannerCore

/// Fixture scans of 203.0.113.0/24, `minutes` before the current one.
final class DeviceStatusTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)
    private let router = 1, nas = 20

    private func ip(_ last: Int) -> IPv4Address { IPv4Address(string: "203.0.113.\(last)")! }
    private func mac(_ last: Int) -> String { String(format: "00:11:32:00:00:%02X", last) }

    private func host(_ last: Int, mac address: String? = nil) -> HostRecord {
        HostRecord(ip: ip(last), status: .online, macAddress: address ?? mac(last), lastSeen: now)
    }

    private func past(_ minutes: Double, _ responders: [Int], target: String = "203.0.113.0/24", settings: String = "s") -> ScanSnapshot {
        ScanSnapshot(
            createdAt: now - minutes * 60, targetExpression: target, interfaceNote: nil, onlineCount: responders.count,
            probedCount: 254, preferencesSummary: settings,
            hosts: responders.map { ScanHostSnapshot(ip: ip($0), status: .online, macAddress: mac($0)) }
        )
    }

    private func classify(
        _ hosts: [HostRecord], _ history: [ScanSnapshot], target: String = "203.0.113.0/24", conclusive: Bool = true
    ) throws -> [HostRecord] {
        let scan = DeviceStatusClassifier.CurrentScan(
            finishedAt: now, addresses: Set(try AddressRangeParser.parse(target).addresses.map(\.rawValue)),
            preferencesSummary: "s", isConclusive: conclusive
        )
        return DeviceStatusClassifier(scan: scan, hosts: hosts, history: history).classify(hosts)
    }

    private func status(of last: Int, in hosts: [HostRecord]) -> HostReachability? { hosts.first { $0.ip == ip(last) }?.status }

    func testOfflineNeedsRepeatedSilence() throws {
        let one = try classify([host(router)], [past(60, [router, nas])])
        XCTAssertEqual(status(of: nas, in: one), .unknown)

        let two = try classify([host(router)], [past(30, [router]), past(60, [router, nas])])
        XCTAssertEqual(status(of: nas, in: two), .offline)
        let device = try XCTUnwrap(two.first { $0.ip == ip(nas) })
        XCTAssertEqual(device.response, .noResponse)
        XCTAssertEqual(device.lastResponse, now - 3600)
        XCTAssertTrue(device.statusExplanation?.contains("last 2 scans") ?? false)
    }

    func testTwoQuickScansAreNotEnough() throws {
        let hosts = try classify([host(router)], [past(5, [router]), past(60, [router, nas])])
        XCTAssertEqual(status(of: nas, in: hosts), .unknown)
    }

    func testNeighborTableEntryPreventsOffline() throws {
        let entry = HostRecord(ip: ip(nas), macAddress: mac(nas), evidence: [DiscoveryEvidence(kind: .neighborEntry, detail: "")], lastSeen: now)
        let hosts = try classify([host(router), entry], [past(30, [router]), past(60, [router, nas])])
        XCTAssertEqual(status(of: nas, in: hosts), .unknown)
        XCTAssertEqual(hosts.first { $0.ip == ip(nas) }?.lastSeen, now)
        XCTAssertEqual(hosts.first { $0.ip == ip(nas) }?.lastResponse, now - 3600)
    }

    func testAnotherNetworkWithTheSameAddressesIsIgnored() throws {
        let elsewhere = try classify([host(router, mac: "00:00:0C:00:00:99")], [past(30, [router]), past(60, [router, nas])])
        XCTAssertEqual(elsewhere.map(\.ip), [ip(router)], "devices from another network are not listed")
    }

    func testChangedSettingsAndUncheckedAddressesStayUnknown() throws {
        let changed = try classify([host(router)], [past(30, [router]), past(60, [router, nas], settings: "other")])
        XCTAssertEqual(status(of: nas, in: changed), .unknown)
        // A scan that left the address out says nothing about it.
        let partial = try classify([host(router)], [past(30, [router], target: "203.0.113.1-10"), past(60, [router, nas])])
        XCTAssertEqual(status(of: nas, in: partial), .unknown)
        let favorite = HostRecord(ip: ip(nas), macAddress: mac(nas), isFavorite: true, response: .pending)
        let outside = try classify([host(router), favorite], [past(60, [router, nas])], target: "203.0.113.1-10")
        XCTAssertEqual(outside.last?.response, .notChecked)
        XCTAssertEqual(outside.last?.status, .unknown)
    }

    func testStoppedOrBlockedScanConcludesNothing() throws {
        let history = [past(30, [router]), past(60, [router, nas])]
        let favorite = HostRecord(ip: ip(nas), macAddress: mac(nas), isFavorite: true, response: .pending)
        let hosts = try classify([host(router), favorite], history, conclusive: false)
        XCTAssertEqual(status(of: nas, in: hosts), .unknown)
        XCTAssertEqual(status(of: router, in: hosts), .online)
        XCTAssertEqual(hosts.count, 2)
    }

    func testNoAnswersAtAllBlamesTheConnection() throws {
        let favorite = HostRecord(ip: ip(nas), macAddress: mac(nas), isFavorite: true, response: .pending)
        let hosts = try classify([favorite], [past(30, [router]), past(60, [router, nas])])
        XCTAssertEqual(hosts.map(\.status), [.unknown])
        XCTAssertTrue(hosts[0].statusExplanation?.contains("No device answered") ?? false)
    }

    func testDeviceThatMovedIsNotListedTwice() throws {
        let hosts = try classify([host(router), host(77, mac: mac(nas))], [past(30, [router]), past(60, [router, nas])])
        XCTAssertNil(status(of: nas, in: hosts))
        XCTAssertEqual(hosts.count, 2)
    }

    func testDevicesFadeFromMemory() throws {
        let month = DeviceStatusClassifier.memory / 60
        XCTAssertEqual(try classify([host(router)], [past(30, [router]), past(month + 10, [router, nas])]).count, 1)
    }

    func testHistoryFromEarlierVersionsStillCounts() throws {
        let old = #"{"ip":"203.0.113.20","status":"online","services":[],"evidenceKinds":[]}"#
        let decoded = try JSONDecoder().decode(ScanHostSnapshot.self, from: Data(old.utf8))
        XCTAssertTrue(decoded.responded)
        XCTAssertNil(decoded.response)
    }

    func testAnswerIsNeverOverwrittenByWeakerEvidence() {
        var record = host(nas)
        record.merge(HostRecord(ip: ip(nas), evidence: [DiscoveryEvidence(kind: .neighborEntry, detail: "")]))
        XCTAssertEqual(record.status, .online)
        XCTAssertEqual(record.response, .responded)
    }

    func testLargeHistoryIsQuick() throws {
        let everyone = Array(1...254)
        let history = (1...200).map { past(Double($0) * 20, everyone) }
        let start = Date()
        XCTAssertEqual(try classify([host(router)], history).count, 254)
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }
}
