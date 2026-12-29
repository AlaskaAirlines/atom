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

// MARK: - AtomDownload

/// A type representing a completed file download.
public struct AtomDownload: Sendable {
    // MARK: - Properties

    /// The URL of the downloaded file.
    ///
    /// Atom manages the downloaded file and may share it between concurrent requests.
    /// Do not modify, move or delete the file. If the file needs to be retained beyond
    /// the current application launch, copy it to a directory managed by your application.
    ///
    /// Files downloaded during a user session are removed when the session ends, unless
    /// `Requestable.fileCaching` is set to `.shared`. For more information, see `FileCachePlugin`.
    ///
    /// Files returned by a custom plugin are managed by that plugin.
    public let fileURL: URL

    /// The `HTTPURLResponse` instance associated with the download, if available.
    ///
    /// A file retrieved from `FileCachePlugin` includes the original request URL,
    /// a status code of `200` and the `Content-Type` header, if available.
    public let httpResponse: HTTPURLResponse?

    /// A flag indicating whether the file was retrieved from the cache.
    public let isCachedData: Bool

    /// The time the download was requested.
    ///
    /// Used internally to prevent an older download from replacing a newer cached file
    /// or restoring a file that was removed while the download was in progress.
    let requestedAt: ContinuousClock.Instant?

    // MARK: - Computed Properties

    /// The HTTP status code of the response.
    public var statusCode: Int? {
        httpResponse?.statusCode
    }
}
