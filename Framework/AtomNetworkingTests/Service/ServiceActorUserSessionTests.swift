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

// MARK: - ServiceActorUserSessionTests

/// What happens to a download when the user session it belongs to ends, or changes, before it finishes.
///
/// Every guest has a unique name, so a file found on disk can only have come from the test looking for it.
final class ServiceActorUserSessionTests: XCTestCase {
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

    // MARK: - Static Functions

    /// Starts a download and ends the user session, without letting anything else reach the store in between.
    ///
    /// - Parameters:
    ///   - service:    The service to download the file with.
    ///   - store:      The store whose user session ends.
    ///   - completion: The completion handler of the download.
    private static func download(
        using service: Service,
        thenEndSessionOf store: isolated FileCacheStore,
        completion: @escaping @Sendable (Result<AtomDownload, AtomError>) -> Void
    ) throws(AtomError) {
        service.download(completion)

        try store.endUserSession()
    }

    // MARK: - Functions

    func testADownloadInProgressIsDiscardedWhenItsSessionEnds() async throws {
        for fileCaching in [FileCaching.disabled, .user] {
            // Given
            let service: GuestService = try .init(directory: directory)

            GuestURLProtocol.arm(holding: [guest])

            await service.signIn(guest)

            let download: Task<AtomDownload, Error> = .init { try await service.download(fileCaching) }

            await wait(until: { GuestURLProtocol.guests.count == 1 }, for: "the transfer to start")

            // When
            try await service.signOut()

            GuestURLProtocol.release(guest)

            let result: Result<AtomDownload, Error> = await download.result
            let byteCount: Int = await service.plugin.currentByteCount

            // Then
            assertUserSessionEnded(result)
            XCTAssertEqual(service.files(for: guest), .init())
            XCTAssertEqual(byteCount, 0)
        }
    }

