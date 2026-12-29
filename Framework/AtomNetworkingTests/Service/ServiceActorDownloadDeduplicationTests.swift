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

// MARK: - ServiceActorDownloadDeduplicationTests

final class ServiceActorDownloadDeduplicationTests: XCTestCase {
    func testIdenticalConcurrentDownloadsCoalesceIntoASingleTransportCall() async throws {
        // Given
        let body: Data = .init("payload-bytes".utf8)
        let firstProbe: KeyDerivationProbe = .init()
        let secondProbe: KeyDerivationProbe = .init()

        GatedURLProtocol.arm(with: .success(statusCode: 200, data: body))

        let serviceConfiguration: ServiceConfiguration = .init()
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)

        // When
        let first: Task<AtomDownload, Error> = .init {
            try await serviceActor.download(for: DeduplicationEndpoint(probe: firstProbe))
        }

        await wait(until: { firstProbe.isDerived }, for: "the first caller to register its in-flight download")

        let second: Task<AtomDownload, Error> = .init {
            try await serviceActor.download(for: DeduplicationEndpoint(probe: secondProbe))
        }

        await wait(until: { secondProbe.isDerived }, for: "the second caller to reach the in-flight lookup")

        GatedURLProtocol.release()

        let firstDownload: AtomDownload = try await first.value
        let secondDownload: AtomDownload = try await second.value

        // Then
        XCTAssertEqual(GatedURLProtocol.requestCount, 1)
        XCTAssertEqual(firstDownload.statusCode, 200)
        XCTAssertEqual(secondDownload.statusCode, 200)

