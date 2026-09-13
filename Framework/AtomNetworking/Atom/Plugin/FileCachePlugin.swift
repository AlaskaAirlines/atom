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

import CryptoKit
import Foundation

// MARK: - FileCachePlugin

/// A plugin that caches downloaded files on disk.
///
/// The caching policy is specified by `Requestable.fileCaching`. Shared files remain
/// available across user sessions. User-specific files are removed when the current
/// user session ends.
///
/// Cached files are available until they expire, are removed or the cache exceeds
/// its configured capacity. Expiration is determined by `expiresAfter` and is
/// independent of the caching policy provided by the service.
///
/// ## Usage
/// ```swift
/// let fileCache = FileCachePlugin()
/// let configuration = ServiceConfiguration(plugins: [fileCache, ConnectivityPlugin()])
/// ```
///
/// ## Caching
///
/// Only `GET` requests with `fileCaching` set to `.shared` or `.user` are eligible
/// for caching.
///
/// Cached files are identified by the request URL and HTTP headers. `Authorization`,
/// `Proxy-Authorization` and `Cookie` headers are not included, so a cached file
/// remains available when an access token is refreshed. A cached file is returned
/// before the request is authorized.
///
/// Automatic cookie handling is disabled for shared files that do not require
/// authorization.
///
/// Only files downloaded with an HTTP status code of `200` are cached. Files that
/// exceed the configured capacity or include `Cache-Control: no-store` in the
/// response are excluded.
///
/// ## User Sessions
///
/// User-specific files are cached only during a user session. Shared files do not
/// require one. Begin a user session when a user signs in or when a signed-in user is
/// restored at launch, and end it when the user signs out.
/// ```swift
/// await fileCache.beginUserSession(identifier: identifier)
///
/// try await fileCache.endUserSession()
/// ```
/// Create a new identifier each time a user signs in and save it with the user's
/// credentials. Use the same identifier after an access token is refreshed or the
/// application is launched again.
///
/// Files downloaded during a user session with `fileCaching` set to `.disabled` or
/// `.user` are removed when the session ends. Downloads of these files that are still
/// in progress fail.
///
/// ## Plugin Order
///
/// Add `FileCachePlugin` before `ConnectivityPlugin` to allow cached files to be
/// retrieved when the device is offline. Plugins that modify the request URL or
/// HTTP headers should be registered before `FileCachePlugin`.
///
/// Use a single `FileCachePlugin` instance per cache directory. If Atom is configured
/// with more than one instance, only the first one caches user-specific files.
public struct FileCachePlugin: AtomPlugin {
    // MARK: - Static Properties

    /// The default cache capacity of 100 MB, in bytes.
    public static let defaultCapacity: Int = 100_000_000

    /// The default expiration interval of seven days, in seconds.
    public static let defaultExpiration: TimeInterval = 60 * 60 * 24 * 7

    /// The HTTP headers that are not used to identify a cached file.
    private static let credentialHeaders: Set<String> = ["authorization", "cookie", "proxy-authorization"]

    // MARK: - Static Computed Properties

    /// Returns the default directory for cached files.
    ///
    /// Cached files are stored separately from downloaded files to prevent them
    /// from being removed on subsequent application launches.
    private static var defaultDirectory: URL {
        let fileManager: FileManager = .default
        let base: URL = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fileManager.temporaryDirectory

        return base.appendingPathComponent("com.alaskaair.AtomNetworking/FileCache", isDirectory: true)
    }

    // MARK: - Properties

    /// The `FileCacheStore` instance responsible for managing cached files.
    let store: FileCacheStore

    // MARK: - Computed Properties

    /// Returns the total size of the cached files, in bytes.
    public var currentByteCount: Int {
        get async {
            await store.currentByteCount
        }
    }

    // MARK: - Lifecycle

    /// Creates a `FileCachePlugin` given the provided parameter(s).
    ///
    /// - Parameters:
    ///   - capacity:     The maximum size of the cache, in bytes. When exceeded, the least recently used files are removed to reduce the cache to approximately
    ///                   90% of its capacity. Zero or less disables storage.
    ///   - expiresAfter: The amount of time a cached file remains valid, in seconds. Zero or less disables storage.
    ///   - directory:    The directory reserved for cached files. Defaults to a directory within the application's caches directory.
    public init(capacity: Int = FileCachePlugin.defaultCapacity, expiresAfter: TimeInterval = FileCachePlugin.defaultExpiration, directory: URL? = nil) {
        self.store = FileCacheStore(capacity: capacity, expiresAfter: expiresAfter, directory: directory ?? FileCachePlugin.defaultDirectory)
    }

    // MARK: - Static Functions

