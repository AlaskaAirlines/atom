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

// MARK: - Helper Properties and Methods

extension URLRequest {
    /// Returns a textual representation of this instance for Atom's opt-in logging.
    ///
    /// Header values, the URL path and query, and the body are left out, since they can carry
    /// credentials or guest data. Only header names, the URL scheme and host, and the body size are included.
    var atomLogDescription: String {
        let body = httpBody.map { "\($0.count) bytes" } ?? "none"
        let headerNames = allHTTPHeaderFields?.keys.sorted() ?? []
        let method = httpMethod ?? .init()
        let url = url?.atomLogDescription ?? "none"

        return """
        ↖︎ Request Body: \(body)
        ↖︎ Request Header Names: \(headerNames)
        ↖︎ Request Method: \(method)
        ↖︎ Request URL: \(url)
        """
    }

    /// Creates a `URLRequest` instance for downloading a file.
    ///
    /// File caching is handled by `FileCachePlugin`, so downloads ignore the response cache.
    /// Automatic cookie handling is disabled for shared files that do not require authorization.
    ///
    /// - Parameters:
    ///   - requestable: The `Requestable` instance used to create the download request.
    init(downloading requestable: Requestable) throws(AtomError) {
        try self.init(requestable: requestable)

        self.cachePolicy = .reloadIgnoringLocalCacheData
        self.httpShouldHandleCookies = requestable.fileCaching != .shared || requestable.requiresAuthorization
    }

    /// Creates a `URLRequest` instance given the provided parameter(s).
    ///
    /// - Parameters:
    ///   - requestable: The `Requesatble` item containing all required data to initialize `self`.
    init(requestable: Requestable) throws(AtomError) {
        // Validate base URL, get a string value if validation succeeds.
        let baseURLString = try requestable.baseURL().stringValue

        // Validate URL path, get a string value if validation succeeds.
        let pathString = try requestable.path().stringValue

        // Add query parameters, if any.
        guard let url = URLComponents(baseURLString: baseURLString, path: pathString, queryItems: requestable.queryItems)?.url else {
            throw .requestable(.invalidURL)
        }

        // Initialize `self`.
        self.init(url: url)

        // Set additional values.
        self.allHTTPHeaderFields = requestable.headerItems?.dictionary
        self.cachePolicy = requestable.caching.cachePolicy
        self.httpBody = requestable.method.body
        self.httpMethod = requestable.method.stringValue
    }
}
