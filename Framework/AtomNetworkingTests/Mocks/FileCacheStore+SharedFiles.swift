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

// MARK: - Shared Files

/// Shorter forms for tests that store and read shared files, which do not belong to a user session.
extension FileCacheStore {
    /// Returns a copy of a shared file if it's still valid.
    ///
    /// - Parameters:
    ///   - key: The cache key.
    ///   - url: The original request URL used to recreate the response.
    ///   - now: The date used to check whether the file has expired.
    func cachedDownload(for key: String, url: URL, now: Date = .init()) -> AtomDownload? {
        cachedDownload(for: key, url: url, userSession: nil, now: now)
    }

    /// Caches a copy of a shared file.
    ///
    /// - Parameters:
    ///   - download:    The completed download.
    ///   - key:         The cache key.
    ///   - requestedAt: When the download was requested.
    ///   - now:         The date used to calculate when the cached file expires.
    func store(_ download: AtomDownload, for key: String, requestedAt: ContinuousClock.Instant, now: Date = .init()) {
        store(download, for: key, requestedAt: requestedAt, userSession: nil, now: now)
    }
}
