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

// MARK: - FileCachePluginFileTests

/// The files `FileCachePlugin` hands out stay as they were handed out, whatever later happens to the entries behind
/// them, and a file another plugin owns is never taken.
final class FileCachePluginFileTests: XCTestCase {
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

    func testAFileServedFromTheCacheSurvivesItsEntryBeingRemoved() async throws {
        // Given
        let body: Data = .init("payload-bytes".utf8)

        StubURLProtocol.arm(with: .success(statusCode: 200, data: body))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        _ = try await serviceActor.download(for: DownloadEndpoint())

        let hit: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())

        // When
        await plugin.removeAll()

        // Then
        // A file Atom handed out stays put for the rest of the launch, whatever happens to the entry behind it.
        XCTAssertTrue(hit.isCachedData)
        XCTAssertFalse(hit.fileURL.path.hasPrefix(directory.path))
        XCTAssertEqual(try Data(contentsOf: hit.fileURL), body)
    }

    func testAFileDownloadedOnAMissSurvivesItsEntryBeingReplaced() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("old-bytes".utf8)))

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        let first: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())

        // When
        try await plugin.remove(for: DownloadEndpoint())

        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("new-bytes".utf8)))

        let second: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())
        let third: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())

        // Then
        XCTAssertNotEqual(first.fileURL, second.fileURL)
        XCTAssertEqual(try Data(contentsOf: first.fileURL), Data("old-bytes".utf8))
        XCTAssertEqual(try Data(contentsOf: second.fileURL), Data("new-bytes".utf8))
        XCTAssertTrue(third.isCachedData)
        XCTAssertEqual(try Data(contentsOf: third.fileURL), Data("new-bytes".utf8))
    }

    func testTheCacheLeavesAFileAnotherPluginOwnsWhereItIs() async throws {
        // Given
        let fileURL: URL = directory.deletingLastPathComponent().appendingPathComponent(UUID().uuidString, isDirectory: false)

        try Data("owned-bytes".utf8).write(to: fileURL)

        defer { try? FileManager.default.removeItem(at: fileURL) }

        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin, FileProvidingPlugin(fileURL: fileURL)])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        let download: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())
        let cached: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())

        // Then
        // The cache keeps its own copy. The file the other plugin answered with is still that plugin's.
        XCTAssertEqual(download.fileURL, fileURL)
        XCTAssertEqual(try Data(contentsOf: fileURL), Data("owned-bytes".utf8))
        XCTAssertTrue(cached.isCachedData)
        XCTAssertEqual(try Data(contentsOf: cached.fileURL), Data("owned-bytes".utf8))
    }

    func testADownloadWhoseFileIsMissingIsReturnedAsItCameAndNotStored() async throws {
        // Given
        let fileURL: URL = directory.deletingLastPathComponent().appendingPathComponent(UUID().uuidString, isDirectory: false)
        let plugin: FileCachePlugin = .init(capacity: 1_000_000, directory: directory)
        let serviceConfiguration: ServiceConfiguration = .init(plugins: [plugin, FileProvidingPlugin(fileURL: fileURL)])
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: StubURLProtocol.session)

        // When
        let download: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())
        let byteCount: Int = await plugin.currentByteCount

        // Then
        XCTAssertEqual(download.fileURL, fileURL)
        XCTAssertEqual(byteCount, 0)
    }
}
