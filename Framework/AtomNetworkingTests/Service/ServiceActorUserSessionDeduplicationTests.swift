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

// MARK: - ServiceActorUserSessionDeduplicationTests

/// Which overlapping downloads share a transfer when they belong to different users, or to nobody in particular.
///
/// Every guest has a unique name, so a file found on disk can only have come from the test looking for it.
final class ServiceActorUserSessionDeduplicationTests: XCTestCase {
    // MARK: - Properties

    /// A fresh cache directory per test, so no test can see another's entries.
    private var directory: URL = .init(fileURLWithPath: NSTemporaryDirectory())

    /// The guest who is signed in.
    private var guest: String = .init()

    // MARK: - Overridden Functions

    override func setUpWithError() throws {
        try super.setUpWithError()

        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        guest = "guest-\(UUID().uuidString)"

        GuestURLProtocol.arm()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)

        try super.tearDownWithError()
    }

    // MARK: - Functions

    func testTheNextSessionDoesNotJoinADownloadInProgressEvenWithTheSameCredential() async throws {
        // Given
        let laterProbe: KeyDerivationProbe = .init()
        let service: GuestService = try .init(directory: directory)

        GuestURLProtocol.arm(holding: [guest])

        await service.signIn(guest)

        let earlier: Task<AtomDownload, Error> = .init { try await service.download(.user) }

        await wait(until: { GuestURLProtocol.guests.count == 1 }, for: "the earlier transfer to start")

        // When
        try await service.signOut()

        await service.signIn(guest)

        let later: Task<AtomDownload, Error> = .init {
            try await service.download(DownloadEndpoint(fileCaching: .user, probe: laterProbe, requiresAuthorization: true))
        }

        // The path resolves once when the plugin keys the cache, once when the actor keys the in-flight table, and once
        // more for the caller that sends the request.
        await wait(until: { laterProbe.count >= 2 }, for: "the later download to reach the in-flight lookup")

        GuestURLProtocol.release(guest)

        let earlierResult: Result<AtomDownload, Error> = await earlier.result
        let laterDownload: AtomDownload = try await later.value

        // Then
        assertUserSessionEnded(earlierResult)
        XCTAssertEqual(try Data(contentsOf: laterDownload.fileURL), GuestURLProtocol.content(for: guest))
        XCTAssertEqual(GuestURLProtocol.guests, [guest, guest])
    }

    func testDownloadsWaitingForATokenShareTheTransferAndCacheTheFile() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)

        await service.signIn(guest)

        service.credentials.tokenCredential = .init(accessToken: guest, expiresAt: .distantPast, refreshToken: "refresh")

        GuestURLProtocol.arm(holding: ["refresh", "refreshed"])

        // When
        let probes: [KeyDerivationProbe] = (0 ..< 3).map { _ in .init() }
        let downloads: [Task<AtomDownload, Error>] = probes.map { probe in
            .init { try await service.download(DownloadEndpoint(fileCaching: .user, probe: probe, requiresAuthorization: true)) }
        }

        await wait(until: { probes.allSatisfy { $0.count == 1 } }, for: "every caller to miss the cache")

        GuestURLProtocol.release("refresh")

        await wait(until: { probes.allSatisfy { $0.count >= 2 } }, for: "every caller to reach the in-flight lookup")

        GuestURLProtocol.release("refreshed")

        for download in downloads {
            let completed: AtomDownload = try await download.value

            XCTAssertEqual(try Data(contentsOf: completed.fileURL), GuestURLProtocol.content(for: "refreshed"))
        }

        let cached: AtomDownload = try await service.download(.user)

        // Then
        XCTAssertTrue(cached.isCachedData)
        XCTAssertEqual(GuestURLProtocol.guests, ["refresh", "refreshed"])
    }

    func testEveryCallerSharingADownloadFailsWhenTheSessionEnds() async throws {
        // Given
        let probes: [KeyDerivationProbe] = (0 ..< 3).map { _ in .init() }
        let service: GuestService = try .init(directory: directory)

        GuestURLProtocol.arm(holding: [guest])

        await service.signIn(guest)

        let downloads: [Task<AtomDownload, Error>] = probes.map { probe in
            .init { try await service.download(DownloadEndpoint(fileCaching: .user, probe: probe, requiresAuthorization: true)) }
        }

        await wait(until: { probes.allSatisfy { $0.count >= 2 } }, for: "every caller to reach the in-flight lookup")
        await wait(until: { GuestURLProtocol.guests.count == 1 }, for: "the shared transfer to start")

        // When
        try await service.signOut()

        GuestURLProtocol.release(guest)

        // Then
        for download in downloads {
            let result: Result<AtomDownload, Error> = await download.result

            assertUserSessionEnded(result)
        }

        XCTAssertEqual(GuestURLProtocol.guests, [guest])
        XCTAssertEqual(service.files(for: guest), .init())
    }

    func testOnlyDownloadsWithTheSameOwnerShareATransfer() async throws {
        try await assertTransfers(first: .user, second: .user, expected: 1)
        try await assertTransfers(first: .disabled, second: .user, expected: 1)
        try await assertTransfers(first: .shared, second: .shared, expected: 1)
        try await assertTransfers(first: .shared, second: .user, expected: 2)
        try await assertTransfers(first: .disabled, second: .shared, expected: 2)
    }

    func testDownloadsThatOptOutOfDeduplicationAreAllRemovedWithTheSession() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)
        let endpoint: DownloadEndpoint = .init(allowsDeduplication: false, fileCaching: .user, requiresAuthorization: true)

        GuestURLProtocol.arm(holding: [guest])

        await service.signIn(guest)

        let downloads: [Task<AtomDownload, Error>] = (0 ..< 2).map { _ in .init { try await service.download(endpoint) } }

        await wait(until: { GuestURLProtocol.guests.count == 2 }, for: "both transfers to start")

        GuestURLProtocol.release(guest)

        let first: AtomDownload = try await downloads[0].value
        let second: AtomDownload = try await downloads[1].value

        XCTAssertNotEqual(first.fileURL, second.fileURL)

        // When
        try await service.signOut()

        // Then
        XCTAssertEqual(service.files(for: guest), .init())
    }

    /// Asserts how many transfers two overlapping downloads of the same URL make in one user session.
    ///
    /// - Parameters:
    ///   - firstPolicy:  The caching policy of the download that starts first.
    ///   - secondPolicy: The caching policy of the download that follows it.
    ///   - expected:     The number of transfers expected.
    ///   - file:         The file the assertion was requested from.
    ///   - line:         The line the assertion was requested from.
    private func assertTransfers(
        first firstPolicy: FileCaching,
        second secondPolicy: FileCaching,
        expected: Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        // Given
        let probe: KeyDerivationProbe = .init()
        let service: GuestService = try .init(directory: directory.appendingPathComponent(UUID().uuidString, isDirectory: true))

        GuestURLProtocol.arm(holding: [guest])

        await service.signIn(guest)

        let first: Task<AtomDownload, Error> = .init { try await service.download(firstPolicy) }

        await wait(until: { GuestURLProtocol.guests.count == 1 }, for: "the first transfer to start", file: file, line: line)

        // When
        let second: Task<AtomDownload, Error> = .init {
            try await service.download(DownloadEndpoint(fileCaching: secondPolicy, probe: probe, requiresAuthorization: true))
        }

        // The path resolves once when the actor keys the in-flight table, and once before that if the file can be cached.
        await wait(until: { probe.count >= (secondPolicy == .disabled ? 1 : 2) }, for: "the second download to join or start", file: file, line: line)

        GuestURLProtocol.release(guest)

        _ = try await first.value
        _ = try await second.value

        // Then
        XCTAssertEqual(GuestURLProtocol.guests.count, expected, "\(firstPolicy), \(secondPolicy)", file: file, line: line)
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
