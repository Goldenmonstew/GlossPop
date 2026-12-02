import Foundation
import XCTest
@testable import GlossPop

final class BYOKTransportTests: XCTestCase {
    func testExpectedBehaviourHTTPSEndpointsAreSecure() {
        XCTAssertEqual(BYOKConfig.transport("https://api.openai.com"), .secure)
        XCTAssertEqual(BYOKConfig.transport("api.openai.com/v1"), .secure)   // scheme-less → https
        XCTAssertEqual(BYOKConfig.transport("https://192.168.1.20:8443"), .secure)
    }

    func testExpectedBehaviourPlainHTTPLoopbackIsFine() {
        XCTAssertEqual(BYOKConfig.transport("http://localhost:11434"), .loopback)
        XCTAssertEqual(BYOKConfig.transport("http://127.0.0.1:1234/v1"), .loopback)
        XCTAssertEqual(BYOKConfig.transport("http://[::1]:8000"), .loopback)
    }

    func testExpectedBehaviourPlainHTTPToANamedHostIsBlocked() {
        XCTAssertEqual(
            BYOKConfig.transport("http://relay.example.com/v1"),
            .cleartextBlocked(host: "relay.example.com")
        )
        XCTAssertEqual(
            BYOKConfig.transport("http://Relay.Example.com:8080"),
            .cleartextBlocked(host: "Relay.Example.com")
        )
        XCTAssertEqual(
            BYOKConfig.transport("http://relay.example.com."),
            .cleartextBlocked(host: "relay.example.com.")
        )
    }

    /// Plain http destinations the default ATS policy allows (measured): the key and text are exposed.
    private let exposedCases: [(base: String, host: String)] = [
        ("http://127.0.0.2", "127.0.0.2"),
        ("http://10.255.255.1", "10.255.255.1"),
        ("http://172.16.0.1", "172.16.0.1"),
        ("http://172.31.255.254", "172.31.255.254"),
        ("http://192.168.254.254", "192.168.254.254"),
        ("http://169.254.1.1", "169.254.1.1"),
        ("http://192.168.1.20:8080", "192.168.1.20"),
        ("http://[fd00::1]", "fd00::1"),
        ("http://[fe80::1]:8080", "fe80::1"),
        ("http://gpu-box:8000", "gpu-box"),
        ("http://studio.local:1234", "studio.local"),
        ("http://Studio.LOCAL", "Studio.LOCAL"),
    ]

    /// Plain http destinations the default ATS policy refuses (measured): every request fails.
    private let blockedCases: [(base: String, host: String)] = [
        ("http://1.1.1.1", "1.1.1.1"),
        ("http://8.8.8.8", "8.8.8.8"),
        ("http://172.32.0.1", "172.32.0.1"),
        ("http://100.64.0.1", "100.64.0.1"),
        ("http://192.0.2.1", "192.0.2.1"),
        ("http://0.0.0.0", "0.0.0.0"),
        ("http://203.0.113.7:3000", "203.0.113.7"),
        ("http://[2001:db8::1]", "2001:db8::1"),
        ("http://example.com", "example.com"),
        ("http://host.internal", "host.internal"),
        ("http://foo.localhost", "foo.localhost"),
        ("http://relay.example.com/v1", "relay.example.com"),
        ("http://Relay.Example.com:8080", "Relay.Example.com"),
        ("http://relay.example.com.", "relay.example.com."),
    ]

    func testExpectedBehaviourPlainHTTPIsExposedOnlyWhereTheSystemAllowsIt() {
        for (base, host) in exposedCases {
            XCTAssertEqual(BYOKConfig.transport(base), .cleartextExposed(host: host), base)
        }
    }

    func testExpectedBehaviourPlainHTTPIsBlockedWhereTheSystemRefusesIt() {
        for (base, host) in blockedCases {
            XCTAssertEqual(BYOKConfig.transport(base), .cleartextBlocked(host: host), base)
        }
    }

