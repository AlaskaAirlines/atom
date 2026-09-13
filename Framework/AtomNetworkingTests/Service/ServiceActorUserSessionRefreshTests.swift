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

// MARK: - ServiceActorUserSessionRefreshTests

/// What happens to a token refresh, and to the requests waiting for it, when the user session changes.
///
/// Every guest has a unique name, so a file found on disk can only have come from the test looking for it.
final class ServiceActorUserSessionRefreshTests: XCTestCase {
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

    func testADownloadWaitingForATokenIsNotSentAfterItsSessionEnds() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)

        GuestURLProtocol.arm(holding: ["refresh"])

        await service.signIn(guest)

        service.credentials.tokenCredential = .init(accessToken: guest, expiresAt: .distantPast, refreshToken: "refresh")

        let download: Task<AtomDownload, Error> = .init { try await service.download(.user) }

        await wait(until: { GuestURLProtocol.guests == ["refresh"] }, for: "the token refresh to start")

        // When
        try await service.signOut()

        await service.signIn(nextGuest)

        GuestURLProtocol.release("refresh")

        let result: Result<AtomDownload, Error> = await download.result

        // Then
        // The request would go out with whichever credential is stored by now, which is no longer the first guest's.
        assertUserSessionEnded(result)
        XCTAssertEqual(GuestURLProtocol.guests, ["refresh"])
    }

    func testATokenRefreshedAfterItsSessionEndedIsNotUsedForTheNextGuest() async throws {
        // Given
        let service: GuestService = try .init(directory: directory)

        GuestURLProtocol.arm(holding: ["refresh"])

        await service.signIn(guest)

        service.credentials.tokenCredential = .init(accessToken: guest, expiresAt: .distantPast, refreshToken: "refresh")

        let request: Task<AtomResponse, Error> = .init {
            try await Service(serviceActor: service.serviceActor, requestable: DownloadEndpoint(requiresAuthorization: true)).resume()
        }

        await wait(until: { GuestURLProtocol.guests == ["refresh"] }, for: "the token refresh to start")

        // When
        try await service.signOut()

        await service.signIn(nextGuest)

        GuestURLProtocol.release("refresh")

        let result: Result<AtomResponse, Error> = await request.result
        let download: AtomDownload = try await service.download(.user)
        let cached: AtomDownload = try await service.download(.user)

        // Then
        // Storing the first guest's new token would sign the next guest in as them.
        assertUserSessionEnded(result)
        XCTAssertEqual(service.credentials.tokenCredential.accessToken, nextGuest)
        XCTAssertEqual(try Data(contentsOf: download.fileURL), GuestURLProtocol.content(for: nextGuest))
        XCTAssertEqual(try Data(contentsOf: cached.fileURL), GuestURLProtocol.content(for: nextGuest))
        XCTAssertEqual(GuestURLProtocol.guests, ["refresh", nextGuest])
    }

    func testATokenRefreshedWhileItsSessionBeginsIsStored() async throws {
        // Given
        // The application restored an expired credential and sent a request before it began the session.
        let service: GuestService = try .init(directory: directory)

        GuestURLProtocol.arm(holding: ["refresh"])

        service.credentials.tokenCredential = .init(accessToken: guest, expiresAt: .distantPast, refreshToken: "refresh")

        let download: Task<AtomDownload, Error> = .init { try await service.download(.user) }

        await wait(until: { GuestURLProtocol.guests == ["refresh"] }, for: "the token refresh to start")

        // When
        await service.plugin.beginUserSession(identifier: .init())

        GuestURLProtocol.release("refresh")

        let completed: AtomDownload = try await download.value

        // Then
        XCTAssertEqual(service.credentials.tokenCredential.accessToken, "refreshed")
        XCTAssertEqual(try Data(contentsOf: completed.fileURL), GuestURLProtocol.content(for: "refreshed"))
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
