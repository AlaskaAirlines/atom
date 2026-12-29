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

// MARK: - FileCacheStoreTests

/// Every value read off the store is bound to a local before it is asserted on. `XCTAssert` and `XCTUnwrap`
/// take autoclosures that are not `async`, so an `await` written inside the parentheses does not compile once
/// SwiftFormat hoists it out to the call. Binding first sidesteps that and reads plainly.
final class FileCacheStoreTests: XCTestCase {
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

    func testAStoredPayloadIsServedAsACopyCarryingOnlyItsContentType() async throws {
        // Given
        let store: FileCacheStore = makeStore()
        let download: AtomDownload = try makeDownload(body: "payload-bytes", headerFields: ["Content-Type": "image/jpeg", "ETag": "abc123"])

        // When
        await store.store(download, for: key("image"), requestedAt: .now)

        let served: AtomDownload? = await store.cachedDownload(for: key("image"), url: url)
        let cached: AtomDownload = try XCTUnwrap(served)

        // Then
        XCTAssertTrue(cached.isCachedData)
        XCTAssertEqual(cached.statusCode, 200)
        XCTAssertEqual(cached.httpResponse?.url, url)
        XCTAssertEqual(cached.httpResponse?.value(forHTTPHeaderField: "Content-Type"), "image/jpeg")
        XCTAssertNil(cached.httpResponse?.value(forHTTPHeaderField: "ETag"))
        XCTAssertEqual(try Data(contentsOf: cached.fileURL), Data("payload-bytes".utf8))
        XCTAssertTrue(cached.fileURL.path.hasPrefix(AtomDownload.downloadsDirectory.path))

        // Storing copies the payload, so the file the caller was handed stays where it was.
        XCTAssertEqual(try Data(contentsOf: download.fileURL), Data("payload-bytes".utf8))
    }

    func testEveryHitIsServedAsItsOwnFile() async throws {
        // Given
        let store: FileCacheStore = makeStore()

        try await store.store(makeDownload(body: "payload-bytes"), for: key("image"), requestedAt: .now)

        let firstServed: AtomDownload? = await store.cachedDownload(for: key("image"), url: url)
        let first: AtomDownload = try XCTUnwrap(firstServed)

        // When
        // A caller that ignores the contract and writes to its file must not reach the store, or any other caller.
        try Data("overwritten".utf8).write(to: first.fileURL)

        let secondServed: AtomDownload? = await store.cachedDownload(for: key("image"), url: url)
        let second: AtomDownload = try XCTUnwrap(secondServed)

        // Then
        XCTAssertNotEqual(first.fileURL, second.fileURL)
        XCTAssertEqual(try Data(contentsOf: second.fileURL), Data("payload-bytes".utf8))
    }

    func testANoStoreResponseIsNotPersisted() async throws {
        // Given
        let store: FileCacheStore = makeStore()
        let download: AtomDownload = try makeDownload(body: "payload-bytes", headerFields: ["Cache-Control": "no-store"])

        // When
        await store.store(download, for: key("image"), requestedAt: .now)

        let cached: AtomDownload? = await store.cachedDownload(for: key("image"), url: url)

        // Then
        XCTAssertNil(cached)

        // The caller still gets their file. Refusing to cache is not refusing to download.
        XCTAssertTrue(FileManager.default.fileExists(atPath: download.fileURL.path))
    }

    func testNoStoreIsRecognizedRegardlessOfCaseOrCompany() async throws {
        // Given
        let store: FileCacheStore = makeStore()
        let download: AtomDownload = try makeDownload(body: "payload-bytes", headerFields: ["Cache-Control": "private, NO-STORE, max-age=600"])

        // When
        await store.store(download, for: key("image"), requestedAt: .now)

        let byteCount: Int = await store.currentByteCount

        // Then
        // The directive is matched case insensitively and among siblings, without teaching the cache to parse the
        // rest of the header. Every other directive here is deliberately ignored.
        XCTAssertEqual(byteCount, 0)
    }

