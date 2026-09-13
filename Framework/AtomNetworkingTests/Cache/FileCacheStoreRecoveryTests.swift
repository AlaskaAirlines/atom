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

// MARK: - FileCacheStoreRecoveryTests

/// How the store's index and directory come through a relaunch, a damaged index, a failed write and a second store
/// over the same directory.
///
/// Every value read off the store is bound to a local before it is asserted on. `XCTAssert` and `XCTUnwrap`
/// take autoclosures that are not `async`, so an `await` written inside the parentheses does not compile once
/// SwiftFormat hoists it out to the call. Binding first sidesteps that and reads plainly.
final class FileCacheStoreRecoveryTests: XCTestCase {
    // MARK: - Properties

    /// A fresh cache directory per test, so no test can see another's entries.
    private var directory: URL = .init(fileURLWithPath: NSTemporaryDirectory())

    /// A fresh directory per test for the files a transfer would hand the store.
    private var sources: URL = .init(fileURLWithPath: NSTemporaryDirectory())

    /// The URL every stored payload is served for.
    private var url: URL = .init(fileURLWithPath: NSTemporaryDirectory())

    // MARK: - Overridden Functions

    override func setUpWithError() throws {
        try super.setUpWithError()

        let base: URL = .init(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)

        directory = base.appendingPathComponent("cache", isDirectory: true)
        sources = base.appendingPathComponent("sources", isDirectory: true)
        url = try XCTUnwrap(URL(string: "https://api.alaskaair.com/image"))

        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory.deletingLastPathComponent())

