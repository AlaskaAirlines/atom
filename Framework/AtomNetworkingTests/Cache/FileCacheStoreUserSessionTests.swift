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

// MARK: - FileCacheStoreUserSessionTests

/// Which user session can read, store and keep a file, and what becomes of its files when they cannot be removed.
///
/// A new store over the same directory stands in for the application being launched again. Nothing is carried over in
/// memory.
final class FileCacheStoreUserSessionTests: XCTestCase {
    // MARK: - Properties

    /// A fresh cache directory per test, so no test can see another's entries.
    private var directory: URL = .init(fileURLWithPath: NSTemporaryDirectory())

    /// A fresh directory per test for the files a transfer would hand the store.
    private var sources: URL = .init(fileURLWithPath: NSTemporaryDirectory())

    /// The URL every stored file is returned for.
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

    func testAnEndedSessionCannotReadStoreOrKeepAFile() async throws {
        // Given
        // The identifier is used again, so both sessions have the same cache keys.
        let identifier: UUID = .init()
        let store: FileCacheStore = makeStore()

        await store.beginUserSession(identifier: identifier)

        let ended: UserSession = store.userSession

        try await store.endUserSession()

        await store.beginUserSession(identifier: identifier)

        let current: UserSession = store.userSession
        let key: String = key("image", userSession: current)

        XCTAssertEqual(self.key("image", userSession: ended), key)

        // When
        try await store.store(makeDownload(body: "late"), for: key, requestedAt: .now, userSession: ended)

        let afterLateDownload: AtomDownload? = await store.cachedDownload(for: key, url: url, userSession: current)

        try await store.store(makeDownload(body: "current"), for: key, requestedAt: .now, userSession: current)

        let readAfterEnding: AtomDownload? = await store.cachedDownload(for: key, url: url, userSession: ended)
        let cached: AtomDownload? = await store.cachedDownload(for: key, url: url, userSession: current)
        let transferred: AtomDownload = try makeDownload(body: "late")
        var thrownError: AtomError?

        do {
            _ = try await store.retained(transferred, for: ended)
        } catch {
            thrownError = error
        }

        // Then
        XCTAssertNil(afterLateDownload)
        XCTAssertNil(readAfterEnding)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(cached).fileURL), Data("current".utf8))
        XCTAssertEqual(thrownError?.stringValue, "session")
        XCTAssertFalse(FileManager.default.fileExists(atPath: transferred.fileURL.path))
    }

    func testSharedAndUserFilesShareOneCapacity() async throws {
        // Given
        let now: Date = .init(timeIntervalSince1970: 1_000_000)
        let body: String = .init(repeating: "x", count: 40)
        let store: FileCacheStore = makeStore(capacity: 100)

        await store.beginUserSession(identifier: .init())

        let userSession: UserSession = store.userSession
        let shared: String = key("first", userSession: nil)
        let firstUser: String = key("second", userSession: userSession)
        let secondUser: String = key("third", userSession: userSession)
        let lastShared: String = key("fourth", userSession: nil)

        try await store.store(makeDownload(body: body), for: shared, requestedAt: .now, userSession: nil, now: now)
        try await store.store(makeDownload(body: body), for: firstUser, requestedAt: .now, userSession: userSession, now: now.addingTimeInterval(1))

        // Reading the shared file leaves the user's file as the least recently used.
        _ = await store.cachedDownload(for: shared, url: url, userSession: nil, now: now.addingTimeInterval(2))

        // When
        try await store.store(makeDownload(body: body), for: secondUser, requestedAt: .now, userSession: userSession, now: now.addingTimeInterval(3))

        let afterUserFile: [String] = try cachedKeys()

        try await store.store(makeDownload(body: body), for: lastShared, requestedAt: .now, userSession: nil, now: now.addingTimeInterval(4))

        let afterSharedFile: [String] = try cachedKeys()
        let byteCount: Int = await store.currentByteCount

        // Then
        // Neither kind of file is preferred. Only the time each was last used decides.
        XCTAssertEqual(afterUserFile, [shared, secondUser].sorted())
        XCTAssertEqual(afterSharedFile, [secondUser, lastShared].sorted())
        XCTAssertEqual(byteCount, 80)
    }

    func testReadingUserFilesAndBeginningTheSameSessionDoNotWriteTheIndex() async throws {
        // Given
        let identifier: UUID = .init()

        _ = try await makeStoreHoldingUserFile(identifier: identifier)

        let relaunched: FileCacheStore = makeStore()
        let fileNumber: Int = try indexFileNumber()

        // When
        for _ in 0 ..< 3 {
            await relaunched.beginUserSession(identifier: identifier)

            let userSession: UserSession = relaunched.userSession
            let cached: AtomDownload? = await relaunched.cachedDownload(for: key("image", userSession: userSession), url: url, userSession: userSession)

            XCTAssertNotNil(cached)
        }

        // Then
        // Every write replaces the file, which gives it a new number.
        XCTAssertEqual(try indexFileNumber(), fileNumber)
    }

    func testFilesLeftByAnEarlierSessionAreRemovedAtLaunch() async throws {
        // Given
        // The application terminated without ending the session, or before it could begin to remove the files.
        let launches: [@Sendable (FileCacheStore) async throws -> Void] = [
            { await $0.beginUserSession(identifier: .init()) },
            { try await $0.endUserSession() },
        ]

        for launch in launches {
            _ = try await makeStoreHoldingUserFile(identifier: .init())

            XCTAssertEqual(try cachedKeys().count, 1)

            // When
            let relaunched: FileCacheStore = makeStore()

            try await launch(relaunched)

            let byteCount: Int = await relaunched.currentByteCount

            // Then
            XCTAssertEqual(try cachedKeys(), .init())
            XCTAssertEqual(byteCount, 0)
        }
    }

    func testARemovalInterruptedAfterTheIndexWasSavedIsFinishedAtLaunch() async throws {
        // Given
        let identifier: UUID = .init()
        let store: FileCacheStore = try await makeStoreHoldingUserFile(identifier: identifier)
        let key: String = key("image", userSession: store.userSession)
        let cachedFile: URL = directory.appendingPathComponent(key, isDirectory: false)
        let content: Data = try .init(contentsOf: cachedFile)

        try await store.endUserSession()

        // The application terminated before the file was removed, or while it was still being copied.
        try content.write(to: cachedFile)
        try content.write(to: cachedFile.appendingPathExtension("tmp"))

        // When
        let relaunched: FileCacheStore = makeStore()

        await relaunched.beginUserSession(identifier: identifier)

        let cached: AtomDownload? = await relaunched.cachedDownload(for: key, url: url, userSession: relaunched.userSession)

        // Then
        XCTAssertNil(cached)
        XCTAssertEqual(try cachedKeys(), .init())
    }

    func testAFileThatCannotBeRemovedIsReportedAndNeverReturned() async throws {
        // Given
        let identifier: UUID = .init()
        let store: FileCacheStore = try await makeStoreHoldingUserFile(identifier: identifier)
        let key: String = key("image", userSession: store.userSession)
        let cachedFile: URL = directory.appendingPathComponent(key, isDirectory: false)

        try setLocked(true, at: cachedFile)

        defer { try? setLocked(false, at: cachedFile) }

        // When
        var thrownError: AtomError?

        do {
            try await store.endUserSession()
        } catch {
            thrownError = error
        }

        // Even the same identifier does not make the file available again, now or after the next launch.
        await store.beginUserSession(identifier: identifier)

        let relaunched: FileCacheStore = makeStore()

        await relaunched.beginUserSession(identifier: identifier)

        let cached: AtomDownload? = await store.cachedDownload(for: key, url: url, userSession: store.userSession)
        let cachedAfterRelaunch: AtomDownload? = await relaunched.cachedDownload(for: key, url: url, userSession: relaunched.userSession)

        XCTAssertEqual(try cachedKeys(), [key])

        try setLocked(false, at: cachedFile)
        try await store.endUserSession()

        // Then
        XCTAssertEqual(thrownError?.stringValue, "session")
        XCTAssertNil(cached)
        XCTAssertNil(cachedAfterRelaunch)
        XCTAssertEqual(try cachedKeys(), .init())
    }

    func testTheNextSessionIsNotAffectedByAFileThatCannotBeRemoved() async throws {
        // Given
        let store: FileCacheStore = try await makeStoreHoldingUserFile(identifier: .init())
        let previousKey: String = key("image", userSession: store.userSession)
        let previousFile: URL = directory.appendingPathComponent(previousKey, isDirectory: false)

        try setLocked(true, at: previousFile)

        defer { try? setLocked(false, at: previousFile) }

        // When
        await store.beginUserSession(identifier: .init())

        let userSession: UserSession = store.userSession
        let nextKey: String = key("image", userSession: userSession)

        try await store.store(makeDownload(body: "next"), for: nextKey, requestedAt: .now, userSession: userSession)

        let previous: AtomDownload? = await store.cachedDownload(for: previousKey, url: url, userSession: userSession)
        let cached: AtomDownload? = await store.cachedDownload(for: nextKey, url: url, userSession: userSession)
        let content: Data = try .init(contentsOf: XCTUnwrap(cached).fileURL)
        let byteCount: Int = await store.currentByteCount

        try setLocked(false, at: previousFile)
        try await store.endUserSession()

        // Then
        XCTAssertNil(previous)
        XCTAssertEqual(content, Data("next".utf8))
        XCTAssertEqual(byteCount, 4)
        XCTAssertEqual(try cachedKeys(), .init())
    }

    func testAReturnedFileThatCannotBeRemovedIsRemovedByTheNextCall() async throws {
        // Given
        let store: FileCacheStore = try await makeStoreHoldingUserFile(identifier: .init())
        let key: String = key("image", userSession: store.userSession)
        let cached: AtomDownload? = await store.cachedDownload(for: key, url: url, userSession: store.userSession)
        let returnedFile: URL = try XCTUnwrap(cached).fileURL

        try setLocked(true, at: returnedFile)

        defer { try? setLocked(false, at: returnedFile) }

        // When
        var thrownError: AtomError?

        do {
            try await store.endUserSession()
        } catch {
            thrownError = error
        }

        // One file that cannot be removed does not keep the others.
        XCTAssertEqual(try cachedKeys(), .init())
        XCTAssertTrue(FileManager.default.fileExists(atPath: returnedFile.path))

        try setLocked(false, at: returnedFile)
        try await store.endUserSession()

        // Then
        XCTAssertEqual(thrownError?.stringValue, "session")
        XCTAssertFalse(FileManager.default.fileExists(atPath: returnedFile.path))
    }

    func testFilesAreRemovedWhenTheIndexCannotBeSaved() async throws {
        // Given
        let identifier: UUID = .init()
        let indexURL: URL = directory.appendingPathComponent("index.json", isDirectory: false)
        let store: FileCacheStore = try await makeStoreHoldingUserFile(identifier: identifier)
        let key: String = key("image", userSession: store.userSession)

        try setLocked(true, at: indexURL)

        defer { try? setLocked(false, at: indexURL) }

        // When
        try await store.endUserSession()

        // The index still lists the file, which is no longer there.
        let relaunched: FileCacheStore = makeStore()

        await relaunched.beginUserSession(identifier: identifier)

        let cached: AtomDownload? = await relaunched.cachedDownload(for: key, url: url, userSession: relaunched.userSession)

        // Then
        XCTAssertTrue(try String(contentsOf: indexURL, encoding: .utf8).contains(key))
        XCTAssertEqual(try cachedKeys(), .init())
        XCTAssertNil(cached)
    }

    func testDamagedStorageRestoresNothing() async throws {
        // Given
        let directory: URL = directory
        let damages: [String: @Sendable (String) throws -> Void] = [
            "corrupted index": { _ in try Data("not json".utf8).write(to: directory.appendingPathComponent("index.json", isDirectory: false)) },
            "missing directory": { _ in try FileManager.default.removeItem(at: directory) },
            "missing file": { try FileManager.default.removeItem(at: directory.appendingPathComponent($0, isDirectory: false)) },
        ]

        for (name, damage) in damages {
            let identifier: UUID = .init()
            let store: FileCacheStore = try await makeStoreHoldingUserFile(identifier: identifier)
            let key: String = key("image", userSession: store.userSession)

            // When
            try damage(key)

            let relaunched: FileCacheStore = makeStore()

            await relaunched.beginUserSession(identifier: identifier)

            let cached: AtomDownload? = await relaunched.cachedDownload(for: key, url: url, userSession: relaunched.userSession)

            // Ending a session with nothing to remove is not a failure.
            try await relaunched.endUserSession()
            try await store.endUserSession()

            // Then
            XCTAssertNil(cached, name)
            XCTAssertEqual(try cachedKeys(), .init(), name)
        }
    }

    func testEndingASessionLeavesFilesTheCacheDoesNotOwn() async throws {
        // Given
        let store: FileCacheStore = try await makeStoreHoldingUserFile(identifier: .init())
        let unrelatedFiles: [URL] = [
            directory.appendingPathComponent("notes.txt", isDirectory: false),
            AtomDownload.downloadsDirectory.appendingPathComponent(UUID().uuidString, isDirectory: false),
        ]

        for unrelatedFile in unrelatedFiles {
            try Data("keep".utf8).write(to: unrelatedFile)
        }

        // When
        try await store.endUserSession()

        // Then
        XCTAssertEqual(try cachedKeys(), .init())

        for unrelatedFile in unrelatedFiles {
            XCTAssertEqual(try Data(contentsOf: unrelatedFile), Data("keep".utf8))
        }
    }

    /// Returns the names of the cached files and temporary copies on disk, whether or not the index lists them, in order.
    private func cachedKeys() throws -> [String] {
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return .init()
        }

        let names: [String] = try FileManager.default.contentsOfDirectory(atPath: directory.path)

        return names.filter { !["index.json", "notes.txt"].contains($0) }.sorted()
    }

    /// Returns the number the file system gave the index when it was last written.
    private func indexFileNumber() throws -> Int {
        let path: String = directory.appendingPathComponent("index.json", isDirectory: false).path

        return try XCTUnwrap(FileManager.default.attributesOfItem(atPath: path)[.systemFileNumber] as? Int)
    }

    /// Returns the key a request for the given path would be stored under.
    ///
    /// - Parameters:
    ///   - name:        The path component distinguishing the request.
    ///   - userSession: The user session the file belongs to, or `nil` if the file is shared.
    private func key(_ name: String, userSession: UserSession?) -> String {
        FileCachePlugin.key(for: URLRequest(url: url.appendingPathComponent(name, isDirectory: false)), userSession: userSession)
    }

    /// Writes a body to a file named after it and wraps it in a successful download.
    ///
    /// - Parameters:
    ///   - body: The content to write.
    private func makeDownload(body: String) throws -> AtomDownload {
        let fileURL: URL = sources.appendingPathComponent(body, isDirectory: false)

        try Data(body.utf8).write(to: fileURL)

        return AtomDownload(fileURL: fileURL, response: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
    }

    /// Creates a store over this test's directory.
    ///
    /// - Parameters:
    ///   - capacity: The maximum size of the cache, in bytes. Defaults to one megabyte.
    private func makeStore(capacity: Int = 1_000_000) -> FileCacheStore {
        .init(capacity: capacity, expiresAfter: FileCachePlugin.defaultExpiration, directory: directory)
    }

    /// Creates a store over this test's directory and caches one file for a user session.
    ///
    /// - Parameters:
    ///   - identifier: The identifier of the user session.
    private func makeStoreHoldingUserFile(identifier: UUID) async throws -> FileCacheStore {
        let store: FileCacheStore = makeStore()

        await store.beginUserSession(identifier: identifier)

        let userSession: UserSession = store.userSession

        try await store.store(makeDownload(body: "private"), for: key("image", userSession: userSession), requestedAt: .now, userSession: userSession)

        return store
    }

    /// Locks or unlocks a file. A locked file cannot be removed or replaced.
    ///
    /// - Parameters:
    ///   - isLocked: A flag indicating whether the file is locked.
    ///   - fileURL:  The URL of the file.
    private func setLocked(_ isLocked: Bool, at fileURL: URL) throws {
        try FileManager.default.setAttributes([.immutable: isLocked], ofItemAtPath: fileURL.path)
    }
}
