// AtomNetworking
//
// Copyright (c) 2025 Alaska Airlines
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
// http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

@testable import AtomNetworking
import Foundation
import XCTest

// MARK: - FileCachePluginSharedFileTests

/// Files cached with the `.shared` policy, including files that only a signed in guest can download.
///
/// Every guest has a unique name, so a file's content shows whose request it was downloaded with.
final class FileCachePluginSharedFileTests: XCTestCase {
    // MARK: - Properties

    /// A fresh cache directory per test, so no test can see another's entries.
    private var directory: URL = .init(fileURLWithPath: NSTemporaryDirectory())

    /// The guest who signs in first.
    private var guest: String = .init()

    /// The guest who signs in after them.
    private var nextGuest: String = .init()

    // MARK: - Overridden Functions

    override func setUpWithError() throws {
        try super.setUpWithError()

        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        guest = "guest-\(UUID().uuidString)"
        nextGuest = "guest-\(UUID().uuidString)"

        GuestURLProtocol.arm()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)

        try super.tearDownWithError()
    }

    // MARK: - Functions

    func testASharedFileOutlivesTheSessionItWasDownloadedIn() async throws {
        for requiresAuthorization in [true, false] {
            // Given
            let directory: URL = directory.appendingPathComponent("\(requiresAuthorization)", isDirectory: true)
            let endpoint: DownloadEndpoint = .init(fileCaching: .shared, requiresAuthorization: requiresAuthorization)
            let service: GuestService = try .init(directory: directory)

            GuestURLProtocol.arm()

            await service.signIn(guest)

            let downloaded: AtomDownload = try await service.download(endpoint)

            // When
            service.credentials.tokenCredential = .init(accessToken: "refreshed", expiresAt: .distantFuture, refreshToken: "refresh")

            let afterRefresh: AtomDownload = try await service.download(endpoint)

            try await service.signOut()

            let afterSignOut: AtomDownload = try await service.download(endpoint)

            await service.signIn(nextGuest)

            let forNextGuest: AtomDownload = try await service.download(endpoint)
            let relaunched: GuestService = try .init(directory: directory)
            let afterRelaunch: AtomDownload = try await relaunched.download(endpoint)

            // Then
            XCTAssertFalse(downloaded.isCachedData)

            for cached in [afterRefresh, afterSignOut, forNextGuest, afterRelaunch] {
                XCTAssertTrue(cached.isCachedData)
                XCTAssertEqual(try Data(contentsOf: cached.fileURL), GuestURLProtocol.content(for: requiresAuthorization ? guest : "nobody"))
            }

            XCTAssertEqual(GuestURLProtocol.guests.count, 1)
        }
    }

    func testACachedFileIsReturnedWithoutAuthorizingTheRequest() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)

        await service.signIn(guest)

        _ = try await service.download(.shared)

        // When
        service.credentials.tokenCredential = .init(accessToken: guest, expiresAt: .distantPast, refreshToken: "refresh")

        let cached: AtomDownload = try await service.download(.shared)

        // Then
        // An expired token is refreshed only when a request has to be sent.
        XCTAssertTrue(cached.isCachedData)
        XCTAssertEqual(GuestURLProtocol.guests, [guest])
    }

    func testASharedFileIsAvailableOfflineWithoutASession() async throws {
        // Given
        let monitor: StubMonitor = .init(value: ConnectivitySnapshot(status: .unsatisfied, changedAt: ContinuousClock().now - .seconds(60)))
        let previous: GuestService = try .init(directory: directory)

        await previous.signIn(guest)

        _ = try await previous.download(.shared)

        // When
        let offline: GuestService = try .init(directory: directory, trailingPlugins: [ConnectivityPlugin(monitor: monitor, settlingInterval: .seconds(3))])
        let cached: AtomDownload = try await offline.download(.shared)

        // Then
        XCTAssertTrue(cached.isCachedData)
        XCTAssertEqual(GuestURLProtocol.guests, [guest])
    }

    func testAuthorizedRequestsThatAskForDifferentFilesAreCachedSeparately() async throws {
        // Given
        let endpoints: [DownloadEndpoint] = [
            .init(requiresAuthorization: true),
            .init(queryItems: [QueryItem(name: "width", value: "100")], requiresAuthorization: true),
            .init(queryItems: [QueryItem(name: "width", value: "200")], requiresAuthorization: true),
            .init(headerItems: [HeaderItem(name: "Accept", value: "image/webp")], requiresAuthorization: true),
        ]
        let service: GuestService = try .init(directory: directory)

        await service.signIn(guest)

        // When
        for endpoint in endpoints {
            let downloaded: AtomDownload = try await service.download(endpoint)

            XCTAssertFalse(downloaded.isCachedData)
        }

        // Then
        for endpoint in endpoints {
            let cached: AtomDownload = try await service.download(endpoint)

            XCTAssertTrue(cached.isCachedData)
        }

        XCTAssertEqual(GuestURLProtocol.guests.count, endpoints.count)
    }

    func testAResponseThatRefusesTheRequestIsNotCached() async throws {
        for statusCode in [401, 403, 429] {
            // Given
            let directory: URL = directory.appendingPathComponent("\(statusCode)", isDirectory: true)
            let endpoint: DownloadEndpoint = .init(requiresAuthorization: true)
            let method: AuthenticationMethod = .basic(BasicCredential(password: "password", username: "username"))
            let configuration: ServiceConfiguration = .init(authenticationMethod: method, plugins: [FileCachePlugin(directory: directory)])
            let serviceActor: ServiceActor = .init(serviceConfiguration: configuration, session: StubURLProtocol.session)

            var thrownError: AtomError?

            StubURLProtocol.arm(with: .success(statusCode: statusCode, data: .init("refused".utf8)))

            do {
                _ = try await serviceActor.download(for: endpoint)
            } catch {
                thrownError = error
            }

            // When
            StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("allowed".utf8)))

            let allowed: AtomDownload = try await serviceActor.download(for: endpoint)

            // Then
            XCTAssertEqual(thrownError?.stringValue, "response")
            XCTAssertFalse(allowed.isCachedData)
            XCTAssertEqual(try Data(contentsOf: allowed.fileURL), Data("allowed".utf8))
        }
    }

    func testAnotherAtomWithTheSamePluginSharesItsFilesAndUserSession() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)
        let other: ServiceActor = .init(serviceConfiguration: ServiceConfiguration(plugins: [service.plugin]), session: GuestURLProtocol.session)

        await service.signIn(guest)

        _ = try await service.download(.shared)
        _ = try await service.download(.user)

        // When
        let sharedFile: AtomDownload = try await other.download(for: DownloadEndpoint(fileCaching: .shared))
        let userFile: AtomDownload = try await other.download(for: DownloadEndpoint(fileCaching: .user))

        // Then
        XCTAssertTrue(sharedFile.isCachedData)
        XCTAssertTrue(userFile.isCachedData)
    }

    func testAChangeOfSessionCookieDoesNotAffectACachedFile() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)
        let session: URLSession = await service.serviceActor.session
        let storage: HTTPCookieStorage = try XCTUnwrap(session.configuration.httpCookieStorage)

        await service.signIn(guest)

        try storage.setCookie(makeCookie(value: guest))

        _ = try await service.download(.shared)
        _ = try await service.download(.user)

        // When
        try storage.setCookie(makeCookie(value: "renewed"))

        let sharedFile: AtomDownload = try await service.download(.shared)
        let userFile: AtomDownload = try await service.download(.user)

        // Then
        XCTAssertTrue(sharedFile.isCachedData)
        XCTAssertTrue(userFile.isCachedData)
    }

    func testNothingButTheFilesThemselvesIdentifiesAGuest() async throws {
        // Given
        let cookie: String = "cookie-\(UUID().uuidString)"
        let service: GuestService = try .init(directory: directory)

        await service.signIn(guest)

        // When
        for fileCaching in [FileCaching.shared, .user] {
            let headerItems: [HeaderItem] = [HeaderItem(name: "Cookie", value: "session=\(cookie)")]

            _ = try await service.download(DownloadEndpoint(fileCaching: fileCaching, headerItems: headerItems, requiresAuthorization: true))
        }

        let names: [String] = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let index: String = try .init(contentsOf: directory.appendingPathComponent("index.json", isDirectory: false), encoding: .utf8)

        // Then
        XCTAssertEqual(names.count, 3)

        for text in names + [index] {
            for secret in [guest, cookie, "Bearer", "Authorization", "Cookie", "api.alaskaair.com", "/image"] {
                XCTAssertFalse(text.localizedCaseInsensitiveContains(secret), secret)
            }
        }
    }

    /// Returns the session cookie a signed in guest would hold for the endpoints these tests download from.
    ///
    /// - Parameters:
    ///   - value: The cookie's value.
    private func makeCookie(value: String) throws -> HTTPCookie {
        try XCTUnwrap(HTTPCookie(properties: [.domain: "api.alaskaair.com", .name: "session", .path: "/", .value: value]))
    }
}
