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

// MARK: - FileCachePluginUserSessionTests

/// Who can reach a file cached with the `.user` policy, and for how long.
///
/// Every guest has a unique name, so a file found on disk can only have come from the test looking for it.
final class FileCachePluginUserSessionTests: XCTestCase {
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

    func testAUserFileIsReusedThroughoutItsSession() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)

        await service.signIn(guest)

        // When
        let first: AtomDownload = try await service.download(.user)
        let second: AtomDownload = try await service.download(.user)

        // Then
        XCTAssertFalse(first.isCachedData)
        XCTAssertTrue(second.isCachedData)
        XCTAssertNotEqual(first.fileURL, second.fileURL)
        XCTAssertEqual(try Data(contentsOf: second.fileURL), GuestURLProtocol.content(for: guest))
        XCTAssertEqual(GuestURLProtocol.guests, [guest])
    }

    func testAUserFileSurvivesATokenRefresh() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)

        await service.signIn(guest)

        _ = try await service.download(.user)

        // When
        service.credentials.tokenCredential = .init(accessToken: "refreshed", expiresAt: .distantFuture, refreshToken: "refresh")

        let download: AtomDownload = try await service.download(.user)

        // Then
        XCTAssertTrue(download.isCachedData)
        XCTAssertEqual(try Data(contentsOf: download.fileURL), GuestURLProtocol.content(for: guest))
        XCTAssertEqual(GuestURLProtocol.guests, [guest])
    }

    func testAUserFileIsRestoredWithItsSessionAfterARelaunch() async throws {
        // Given
        let identifier: UUID = .init()
        let previous: GuestService = try .init(directory: directory)

        await previous.signIn(guest, identifier: identifier)

        _ = try await previous.download(.user)

        // When
        let relaunched: GuestService = try .init(directory: directory)

        await relaunched.signIn(guest, identifier: identifier)

        let download: AtomDownload = try await relaunched.download(.user)

        // Then
        XCTAssertTrue(download.isCachedData)
        XCTAssertEqual(try Data(contentsOf: download.fileURL), GuestURLProtocol.content(for: guest))
        XCTAssertEqual(GuestURLProtocol.guests, [guest])
    }

    func testARelaunchWithoutASessionDoesNotReadAUserFile() async throws {
        // Given
        let previous: GuestService = try .init(directory: directory)

        await previous.signIn(guest)

        _ = try await previous.download(.user)

        // When
        let relaunched: GuestService = try .init(directory: directory)
        let first: AtomDownload = try await relaunched.download(.user)
        let second: AtomDownload = try await relaunched.download(.user)

        // Then
        // A file on disk says nothing about who is signed in now.
        XCTAssertFalse(first.isCachedData)
        XCTAssertFalse(second.isCachedData)
        XCTAssertEqual(GuestURLProtocol.guests, [guest, "nobody", "nobody"])
    }

    func testARelaunchAsAnotherGuestRemovesTheFilesOfThePreviousOne() async throws {
        // Given
        let previous: GuestService = try .init(directory: directory)

        await previous.signIn(guest)

        _ = try await previous.download(.user)
        _ = try await previous.download(.shared, resource: "/shared")

        // When
        let relaunched: GuestService = try .init(directory: directory)

        await relaunched.signIn(nextGuest)

        let userFile: AtomDownload = try await relaunched.download(.user)
        let sharedFile: AtomDownload = try await relaunched.download(.shared, resource: "/shared")

        // Then
        XCTAssertFalse(userFile.isCachedData)
        XCTAssertEqual(try Data(contentsOf: userFile.fileURL), GuestURLProtocol.content(for: nextGuest))
        XCTAssertTrue(sharedFile.isCachedData)
        XCTAssertEqual(GuestURLProtocol.guests, [guest, guest, nextGuest])
    }

    func testEndingASessionRemovesItsFilesAndKeepsSharedOnes() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)

        await service.signIn(guest)

        // One file per way a caller can be handed one: from the service, from the cache, and with caching disabled.
        let userFiles: [AtomDownload] = try await [service.download(.user), service.download(.user), service.download(.disabled, resource: "/document")]

        service.credentials.tokenCredential = .init(accessToken: nextGuest, expiresAt: .distantFuture, refreshToken: "refresh")

        let sharedFiles: [AtomDownload] = try await [service.download(.shared, resource: "/shared"), service.download(.shared, resource: "/shared")]

        XCTAssertEqual(userFiles.map(\.isCachedData), [false, true, false])
        XCTAssertEqual(sharedFiles.map(\.isCachedData), [false, true])
        XCTAssertEqual(service.files(for: guest).count, 4)

        // When
        try await service.signOut()

        let sharedFile: AtomDownload = try await service.download(.shared, resource: "/shared")
        let byteCount: Int = await service.plugin.currentByteCount

        // Then
        XCTAssertEqual(service.files(for: guest), .init())
        XCTAssertTrue(sharedFile.isCachedData)
        XCTAssertEqual(byteCount, GuestURLProtocol.content(for: nextGuest).count)

        for sharedFile in sharedFiles {
            XCTAssertEqual(try Data(contentsOf: sharedFile.fileURL), GuestURLProtocol.content(for: nextGuest))
        }
    }

    func testSigningInAgainDoesNotRestoreRemovedFiles() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)

        await service.signIn(guest)

        _ = try await service.download(.user)

        // When
        try await service.signOut()

        await service.signIn(guest)

        let download: AtomDownload = try await service.download(.user)

        // Then
        XCTAssertFalse(download.isCachedData)
        XCTAssertEqual(GuestURLProtocol.guests, [guest, guest])
    }

    func testAUserFileIsReturnedButNotCachedWithoutASession() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)

        // When
        let download: AtomDownload = try await service.download(.user)
        let sharedFile: AtomDownload = try await service.download(.shared)

        // Then
        // Having no session says nothing about whether the request is authorized, so the download goes ahead. It is not
        // turned into a shared file either, which the second download shows.
        XCTAssertEqual(try Data(contentsOf: download.fileURL), GuestURLProtocol.content(for: "nobody"))
        XCTAssertFalse(sharedFile.isCachedData)
        XCTAssertEqual(GuestURLProtocol.guests, ["nobody", "nobody"])
    }

    func testAUserFileIsAvailableOfflineOnlyToItsSession() async throws {
        // Given
        let identifier: UUID = .init()
        let monitor: StubMonitor = .init(value: ConnectivitySnapshot(status: .unsatisfied, changedAt: ContinuousClock().now - .seconds(60)))
        let previous: GuestService = try .init(directory: directory)

        await previous.signIn(guest, identifier: identifier)

        _ = try await previous.download(.user)

        // When
        let offline: GuestService = try .init(directory: directory, trailingPlugins: [ConnectivityPlugin(monitor: monitor, settlingInterval: .seconds(3))])
        var thrownError: AtomError?

        do {
            _ = try await offline.download(.user)
        } catch {
            thrownError = error
        }

        await offline.signIn(guest, identifier: identifier)

        let restored: AtomDownload = try await offline.download(.user)

        // Then
        XCTAssertEqual(thrownError?.stringValue, "connectivity")
        XCTAssertTrue(restored.isCachedData)
        XCTAssertEqual(GuestURLProtocol.guests, [guest])
    }

    func testAUserFileIsNeverReturnedForAnotherPolicy() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)

        await service.signIn(guest)

        _ = try await service.download(.user)

        try await service.signOut()

        await service.signIn(nextGuest)

        // When
        // The endpoint changed its policy, or another feature declares the same URL differently.
        for fileCaching in [FileCaching.disabled, .shared] {
            let download: AtomDownload = try await service.download(fileCaching)

            // Then
            XCTAssertFalse(download.isCachedData, "\(fileCaching)")
            XCTAssertEqual(try Data(contentsOf: download.fileURL), GuestURLProtocol.content(for: nextGuest), "\(fileCaching)")
        }
    }

    func testRemovingAFileAffectsOnlyItsOwnPolicy() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)

        await service.signIn(guest)

        _ = try await service.download(.shared)
        _ = try await service.download(.user)

        // When
        try await service.plugin.remove(for: DownloadEndpoint(fileCaching: .disabled))

        let sharedAfterDisabled: AtomDownload = try await service.download(.shared)
        let userAfterDisabled: AtomDownload = try await service.download(.user)

        try await service.plugin.remove(for: DownloadEndpoint(fileCaching: .user))

        let sharedAfterUser: AtomDownload = try await service.download(.shared)
        let userAfterUser: AtomDownload = try await service.download(.user)

        try await service.plugin.remove(for: DownloadEndpoint(fileCaching: .shared))

        let userAfterShared: AtomDownload = try await service.download(.user)
        let sharedAfterShared: AtomDownload = try await service.download(.shared)

        // Then
        XCTAssertTrue(sharedAfterDisabled.isCachedData)
        XCTAssertTrue(userAfterDisabled.isCachedData)
        XCTAssertTrue(sharedAfterUser.isCachedData)
        XCTAssertFalse(userAfterUser.isCachedData)
        XCTAssertTrue(userAfterShared.isCachedData)
        XCTAssertFalse(sharedAfterShared.isCachedData)
    }

    func testRemoveAllRemovesUserFilesWithoutEndingTheSession() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)

        await service.signIn(guest)

        let returned: AtomDownload = try await service.download(.user)

        // When
        await service.plugin.removeAll()

        let byteCount: Int = await service.plugin.currentByteCount
        let afterRemoval: AtomDownload = try await service.download(.user)
        let cachedAgain: AtomDownload = try await service.download(.user)

        // Then
        XCTAssertEqual(byteCount, 0)
        XCTAssertFalse(afterRemoval.isCachedData)
        XCTAssertTrue(cachedAgain.isCachedData)
        XCTAssertEqual(try Data(contentsOf: returned.fileURL), GuestURLProtocol.content(for: guest))
    }

    func testAFileThatDoesNotFitTheCacheIsStillRemovedWithItsSession() async throws {
        // Given
        let service: GuestService = try .init(directory: directory, capacity: 1)

        await service.signIn(guest)

        let download: AtomDownload = try await service.download(.user)
        let byteCount: Int = await service.plugin.currentByteCount

        XCTAssertEqual(try Data(contentsOf: download.fileURL), GuestURLProtocol.content(for: guest))
        XCTAssertEqual(byteCount, 0)

        // When
        try await service.signOut()

        // Then
        XCTAssertEqual(service.files(for: guest), .init())
    }

    func testAFileOwnedByAnotherPluginIsNotRemovedWithTheSession() async throws {
        // Given
        let fileURL: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: false)

        try GuestURLProtocol.content(for: guest).write(to: fileURL)

        defer { try? FileManager.default.removeItem(at: fileURL) }

        let service: GuestService = try .init(directory: directory, trailingPlugins: [FileProvidingPlugin(fileURL: fileURL)])

        await service.signIn(guest)

        let provided: AtomDownload = try await service.download(.user)
        let cached: AtomDownload = try await service.download(.user)

        XCTAssertEqual(provided.fileURL, fileURL)
        XCTAssertTrue(cached.isCachedData)

        // When
        try await service.signOut()

        // Then
        // The cache's copy and the copy it handed out are gone. The file the other plugin answered with is still its own.
        XCTAssertEqual(service.files(for: guest).map(\.lastPathComponent), [fileURL.lastPathComponent])
    }

    func testASecondFileCacheDoesNotKeepUserFiles() async throws {
        // Given
        // The application begins and ends the user session of the first file cache only.
        let secondDirectory: URL = directory.appendingPathExtension("second")
        let second: FileCachePlugin = .init(directory: secondDirectory)
        let service: GuestService = try .init(directory: directory, trailingPlugins: [second])

        defer { try? FileManager.default.removeItem(at: secondDirectory) }

        await service.signIn(guest)

        // When
        _ = try await service.download(.user)

        let byteCount: Int = await second.currentByteCount

        try await service.signOut()

        // Then
        XCTAssertEqual(byteCount, 0)
        XCTAssertEqual(service.files(for: guest), .init())
    }

    func testAHandlerCreatedOutsideAtomDoesNotCacheUserFiles() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)
        let fileURL: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: false)

        try Data("owned-bytes".utf8).write(to: fileURL)

        defer { try? FileManager.default.removeItem(at: fileURL) }

        await service.signIn(guest)

        // When
        // A plugin that wraps the cache supplies its own handler, which cannot say which session a download belongs to.
        let next: DownloadNextHandler = .init { _ in AtomDownload(fileURL: fileURL, statusCode: 200) }

        _ = try await service.plugin.download(DownloadEndpoint(fileCaching: .user), next: next)

        let byteCount: Int = await service.plugin.currentByteCount

        // Then
        XCTAssertEqual(byteCount, 0)
    }
}
