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

// MARK: - FileCachePluginRemovalTests

/// What `remove(for:)` and `removeAll()` do to stored entries and to downloads under way when they are called.
final class FileCachePluginRemovalTests: XCTestCase {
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

    func testRemoveAllClearsEverythingTheCacheHolds() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        _ = try await serviceActor.download(for: DownloadEndpoint())

        // When
        await plugin.removeAll()

        let second: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())

        // Then
        XCTAssertEqual(StubURLProtocol.requestCount, 2)
        XCTAssertFalse(second.isCachedData)
    }

    func testRemoveForARequestableDropsJustThatEntry() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        _ = try await serviceActor.download(for: DownloadEndpoint(resource: "/image"))
        _ = try await serviceActor.download(for: DownloadEndpoint(resource: "/other"))

        // When
        try await plugin.remove(for: DownloadEndpoint(resource: "/image"))

        let removed: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(resource: "/image"))
        let kept: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(resource: "/other"))

        // Then
        XCTAssertFalse(removed.isCachedData)
        XCTAssertTrue(kept.isCachedData)
    }

    func testRemoveAllLeavesAnInFlightDownloadRunning() async throws {
        // Given
        let body: Data = .init("payload-bytes".utf8)

        GatedURLProtocol.arm(with: .success(statusCode: 200, data: body))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)

        let download: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DownloadEndpoint()) }

        await wait(until: { GatedURLProtocol.requestCount == 1 }, for: "the transfer to start")

        // When
        // Sign out happening mid-transfer is ordinary, not exotic. The transfer must still complete.
        await plugin.removeAll()

        GatedURLProtocol.release()

        let completed: AtomDownload = try await download.value

        // Then
        XCTAssertEqual(try Data(contentsOf: completed.fileURL), body)
    }

    func testATransferThatWasRunningWhenEverythingWasRemovedIsNotStored() async throws {
        // Given
        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)

        let download: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DownloadEndpoint()) }

        await wait(until: { GatedURLProtocol.requestCount == 1 }, for: "the transfer to start")

        // When
        await plugin.removeAll()

        GatedURLProtocol.release()

        _ = try await download.value

        let byteCount: Int = await plugin.currentByteCount
        let next: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())

        // Then
        // The caller keeps its file, but what it fetched predates the removal, so it must not quietly come back.
        XCTAssertEqual(byteCount, 0)
        XCTAssertFalse(next.isCachedData)
        XCTAssertEqual(GatedURLProtocol.requestCount, 2)
    }

    func testRemovingOneResourceLeavesAnotherDownloadUnderWayFreeToBeStored() async throws {
        // Given
        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)

        let first: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DownloadEndpoint(resource: "/first")) }
        let second: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DownloadEndpoint(resource: "/second")) }

        await wait(until: { GatedURLProtocol.requestCount == 2 }, for: "both transfers to start")

        // When
        try await plugin.remove(for: DownloadEndpoint(resource: "/first"))

        GatedURLProtocol.release()

        _ = try await first.value
        _ = try await second.value

        let firstAgain: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(resource: "/first"))
        let secondAgain: AtomDownload = try await serviceActor.download(for: DownloadEndpoint(resource: "/second"))

        // Then
        // Removing one resource keeps out only that resource's transfer.
        XCTAssertFalse(firstAgain.isCachedData)
        XCTAssertTrue(secondAgain.isCachedData)
        XCTAssertEqual(GatedURLProtocol.requestCount, 3)
    }

    func testRemovingSomethingNotHeldLeavesADownloadUnderWayFreeToBeStored() async throws {
        // Given
        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)
        let download: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DownloadEndpoint()) }

        await wait(until: { GatedURLProtocol.requestCount == 1 }, for: "the transfer to start")

        // When
        try await plugin.remove(for: DownloadEndpoint(resource: "/absent"))
        try await plugin.remove(for: DownloadEndpoint(resource: "/absent"))

        GatedURLProtocol.release()

        _ = try await download.value

        let again: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())

        // Then
        XCTAssertTrue(again.isCachedData)
        XCTAssertEqual(GatedURLProtocol.requestCount, 1)
    }

    func testRemovingAResourceWhileItDownloadsKeepsOutEveryCallerOfThatTransfer() async throws {
        try await assertRemovalDuringATransferKeepsItOut { plugin in
            try await plugin.remove(for: DownloadEndpoint())
            try await plugin.remove(for: DownloadEndpoint())
        }
    }

    func testRemovingEverythingWhileAResourceDownloadsKeepsOutEveryCallerOfThatTransfer() async throws {
        try await assertRemovalDuringATransferKeepsItOut { plugin in
            await plugin.removeAll()
        }
    }

    func testRemovingEverythingKeepsOutEveryTransferThatPredatesIt() async throws {
        // Given
        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)

        let first: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DownloadEndpoint(resource: "/first")) }
        let second: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DownloadEndpoint(resource: "/second")) }

        await wait(until: { GatedURLProtocol.requestCount == 2 }, for: "both transfers to start")

        // When
        await plugin.removeAll()

        GatedURLProtocol.release()

        _ = try await first.value
        _ = try await second.value

        let byteCount: Int = await plugin.currentByteCount

        // Then
        XCTAssertEqual(byteCount, 0)
    }

    /// Asserts the removal contract for a transfer that is under way when its entry is removed.
    ///
    /// A caller joining the transfer after the removal shares it and its file, but nothing it fetched is stored, and
    /// the next request after both callers finish is a new transfer whose result is.
    ///
    /// - Parameters:
    ///   - removal: The removal to make while the transfer is under way.
    ///   - file:    The file the assertion was requested from.
    ///   - line:    The line the assertion was requested from.
    private func assertRemovalDuringATransferKeepsItOut(
        _ removal: (FileCachePlugin) async throws -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        // Given
        let body: Data = .init("payload-bytes".utf8)
        let laterProbe: KeyDerivationProbe = .init()

        GatedURLProtocol.arm(with: .success(statusCode: 200, data: body))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)
        let earlier: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DownloadEndpoint()) }

        await wait(until: { GatedURLProtocol.requestCount == 1 }, for: "the transfer to start", file: file, line: line)

        // When
        try await removal(plugin)

        let later: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DownloadEndpoint(probe: laterProbe)) }

        // The path resolves once when the plugin keys the cache and once when the actor keys the in-flight table.
        await wait(until: { laterProbe.count == 2 }, for: "the later caller to join the transfer", file: file, line: line)

        GatedURLProtocol.release()

        let earlierDownload: AtomDownload = try await earlier.value
        let laterDownload: AtomDownload = try await later.value
        let byteCount: Int = await plugin.currentByteCount
        let next: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())
        let afterNext: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())

        // Then
        // The removal does not cancel the transfer, and a caller arriving afterwards may share it, but what it fetched
        // predates the removal, so it is never stored, whichever caller tries.
        XCTAssertEqual(earlierDownload.fileURL, laterDownload.fileURL, file: file, line: line)
        XCTAssertEqual(try Data(contentsOf: laterDownload.fileURL), body, file: file, line: line)
        XCTAssertEqual(byteCount, 0, file: file, line: line)
        XCTAssertFalse(next.isCachedData, file: file, line: line)
        XCTAssertTrue(afterNext.isCachedData, file: file, line: line)
        XCTAssertEqual(GatedURLProtocol.requestCount, 2, file: file, line: line)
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