    /// Generates a cache key using the request URL, HTTP headers and the user session.
    ///
    /// Header names are lowercased and sorted to ensure the order and capitalization
    /// of the headers do not affect the cache key.
    ///
    /// - Parameters:
    ///   - request:     The `URLRequest` instance used to generate the cache key.
    ///   - userSession: The user session the file belongs to, or `nil` if the file is shared.
    ///
    /// - Returns: A SHA-256 hash of the request URL, HTTP headers and the user session identifier.
    static func key(for request: URLRequest, userSession: UserSession?) -> String {
        let headers: [String] = (request.allHTTPHeaderFields ?? .init())
            .filter { !credentialHeaders.contains($0.key.lowercased()) }
            .map { "\($0.key.lowercased()): \($0.value)" }
            .sorted()

        let components: [String?] = [userSession?.identifier?.uuidString, request.url?.absoluteString] + headers
        let keyComponents: String = components.compactMap { $0 }.joined(separator: "\n")

        return SHA256.hash(data: Data(keyComponents.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Checks whether the caching policy allows the downloaded file to be cached.
    ///
    /// - Parameters:
    ///   - requestable: The request to evaluate.
    ///   - userSession: The user session the file belongs to, if any.
    ///
    /// - Returns: `true` if the file can be cached.
    private static func allowsCaching(for requestable: any Requestable, userSession: UserSession?) -> Bool {
        switch requestable.fileCaching {
        case .disabled:
            false

        case .shared:
            true

        case .user:
            userSession?.identifier != nil
        }
    }

    // MARK: - Functions

    /// Associates user-specific cached files with the current authenticated session.
    ///
    /// Call this method after the user's credentials are available and before requesting
    /// user-specific files. Files cached earlier with the same identifier become available
    /// again. The files of any other user session are removed.
    ///
    /// Calling this method with the identifier of the current user session has no effect.
    ///
    /// - Parameters:
    ///   - identifier: The identifier associated with the current user session.
    public func beginUserSession(identifier: UUID) async {
        await store.beginUserSession(identifier: identifier)
    }

    /// Returns a cached file if one is available and has not expired.
    ///
    /// Otherwise, the download is forwarded to the next handler and a copy of
    /// the downloaded file is cached if eligible.
    ///
    /// - Parameters:
    ///   - requestable: The download request to handle.
    ///   - next:        The handler used to continue processing the download.
    ///
    /// - Returns: An `AtomDownload` instance.
    /// - Throws:  An `AtomError` if the download fails.
    public func download(_ requestable: any Requestable, next: DownloadNextHandler) async throws(AtomError) -> AtomDownload {
        let requestedAt: ContinuousClock.Instant = .now
        let userSession: UserSession? = next.userSession

        guard requestable.method == .get,
              FileCachePlugin.allowsCaching(for: requestable, userSession: userSession),
              let request = try? URLRequest(requestable: requestable),
              let url = request.url
        else {
            return try await next(requestable)
        }

        let key: String = FileCachePlugin.key(for: request, userSession: userSession)

        if let cached = await store.cachedDownload(for: key, url: url, userSession: userSession) {
            return cached
        }

        let download: AtomDownload

        do {
            download = try await next(requestable)
        } catch {
            // Stop tracking the pending download if the request fails.
            await store.endDownload(for: key)

            throw error
        }

        // Use the original request time when multiple callers share the same download.
        await store.store(download, for: key, requestedAt: download.requestedAt ?? requestedAt, userSession: userSession)

        return download
    }

    /// Ends the current user session and removes its cached files.
    ///
    /// Files previously returned to callers during the session are also removed. Downloads in
    /// progress and requests waiting for the user's access token to refresh fail. Shared files
    /// are not affected.
    ///
    /// Call this method when the user signs out, after removing the user's credentials, or
    /// when the application is launched without a signed-in user. Do not use the same identifier again.
    ///
    /// If an error is thrown, the user session has ended and its cached files are no longer
    /// available. Call this method again to remove the remaining files.
    ///
    /// - Throws: An `AtomError` if a file cannot be removed.
    public func endUserSession() async throws(AtomError) {
        try await store.endUserSession()
    }

    /// Removes the cached file associated with the provided request.
    ///
    /// Only the file cached with the same `Requestable.fileCaching` policy is removed.
    /// User-specific files are removed for the current user session.
    ///
    /// Removing a cached file does not cancel an existing download or affect files
    /// previously returned to callers. A download that started before removal will
    /// not be cached when it completes.
    ///
    /// - Parameters:
    ///   - requestable: The request associated with the cached file.
    ///
    /// - Throws: An `AtomError` if the request cannot be created.
    public func remove(for requestable: any Requestable) async throws(AtomError) {
        let request = try URLRequest(requestable: requestable)
        let userSession: UserSession? = requestable.fileCaching == .shared ? nil : store.userSession

        guard FileCachePlugin.allowsCaching(for: requestable, userSession: userSession) else {
            return
        }

        await store.remove(for: FileCachePlugin.key(for: request, userSession: userSession))
    }

    /// Removes all cached files, including the files of the current user session.
    ///
    /// Clearing the cache does not end the user session, cancel existing downloads or
    /// affect files previously returned to callers. Downloads that started before the
    /// cache was cleared will not be cached when they complete.
    public func removeAll() async {
        await store.removeAll()
    }

    /// Forwards the request to the next handler without caching its response.
    ///
    /// - Parameters:
    ///   - requestable: The request to handle.
    ///   - next:        The handler used to continue processing the request.
    ///
    /// - Returns: An `AtomResponse` instance.
    /// - Throws:  An `AtomError` if the request fails.
    public func send(_ requestable: any Requestable, next: NextHandler) async throws(AtomError) -> AtomResponse {
        try await next(requestable)
    }
}
