import XCTest
@testable import OpenLANScannerCore

final class DisplayLabelTests: XCTestCase {
    func testLatencyAndEvidenceUseReadableLabels() {
        XCTAssertEqual(HostRecord.LatencyKind.tcpProbe.displayLabel, "TCP connection")
        XCTAssertEqual(HostRecord.LatencyKind.icmp.displayLabel, "ICMP echo")
        XCTAssertEqual(DiscoveryEvidence.Kind.tcpOpen.displayLabel, "Open TCP port")
        XCTAssertEqual(DiscoveryEvidence.Kind.tcpRefused.displayLabel, "TCP connection refused")

        let host = HostRecord(
            ip: IPv4Address(string: "203.0.113.9")!,
            status: .online,
            responseTimeMs: 12,
            latencyKind: .tcpProbe
        )
        XCTAssertTrue(host.responseSummary.contains("TCP connection"))
        XCTAssertFalse(host.responseSummary.contains("tcpProbe"))
    }

    func testReachabilityLabelsStayUserFacing() {
        XCTAssertEqual(HostReachability.allCases.map(\.displayLabel), ["Unknown", "Online", "Offline", "Scanning"])
        XCTAssertEqual(ScanResponse.responded.displayLabel, "Responded")
        XCTAssertEqual(ScanResponse.noResponse.displayLabel, "No response")
    }

    func testDisplayNamePrefersFriendlyHostnameOverIP() {
        let host = HostRecord(
            ip: IPv4Address(string: "203.0.113.9")!,
            status: .online,
            hostname: "studio-mac.local."
        )
        XCTAssertEqual(host.displayName, "studio-mac")
        XCTAssertNil(HostNaming.cleaned("203.0.113.9"))
        XCTAssertEqual(HostNaming.friendlyDisplayName("printer.local"), "printer")
    }
}
