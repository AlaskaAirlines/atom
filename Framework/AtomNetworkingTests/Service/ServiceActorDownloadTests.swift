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

// MARK: - ServiceActorDownloadTests

final class ServiceActorDownloadTests: XCTestCase {
    func testASuccessfulDownloadReturnsAFileTheLibraryOwns() async throws {
        // Given
        let body: Data = .init("payload-bytes".utf8)

        StubURLProtocol.arm(with: .success(statusCode: 200, data: body))

        let serviceConfiguration: ServiceConfiguration = .init()
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        let download: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())

        // Then
        XCTAssertEqual(StubURLProtocol.requestCount, 1)
        XCTAssertEqual(download.statusCode, 200)
        XCTAssertEqual(try Data(contentsOf: download.fileURL), body)

        // The transport hands back a file in the system temporary directory. The actor moves it somewhere the
        // library owns, so the caller is not holding a path the system may reclaim.
        XCTAssertTrue(download.fileURL.path.hasPrefix(AtomDownload.downloadsDirectory.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: download.fileURL.path))
    }

    func testTwoDownloadsOfTheSameResourceGetDistinctFiles() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let serviceConfiguration: ServiceConfiguration = .init()
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        let first: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())
        let second: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())

        // Then
        // Each caller owns its own file. Handing two callers the same path would mean one deleting it out from
        // under the other.
        XCTAssertNotEqual(first.fileURL, second.fileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.fileURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.fileURL.path))
    }

    func testAPluginSeesTheDownloadAndCanRefuseItBeforeTheTransport() async {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init()))

        let serviceConfiguration: ServiceConfiguration = .init(plugins: [DownloadRefusingPlugin()])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        var thrownError: AtomError?

        do {
            _ = try await serviceActor.download(for: DownloadEndpoint())
        } catch {
            thrownError = error
        }

        // Then
        XCTAssertEqual(thrownError?.stringValue, "connectivity")
        XCTAssertEqual(StubURLProtocol.requestCount, 0)
    }

    func testABackgroundConfiguredServiceRefusesToDownload() async {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init()))

        let serviceConfiguration: ServiceConfiguration = .init(configuration: .background("com.alaskaair.atom.tests"))
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        var thrownError: AtomError?

        do {
            _ = try await serviceActor.download(for: DownloadEndpoint())
        } catch {
            thrownError = error
        }

        // Then
        // The async download API does not support background sessions, and a background session has no access
        // to the app's cache directory. Failing at the entry point says so, rather than breaking quietly later.
        XCTAssertEqual(thrownError?.stringValue, "session")
        XCTAssertEqual(StubURLProtocol.requestCount, 0)
    }

    func testTheServiceHandleExposesDownload() async throws {
        // Given
        let body: Data = .init("payload-bytes".utf8)

        StubURLProtocol.arm(with: .success(statusCode: 200, data: body))

        let serviceConfiguration: ServiceConfiguration = .init()
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)
        let service: Service = .init(serviceActor: serviceActor, requestable: DownloadEndpoint())

        // When
        let download: AtomDownload = try await service.download()

        // Then
        XCTAssertEqual(download.statusCode, 200)
        XCTAssertEqual(try Data(contentsOf: download.fileURL), body)
    }

    func testTheCompletionOverloadDeliversTheDownloadOnTheConfiguredQueue() async throws {
        // Given
        let body: Data = .init("payload-bytes".utf8)
        let queue: DispatchQueue = .init(label: "com.alaskaair.atom.tests.download")

        // A value stamped on the queue itself is the only reliable way to name the queue a closure is running
        // on. A label comparison or `Thread.isMainThread` can both pass on a queue nobody configured.
        let key: DispatchSpecificKey<String> = .init()
        let identity: String = "configured-download-queue"

        queue.setSpecific(key: key, value: identity)

        StubURLProtocol.arm(with: .success(statusCode: 200, data: body))

        let serviceConfiguration: ServiceConfiguration = .init(dispatchQueue: queue)
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)
        let service: Service = .init(serviceActor: serviceActor, requestable: DownloadEndpoint())

        // When
        // The completion is `@Sendable`, so it cannot write to a captured variable under Swift 6. Handing the
        // result, and the identity of the queue it arrived on, to a continuation is the way to get both back
        // out onto the test.
        let delivery: (result: Result<AtomDownload, AtomError>, identity: String?) = await withCheckedContinuation { continuation in
            service.download { continuation.resume(returning: ($0, DispatchQueue.getSpecific(key: key))) }
        }

        // Then
        let download: AtomDownload = try delivery.result.get()

        XCTAssertEqual(delivery.identity, identity)
        XCTAssertEqual(download.statusCode, 200)
        XCTAssertEqual(try Data(contentsOf: download.fileURL), body)
    }

    func testTheCompletionOverloadDeliversAFailure() async {
        // Given
        StubURLProtocol.arm(with: .failure(URLError(.timedOut)))

        let serviceConfiguration: ServiceConfiguration = .init()
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)
        let service: Service = .init(serviceActor: serviceActor, requestable: DownloadEndpoint())

        // When
        let result: Result<AtomDownload, AtomError> = await withCheckedContinuation { continuation in
            service.download { continuation.resume(returning: $0) }
        }

        // Then
        var thrownError: AtomError?

        if case let .failure(error) = result {
            thrownError = error
        }

        XCTAssertEqual(thrownError?.stringValue, "session")
    }

    func testDownloadsWaitingOnARefreshShareItAndCarryTheRefreshedCredential() async throws {
        // Given
        let tokenData: Data = .init("{\"access_token\":\"refreshed\",\"expires_in\":3600,\"refresh_token\":\"refreshed-refresh\"}".utf8)
        let writable: StoringTokenCredentialWritable = .init(credential: .init(accessToken: "expired", expiresAt: .distantPast, refreshToken: "refresh"))

        // Every request is answered with the token payload, which the refresh decodes and a download simply keeps.
        StubURLProtocol.arm(with: .success(statusCode: 200, data: tokenData))

        let authorizationEndpoint: AuthorizationEndpoint = try .init(host: "auth.alaskaair.com", path: "/token")
        let method: AuthenticationMethod = .bearer(authorizationEndpoint, ClientCredential(id: "identifier", secret: "secret"), writable)
        let serviceConfiguration: ServiceConfiguration = .init(authenticationMethod: method)
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        async let first: AtomDownload = serviceActor.download(for: DownloadEndpoint(requiresAuthorization: true))
        async let second: AtomDownload = serviceActor.download(for: DownloadEndpoint(requiresAuthorization: true))

        let downloads: [AtomDownload] = try await [first, second]

        // Then
        // Downloads wait for the refresh like any request, then go out with the credential it produced. Coalescing runs
        // after that, so it keys on the refreshed credential rather than the expired one.
        XCTAssertEqual(writable.writeCount, 1)
        XCTAssertEqual(StubURLProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer refreshed")

        for download in downloads {
            XCTAssertEqual(try Data(contentsOf: download.fileURL), tokenData)
        }
    }
}
