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

extension XCTestCase {
    // MARK: - Functions

    /// Asserts that a request failed because its user session ended.
    ///
    /// - Parameters:
    ///   - result: The result of the request.
    ///   - file:   The file the assertion was requested from.
    ///   - line:   The line the assertion was requested from.
    func assertUserSessionEnded<Value>(_ result: Result<Value, Error>, file: StaticString = #filePath, line: UInt = #line) {
        guard case let .failure(error) = result,
              case let .session(underlyingError)? = error as? AtomError,
              case .userSessionEnded? = underlyingError as? DownloadError
        else {
            return XCTFail("Expected the request to fail because its session ended, got \(result).", file: file, line: line)
        }
    }
}