        try super.tearDownWithError()
    }

    // MARK: - Functions

    func testTheIndexSurvivesANewStoreOverTheSameDirectory() async throws {
        // Given
        let first: FileCacheStore = makeStore()

        try await first.store(makeDownload(body: "payload-bytes", headerFields: ["Content-Type": "image/png"]), for: key("image"), requestedAt: .now)

        // When
        // Standing in for the app being relaunched.
        let second: FileCacheStore = makeStore()
        let served: AtomDownload? = await second.cachedDownload(for: key("image"), url: url)
        let cached: AtomDownload = try XCTUnwrap(served)

        // Then
        XCTAssertEqual(try Data(contentsOf: cached.fileURL), Data("payload-bytes".utf8))
        XCTAssertEqual(cached.httpResponse?.value(forHTTPHeaderField: "Content-Type"), "image/png")
    }

    func testServingAnEntryDoesNotRewriteTheIndex() async throws {
        // Given
        let store: FileCacheStore = makeStore()

        try await store.store(makeDownload(body: "payload-bytes"), for: key("image"), requestedAt: .now)

        let indexURL: URL = directory.appendingPathComponent("index.json", isDirectory: false)
        let before: Data = try Data(contentsOf: indexURL)

        // When
        for _ in 0 ..< 3 {
            _ = await store.cachedDownload(for: key("image"), url: url)
        }

        // Then
        // Serving a hit is the hot path, so the access time for eviction stays in memory until the next real change.
        XCTAssertEqual(try Data(contentsOf: indexURL), before)
    }

    func testAnEntryWhosePayloadIsMissingIsDroppedWhenLookedUp() async throws {
        // Given
        let store: FileCacheStore = makeStore()

        try await store.store(makeDownload(body: "payload-bytes"), for: key("image"), requestedAt: .now)

        // When
        // The caches directory is reclaimable. The operating system can delete a payload without telling us.
        try FileManager.default.removeItem(at: directory.appendingPathComponent(key("image"), isDirectory: false))

        let cached: AtomDownload? = await store.cachedDownload(for: key("image"), url: url)
        let byteCount: Int = await store.currentByteCount

        // Then
        XCTAssertNil(cached)
        XCTAssertEqual(byteCount, 0)
    }

    func testALowerCapacityAppliesWhenTheStoreIsReopened() async throws {
        // Given
        let now: Date = .init(timeIntervalSince1970: 1_000_000)
        let body: String = .init(repeating: "x", count: 40)
        let first: FileCacheStore = makeStore(capacity: 1000)

        for (offset, name) in ["first", "second", "third"].enumerated() {
            try await first.store(makeDownload(body: body), for: key(name), requestedAt: .now, now: now.addingTimeInterval(TimeInterval(offset)))
        }

        // When
        let second: FileCacheStore = makeStore(capacity: 100)
        let byteCount: Int = await second.currentByteCount
        let oldest: AtomDownload? = await second.cachedDownload(for: key("first"), url: url, now: now)

        // Then
        XCTAssertEqual(byteCount, 80)
        XCTAssertNil(oldest)
    }

    func testAnUnreadableIndexStartsEmptyAndSweepsOnlyTheStoresOwnFiles() async throws {
        // Given
        try await makeStore().store(makeDownload(body: "payload-bytes"), for: key("image"), requestedAt: .now)

        let fileManager: FileManager = .default
        let unrelated: URL = directory.appendingPathComponent("notes.txt", isDirectory: false)
        let interrupted: URL = directory.appendingPathComponent(key("other") + ".tmp", isDirectory: false)

        try Data("not json".utf8).write(to: directory.appendingPathComponent("index.json", isDirectory: false))
        try Data("keep".utf8).write(to: unrelated)
        try Data("partial".utf8).write(to: interrupted)

        // When
        let reopened: FileCacheStore = makeStore()
        let byteCount: Int = await reopened.currentByteCount

        // Then
        // Without an index the payloads cannot be served, so they go rather than lingering unaccounted for. A file
        // the store did not name is not its to remove.
        XCTAssertEqual(byteCount, 0)
        XCTAssertFalse(fileManager.fileExists(atPath: directory.appendingPathComponent(key("image"), isDirectory: false).path))
        XCTAssertFalse(fileManager.fileExists(atPath: interrupted.path))
        XCTAssertTrue(fileManager.fileExists(atPath: unrelated.path))
    }

    func testAnIndexEntryWhoseKeyIsNotADigestNeverNamesAFile() async throws {
        // Given
        let outside: URL = directory.deletingLastPathComponent().appendingPathComponent("outside", isDirectory: false)
        let index: String = """
        {"../outside": {"byteCount": 4, "lastAccessedAt": 0, "storedAt": 0}}
        """

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: outside)
        try Data(index.utf8).write(to: directory.appendingPathComponent("index.json", isDirectory: false))

        // When
        let store: FileCacheStore = makeStore()
        let byteCount: Int = await store.currentByteCount

        await store.removeAll()

        // Then
        XCTAssertEqual(byteCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }

    func testSizesAreTakenFromTheFilesRatherThanTheIndex() async throws {
        // Given
        try await makeStore().store(makeDownload(body: "payload-bytes"), for: key("image"), requestedAt: .now)

        let indexURL: URL = directory.appendingPathComponent("index.json", isDirectory: false)
        let index: String = try String(contentsOf: indexURL, encoding: .utf8).replacingOccurrences(of: "\"byteCount\":13", with: "\"byteCount\":1")

        try Data(index.utf8).write(to: indexURL)

        // When
        let reopened: FileCacheStore = makeStore()
        let byteCount: Int = await reopened.currentByteCount

        // Then
        XCTAssertTrue(index.contains("\"byteCount\":1"))
        XCTAssertEqual(byteCount, 13)
    }

    func testAFailedStoreLeavesTheExistingEntryInPlace() async throws {
        // Given
        let store: FileCacheStore = makeStore()
        let missing: AtomDownload = try .init(fileURL: sources.appendingPathComponent("missing", isDirectory: false), response: makeResponse(statusCode: 200))

        try await store.store(makeDownload(body: "kept"), for: key("image"), requestedAt: .now)

        // When
        await store.store(missing, for: key("image"), requestedAt: .now)

        let served: AtomDownload? = await store.cachedDownload(for: key("image"), url: url)

        // Then
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(served).fileURL), Data("kept".utf8))
    }

    func testAStoreThatCannotUseItsDirectoryStoresNothing() async throws {
        // Given
        // A regular file where the directory should be, so nothing can be created inside it.
        try Data("in the way".utf8).write(to: directory)

        let store: FileCacheStore = makeStore()
        let download: AtomDownload = try makeDownload(body: "payload-bytes")

        // When
        await store.store(download, for: key("image"), requestedAt: .now)

        let cached: AtomDownload? = await store.cachedDownload(for: key("image"), url: url)

        // Then
        XCTAssertNil(cached)
        XCTAssertEqual(try Data(contentsOf: download.fileURL), Data("payload-bytes".utf8))
    }

    func testTwoStoresOverOneDirectoryServeWholeFilesOrNothing() async throws {
        // Given
        let first: FileCacheStore = makeStore()
        let second: FileCacheStore = makeStore()

        try await first.store(makeDownload(body: "one"), for: key("image"), requestedAt: .now)

        // When
        // Uncoordinated instances are a misconfiguration, but they must degrade to misses, never to a broken file.
        try await second.store(makeDownload(body: "two"), for: key("image"), requestedAt: .now)

        let replaced: AtomDownload? = await first.cachedDownload(for: key("image"), url: url)

        await second.removeAll()

        let removed: AtomDownload? = await first.cachedDownload(for: key("image"), url: url)

        // Then
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(replaced).fileURL), Data("two".utf8))
        XCTAssertNil(removed)
    }

    /// Returns the key a request for the given path would be stored under.
    ///
    /// - Parameters:
    ///   - name: The path component distinguishing the request.
    ///
    /// - Returns: The key.
    private func key(_ name: String) -> String {
        FileCachePlugin.key(for: URLRequest(url: url.appendingPathComponent(name, isDirectory: false)), userSession: nil)
    }

    /// Writes a body to a file and wraps it in a download carrying the given response.
    ///
    /// - Parameters:
    ///   - body:         The payload to write.
    ///   - statusCode:   The status code the response carries. Defaults to `200`.
    ///   - headerFields: The response header fields. Defaults to none.
    ///   - isCachedData: A flag indicating whether the download came from a cache. Defaults to `false`.
    ///
    /// - Returns: An `AtomDownload` instance.
    private func makeDownload(body: String, statusCode: Int = 200, headerFields: [String: String] = .init(), isCachedData: Bool = false) throws -> AtomDownload {
        let fileURL: URL = sources.appendingPathComponent(UUID().uuidString, isDirectory: false)

        try Data(body.utf8).write(to: fileURL)

        return try AtomDownload(fileURL: fileURL, response: makeResponse(statusCode: statusCode, headerFields: headerFields), isCachedData: isCachedData)
    }

    /// Builds a response carrying the given status code and header fields.
    ///
    /// - Parameters:
    ///   - statusCode:   The status code the response should carry.
    ///   - headerFields: The header fields the response should carry. Defaults to none.
    ///
    /// - Returns: An `HTTPURLResponse` instance.
    private func makeResponse(statusCode: Int, headerFields: [String: String] = .init()) throws -> HTTPURLResponse {
        try XCTUnwrap(HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: headerFields))
    }

    /// Creates a store over this test's directory.
    ///
    /// - Parameters:
    ///   - capacity:     The maximum total payload size. Defaults to one megabyte.
    ///   - expiresAfter: The lifetime of a stored payload. Defaults to the plugin's default.
    ///
    /// - Returns: A `FileCacheStore` instance.
    private func makeStore(capacity: Int = 1_000_000, expiresAfter: TimeInterval = FileCachePlugin.defaultExpiration) -> FileCacheStore {
        .init(capacity: capacity, expiresAfter: expiresAfter, directory: directory)
    }
}
