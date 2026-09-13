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

// MARK: - NotModifiedPlugin

/// A plugin that answers a `304 Not Modified` with a file it already holds, the way an adopter's revalidating cache
/// would after sending a conditional request.
struct NotModifiedPlugin: AtomPlugin {
    // MARK: - Properties

    /// The file the plugin holds and answers a `304` with.
    let fileURL: URL

    // MARK: - Functions

    func download(_ requestable: any Requestable, next: DownloadNextHandler) async throws(AtomError) -> AtomDownload {
        do {
            return try await next(requestable)
        } catch let .response(response) where response.statusCode == 304 {
            return AtomDownload(fileURL: fileURL, statusCode: 200, isCachedData: true)
        } catch {
            throw error
        }
    }

    func send(_ requestable: any Requestable, next: NextHandler) async throws(AtomError) -> AtomResponse {
        try await next(requestable)
    }
}
