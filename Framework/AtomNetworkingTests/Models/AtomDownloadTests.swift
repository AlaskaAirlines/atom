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

// MARK: - AtomDownloadTests

final class AtomDownloadTests: XCTestCase {
    func testStatusCodeIsTakenFromTheResponse() throws {
        // Given
        let fileURL: URL = .init(fileURLWithPath: "/tmp/payload")

        // When
        let download: AtomDownload = .init(fileURL: fileURL, statusCode: 200)

        // Then
        XCTAssertEqual(download.statusCode, 200)
        XCTAssertEqual(download.fileURL, fileURL)
        XCTAssertFalse(download.isCachedData)
    }

    func testStatusCodeIsNilWhenThereIsNoResponse() {
        // Given
        let fileURL: URL = .init(fileURLWithPath: "/tmp/payload")

        // When
        let download: AtomDownload = .init(fileURL: fileURL)

        // Then
        XCTAssertNil(download.statusCode)
        XCTAssertFalse(download.isSuccess)
        XCTAssertTrue(download.isFailure)
    }

    func testASuccessRangeStatusCodeIsASuccess() {
        // Given, When
        let download: AtomDownload = .init(fileURL: .init(fileURLWithPath: "/tmp/payload"), statusCode: 204)

        // Then
        XCTAssertTrue(download.isSuccess)
        XCTAssertFalse(download.isFailure)
    }

    func testAStatusCodeOutsideTheSuccessRangeIsAFailure() {
        // Given, When
        let download: AtomDownload = .init(fileURL: .init(fileURLWithPath: "/tmp/payload"), statusCode: 304)

        // Then
        XCTAssertFalse(download.isSuccess)
        XCTAssertTrue(download.isFailure)
    }

    func testACachedDownloadReportsItself() {
        // Given, When
        let download: AtomDownload = .init(fileURL: .init(fileURLWithPath: "/tmp/payload"), statusCode: 200, isCachedData: true)

        // Then
        XCTAssertTrue(download.isCachedData)
    }

    func testHeaderFieldsAreReadableThroughTheHTTPResponse() {
        // Given
        let fileURL: URL = .init(fileURLWithPath: "/tmp/payload")

        // When
        let download: AtomDownload = .init(fileURL: fileURL, statusCode: 200, headerFields: ["ETag": "abc123", "Cache-Control": "max-age=60"])

        // Then
        XCTAssertEqual(download.httpResponse?.value(forHTTPHeaderField: "ETag"), "abc123")
        XCTAssertEqual(download.httpResponse?.value(forHTTPHeaderField: "Cache-Control"), "max-age=60")
    }

    func testHeaderFieldLookupIsCaseInsensitive() {
        // Given
        let fileURL: URL = .init(fileURLWithPath: "/tmp/payload")

        // When
        let download: AtomDownload = .init(fileURL: fileURL, statusCode: 200, headerFields: ["ETag": "abc123"])

        // Then
        // HTTPURLResponse normalizes header key case, so `allHeaderFields` holds "Etag" rather than the "ETag"
        // that went in. A caching plugin handing headers back must read them through `value(forHTTPHeaderField:)`,
        // which is case insensitive, rather than by subscripting `allHeaderFields`.
        XCTAssertEqual(download.httpResponse?.value(forHTTPHeaderField: "ETag"), "abc123")
        XCTAssertEqual(download.httpResponse?.value(forHTTPHeaderField: "etag"), "abc123")
        XCTAssertEqual(download.httpResponse?.value(forHTTPHeaderField: "ETAG"), "abc123")
    }

    func testOmittingHeaderFieldsLeavesTheDownloadBare() {
        // Given
        let fileURL: URL = .init(fileURLWithPath: "/tmp/payload")

        // When
        let download: AtomDownload = .init(fileURL: fileURL, statusCode: 200)

        // Then
        XCTAssertEqual(download.statusCode, 200)
        XCTAssertNil(download.httpResponse?.value(forHTTPHeaderField: "ETag"))
    }

    func testTheResponseInitializerKeepsTheHTTPResponse() throws {
        // Given
        let url: URL = try XCTUnwrap(URL(string: "https://api.alaskaair.com/image"))
        let response: HTTPURLResponse? = .init(url: url, statusCode: 201, httpVersion: nil, headerFields: nil)

        // When
        let download: AtomDownload = .init(fileURL: .init(fileURLWithPath: "/tmp/payload"), response: response)

        // Then
        XCTAssertEqual(download.statusCode, 201)
        XCTAssertEqual(download.httpResponse?.url, url)
    }
}
