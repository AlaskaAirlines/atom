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

import Foundation

// MARK: - FileCacheEntry

/// Represents a single file in the cache.
///
/// The file is stored separately on disk. Its metadata is persisted in the cache index.
struct FileCacheEntry: Codable, Sendable {
    // MARK: - Nested Types

    /// The keys used to encode and decode the cache entry.
    ///
    /// `requestedAt` is only relevant during the current application session.
    enum CodingKeys: String, CodingKey {
        case byteCount
        case contentType
        case lastAccessedAt
        case storedAt
        case userSessionIdentifier
    }

    // MARK: - Properties

    /// The size of the cached file, in bytes.
    var byteCount: Int

    /// The `Content-Type` header returned by the service.
    let contentType: String?

    /// The date the cached file was last accessed.
    var lastAccessedAt: Date

    /// The time the download was requested, used to prevent an older download from replacing a newer one.
    var requestedAt: ContinuousClock.Instant?

    /// The date the file was cached, used to determine when it expires.
    let storedAt: Date

    /// The identifier of the user session the file belongs to, or `nil` if the file is shared.
    let userSessionIdentifier: UUID?
}
