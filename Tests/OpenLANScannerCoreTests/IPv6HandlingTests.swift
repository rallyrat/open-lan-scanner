import Foundation
import Network
import XCTest
@testable import OpenLANScannerCore

/// Fixtures are loopback listeners and documentation addresses (RFC 5737, RFC 3849). Nothing leaves this Mac.
final class IPv6HandlingTests: XCTestCase {
    private var listener: NWListener!

    override func tearDown() {
        listener?.cancel()
        listener = nil
    }

    /// A dual-stack listener on lo0, like a device that is reachable over both IPv4 and IPv6.
    private func startDualStackListener() async throws -> NWEndpoint.Port {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { $0.start(queue: .global()) }
        let ready = expectation(description: "listening")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.start(queue: .global())
        await fulfillment(of: [ready], timeout: 5)
        return try XCTUnwrap(listener.port)
    }

    // MARK: Original bug

    /// "localhost" has both ::1 and 127.0.0.1, and macOS prefers IPv6. The device used to be dropped.
    func testDualStackBonjourDeviceResolvesToItsIPv4Address() async throws {
        let port = try await startDualStackListener()
        let hit = await SystemBonjourBrowser.resolveService(
            endpoint: .hostPort(host: "localhost", port: port), serviceType: "_http._tcp", timeoutMs: 3_000
        )
        XCTAssertEqual(hit?.ip.dotted, "127.0.0.1")
    }

    /// An IPv6-only peer must never be reported under any IPv4 address, in particular not this Mac's own.
    func testIPv6OnlyBonjourDeviceIsNotGivenAnotherAddress() async throws {
        let port = try await startDualStackListener()
        let hit = await SystemBonjourBrowser.resolveService(
            endpoint: .hostPort(host: "::1", port: port), serviceType: "_http._tcp", timeoutMs: 500
        )
        XCTAssertNil(hit)
    }

    func testMappedAddressIsReadAsIPv4() throws {
        let mapped = try XCTUnwrap(Network.IPv6Address("::ffff:203.0.113.7"))
        XCTAssertEqual(SystemBonjourBrowser.ipv4(fromHost: .ipv6(mapped))?.dotted, "203.0.113.7")
        let native = try XCTUnwrap(Network.IPv6Address("2001:db8::7"))
        XCTAssertNil(SystemBonjourBrowser.ipv4(fromHost: .ipv6(native)))
    }

    /// macOS can refuse to browse a service type that Info.plist does not declare.
    func testEveryBrowsedServiceTypeIsDeclared() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("App/Info.plist"))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        let declared = try XCTUnwrap(plist?["NSBonjourServices"] as? [String])
        XCTAssertEqual(Set(declared), Set(SystemBonjourBrowser().serviceTypes))
    }

    func testLinkLocalAddressesDoNotCountAsAnIPv6Network() {
        XCTAssertTrue(SystemInterfaceEnumerator.isRoutableIPv6(firstByte: 0x20))
        XCTAssertTrue(SystemInterfaceEnumerator.isRoutableIPv6(firstByte: 0xFD))
        XCTAssertFalse(SystemInterfaceEnumerator.isRoutableIPv6(firstByte: 0xFE))
        XCTAssertFalse(SystemInterfaceEnumerator.isRoutableIPv6(firstByte: 0xFF))
        XCTAssertFalse(SystemInterfaceEnumerator.isRoutableIPv6(firstByte: 0x00))
    }

    // MARK: Input

    func testIPv6InputIsNamedAsUnsupported() {
        for text in [
            "::1", "fe80::1", "fe80::1%en0", "[2001:db8::1]", "2001:db8::/64", "2001:db8::1-2001:db8::9",
            "2001:0db8:0000:0000:0000:0000:0000:0001", "::ffff:203.0.113.7", "203.0.113.1, 2001:db8::1"
        ] {
            XCTAssertThrowsError(try AddressRangeParser.parse(text), text) { error in
                guard case AddressParseError.ipv6Unsupported = error else { return XCTFail("\(text): \(error)") }
                XCTAssertTrue(error.localizedDescription.contains("IPv6"), text)
            }
        }
    }

    func testOtherInvalidInputIsNotCalledIPv6() {
        for text in ["02:00:00:11:22:33", "203.0.113.1:80", "printer", "1::2::3", "203.0.113.1/33", ":"] {
            XCTAssertThrowsError(try AddressRangeParser.parse(text), text) { error in
                if case AddressParseError.ipv6Unsupported = error { XCTFail("\(text) is not IPv6") }
            }
        }
    }

    func testIPv4OctetsMustBePlainDigits() {
        for text in ["+1.2.3.4", "1.2.3.+4", "1.2.3.0004", "1.2.3.-4", "1.2.3", "1.2.3.256", "1.2.3.٤"] {
            XCTAssertNil(IPv4Address(string: text), text)
        }
        XCTAssertEqual(IPv4Address(string: " 203.0.113.007 ")?.dotted, "203.0.113.7")
    }

    // MARK: Names, search, favorites, history, export

    func testIPv6LiteralIsNotUsedAsAName() {
        XCTAssertNil(HostNaming.cleaned("fe80::1%en0"))
        XCTAssertNil(HostNaming.cleaned("2001:db8::1."))
        XCTAssertEqual(HostNaming.cleaned("cafe.example"), "cafe.example")
        XCTAssertEqual(HostNaming.cleaned("Studio: Printer"), "Studio: Printer")
    }

    func testIPv6SearchMatchesNothingAndSaysSo() {
        let host = HostRecord(ip: IPv4Address(string: "203.0.113.1")!, macAddress: "FE:80:00:11:22:33")
        for query in ["fe80::1", "2001:db8::1", "::1"] {
            let filter = HostFilter(searchText: query)
            XCTAssertTrue(filter.apply(to: [host]).isEmpty, query)
            XCTAssertTrue(filter.searchesForIPv6, query)
        }
        XCTAssertFalse(HostFilter(searchText: "fe:80").searchesForIPv6)
        XCTAssertEqual(HostFilter(searchText: "fe:80").apply(to: [host]).count, 1)
    }

    func testFavoritesImportAcceptsTextAddressesAndExplainsIPv6() throws {
        func favorites(_ ip: String) -> Data {
            Data(#"[{"ip":\#(ip),"customName":"NAS","notes":"","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z"}]"#.utf8)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode([FavoriteDevice].self, from: favorites(#""203.0.113.7""#))[0].ip.dotted, "203.0.113.7")
        XCTAssertEqual(try decoder.decode([FavoriteDevice].self, from: favorites(#"{"rawValue":3405803783}"#))[0].ip.dotted, "203.0.113.7")
        XCTAssertThrowsError(try decoder.decode([FavoriteDevice].self, from: favorites(#""2001:db8::1""#))) { error in
            XCTAssertEqual(error as? AddressParseError, .ipv6Unsupported("2001:db8::1"))
        }
    }

    /// Saved favorites, history, and JSON exports must stay readable by earlier versions.
    func testStoredAddressFormatIsUnchanged() throws {
        let data = try JSONEncoder().encode(IPv4Address(string: "203.0.113.7")!)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"{"rawValue":3405803783}"#)
        XCTAssertEqual(try JSONDecoder().decode(IPv4Address.self, from: data).dotted, "203.0.113.7")
    }
}
