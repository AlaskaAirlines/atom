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
import XCTest

final class URLResponseExtensionsTests: XCTestCase {
    func testIsFailure() {
        // Given, When
        let httpResponse: HTTPURLResponse? = .init(statusCode: 100)
        let urlResponse = httpResponse.unwrap() as URLResponse

        // Then
        XCTAssertTrue(urlResponse.isFailure)
    }

    func testIsSuccess() {
        // Given, When
        let httpResponse: HTTPURLResponse? = .init(statusCode: 204)
        let urlResponse = httpResponse.unwrap() as URLResponse

        // Then
        XCTAssertTrue(urlResponse.isSuccess)
    }

    func testAtomLogDescriptionKeepsStatusAndHeaderNamesButLeavesOutHeaderValues() throws {
        // Given
        let url = try XCTUnwrap(URL(string: "https://api.example.test/v1/profile"))
        let headers = ["Content-Type": "application/json", "Set-Cookie": "session=SYNTHETIC-COOKIE", "WWW-Authenticate": "Bearer SYNTHETIC-CHALLENGE"]
        let response: URLResponse = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: headers))

        // When
        let description = response.atomLogDescription

        // Then
        XCTAssertTrue(description.contains("↘︎ Response Code: 401"))
        XCTAssertTrue(description.contains("Content-Type"))
        XCTAssertTrue(description.contains("Set-Cookie"))
        XCTAssertFalse(description.contains("SYNTHETIC"))
        XCTAssertFalse(description.contains("application/json"))
    }
}
