import XCTest
import Yams
@testable import ntfy_macos

final class UpdateCheckerTests: XCTestCase {
    // MARK: - Version Parsing

    func testParseVersionPlain() {
        XCTAssertEqual(UpdateChecker.parseVersion("1.2.6"), [1, 2, 6])
    }

    func testParseVersionWithPrefix() {
        XCTAssertEqual(UpdateChecker.parseVersion("v1.2.6"), [1, 2, 6])
    }

    func testParseVersionRejectsNonNumeric() {
        XCTAssertNil(UpdateChecker.parseVersion("dev"))
        XCTAssertNil(UpdateChecker.parseVersion("1.3.0-beta"))
        XCTAssertNil(UpdateChecker.parseVersion("1..2"))
        XCTAssertNil(UpdateChecker.parseVersion(""))
    }

    // MARK: - Version Comparison

    func testNewerPatchVersion() {
        XCTAssertTrue(UpdateChecker.isVersion("v1.2.7", newerThan: "1.2.6"))
    }

    func testNumericNotLexicographicComparison() {
        XCTAssertTrue(UpdateChecker.isVersion("v1.10.0", newerThan: "1.9.9"))
    }

    func testSameVersionIsNotNewer() {
        XCTAssertFalse(UpdateChecker.isVersion("v1.2.6", newerThan: "1.2.6"))
    }

    func testOlderVersionIsNotNewer() {
        XCTAssertFalse(UpdateChecker.isVersion("v1.2.5", newerThan: "1.2.6"))
    }

    func testMissingComponentsTreatedAsZero() {
        XCTAssertFalse(UpdateChecker.isVersion("v1.3", newerThan: "1.3.0"))
        XCTAssertTrue(UpdateChecker.isVersion("v1.3.1", newerThan: "1.3"))
    }

    func testUnparseableVersionsAreNeverNewer() {
        XCTAssertFalse(UpdateChecker.isVersion("v2.0.0", newerThan: "dev"))
        XCTAssertFalse(UpdateChecker.isVersion("garbage", newerThan: "1.2.6"))
    }

    // MARK: - Release Decoding

    func testDecodeGitHubRelease() throws {
        let json = """
        {"tag_name": "v1.2.7", "html_url": "https://github.com/laurentftech/ntfy-macos/releases/tag/v1.2.7", "draft": false}
        """
        let release = try JSONDecoder().decode(UpdateChecker.Release.self, from: Data(json.utf8))
        XCTAssertEqual(release.tagName, "v1.2.7")
        XCTAssertEqual(release.htmlUrl, "https://github.com/laurentftech/ntfy-macos/releases/tag/v1.2.7")
    }

    // MARK: - Config

    func testCheckForUpdatesDefaultsToTrue() throws {
        let yaml = """
        servers:
          - url: https://ntfy.sh
            topics:
              - name: alerts
        """
        let config = try YAMLDecoder().decode(AppConfig.self, from: yaml)
        XCTAssertNil(config.checkForUpdates)
        XCTAssertTrue(config.shouldCheckForUpdates)
    }

    func testCheckForUpdatesCanBeDisabled() throws {
        let yaml = """
        check_for_updates: false
        servers:
          - url: https://ntfy.sh
            topics:
              - name: alerts
        """
        let config = try YAMLDecoder().decode(AppConfig.self, from: yaml)
        XCTAssertFalse(config.shouldCheckForUpdates)
    }
}

/// Answers every request with a canned GitHub response and records the last request.
final class ReleaseStubURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _status = 200
    nonisolated(unsafe) private static var _body = Data()
    nonisolated(unsafe) private static var _lastRequest: URLRequest?

    static func stub(status: Int, body: String) {
        lock.lock(); defer { lock.unlock() }
        _status = status
        _body = Data(body.utf8)
        _lastRequest = nil
    }

    static var lastRequest: URLRequest? { lock.lock(); defer { lock.unlock() }; return _lastRequest }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self._lastRequest = request
        let status = Self._status
        let body = Self._body
        Self.lock.unlock()

        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
final class UpdateCheckerFetchTests: XCTestCase {
    private func checker() -> UpdateChecker {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReleaseStubURLProtocol.self]
        return UpdateChecker(session: URLSession(configuration: configuration), defaults: UserDefaults(suiteName: "UpdateCheckerFetchTests")!)
    }

    func testFetchLatestReleaseDecodesResponseAndSendsGitHubHeaders() async throws {
        ReleaseStubURLProtocol.stub(status: 200, body: #"{"tag_name": "v9.9.9", "html_url": "https://github.com/laurentftech/ntfy-macos/releases/tag/v9.9.9"}"#)

        let release = try await checker().fetchLatestRelease()
        XCTAssertEqual(release.tagName, "v9.9.9")

        let request = try XCTUnwrap(ReleaseStubURLProtocol.lastRequest)
        XCTAssertEqual(request.url, UpdateChecker.latestReleaseURL)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        XCTAssertTrue(request.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("ntfy-macos/") ?? false)
    }

    func testFetchLatestReleaseFailsOnHTTPError() async {
        ReleaseStubURLProtocol.stub(status: 403, body: #"{"message": "rate limited"}"#)
        do {
            _ = try await checker().fetchLatestRelease()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .badServerResponse)
        }
    }

    func testFetchLatestReleaseFailsOnMalformedBody() async {
        ReleaseStubURLProtocol.stub(status: 200, body: "not json")
        do {
            _ = try await checker().fetchLatestRelease()
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue(error is DecodingError)
        }
    }

    func testReleaseURLMustPointAtThisRepository() {
        let ok = "https://github.com/laurentftech/ntfy-macos/releases/tag/v1.0.0"
        XCTAssertEqual(UpdateChecker.safeReleaseURL(ok), ok)
        XCTAssertEqual(UpdateChecker.safeReleaseURL("https://evil.example.com/ntfy-macos"), UpdateChecker.releasePagePrefix + "latest")
    }
}
