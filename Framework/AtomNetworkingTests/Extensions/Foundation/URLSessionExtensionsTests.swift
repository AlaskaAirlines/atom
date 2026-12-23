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

// MARK: - URLSessionExtensionsTests

final class URLSessionExtensionsTests: XCTestCase {
    func testASuccessfulDownloadReturnsAFileHoldingTheBody() async throws {
        // Given
        let body: Data = .init("payload-bytes".utf8)

        StubURLProtocol.arm(with: .success(statusCode: 200, data: body))

        // When
        let download: AtomDownload = try await StubURLProtocol.session.download(for: DownloadEndpoint())

        // Then
        XCTAssertEqual(download.statusCode, 200)
        XCTAssertFalse(download.isCachedData)
        XCTAssertEqual(try Data(contentsOf: download.fileURL), body)
    }

    func testANotModifiedResponseThrowsAResponseErrorCarryingItsHeaders() async {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 304, data: .init()), headerFields: ["ETag": "abc123"])

        // When
        var atomResponse: AtomResponse?

        do {
            _ = try await StubURLProtocol.session.download(for: DownloadEndpoint())
        } catch {
            if case let .response(response) = error {
                atomResponse = response
            }
        }

        // Then
        // A 304 has no body, so it is never a downloaded file. A plugin that sent a conditional request catches
        // this error and answers with the file it already holds, reading the headers off the response.
        XCTAssertEqual(atomResponse?.statusCode, 304)
        XCTAssertEqual(atomResponse?.httpResponse?.value(forHTTPHeaderField: "ETag"), "abc123")
    }

    func testADownloadIgnoresTheResponseCacheWhateverTheRequestableAsks() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        // When
        _ = try await StubURLProtocol.session.download(for: URLRequestEndpoint.cachingWhileCacheFresh)

        let whileCacheFresh: URLRequest.CachePolicy? = StubURLProtocol.lastRequest?.cachePolicy

        _ = try await StubURLProtocol.session.download(for: URLRequestEndpoint.cachingRevalidatingWithService)

        let revalidating: URLRequest.CachePolicy? = StubURLProtocol.lastRequest?.cachePolicy

        // Then
        // A download task never writes to `URLCache`, so the only responses it could read there are ones data
        // requests stored. Files are cached by `FileCachePlugin` alone.
        XCTAssertEqual(whileCacheFresh, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(revalidating, .reloadIgnoringLocalCacheData)
    }

    func testOnlyASharedFileThatNeedsNoAuthorizationIsDownloadedWithoutCookies() async throws {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 200, data: .init("payload-bytes".utf8)))

        for fileCaching in [FileCaching.disabled, .shared, .user] {
            for requiresAuthorization in [false, true] {
                let endpoint: DownloadEndpoint = .init(fileCaching: fileCaching, requiresAuthorization: requiresAuthorization)

                // When
                _ = try await StubURLProtocol.session.download(for: endpoint)

                let download: Bool? = StubURLProtocol.lastRequest?.httpShouldHandleCookies

                _ = try await StubURLProtocol.session.data(for: endpoint)

                let dataRequest: Bool? = StubURLProtocol.lastRequest?.httpShouldHandleCookies

                // Then
                // A file declared the same for everyone is requested without cookies, so it cannot come back personalized.
                // Every other download may depend on them, and a data request never changes. What the native loader then
                // sends is established against a real server, since a stub transport never sees the cookies it would attach.
                XCTAssertEqual(download, fileCaching != .shared || requiresAuthorization, "\(fileCaching), \(requiresAuthorization)")
                XCTAssertEqual(dataRequest, true)
            }
        }
    }

    func testANonSuccessStatusCodeThrowsAResponseError() async {
        // Given
        StubURLProtocol.arm(with: .success(statusCode: 500, data: .init("boom".utf8)))

        // When
        var thrownError: AtomError?
        var atomResponse: AtomResponse?

        do {
            _ = try await StubURLProtocol.session.download(for: DownloadEndpoint())
        } catch {
            thrownError = error

            if case let .response(response) = error {
                atomResponse = response
            }
        }

        // Then
        XCTAssertEqual(thrownError?.stringValue, "response")
        XCTAssertEqual(atomResponse?.statusCode, 500)
    }

    func testNotConnectedToInternetSurfacesAsConnectivityWithATransportReason() async {
        // Given
        StubURLProtocol.arm(with: .failure(URLError(.notConnectedToInternet)))

        // When
        var reason: ConnectivityError.Reason?

        do {
            _ = try await StubURLProtocol.session.download(for: DownloadEndpoint())
        } catch {
            if case let .connectivity(connectivityError) = error {
                reason = connectivityError.reason
            }
        }

        // Then
        XCTAssertEqual(reason, .transport)
    }

    func testAnyOtherTransportFailureStaysASessionError() async {
        // Given
        StubURLProtocol.arm(with: .failure(URLError(.timedOut)))

        // When
        var thrownError: AtomError?

        do {
            _ = try await StubURLProtocol.session.download(for: DownloadEndpoint())
        } catch {
            thrownError = error
        }

        // Then
        XCTAssertEqual(thrownError?.stringValue, "session")
    }
}