    func testOnlyACompleteOKResponseIsStored() async throws {
        // Given
        let store: FileCacheStore = makeStore()

        // When
        for statusCode in [201, 202, 203, 204, 205, 206, 304] {
            try await store.store(makeDownload(body: "body", statusCode: statusCode), for: key("status-\(statusCode)"), requestedAt: .now)
        }

        try await store.store(makeDownload(body: ""), for: key("empty"), requestedAt: .now)

        let empty: AtomDownload? = await store.cachedDownload(for: key("empty"), url: url)
        let byteCount: Int = await store.currentByteCount

        // Then
        // Anything but a `200` is incomplete, empty by definition, or not the resource at all. An empty `200` is a
        // legitimate empty file.
        XCTAssertEqual(byteCount, 0)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(empty).fileURL).count, 0)
    }

    func testADownloadThatCameFromACacheIsNotStoredAgain() async throws {
        // Given
        let store: FileCacheStore = makeStore()

        // When
        try await store.store(makeDownload(body: "payload-bytes", isCachedData: true), for: key("image"), requestedAt: .now)

        let byteCount: Int = await store.currentByteCount

        // Then
        // Its age is unknown here. Storing it would restart a lifetime that has already partly run.
        XCTAssertEqual(byteCount, 0)
    }

    func testAnEntryIsServedUntilItsLifetimeHasRunFromTheMomentItWasStored() async throws {
        // Given
        let storedAt: Date = .init(timeIntervalSince1970: 1_000_000)
        let store: FileCacheStore = makeStore(expiresAfter: 60)

        try await store.store(makeDownload(body: "payload-bytes"), for: key("image"), requestedAt: .now, now: storedAt)

        // When
        let beforeTheBoundary: AtomDownload? = await store.cachedDownload(for: key("image"), url: url, now: storedAt.addingTimeInterval(59.999))
        let atTheBoundary: AtomDownload? = await store.cachedDownload(for: key("image"), url: url, now: storedAt.addingTimeInterval(60))
        let byteCount: Int = await store.currentByteCount

        // Then
        // The lifetime starts when the payload is stored, not when the transfer began, so a slow transfer keeps all
        // of it. An expired entry goes in the same step that found it.
        XCTAssertNotNil(beforeTheBoundary)
        XCTAssertNil(atTheBoundary)
        XCTAssertEqual(byteCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(key("image"), isDirectory: false).path))
    }

    func testServingAnEntryDoesNotExtendItsLifetime() async throws {
        // Given
        let storedAt: Date = .init(timeIntervalSince1970: 1_000_000)
        let store: FileCacheStore = makeStore(expiresAfter: 60)

        try await store.store(makeDownload(body: "payload-bytes"), for: key("image"), requestedAt: .now, now: storedAt)

        // When
        let early: AtomDownload? = await store.cachedDownload(for: key("image"), url: url, now: storedAt.addingTimeInterval(30))
        let late: AtomDownload? = await store.cachedDownload(for: key("image"), url: url, now: storedAt.addingTimeInterval(61))

        // Then
        XCTAssertNotNil(early)
        XCTAssertNil(late)
    }

    func testAnEntryDatedInTheFutureIsTreatedAsExpired() async throws {
        // Given
        let now: Date = .init(timeIntervalSince1970: 1_000_000)
        let store: FileCacheStore = makeStore(expiresAfter: 60)

        // When
        // The clock was set back after the entry was stored. Its age would be negative, which must not read as fresh.
        try await store.store(makeDownload(body: "payload-bytes"), for: key("image"), requestedAt: .now, now: now.addingTimeInterval(3600))

        let cached: AtomDownload? = await store.cachedDownload(for: key("image"), url: url, now: now)

        // Then
        XCTAssertNil(cached)
    }

    func testNoCapacityOrNoLifetimeStoresNothing() async throws {
        // Given
        let stores: [FileCacheStore] = [
            makeStore(capacity: 0),
            makeStore(capacity: -1),
            makeStore(expiresAfter: 0),
            makeStore(expiresAfter: -1),
            makeStore(expiresAfter: .nan),
        ]

        // When
        var byteCounts: [Int] = .init()

        for store in stores {
            try await store.store(makeDownload(body: "payload-bytes"), for: key("image"), requestedAt: .now)

            let byteCount: Int = await store.currentByteCount

            byteCounts.append(byteCount)
        }

        // Then
        XCTAssertEqual(byteCounts, [0, 0, 0, 0, 0])
    }

    func testEvictionRemovesLeastRecentlyUsedEntriesDownToTheLowWaterMark() async throws {
        // Given
        // Capacity of 100 bytes, low water mark of 90. Each payload is 40 bytes.
        let store: FileCacheStore = makeStore(capacity: 100)
        let body: String = .init(repeating: "x", count: 40)
        let now: Date = .init(timeIntervalSince1970: 1_000_000)

        try await store.store(makeDownload(body: body), for: key("first"), requestedAt: .now, now: now)
        try await store.store(makeDownload(body: body), for: key("second"), requestedAt: .now, now: now.addingTimeInterval(1))

        // Serving the first makes the second the least recently used.
        _ = await store.cachedDownload(for: key("first"), url: url, now: now.addingTimeInterval(2))

        // When
        try await store.store(makeDownload(body: body), for: key("third"), requestedAt: .now, now: now.addingTimeInterval(3))

        // Then
        // 120 bytes exceeds 100, so the least recently used goes until the total is at or below 90.
        let first: AtomDownload? = await store.cachedDownload(for: key("first"), url: url, now: now.addingTimeInterval(4))
        let second: AtomDownload? = await store.cachedDownload(for: key("second"), url: url, now: now.addingTimeInterval(4))
        let third: AtomDownload? = await store.cachedDownload(for: key("third"), url: url, now: now.addingTimeInterval(4))
        let byteCount: Int = await store.currentByteCount

        XCTAssertNotNil(first)
        XCTAssertNil(second)
        XCTAssertNotNil(third)
        XCTAssertEqual(byteCount, 80)
    }

    func testAPayloadThatFitsTheCapacityExactlyIsStoredAndALargerOneIsNot() async throws {
        // Given
        let store: FileCacheStore = makeStore(capacity: 40)

        try await store.store(makeDownload(body: "small"), for: key("small"), requestedAt: .now)

        // When
        try await store.store(makeDownload(body: .init(repeating: "x", count: 41)), for: key("larger"), requestedAt: .now)

        let afterLarger: Int = await store.currentByteCount

        try await store.store(makeDownload(body: .init(repeating: "x", count: 40)), for: key("exact"), requestedAt: .now)

        let afterExact: Int = await store.currentByteCount
        let small: AtomDownload? = await store.cachedDownload(for: key("small"), url: url)

        // Then
        // An oversized payload is passed over without disturbing anything. One that fits takes the room it needs.
        XCTAssertEqual(afterLarger, 5)
        XCTAssertEqual(afterExact, 40)
        XCTAssertNil(small)
    }

    func testReplacingAnEntryCountsOnlyItsNewSize() async throws {
        // Given
        let store: FileCacheStore = makeStore()

        try await store.store(makeDownload(body: "old"), for: key("image"), requestedAt: .now)

        // When
        try await store.store(makeDownload(body: "newer-and-longer"), for: key("image"), requestedAt: .now)

        let served: AtomDownload? = await store.cachedDownload(for: key("image"), url: url)
        let byteCount: Int = await store.currentByteCount

        // Then
        XCTAssertEqual(byteCount, 16)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(served).fileURL), Data("newer-and-longer".utf8))
    }

    func testRemovingEntriesDeletesTheirPayloadsFromDisk() async throws {
        // Given
        let store: FileCacheStore = makeStore()

        try await store.store(makeDownload(body: "first"), for: key("first"), requestedAt: .now)
        try await store.store(makeDownload(body: "second"), for: key("second"), requestedAt: .now)

        // When
        await store.remove(for: key("first"))

        let afterRemove: [String] = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()

        await store.removeAll()

        let afterRemoveAll: [String] = try FileManager.default.contentsOfDirectory(atPath: directory.path)

        // Then
        // Removal is not only a matter of the index. The files go too, so nothing removed lingers on disk.
        XCTAssertEqual(afterRemove, [key("second"), "index.json"].sorted())
        XCTAssertEqual(afterRemoveAll, ["index.json"])
    }

    func testARemovalKeepsOutEveryTransferRequestedBeforeIt() async throws {
        // Given
        let store: FileCacheStore = makeStore()
        let requestedBefore: ContinuousClock.Instant = .now

        // A caller missed the key and is still downloading it, which is the only way a transfer reaches the store.
        _ = await store.cachedDownload(for: key("image"), url: url)

        // When
        await store.remove(for: key("image"))
        try await store.store(makeDownload(body: "stale"), for: key("image"), requestedAt: requestedBefore)

        let afterRemove: Int = await store.currentByteCount

        _ = await store.cachedDownload(for: key("image"), url: url)

        await store.removeAll()
        try await store.store(makeDownload(body: "stale"), for: key("image"), requestedAt: requestedBefore)

        let afterRemoveAll: Int = await store.currentByteCount

        _ = await store.cachedDownload(for: key("image"), url: url)

        try await store.store(makeDownload(body: "fresh"), for: key("image"), requestedAt: .now)

        let afterFreshTransfer: Int = await store.currentByteCount

        // Then
        XCTAssertEqual(afterRemove, 0)
        XCTAssertEqual(afterRemoveAll, 0)
        XCTAssertEqual(afterFreshTransfer, 5)
    }

    func testARemovalReachesOnlyDownloadsOfItsOwnKey() async throws {
        // Given
        let store: FileCacheStore = makeStore()
        let requestedBefore: ContinuousClock.Instant = .now

        _ = await store.cachedDownload(for: key("first"), url: url)
        _ = await store.cachedDownload(for: key("second"), url: url)

        // When
        await store.remove(for: key("first"))
        await store.remove(for: key("absent"))
        try await store.store(makeDownload(body: "first"), for: key("first"), requestedAt: requestedBefore)
        try await store.store(makeDownload(body: "second"), for: key("second"), requestedAt: requestedBefore)

        let first: AtomDownload? = await store.cachedDownload(for: key("first"), url: url)
        let second: AtomDownload? = await store.cachedDownload(for: key("second"), url: url)

        // Then
        XCTAssertNil(first)
        XCTAssertNotNil(second)
    }

    func testARemovalIsForgottenOnceNoDownloadOfItsKeyIsUnderWay() async throws {
        // Given
        let store: FileCacheStore = makeStore()
        let requestedBefore: ContinuousClock.Instant = .now

        // A caller missed the key and its transfer failed, so it stores nothing.
        _ = await store.cachedDownload(for: key("image"), url: url)
        await store.endDownload(for: key("image"))

        // When
        // With nobody downloading the key there is nothing for the removal to keep out, so it leaves nothing behind. A
        // store dated before it is accepted, which proves no removal was kept.
        await store.remove(for: key("image"))
        try await store.store(makeDownload(body: "payload"), for: key("image"), requestedAt: requestedBefore)

        let byteCount: Int = await store.currentByteCount

        // Then
        XCTAssertEqual(byteCount, 7)
    }

    func testATransferIsStoredOnceAndNeverOverANewerOne() async throws {
        // Given
        let storedAt: Date = .init(timeIntervalSince1970: 1_000_000)
        let older: ContinuousClock.Instant = .now
        let newer: ContinuousClock.Instant = .now
        let store: FileCacheStore = makeStore(expiresAfter: 60)

        try await store.store(makeDownload(body: "newer"), for: key("image"), requestedAt: newer, now: storedAt)

        // When
        // A caller that shared the transfer stores it again later, and an older transfer finishes last.
        try await store.store(makeDownload(body: "newer"), for: key("image"), requestedAt: newer, now: storedAt.addingTimeInterval(30))
        try await store.store(makeDownload(body: "older"), for: key("image"), requestedAt: older, now: storedAt.addingTimeInterval(30))

        let served: AtomDownload? = await store.cachedDownload(for: key("image"), url: url, now: storedAt.addingTimeInterval(45))
        let expired: AtomDownload? = await store.cachedDownload(for: key("image"), url: url, now: storedAt.addingTimeInterval(61))

        // Then
        // The entry is the first store of the newer transfer, so its lifetime runs from that store, not the repeat.
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(served).fileURL), Data("newer".utf8))
        XCTAssertNil(expired)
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