    func testExpectedBehaviourLoopbackAndLocalStayNarrowForOtherLoopbackAddresses() {
        XCTAssertFalse(BYOKConfig.isLocal("http://127.0.0.2"))
        XCTAssertNotEqual(BYOKConfig.transport("http://127.0.0.2"), .loopback)
        XCTAssertFalse(BYOKConfig.isLocal("http://foo.localhost"))
    }

    func testExpectedBehaviourCleartextPermittedAddressRangeBoundaries() {
        for address in ["127.255.255.255", "10.0.0.0", "172.16.0.0", "172.31.255.255", "192.168.0.0",
                        "169.254.0.0", "::1", "fc00::", "fdff:ffff::1", "fe80::", "febf::1"] {
            XCTAssertTrue(BYOKConfig.isCleartextPermittedAddress(address), address)
        }
        for address in ["126.255.255.255", "11.0.0.0", "172.15.255.255", "172.32.0.0", "192.167.255.255",
                        "192.169.0.0", "169.253.255.255", "169.255.0.0", "100.127.255.255", "::",
                        "::2", "fbff::1", "fe00::1", "fec0::1", "2001:db8::1", "example.com"] {
            XCTAssertFalse(BYOKConfig.isCleartextPermittedAddress(address), address)
        }
    }

    func testExpectedBehaviourInvalidEndpointHasNoTransport() {
        XCTAssertNil(BYOKConfig.transport(""))
        XCTAssertNil(BYOKConfig.transport("ftp://example.com"))
    }

    func testExpectedBehaviourIPAddressLiteralDetection() {
        XCTAssertTrue(BYOKConfig.isIPAddressLiteral("10.0.0.5"))
        XCTAssertTrue(BYOKConfig.isIPAddressLiteral("::1"))
        XCTAssertTrue(BYOKConfig.isIPAddressLiteral("[2001:db8::1]"))
        XCTAssertTrue(BYOKConfig.isIPAddressLiteral("fe80::1%en0"))
        XCTAssertFalse(BYOKConfig.isIPAddressLiteral("1.2.3.example.com"))
        XCTAssertFalse(BYOKConfig.isIPAddressLiteral("300.1.1.1"))
        XCTAssertFalse(BYOKConfig.isIPAddressLiteral("example.com"))
        XCTAssertFalse(BYOKConfig.isIPAddressLiteral(""))
    }

    // MARK: - Transport error description

    func testExpectedBehaviourATSRefusalGetsAnActionableMessage() {
        let error = URLError(.appTransportSecurityRequiresSecureConnection)
        let message = TransportErrorDescription.message(for: error)

        XCTAssertTrue(TransportErrorDescription.isAppTransportSecurityRefusal(error))
        XCTAssertNotEqual(message, error.localizedDescription)
        XCTAssertTrue(message.contains("https://"))
        XCTAssertEqual(
            message,
            String(localized: "macOS blocked the unencrypted http:// connection — use https:// instead.")
        )
    }

    func testExpectedBehaviourATSRefusalAsNSErrorIsRecognised() {
        let error = NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorAppTransportSecurityRequiresSecureConnection
        )
        XCTAssertTrue(TransportErrorDescription.isAppTransportSecurityRefusal(error))
        XCTAssertTrue(TransportErrorDescription.message(for: error).contains("https://"))
    }

    func testExpectedBehaviourOtherErrorsKeepTheirOwnDescription() {
        let timeout = URLError(.timedOut)
        XCTAssertFalse(TransportErrorDescription.isAppTransportSecurityRefusal(timeout))
        XCTAssertEqual(TransportErrorDescription.message(for: timeout), timeout.localizedDescription)

        let custom = RefineError.message("Invalid endpoint URL")
        XCTAssertEqual(TransportErrorDescription.message(for: custom), custom.localizedDescription)
    }
}
