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

// MARK: - FileCachePluginTests

/// Every value read off the plugin is bound to a local before it is asserted on. `XCTAssert` and `XCTUnwrap`
/// take autoclosures that are not `async`, so an `await` written inside the parentheses does not compile once
/// SwiftFormat hoists it out to the call. Binding first sidesteps that and reads plainly.
final class FileCachePluginTests: XCTestCase {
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

    func testTheDefaultExpirationIsSevenDays() {
        // Given, When, Then
        // A caller can read and override this, so the documented value is part of the public contract.
        XCTAssertEqual(FileCachePlugin.defaultExpiration, 604_800)
    }

    func testAnUnexpiredEntryIsServedWithoutTouchingTheTransport() async throws {
        // Given
        let body: Data = .init("payload-bytes".utf8)

        StubURLProtocol.arm(with: .success(statusCode: 200, data: body))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        let first: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())
        let second: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())

        // Then
        XCTAssertEqual(StubURLProtocol.requestCount, 1)
        XCTAssertFalse(first.isCachedData)
        XCTAssertTrue(second.isCachedData)
        XCTAssertEqual(try Data(contentsOf: second.fileURL), body)
    }

    func testAnExpiredEntryIsDroppedAndTheResourceIsDownloadedAgain() async throws {
        // Given
        let plugin: FileCachePlugin = .init(capacity: 1_000_000, expiresAfter: 60, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)
        let key: String = try FileCachePlugin.key(for: URLRequest(requestable: DownloadEndpoint()), userSession: nil)
        let stale: URL = directory.deletingLastPathComponent().appendingPathComponent(UUID().uuidString, isDirectory: false)

        try Data("old-bytes".utf8).write(to: stale)

        defer { try? FileManager.default.removeItem(at: stale) }

        // An entry stored two minutes ago, which a sixty second lifetime has already outlived.
        await plugin.store.store(AtomDownload(fileURL: stale, statusCode: 200), for: key, requestedAt: .now, now: Date(timeIntervalSinceNow: -120))

        // When
        let body: Data = .init("new-bytes".utf8)

        StubURLProtocol.arm(with: .success(statusCode: 200, data: body))

        let second: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())
        let third: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())
        let byteCount: Int = await plugin.currentByteCount

        // Then
        // There is no conditional request and no 304. An expired entry is simply thrown away and the resource is
        // downloaded again in full, replacing what was held rather than accumulating beside it.
        XCTAssertEqual(StubURLProtocol.requestCount, 1)
        XCTAssertFalse(second.isCachedData)
        XCTAssertEqual(try Data(contentsOf: second.fileURL), body)
        XCTAssertTrue(third.isCachedData)
        XCTAssertEqual(try Data(contentsOf: third.fileURL), body)
        XCTAssertEqual(byteCount, body.count)
    }

    func testANoStoreResponseIsNeverServedFromCache() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)), headerFields: ["Cache-Control": "no-store"])

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        _ = try await serviceActor.download(for: DownloadEndpoint())

        let second: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())
        let byteCount: Int = await plugin.currentByteCount

        // Then
        // The one response header this cache still honors. The server is telling us not to put the payload on
        // disk, and this package carries authenticated content, so that instruction outlives the rest.
        XCTAssertEqual(StubURLProtocol.requestCount, 2)
        XCTAssertFalse(second.isCachedData)
        XCTAssertEqual(byteCount, 0)
    }

    func testANonGetRequestIsNotCached() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        _ = try await serviceActor.download(for: PostDownloadEndpoint())
        _ = try await serviceActor.download(for: PostDownloadEndpoint())

        let byteCount: Int = await plugin.currentByteCount

        // Then
        XCTAssertEqual(StubURLProtocol.requestCount, 2)
        XCTAssertEqual(byteCount, 0)
    }

    func testAFailedDownloadIsNotCached() async {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 500, data: .init()))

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

    func testACacheHitIsServedWhileOfflineWhenTheCacheIsOrderedFirst() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let monitor: StubMonitor = .init(value: ConnectivitySnapshot(status: .unsatisfied, changedAt: ContinuousClock().now - .seconds(60)))
        let connectivity: ConnectivityPlugin = .init(monitor: monitor, settlingInterval: .seconds(3))

        // Prime the cache with connectivity out of the way.
        let priming: ServiceActor = .init(serviceConfiguration: ServiceConfiguration(plugins: [plugin]), session: StubURLProtocol.session)

        _ = try await priming.download(for: DownloadEndpoint())

        // When
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin, connectivity])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)
        let download: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())

        // Then
        // Cache before connectivity means a hit is answered before the offline gate is consulted.
        XCTAssertTrue(download.isCachedData)
    }

    func testTheConnectivityGateWinsWhenTheCacheIsOrderedAfterIt() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let monitor: StubMonitor = .init(value: ConnectivitySnapshot(status: .unsatisfied, changedAt: ContinuousClock().now - .seconds(60)))
        let connectivity: ConnectivityPlugin = .init(monitor: monitor, settlingInterval: .seconds(3))

        let priming: ServiceActor = .init(serviceConfiguration: ServiceConfiguration(plugins: [plugin]), session: StubURLProtocol.session)

        _ = try await priming.download(for: DownloadEndpoint())

        // When
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [connectivity, plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        var thrownError: AtomError?

        do {
            _ = try await serviceActor.download(for: DownloadEndpoint())
        } catch {
            thrownError = error
        }

        // Then
        // Ordering is the consumer's to choose, and it is mis-configurable. Both directions are pinned so a
        // change to the fold order cannot pass quietly.
        XCTAssertEqual(thrownError?.stringValue, "connectivity")
    }

    func testConcurrentCoalescedDownloadsProduceOneCacheEntry() async throws {
        // Given
        let body: Data = .init("payload-bytes".utf8)
        let firstProbe: KeyDerivationProbe = .init()
        let secondProbe: KeyDerivationProbe = .init()

        GatedURLProtocol.arm(with: .success(statusCode: 200, data: body))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)

        // When
        // Coalescing sits below the plugin chain, so both callers unwind holding the same `AtomDownload`, pointing at
        // the same file, and both try to store it. The transfer is stored once, and both keep the file it produced.
        let first: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DownloadEndpoint(probe: firstProbe)) }

        await wait(until: { GatedURLProtocol.requestCount == 1 }, for: "the first transfer to start")

        let second: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DownloadEndpoint(probe: secondProbe)) }

        // The path resolves once when the plugin keys the cache and once when the actor keys the in-flight table, which
        // it joins without suspending.
        await wait(until: { secondProbe.count == 2 }, for: "the second caller to reach the in-flight lookup")

        GatedURLProtocol.release()

        let downloads: [AtomDownload] = try await [first.value, second.value]
        let byteCount: Int = await plugin.currentByteCount

        // Then
        XCTAssertEqual(GatedURLProtocol.requestCount, 1)
        XCTAssertEqual(byteCount, body.count)

        for download in downloads {
            XCTAssertEqual(try Data(contentsOf: download.fileURL), body)
        }
    }

    func testAnOfflineMissIsRefusedWhenTheCacheIsOrderedFirst() async {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let monitor: StubMonitor = .init(value: ConnectivitySnapshot(status: .unsatisfied, changedAt: ContinuousClock().now - .seconds(60)))
        let connectivity: ConnectivityPlugin = .init(monitor: monitor, settlingInterval: .seconds(3))
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin, connectivity])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        var thrownError: AtomError?

        do {
            _ = try await serviceActor.download(for: DownloadEndpoint())
        } catch {
            thrownError = error
        }

        // Then
        // Nothing is held, so the download reaches the gate, which refuses it before the transport.
        XCTAssertEqual(thrownError?.stringValue, "connectivity")
        XCTAssertEqual(StubURLProtocol.requestCount, 0)
    }

    func testDataRequestsPassThroughWithoutBeingCached() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        _ = try await serviceActor.resume(for: DownloadEndpoint())
        _ = try await serviceActor.resume(for: DownloadEndpoint())

        let byteCount: Int = await plugin.currentByteCount

        // Then
        XCTAssertEqual(StubURLProtocol.requestCount, 2)
        XCTAssertEqual(byteCount, 0)
    }

    func testAResponseCacheOnTheServiceLeavesFilesToThePlugin() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let responseCache: URLCache = .init(memoryCapacity: 1_000_000, diskCapacity: 0, directory: nil)
        let serviceConfiguration: ServiceConfiguration = .init(cache: responseCache, plugins: [plugin])
        let sessionConfiguration: URLSessionConfiguration = serviceConfiguration.sessionConfiguration

        sessionConfiguration.protocolClasses = [StubURLProtocol.self]

        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: URLSession(configuration: sessionConfiguration))

        // When
        // The endpoint asks the response cache to serve it while fresh. That governs its data requests, not its files.
        let first: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(caching: .whileCacheFresh))
        let cachePolicy: URLRequest.CachePolicy? = StubURLProtocol.lastRequest?.cachePolicy
        let second: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(caching: .whileCacheFresh))

        // Then
        XCTAssertFalse(first.isCachedData)
        XCTAssertTrue(second.isCachedData)
        XCTAssertEqual(cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(StubURLProtocol.requestCount, 1)
    }

    /// Polls until a condition holds, failing the test if it does not within the deadline.
    ///
    /// - Parameters:
    ///   - condition:   The condition to wait for.
    ///   - description: What is being waited on, used in the failure message.
    ///   - file:        The file the wait was requested from.
    ///   - line:        The line the wait was requested from.
    private func wait(until condition: @Sendable () -> Bool, for description: String, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline: Date = .init(timeIntervalSinceNow: 5)

        while Date() < deadline {
            if condition() {
                return
            }

            try? await Task.sleep(nanoseconds: 1_000_000)
        }

        XCTFail("Timed out waiting for \(description).", file: file, line: line)
    }
}
