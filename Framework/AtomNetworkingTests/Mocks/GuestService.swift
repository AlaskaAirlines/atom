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

// MARK: - GuestService

/// A service with a file cache whose requests are authorized for the signed in guest, standing in for an application.
///
/// Creating another instance over the same directory stands in for the application being launched again. Nothing is
/// carried over in memory.
struct GuestService {
    // MARK: - Static Computed Properties

    /// Returns the credential used while nobody is signed in.
    private static var signedOut: TokenCredential {
        .init(accessToken: "nobody", expiresAt: .distantFuture, refreshToken: "refresh")
    }

    // MARK: - Properties

    /// The credential store, holding an access token named after the signed in guest.
    let credentials: StoringTokenCredentialWritable

    /// The file cache.
    let plugin: FileCachePlugin

    /// The actor executing the requests.
    let serviceActor: ServiceActor

    // MARK: - Lifecycle

    /// Creates a `GuestService` instance given the provided parameter(s).
    ///
    /// - Parameters:
    ///   - directory:       The cache directory.
    ///   - capacity:        The maximum size of the cache, in bytes. Defaults to one megabyte.
    ///   - leadingPlugins:  The plugins registered before the file cache. Defaults to none.
    ///   - trailingPlugins: The plugins registered after the file cache. Defaults to none.
    init(directory: URL, capacity: Int = 1_000_000, leadingPlugins: [any AtomPlugin] = .init(), trailingPlugins: [any AtomPlugin] = .init()) throws {
        let credentials: StoringTokenCredentialWritable = .init(credential: GuestService.signedOut)
        let endpoint: AuthorizationEndpoint = try .init(host: "auth.alaskaair.com", path: "/token")
        let method: AuthenticationMethod = .bearer(endpoint, ClientCredential(id: "identifier", secret: "secret"), credentials)
        let plugin: FileCachePlugin = .init(capacity: capacity, directory: directory)

        self.credentials = credentials
        self.plugin = plugin
        self.serviceActor = ServiceActor(
            serviceConfiguration: ServiceConfiguration(authenticationMethod: method, plugins: leadingPlugins + [plugin] + trailingPlugins),
            session: GuestURLProtocol.session
        )
    }

    // MARK: - Functions

    /// Downloads a file the way a feature of the application would.
    ///
    /// - Parameters:
    ///   - fileCaching: The caching policy used when downloading the file.
    ///   - resource:    The URL path of the file. Defaults to `"/image"`.
    ///
    /// - Returns: An `AtomDownload` instance.
    func download(_ fileCaching: FileCaching, resource: String = "/image") async throws(AtomError) -> AtomDownload {
        try await download(DownloadEndpoint(fileCaching: fileCaching, requiresAuthorization: true, resource: resource))
    }

    /// Downloads a file the way a feature of the application would.
    ///
    /// - Parameters:
    ///   - requestable: The download request to process.
    ///
    /// - Returns: An `AtomDownload` instance.
    func download(_ requestable: any Requestable) async throws(AtomError) -> AtomDownload {
        try await Service(serviceActor: serviceActor, requestable: requestable).download()
    }

    /// Returns every file on disk holding a guest's content, wherever Atom or `URLSession` may have left it.
    ///
    /// - Parameters:
    ///   - guest: The guest whose files to look for.
    func files(for guest: String) -> [URL] {
        let content: Data = GuestURLProtocol.content(for: guest)

        return [FileManager.default.temporaryDirectory, AtomDownload.downloadsDirectory].flatMap { directory in
            let enumerator: FileManager.DirectoryEnumerator? = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey])
            let urls: [URL] = enumerator?.compactMap { $0 as? URL } ?? .init()

            // The temporary directory can hold large files, so only a file of the right size is read.
            return urls.filter { url in
                (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize == content.count && (try? Data(contentsOf: url)) == content
            }
        }
    }

    /// Signs a guest in and begins their user session.
    ///
    /// - Parameters:
    ///   - guest:      The guest to sign in.
    ///   - identifier: The identifier of the user session. Defaults to a new one.
    func signIn(_ guest: String, identifier: UUID = .init()) async {
        credentials.tokenCredential = .init(accessToken: guest, expiresAt: .distantFuture, refreshToken: "refresh")

        await plugin.beginUserSession(identifier: identifier)
    }

    /// Signs the guest out and ends their user session.
    func signOut() async throws(AtomError) {
        credentials.tokenCredential = GuestService.signedOut

        try await plugin.endUserSession()
    }
}
