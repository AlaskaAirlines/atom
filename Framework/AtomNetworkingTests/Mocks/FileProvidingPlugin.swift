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

// MARK: - FileProvidingPlugin

/// A plugin that answers every download with a file it owns, without calling `next`, the way an adopter's own cache
/// would.
struct FileProvidingPlugin: AtomPlugin {
    // MARK: - Properties

    /// The file the plugin owns and answers with.
    let fileURL: URL

    // MARK: - Functions

    func download(_: any Requestable, next _: DownloadNextHandler) async throws(AtomError) -> AtomDownload {
        AtomDownload(fileURL: fileURL, statusCode: 200, headerFields: ["Content-Type": "image/jpeg"])
    }

    func send(_ requestable: any Requestable, next: NextHandler) async throws(AtomError) -> AtomResponse {
        try await next(requestable)
    }
}