        // Both callers get the same file, because there was only one transfer. This is why a caching plugin has
        // to treat a second store of the same key as a no-op rather than an error.
        XCTAssertEqual(firstDownload.fileURL, secondDownload.fileURL)
        XCTAssertEqual(try Data(contentsOf: firstDownload.fileURL), body)
    }

    func testADownloadThatOptsOutIsNotCoalesced() async throws {
        // Given
        let firstProbe: KeyDerivationProbe = .init()
        let secondProbe: KeyDerivationProbe = .init()

        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let serviceConfiguration: ServiceConfiguration = .init()
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)

        // When
        let first: Task<AtomDownload, Error> = .init {
            try await serviceActor.download(for: DeduplicationEndpoint(allowsDeduplication: false, probe: firstProbe))
        }

        await wait(until: { firstProbe.isDerived }, for: "the first caller to reach the transport")

        let second: Task<AtomDownload, Error> = .init {
            try await serviceActor.download(for: DeduplicationEndpoint(allowsDeduplication: false, probe: secondProbe))
        }

        await wait(until: { secondProbe.isDerived }, for: "the second caller to reach the transport")

        GatedURLProtocol.release()

        let firstDownload: AtomDownload = try await first.value
        let secondDownload: AtomDownload = try await second.value

        // Then
        XCTAssertEqual(GatedURLProtocol.requestCount, 2)
        XCTAssertNotEqual(firstDownload.fileURL, secondDownload.fileURL)
    }

    func testASequentialDownloadIsNotServedFromTheInFlightTable() async throws {
        // Given
        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))
        GatedURLProtocol.release()

        let serviceConfiguration: ServiceConfiguration = .init()
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)

        // When
        let first: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())
        let second: AtomDownload = try await serviceActor.download(for: DownloadEndpoint())

        // Then
        // The in-flight entry is removed once the originating call finishes, so coalescing never becomes an
        // accidental cache.
        XCTAssertEqual(GatedURLProtocol.requestCount, 2)
        XCTAssertNotEqual(first.fileURL, second.fileURL)
    }

    func testOneCallerCancellingDoesNotCancelTheOthers() async throws {
        // Given
        let abandonedProbe: KeyDerivationProbe = .init()
        let keptProbe: KeyDerivationProbe = .init()

        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let serviceConfiguration: ServiceConfiguration = .init()
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)

        let abandoned: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DeduplicationEndpoint(probe: abandonedProbe)) }

        await wait(until: { abandonedProbe.isDerived }, for: "the abandoned caller to register the shared transfer")

        let kept: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DeduplicationEndpoint(probe: keptProbe)) }

        await wait(until: { keptProbe.isDerived }, for: "the kept caller to join the shared transfer")

        // When
        abandoned.cancel()

        GatedURLProtocol.release()

        // Then
        // The shared transfer is an unstructured task, so cancelling a caller cancels only that caller's await.
        // Anything else would let one participant in a coalesced transfer take down the others.
        let download: AtomDownload = try await kept.value

        XCTAssertEqual(try Data(contentsOf: download.fileURL), Data("payload-bytes".utf8))
        XCTAssertEqual(GatedURLProtocol.requestCount, 1)
    }

    func testCancellingEveryCallerStillLetsTheSharedTransferFinish() async throws {
        // Given
        let firstProbe: KeyDerivationProbe = .init()
        let secondProbe: KeyDerivationProbe = .init()

        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let serviceConfiguration: ServiceConfiguration = .init()
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)

        let first: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DeduplicationEndpoint(probe: firstProbe)) }

        await wait(until: { firstProbe.isDerived }, for: "the first caller to register the shared transfer")

        let second: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DeduplicationEndpoint(probe: secondProbe)) }

        await wait(until: { secondProbe.isDerived }, for: "the second caller to join the shared transfer")

        // When
        first.cancel()
        second.cancel()

        GatedURLProtocol.release()

        let firstDownload: AtomDownload = try await first.value
        let secondDownload: AtomDownload = try await second.value

        // Then
        // A shared transfer belongs to no single caller, so cancelling its callers neither stops it nor ends their wait
        // early, the same as a coalesced `resume()`. Each still receives the file, and the transfer is not repeated.
        XCTAssertEqual(firstDownload.fileURL, secondDownload.fileURL)
        XCTAssertEqual(try Data(contentsOf: firstDownload.fileURL), Data("payload-bytes".utf8))
        XCTAssertEqual(GatedURLProtocol.requestCount, 1)
    }

    func testCancellingADownloadThatIsNotCoalescedCancelsItsTransfer() async {
        // Given
        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let serviceConfiguration: ServiceConfiguration = .init()
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)
        let download: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DeduplicationEndpoint(allowsDeduplication: false)) }

        await wait(until: { GatedURLProtocol.requestCount == 1 }, for: "the transfer to start")

        // When
        download.cancel()

        let result: Result<AtomDownload, Error> = await download.result

        // Then
        // The transfer is this caller's alone, so `URLSession` cancels it along with the caller.
        var code: URLError.Code?

        if case let .failure(error) = result, case let .session(underlying)? = error as? AtomError {
            code = (underlying as? URLError)?.code
        }

        XCTAssertEqual(code, .cancelled)
    }

    func testAFailedSharedTransferReachesEveryCallerAndTheNextCallStartsAfresh() async throws {
        // Given
        let firstProbe: KeyDerivationProbe = .init()
        let secondProbe: KeyDerivationProbe = .init()

        GatedURLProtocol.arm(with: .failure(URLError(.timedOut)))

        let serviceConfiguration: ServiceConfiguration = .init()
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)

        let first: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DeduplicationEndpoint(probe: firstProbe)) }

        await wait(until: { firstProbe.isDerived }, for: "the first caller to register the shared transfer")

        let second: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DeduplicationEndpoint(probe: secondProbe)) }

        await wait(until: { secondProbe.isDerived }, for: "the second caller to join the shared transfer")

        // When
        GatedURLProtocol.release()

        let firstResult: Result<AtomDownload, Error> = await first.result
        let secondResult: Result<AtomDownload, Error> = await second.result
        let failedTransfers: Int = GatedURLProtocol.requestCount

        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))
        GatedURLProtocol.release()

        let retried: AtomDownload = try await serviceActor.download(for: DeduplicationEndpoint())

        // Then
        // The failure reaches both callers, and the in-flight entry goes with it, so the next call is a new transfer.
        XCTAssertThrowsError(try firstResult.get())
        XCTAssertThrowsError(try secondResult.get())
        XCTAssertEqual(failedTransfers, 1)
        XCTAssertEqual(try Data(contentsOf: retried.fileURL), Data("payload-bytes".utf8))
        XCTAssertEqual(GatedURLProtocol.requestCount, 1)
    }

    func testConcurrentDownloadsCarryingDifferentCredentialsAreNotCoalesced() async throws {
        // Given
        let firstProbe: KeyDerivationProbe = .init()
        let secondProbe: KeyDerivationProbe = .init()

        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let serviceConfiguration: ServiceConfiguration = .init()
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)

        // When
        let first: Task<AtomDownload, Error> = .init {
            try await serviceActor.download(for: DeduplicationEndpoint(headerItems: [HeaderItem(name: "Authorization", value: "Bearer first")], probe: firstProbe))
        }

        await wait(until: { firstProbe.isDerived }, for: "the first caller to register its in-flight download")

        let second: Task<AtomDownload, Error> = .init {
            try await serviceActor.download(for: DeduplicationEndpoint(headerItems: [HeaderItem(name: "Authorization", value: "Bearer second")], probe: secondProbe))
        }

        await wait(until: { secondProbe.isDerived }, for: "the second caller to reach the in-flight lookup")

        GatedURLProtocol.release()

        let firstDownload: AtomDownload = try await first.value
        let secondDownload: AtomDownload = try await second.value

        // Then
        // Joining a transfer hands over its file. A caller holding another credential must never be handed one.
        XCTAssertEqual(GatedURLProtocol.requestCount, 2)
        XCTAssertNotEqual(firstDownload.fileURL, secondDownload.fileURL)
    }

    func testConcurrentDownloadsAtomAuthorizesWithOneCredentialAreCoalesced() async throws {
        // Given
        let firstProbe: KeyDerivationProbe = .init()
        let secondProbe: KeyDerivationProbe = .init()

        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let method: AuthenticationMethod = .basic(BasicCredential(password: "password", username: "username"))
        let serviceConfiguration: ServiceConfiguration = .init(authenticationMethod: method)
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)

        // When
        let first: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DeduplicationEndpoint(probe: firstProbe)) }

        await wait(until: { firstProbe.isDerived }, for: "the first caller to register its in-flight download")

        let second: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DeduplicationEndpoint(probe: secondProbe)) }

        await wait(until: { secondProbe.isDerived }, for: "the second caller to reach the in-flight lookup")

        GatedURLProtocol.release()

        let firstDownload: AtomDownload = try await first.value
        let secondDownload: AtomDownload = try await second.value

        // Then
        XCTAssertEqual(GatedURLProtocol.requestCount, 1)
        XCTAssertEqual(firstDownload.fileURL, secondDownload.fileURL)
    }

    func testACallerSignedInAsSomeoneElseNeverJoinsAnInFlightTransfer() async throws {
        // Given
        let firstProbe: KeyDerivationProbe = .init()
        let secondProbe: KeyDerivationProbe = .init()
        let writable: StoringTokenCredentialWritable = .init(credential: .init(accessToken: "first-person", expiresAt: .distantFuture, refreshToken: "refresh"))

        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let authorizationEndpoint: AuthorizationEndpoint = try .init(host: "auth.alaskaair.com", path: "/token")
        let method: AuthenticationMethod = .bearer(authorizationEndpoint, ClientCredential(id: "identifier", secret: "secret"), writable)
        let serviceConfiguration: ServiceConfiguration = .init(authenticationMethod: method)
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)

        // When
        let first: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DeduplicationEndpoint(probe: firstProbe)) }

        await wait(until: { firstProbe.isDerived }, for: "the first person's download to register its transfer")

        // The first person signs out and someone else signs in while that download is still running.
        writable.tokenCredential = TokenCredential(accessToken: "second-person", expiresAt: .distantFuture, refreshToken: "refresh")

        let second: Task<AtomDownload, Error> = .init { try await serviceActor.download(for: DeduplicationEndpoint(probe: secondProbe)) }

        await wait(until: { secondProbe.isDerived }, for: "the second person's download to reach the in-flight lookup")

        GatedURLProtocol.release()

        let firstDownload: AtomDownload = try await first.value
        let secondDownload: AtomDownload = try await second.value

        // Then
        // Coalescing keys the request Atom will send, the credential it applied included, so the second person is
        // never handed the first person's file.
        XCTAssertEqual(GatedURLProtocol.requestCount, 2)
        XCTAssertNotEqual(firstDownload.fileURL, secondDownload.fileURL)
    }

    func testADownloadAtomAuthorizesThatOptsOutIsNotCoalesced() async throws {
        // Given
        let firstProbe: KeyDerivationProbe = .init()
        let secondProbe: KeyDerivationProbe = .init()

        GatedURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        let method: AuthenticationMethod = .basic(BasicCredential(password: "password", username: "username"))
        let serviceConfiguration: ServiceConfiguration = .init(authenticationMethod: method)
        let serviceActor: ServiceActor = .init(serviceConfiguration: serviceConfiguration, session: GatedURLProtocol.session)

        // When
        // Authorization wraps the request before coalescing reads it, so the opt out has to survive the wrapper.
        let first: Task<AtomDownload, Error> = .init {
            try await serviceActor.download(for: DeduplicationEndpoint(allowsDeduplication: false, probe: firstProbe))
        }

        await wait(until: { firstProbe.isDerived }, for: "the first caller to reach the transport")

        let second: Task<AtomDownload, Error> = .init {
            try await serviceActor.download(for: DeduplicationEndpoint(allowsDeduplication: false, probe: secondProbe))
        }

        await wait(until: { secondProbe.isDerived }, for: "the second caller to reach the transport")

        GatedURLProtocol.release()

        _ = try await first.value
        _ = try await second.value

        // Then
        XCTAssertEqual(GatedURLProtocol.requestCount, 2)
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
