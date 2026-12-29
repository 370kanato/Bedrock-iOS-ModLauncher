import XCTest
@testable import BedrockModCore

final class BeModReleaseFeedClientTests: XCTestCase {
    func testRejectsNonHTTPSAndCredentialBearingEndpoints() {
        XCTAssertFalse(BeModReleaseFeedClient.isValidEndpoint(URL(string: "http://example.org/releases")!))
        XCTAssertFalse(BeModReleaseFeedClient.isValidEndpoint(URL(string: "https://user:pass@example.org/releases")!))
        XCTAssertFalse(BeModReleaseFeedClient.isValidEndpoint(URL(string: "https://example.org/releases#fragment")!))
        XCTAssertTrue(BeModReleaseFeedClient.isValidEndpoint(URL(string: "https://example.org/releases")!))
    }

    func testRejectsCrossOriginAndDowngradeRedirects() {
        let endpoint = URL(string: "https://updates.example.org/channel/stable")!
        XCTAssertFalse(BeModReleaseFeedClient.isSameSecureOrigin(
            endpoint, URL(string: "https://attacker.example/releases")!
        ))
        XCTAssertFalse(BeModReleaseFeedClient.isSameSecureOrigin(
            endpoint, URL(string: "http://updates.example.org/channel/stable")!
        ))
        XCTAssertFalse(BeModReleaseFeedClient.isSameSecureOrigin(
            endpoint, URL(string: "https://updates.example.org:8443/channel/stable")!
        ))
        XCTAssertTrue(BeModReleaseFeedClient.isSameSecureOrigin(
            endpoint, URL(string: "https://UPDATES.example.org/channel/stable")!
        ))
    }

    func testEnvelopeLimitIsBounded() {
        XCTAssertEqual(BeModReleaseFeedClient.maximumEnvelopeBytes, 2 * 1024 * 1024)
    }
}