    func testASharedDownloadInProgressIsKeptWhenTheSessionEnds() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)

        GuestURLProtocol.arm(holding: [guest])

        await service.signIn(guest)

        let download: Task<AtomDownload, Error> = .init { try await service.download(.shared) }

        await wait(until: { GuestURLProtocol.guests.count == 1 }, for: "the transfer to start")

        // When
        try await service.signOut()

        GuestURLProtocol.release(guest)

        let completed: AtomDownload = try await download.value
        let cached: AtomDownload = try await service.download(.shared)

        // Then
        XCTAssertEqual(try Data(contentsOf: completed.fileURL), GuestURLProtocol.content(for: guest))
        XCTAssertTrue(cached.isCachedData)
    }

    func testADownloadThatFinishesAfterTheNextGuestsDoesNotReachThem() async throws {
        for signsOutFirst in [true, false] {
            // Given
            let service: GuestService = try .init(directory: directory)

            GuestURLProtocol.arm(holding: [guest])

            await service.signIn(guest)

            let earlier: Task<AtomDownload, Error> = .init { try await service.download(.user) }

            await wait(until: { GuestURLProtocol.guests.count == 1 }, for: "the earlier transfer to start")

            // When
            if signsOutFirst {
                try await service.signOut()
            }

            await service.signIn(nextGuest)

            let later: AtomDownload = try await service.download(.user)

            GuestURLProtocol.release(guest)

            let earlierResult: Result<AtomDownload, Error> = await earlier.result
            let cached: AtomDownload = try await service.download(.user)

            // Then
            assertUserSessionEnded(earlierResult)
            XCTAssertFalse(later.isCachedData)
            XCTAssertTrue(cached.isCachedData)
            XCTAssertEqual(try Data(contentsOf: cached.fileURL), GuestURLProtocol.content(for: nextGuest))
            XCTAssertEqual(GuestURLProtocol.guests, [guest, nextGuest])
            XCTAssertEqual(service.files(for: guest), .init())
        }
    }

    func testADownloadHeldByAPluginIsNotSentForTheNextGuest() async throws {
        for fileCaching in [FileCaching.disabled, .user] {
            // Given
            // The download waits for something other than a token, such as the device being online.
            let holdingPlugin: HoldingPlugin = .init(holdsRequest: true)
            let service: GuestService = try .init(directory: directory, trailingPlugins: [holdingPlugin])

            GuestURLProtocol.arm()

            await service.signIn(guest)

            let download: Task<AtomDownload, Error> = .init { try await service.download(fileCaching) }

            await holdingPlugin.waitUntilHeld()

            // When
            try await service.signOut()

            await service.signIn(nextGuest)

            holdingPlugin.release()

            let result: Result<AtomDownload, Error> = await download.result

            // Then
            assertUserSessionEnded(result)
            XCTAssertEqual(GuestURLProtocol.guests, .init())
        }
    }

    func testADownloadStartedBeforeASessionIsReturnedAndRemovedWithIt() async throws {
        // Given
        // The application restored the credential and asked for a file before it began the session.
        let service: GuestService = try .init(directory: directory)

        GuestURLProtocol.arm(holding: [guest])

        service.credentials.tokenCredential = .init(accessToken: guest, expiresAt: .distantFuture, refreshToken: "refresh")

        let download: Task<AtomDownload, Error> = .init { try await service.download(.user) }

        await wait(until: { GuestURLProtocol.guests.count == 1 }, for: "the transfer to start")

        // When
        await service.signIn(guest)

        GuestURLProtocol.release(guest)

        let completed: AtomDownload = try await download.value
        let content: Data = try .init(contentsOf: completed.fileURL)
        let byteCount: Int = await service.plugin.currentByteCount

        try await service.signOut()

        // Then
        XCTAssertEqual(content, GuestURLProtocol.content(for: guest))
        XCTAssertEqual(byteCount, 0)
        XCTAssertEqual(service.files(for: guest), .init())
    }

    func testADownloadStartedBeforeASessionIsDiscardedIfThatSessionEnds() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)

        GuestURLProtocol.arm(holding: [guest])

        service.credentials.tokenCredential = .init(accessToken: guest, expiresAt: .distantFuture, refreshToken: "refresh")

        let download: Task<AtomDownload, Error> = .init { try await service.download(.disabled) }

        await wait(until: { GuestURLProtocol.guests.count == 1 }, for: "the transfer to start")

        // When
        await service.signIn(guest)

        try await service.signOut()

        GuestURLProtocol.release(guest)

        let result: Result<AtomDownload, Error> = await download.result

        // Then
        // Nobody is signed in at either end of this download, but somebody was in between.
        assertUserSessionEnded(result)
        XCTAssertEqual(service.files(for: guest), .init())
    }

    func testAnIdentifierUsedAgainDoesNotAcceptAnEarlierDownload() async throws {
        // Given
        let identifier: UUID = .init()
        let service: GuestService = try .init(directory: directory)

        GuestURLProtocol.arm(holding: [guest])

        await service.signIn(guest, identifier: identifier)

        let download: Task<AtomDownload, Error> = .init { try await service.download(.user) }

        await wait(until: { GuestURLProtocol.guests.count == 1 }, for: "the transfer to start")

        // When
        try await service.signOut()

        await service.signIn(guest, identifier: identifier)

        GuestURLProtocol.release(guest)

        let result: Result<AtomDownload, Error> = await download.result
        let byteCount: Int = await service.plugin.currentByteCount

        // Then
        assertUserSessionEnded(result)
        XCTAssertEqual(byteCount, 0)
        XCTAssertEqual(service.files(for: guest), .init())
    }

    func testBeginningTheCurrentSessionAgainChangesNothing() async throws {
        // Given
        let identifier: UUID = .init()
        let service: GuestService = try .init(directory: directory)

        await service.signIn(guest, identifier: identifier)

        let returned: AtomDownload = try await service.download(.user, resource: "/first")

        GuestURLProtocol.arm(holding: [guest])

        let inProgress: Task<AtomDownload, Error> = .init { try await service.download(.user, resource: "/second") }

        await wait(until: { GuestURLProtocol.guests.count == 1 }, for: "the transfer to start")

        // When
        await service.signIn(guest, identifier: identifier)

        GuestURLProtocol.release(guest)

        _ = try await inProgress.value

        let first: AtomDownload = try await service.download(.user, resource: "/first")
        let second: AtomDownload = try await service.download(.user, resource: "/second")

        // Then
        XCTAssertTrue(first.isCachedData)
        XCTAssertTrue(second.isCachedData)
        XCTAssertTrue(FileManager.default.fileExists(atPath: returned.fileURL.path))
    }

    func testEndingASessionAgainLeavesSignedOutDownloadsAlone() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)

        await service.signIn(guest)

        try await service.signOut()

        let returned: AtomDownload = try await service.download(.disabled, resource: "/first")

        GuestURLProtocol.arm(holding: ["nobody"])

        let inProgress: Task<AtomDownload, Error> = .init { try await service.download(.disabled, resource: "/second") }

        await wait(until: { GuestURLProtocol.guests.count == 1 }, for: "the transfer to start")

        // When
        try await service.signOut()

        GuestURLProtocol.release("nobody")

        let completed: AtomDownload = try await inProgress.value

        // Then
        XCTAssertTrue(FileManager.default.fileExists(atPath: returned.fileURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: completed.fileURL.path))
    }

    func testDataRequestsAreNotAffectedByTheSessionEnding() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)

        GuestURLProtocol.arm(holding: [guest])

        await service.signIn(guest)

        let request: Task<AtomResponse, Error> = .init {
            try await Service(serviceActor: service.serviceActor, requestable: DownloadEndpoint(fileCaching: .user, requiresAuthorization: true)).resume()
        }

        await wait(until: { GuestURLProtocol.guests.count == 1 }, for: "the request to start")

        // When
        try await service.signOut()

        GuestURLProtocol.release(guest)

        let response: AtomResponse = try await request.value

        // Then
        XCTAssertEqual(response.data, GuestURLProtocol.content(for: guest))
    }

    func testADownloadWithACompletionHandlerBelongsToTheSessionItWasCalledIn() async throws {
        for _ in 0 ..< 10 {
            // Given
            let service: GuestService = try .init(directory: directory)
            let endpoint: DownloadEndpoint = .init(fileCaching: .user, requiresAuthorization: true)
            let (results, continuation) = AsyncStream<Result<AtomDownload, AtomError>>.makeStream()

            await service.signIn(guest)

            // When
            // The session ends as soon as the call returns, before Atom begins to process the download.
            try await ServiceActorUserSessionTests.download(
                using: Service(serviceActor: service.serviceActor, requestable: endpoint),
                thenEndSessionOf: service.plugin.store
            ) {
                continuation.yield($0)
                continuation.finish()
            }

            // Then
            for await result in results {
                assertUserSessionEnded(result.mapError { $0 })
            }

            XCTAssertEqual(service.files(for: guest), .init())
        }
    }

    func testAFileHeldByAPluginIsNotReturnedOrCachedAfterItsSessionEnds() async throws {
        // A download can stop after its transfer, after it was cached, or after it was read from the cache.
        for (isCached, isHeldBeforeCaching) in [(false, true), (false, false), (true, false)] {
            // Given
            let holdingPlugin: HoldingPlugin = .init()
            let identifier: UUID = .init()

            if isCached {
                let previous: GuestService = try .init(directory: directory)

                await previous.signIn(guest, identifier: identifier)

                // The files an earlier launch returned to its callers do not outlive it.
                try await FileManager.default.removeItem(at: previous.download(.user).fileURL)
            }

            let service: GuestService = try .init(
                directory: directory,
                leadingPlugins: isHeldBeforeCaching ? .init() : [holdingPlugin],
                trailingPlugins: isHeldBeforeCaching ? [holdingPlugin] : .init()
            )

            GuestURLProtocol.arm()

            await service.signIn(guest, identifier: identifier)

            let download: Task<AtomDownload, Error> = .init { try await service.download(.user) }

            await holdingPlugin.waitUntilHeld()

            XCTAssertEqual(GuestURLProtocol.guests.count, isCached ? 0 : 1)
            XCTAssertEqual(service.files(for: guest).count, isHeldBeforeCaching ? 1 : 2)

            // When
            try await service.signOut()

            holdingPlugin.release()

            let result: Result<AtomDownload, Error> = await download.result
            let byteCount: Int = await service.plugin.currentByteCount

            // Then
            assertUserSessionEnded(result)
            XCTAssertEqual(byteCount, 0)
            XCTAssertEqual(service.files(for: guest), .init())
        }
    }

    func testNoUserFileOutlivesItsSessionWhateverTheTiming() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)

        for iteration in 0 ..< 60 {
            await service.signIn(guest)

            // When
            // Lookups, transfers, copies and insertions all race the end of the session, from a different point each time.
            let downloads: [Task<AtomDownload, Error>] = (0 ..< 8).map { index in
                .init { try await service.download(index.isMultiple(of: 3) ? .disabled : .user, resource: "/image-\(index % 2)") }
            }

            for _ in 0 ..< iteration {
                await Task.yield()
            }

            try await service.signOut()

            // Then
            for download in downloads {
                let result: Result<AtomDownload, Error> = await download.result

                guard case let .success(completed) = result else {
                    assertUserSessionEnded(result)

                    continue
                }

                // A file that is still there belongs to a download that began after the guest signed out.
                if let content = try? Data(contentsOf: completed.fileURL) {
                    XCTAssertEqual(content, GuestURLProtocol.content(for: "nobody"))
                }
            }

            let byteCount: Int = await service.plugin.currentByteCount

            XCTAssertEqual(byteCount, 0)
            XCTAssertEqual(service.files(for: guest), .init())
        }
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
