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

// MARK: - DownloadEndpoint

/// An endpoint standing in for a resource a test downloads to disk.
///
/// A shared file unless a test says otherwise, since most tests that download exercise the file cache.
struct DownloadEndpoint: Requestable {
    // MARK: - Properties

    /// A flag indicating whether the library may coalesce identical concurrent executions of this request.
    let allowsDeduplication: Bool

    /// The per-request response caching option.
    let caching: ResponseCaching

    /// The caching policy used when downloading a file.
    let fileCaching: FileCaching

    /// The array of header items to apply to a `URLRequest`.
    let headerItems: [HeaderItem]?

    /// The probe notified each time this request resolves its path, if any.
    let probe: KeyDerivationProbe?

    /// The array of query items to apply to the URL.
    let queryItems: [QueryItem]?

    /// A flag indicating whether Atom applies an authorization header to this request.
    let requiresAuthorization: Bool

    /// The URL path this endpoint resolves to.
    let resource: String

    // MARK: - Lifecycle

    /// Creates a `DownloadEndpoint` instance given the provided parameter(s).
    ///
    /// - Parameters:
    ///   - allowsDeduplication:   A flag indicating whether the library may coalesce this request. Defaults to `true`.
    ///   - caching:               The per-request response caching option. Defaults to `.disabled`.
    ///   - fileCaching:           The caching policy used when downloading a file. Defaults to `.shared`.
    ///   - headerItems:           The array of header items to apply to a `URLRequest`. Defaults to `nil`.
    ///   - probe:                 The probe notified each time this request resolves its path. Defaults to `nil`.
    ///   - queryItems:            The array of query items to apply to the URL. Defaults to `nil`.
    ///   - requiresAuthorization: A flag indicating whether Atom authorizes this request. Defaults to `false`.
    ///   - resource:              The URL path this endpoint resolves to. Defaults to `"/image"`.
    init(
        allowsDeduplication: Bool = true,
        caching: ResponseCaching = .disabled,
        fileCaching: FileCaching = .shared,
        headerItems: [HeaderItem]? = nil,
        probe: KeyDerivationProbe? = nil,
        queryItems: [QueryItem]? = nil,
        requiresAuthorization: Bool = false,
        resource: String = "/image"
    ) {
        self.allowsDeduplication = allowsDeduplication
        self.caching = caching
        self.fileCaching = fileCaching
        self.headerItems = headerItems
        self.probe = probe
        self.queryItems = queryItems
        self.requiresAuthorization = requiresAuthorization
        self.resource = resource
    }

    // MARK: - Functions

    func baseURL() throws(AtomError) -> BaseURL {
        try .init(host: "api.alaskaair.com")
    }

    func path() throws(AtomError) -> URLPath {
        probe?.markDerived()

        return try .init(resource)
    }
}
