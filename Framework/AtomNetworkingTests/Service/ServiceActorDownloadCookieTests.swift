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

// MARK: - ServiceActorDownloadCookieTests

/// Coalescing a download keys on the cookies the session attaches as it goes out, which the request Atom builds never
/// shows, except for a shared file that needs no authorization, which is sent without them.
final class ServiceActorDownloadCookieTests: XCTestCase {
    func testDownloadsCarryingDifferentSessionCookiesAreNotCoalesced() async throws {
        // Given
        let probe: KeyDerivationProbe = .init()
        let session: URLSession = GatedURLProtocol.session
        let storage: HTTPCookieStorage = try XCTUnwrap(session.configuration.httpCookieStorage)

        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        try storage.setCookie(makeCookie(value: "guest-a"))

        let serviceActor: ServiceActor = .init(serviceConfiguration: ServiceConfiguration(), session: session)

        // When
        let first: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DeduplicationEndpoint()) }

        // Atom reads the cookies after it resolves the path, so only the transfer shows that they have been read.
        await wait(until: { GatedURLProtocol.requestCount == 1 }, for: "the first guest's transfer to start")

        // Someone else signs in, and the session's cookie changes while the first download is still running.
        try storage.setCookie(makeCookie(value: "guest-b"))

        let second: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DeduplicationEndpoint(probe: probe)) }

        await wait(until: { probe.isDerived }, for: "the second guest's download to reach the in-flight lookup")

        GatedURLProtocol.release()

        let firstDownload: AtomDownload = try await first.value
        let secondDownload: AtomDownload = try await second.value

        // Then
        // `URLSession` adds the session's cookies as the request goes out, so they are part of what it sends even though
        // the request Atom builds never shows them.
        XCTAssertEqual(GatedURLProtocol.requestCount, 2)
        XCTAssertNotEqual(firstDownload.fileURL, secondDownload.fileURL)
    }

    func testDownloadsCarryingTheSameSessionCookiesAreCoalesced() async throws {
        // Given
        let firstProbe: KeyDerivationProbe = .init()
        let secondProbe: KeyDerivationProbe = .init()
        let session: URLSession = GatedURLProtocol.session

        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        try XCTUnwrap(session.configuration.httpCookieStorage).setCookie(makeCookie(value: "guest-a"))

        let serviceActor: ServiceActor = .init(serviceConfiguration: ServiceConfiguration(), session: session)

        // When
        let first: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DeduplicationEndpoint(probe: firstProbe)) }

        await wait(until: { firstProbe.isDerived }, for: "the first download to register its transfer")

        let second: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DeduplicationEndpoint(probe: secondProbe)) }

        await wait(until: { secondProbe.isDerived }, for: "the second download to reach the in-flight lookup")

        GatedURLProtocol.release()

        let firstDownload: AtomDownload = try await first.value
        let secondDownload: AtomDownload = try await second.value

        // Then
        XCTAssertEqual(GatedURLProtocol.requestCount, 1)
        XCTAssertEqual(firstDownload.fileURL, secondDownload.fileURL)
    }

    func testSharedFilesCoalesceWhateverCookiesTheSessionHolds() async throws {
        // Given
        let probe: KeyDerivationProbe = .init()
        let session: URLSession = GatedURLProtocol.session
        let storage: HTTPCookieStorage = try XCTUnwrap(session.configuration.httpCookieStorage)

        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        try storage.setCookie(makeCookie(value: "guest-a"))

        let serviceActor: ServiceActor = .init(serviceConfiguration: ServiceConfiguration(), session: session)

        // When
        let first: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DownloadEndpoint(fileCaching: .shared)) }

        await wait(until: { GatedURLProtocol.requestCount == 1 }, for: "the first transfer to start")

        try storage.setCookie(makeCookie(value: "guest-b"))

        let second: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DownloadEndpoint(fileCaching: .shared, probe: probe)) }

        await wait(until: { probe.isDerived }, for: "the second download to reach the in-flight lookup")

        GatedURLProtocol.release()

        let firstDownload: AtomDownload = try await first.value
        let secondDownload: AtomDownload = try await second.value

        // Then
        // A shared file that needs no authorization is sent without cookies, so a change of cookie changes nothing it sends.
        XCTAssertEqual(GatedURLProtocol.requestCount, 1)
        XCTAssertEqual(firstDownload.fileURL, secondDownload.fileURL)
    }

    func testSharedFilesThatRequireAuthorizationAreNotCoalescedAcrossSessionCookies() async throws {
        // Given
        let probe: KeyDerivationProbe = .init()
        let session: URLSession = GatedURLProtocol.session
        let storage: HTTPCookieStorage = try XCTUnwrap(session.configuration.httpCookieStorage)

        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        try storage.setCookie(makeCookie(value: "guest-a"))

        let serviceActor: ServiceActor = .init(serviceConfiguration: ServiceConfiguration(), session: session)

        // When
        let first: Task<AtomDownload, Error> = .init {
            try await serviceActor.download(for: DownloadEndpoint(fileCaching: .shared, requiresAuthorization: true))
        }

        await wait(until: { GatedURLProtocol.requestCount == 1 }, for: "the first transfer to start")

        try storage.setCookie(makeCookie(value: "guest-b"))

        let second: Task<AtomDownload, Error> = .init {
            try await serviceActor.download(for: DownloadEndpoint(fileCaching: .shared, probe: probe, requiresAuthorization: true))
        }

        await wait(until: { probe.isDerived }, for: "the second download to reach the in-flight lookup")

        GatedURLProtocol.release()

        _ = try await first.value
        _ = try await second.value

        // Then
        // The cookies may be what authorizes the request, so they are sent and each guest's request stands on its own.
        XCTAssertEqual(GatedURLProtocol.requestCount, 2)
        XCTAssertEqual(GatedURLProtocol.requests.map(\.httpShouldHandleCookies), [true, true])
    }

    func testDownloadsCarryingDifferentCookieHeadersAreNotCoalesced() async throws {
        for fileCaching in [FileCaching.disabled, .shared, .user] {
            // Given
            let probes: [KeyDerivationProbe] = [.init(), .init()]
            let serviceActor: ServiceActor = .init(serviceConfiguration: ServiceConfiguration(), session: GatedURLProtocol.session)

            GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

            // When
            let downloads: [Task<AtomDownload, Error>] = zip(["guest-a", "guest-b"], probes).map { guest, probe in
                let headerItems: [HeaderItem] = [HeaderItem(name: "Cookie", value: "session=\(guest)")]

                return .init { try await serviceActor.download(for: DownloadEndpoint(fileCaching: fileCaching, headerItems: headerItems, probe: probe)) }
            }

            await wait(until: { probes.allSatisfy(\.isDerived) }, for: "both downloads to reach the in-flight lookup")

            GatedURLProtocol.release()

            for download in downloads {
                _ = try await download.value
            }

            // Then
            XCTAssertEqual(GatedURLProtocol.requestCount, 2, "\(fileCaching)")
        }
    }

    func testASharedFileAndAnOrdinaryDownloadOfOneURLDoNotCoalesce() async throws {
        try await assertMixedCookiePoliciesDoNotCoalesce(first: .shared, second: .disabled)
    }

    func testAnOrdinaryDownloadAndASharedFileOfOneURLDoNotCoalesce() async throws {
        try await assertMixedCookiePoliciesDoNotCoalesce(first: .disabled, second: .shared)
    }

    /// Asserts that a shared file and an ordinary download of the same URL, with the same headers and an empty cookie
    /// storage, never share a transfer, whichever starts it.
    ///
    /// They send identical bytes until the response arrives, but one handles cookies and the other does not: whichever
    /// started the transfer would decide whether a `Set-Cookie` is kept, or whether a redirect carries cookies, for both.
    ///
    /// - Parameters:
    ///   - firstPolicy:  The caching policy of the download that starts the transfer.
    ///   - secondPolicy: The caching policy of the download that follows it.
    ///   - file:         The file the assertion was requested from.
    ///   - line:         The line the assertion was requested from.
    private func assertMixedCookiePoliciesDoNotCoalesce(
        first firstPolicy: FileCaching,
        second secondPolicy: FileCaching,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        // Given
        let firstProbe: KeyDerivationProbe = .init()
        let secondProbe: KeyDerivationProbe = .init()

        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let serviceActor: ServiceActor = .init(serviceConfiguration: ServiceConfiguration(), session: GatedURLProtocol.session)

        // When
        let first: Task<AtomDownload, Error> = .init {
            try await serviceActor.download(for: DownloadEndpoint(fileCaching: firstPolicy, probe: firstProbe))
        }

        await wait(until: { firstProbe.isDerived }, for: "the first download to register its transfer", file: file, line: line)

        let second: Task<AtomDownload, Error> = .init {
            try await serviceActor.download(for: DownloadEndpoint(fileCaching: secondPolicy, probe: secondProbe))
        }

        await wait(until: { secondProbe.isDerived }, for: "the second download to reach the in-flight lookup", file: file, line: line)

        GatedURLProtocol.release()

        let firstDownload: AtomDownload = try await first.value
        let secondDownload: AtomDownload = try await second.value
        let policies: [Bool] = GatedURLProtocol.requests.map(\.httpShouldHandleCookies).sorted { !$0 && $1 }

        // Then
        // Each went out with its own cookie handling, and each caller got its own file.
        XCTAssertEqual(GatedURLProtocol.requestCount, 2, file: file, line: line)
        XCTAssertEqual(policies, [false, true], file: file, line: line)
        XCTAssertNotEqual(firstDownload.fileURL, secondDownload.fileURL, file: file, line: line)
        XCTAssertEqual(try Data(contentsOf: secondDownload.fileURL), Data("payload-bytes".utf8), file: file, line: line)
    }

    /// Returns the session cookie a signed in guest would hold for the endpoints these tests download from.
    ///
    /// - Parameters:
    ///   - value: The cookie's value, standing in for a guest.
    ///
    /// - Returns: An `HTTPCookie` instance.
    private func makeCookie(value: String) throws -> HTTPCookie {
        try XCTUnwrap(HTTPCookie(properties: [.domain: "api.alaskaair.com", .name: "session", .path: "/", .value: value]))
    }

    /// Waits until a condition holds, failing the test rather than hanging the suite if it never does.
    ///
    /// - Parameters:
    ///   - condition:   The condition to poll.
    ///   - description: A description of what is being waited on, used in the failure message.
    ///   - file:        The file the wait was requested from.
    ///   - line:        The line the wait was requested from.
    private func wait(
        until condition: @Sendable () -> Bool,
        for description: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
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
