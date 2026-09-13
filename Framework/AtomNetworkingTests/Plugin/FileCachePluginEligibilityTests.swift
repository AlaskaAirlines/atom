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

// MARK: - FileCachePluginEligibilityTests

/// What `FileCachePlugin` agrees to keep: files declared `.shared` or `.user`, complete `200` responses that fit, and
/// nothing on disk that describes the request or the person who made it.
final class FileCachePluginEligibilityTests: XCTestCase {
    // MARK: - Properties

    /// A fresh cache directory per test, so no test can see another's entries.
    private var directory: URL = .init(fileURLWithPath: NSTemporaryDirectory())

    // MARK: - Overridden Functions

    override func setUpWithError() throws {
        try super.setUpWithError()

        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)

        try super.tearDownWithError()
    }

    // MARK: - Functions

    func testADownloadWithCachingDisabledIsNotStored() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        _ = try await serviceActor.download(for: DownloadEndpoint(fileCaching: .disabled))

        let second: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(fileCaching: .disabled))
        let byteCount: Int = await plugin.currentByteCount

        // Then
        XCTAssertFalse(second.isCachedData)
        XCTAssertEqual(StubURLProtocol.requestCount, 2)
        XCTAssertEqual(byteCount, 0)
    }

    func testADownloadWithCachingDisabledDoesNotReadAFileCachedForTheSameURL() async throws {
        // Given
        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("cached".utf8)))

        await plugin.beginUserSession(identifier: UUID())

        _ = try await serviceActor.download(for: DownloadEndpoint(fileCaching: .shared))
        _ = try await serviceActor.download(for: DownloadEndpoint(fileCaching: .user))

        // When
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("downloaded".utf8)))

        let download: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(fileCaching: .disabled))

        // Then
        XCTAssertFalse(download.isCachedData)
        XCTAssertEqual(try Data(contentsOf: download.fileURL), Data("downloaded".utf8))
        XCTAssertEqual(StubURLProtocol.requestCount, 1)
    }

    func testASharedFileIsDownloadedWithoutCookiesAndStored() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        let first: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(fileCaching: .shared))
        let handlesCookies: Bool? = StubURLProtocol.lastRequest?.httpShouldHandleCookies
        let second: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(fileCaching: .shared))

        // Then
        XCTAssertEqual(handlesCookies, false)
        XCTAssertFalse(first.isCachedData)
        XCTAssertTrue(second.isCachedData)
    }

    func testCredentialHeadersDoNotIdentifyASharedFileRegardlessOfCase() async throws {
        // Given
        let headerItems: [HeaderItem] = [
            HeaderItem(name: "Authorization", value: "Bearer first-guest"),
            HeaderItem(name: "authorization", value: "Bearer second-guest"),
            HeaderItem(name: "cookie", value: "session=first-guest"),
            HeaderItem(name: "PROXY-AUTHORIZATION", value: "Basic credential"),
        ]

        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        _ = try await serviceActor.download(for: DownloadEndpoint())

        for headerItem in headerItems {
            // When
            let download: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(headerItems: [headerItem]))

            // Then
            XCTAssertTrue(download.isCachedData, headerItem.name)
        }

        XCTAssertEqual(StubURLProtocol.requestCount, 1)
    }

    func testAHeaderThatIsNotAKnownCredentialIdentifiesAFile() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        _ = try await serviceActor.download(for: DownloadEndpoint(headerItems: [HeaderItem(name: "X-Session", value: "first-guest")]))

        // When
        let second: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(headerItems: [HeaderItem(name: "X-Session", value: "second-guest")]))

        // Then
        // Nothing says whether a custom header is a credential or selects the file, so it is kept in the identity.
        XCTAssertFalse(second.isCachedData)
        XCTAssertEqual(StubURLProtocol.requestCount, 2)
    }

    func testRequestsThatDifferInHeadersAreSeparateEntries() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("png-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        _ = try await serviceActor.download(for: DownloadEndpoint(headerItems: [HeaderItem(name: "Accept", value: "image/png")]))

        // When
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("webp-bytes".utf8)))

        let webp: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(headerItems: [HeaderItem(name: "Accept", value: "image/webp")]))
        let png: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(headerItems: [HeaderItem(name: "Accept", value: "image/png")]))

        // Then
        // Two requests for one URL can ask for different representations. Each gets its own entry.
        XCTAssertFalse(webp.isCachedData)
        XCTAssertEqual(try Data(contentsOf: webp.fileURL), Data("webp-bytes".utf8))
        XCTAssertTrue(png.isCachedData)
        XCTAssertEqual(try Data(contentsOf: png.fileURL), Data("png-bytes".utf8))
    }

    func testRequestsThatDifferInQueryItemsAreSeparateEntries() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("small".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        _ = try await serviceActor.download(for: DownloadEndpoint(queryItems: [QueryItem(name: "width", value: "100")]))

        // When
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("large".utf8)))

        let large: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(queryItems: [QueryItem(name: "width", value: "800")]))

        // Then
        XCTAssertFalse(large.isCachedData)
        XCTAssertEqual(try Data(contentsOf: large.fileURL), Data("large".utf8))
        XCTAssertEqual(StubURLProtocol.requestCount, 1)
    }

    func testAPartialResponseIsNotStored() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 206, data: .init("part".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        let partial: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(headerItems: [HeaderItem(name: "Range", value: "bytes=0-3")]))
        let byteCount: Int = await plugin.currentByteCount

        // Then
        // A 206 is a valid download, but a piece of a file must never answer a later request for the whole one.
        XCTAssertEqual(partial.statusCode, 206)
        XCTAssertEqual(byteCount, 0)
    }

    func testANotModifiedResponseIsNotStored() async {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 304, data: .init()))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        var thrownError: AtomError?

        do {
            _ = try await serviceActor.download(for: DownloadEndpoint())
        } catch {
            thrownError = error
        }

        let byteCount: Int = await plugin.currentByteCount

        // Then
        XCTAssertEqual(thrownError?.stringValue, "response")
        XCTAssertEqual(byteCount, 0)
    }

    func testAPayloadLargerThanTheCapacityIsNotStoredAndEvictsNothing() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("small".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 10, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        _ = try await serviceActor.download(for: DownloadEndpoint(resource: "/small"))

        // When
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init(String(repeating: "x", count: 40).utf8)))

        let large: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(resource: "/large"))
        let small: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(resource: "/small"))
        let byteCount: Int = await plugin.currentByteCount

        // Then
        // The download itself succeeds. It just cannot fit, so it is not kept, and nothing useful is thrown out for it.
        XCTAssertEqual(try Data(contentsOf: large.fileURL).count, 40)
        XCTAssertTrue(small.isCachedData)
        XCTAssertEqual(byteCount, 5)
    }

    func testTheIndexKeepsNeitherTheURLNorTheResponseHeaders() async throws {
        // Given
        StubURLProtocol.arm(
            with: .success(statusCode: 200, data: .init("payload-bytes".utf8)),
            headerFields: ["Content-Type": "image/jpeg", "Set-Cookie": "session=private-value"]
        )

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        _ = try await serviceActor.download(for: DownloadEndpoint(queryItems: [QueryItem(name: "signature", value: "signed-value")]))

        let cached: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(queryItems: [QueryItem(name: "signature", value: "signed-value")]))
        let index: String = try String(contentsOf: directory.appendingPathComponent("index.json", isDirectory: false), encoding: .utf8)

        // Then
        // The index outlives the process, so it holds a digest of the request rather than the request, and only the
        // one response header a cached download needs.
        XCTAssertFalse(index.contains("signed-value"))
        XCTAssertFalse(index.contains("alaskaair"))
        XCTAssertFalse(index.contains("private-value"))
        XCTAssertTrue(cached.isCachedData)
        XCTAssertEqual(cached.httpResponse?.value(forHTTPHeaderField: "Content-Type"), "image/jpeg")
        XCTAssertNil(cached.httpResponse?.value(forHTTPHeaderField: "Set-Cookie"))
    }
}
