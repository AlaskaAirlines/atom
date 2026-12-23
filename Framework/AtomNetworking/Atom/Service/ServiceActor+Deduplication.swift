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

// MARK: - De-duplication

extension ServiceActor {
    /// Combines identical concurrent download requests into a single network request.
    ///
    /// Deduplication occurs after authorization and takes into account the request URL,
    /// HTTP method, headers, session cookies, cookie handling preferences and the user session.
    ///
    /// Callers sharing a download receive the same file. Cancelling an individual
    /// caller does not cancel the shared download.
    ///
    /// - Parameters:
    ///   - requestable: The download request to process.
    ///   - userSession: The user session the download belongs to, if any.
    ///
    /// - Returns: An `AtomDownload` instance containing the file URL and response.
    /// - Throws:  An `AtomError` if the download fails or the user session has ended.
    func deduplicatedDownload(for requestable: any Requestable, userSession: UserSession?) async throws(AtomError) -> AtomDownload {
        // Another user may have signed in while the request was waiting for authorization.
        try validate(userSession)

        // Only GET requests that allow deduplication are eligible.
        guard requestable.method == .get, requestable.allowsDeduplication else {
            return try await retainedDownload(for: requestable, userSession: userSession)
        }

        let key = try downloadKey(for: requestable, userSession: userSession)

        // Reuse the existing download if one is already in progress.
        if let inFlight = inFlightDownloads[key] {
            return try await inFlight.typedValue()
        }

        // Keep track of the download until it completes or fails.
        let task = Task<AtomDownload, Error> {
            try await self.retainedDownload(for: requestable, userSession: userSession)
        }

        inFlightDownloads[key] = task

        defer { inFlightDownloads[key] = nil }

        return try await task.typedValue()
    }

    /// Executes a request, coalescing identical concurrent GETs into a single transport call.
    ///
    /// GET requests are keyed by their pre-auth identity. If a matching request is already in flight, the
    /// caller awaits its result rather than issuing a new one. A request opts out of coalescing
    /// either by using a non-GET method (side effecting requests should never be collapsed) or by
    /// returning `allowsDeduplication == false`.
    ///
    /// The shared work runs in an unstructured `Task`, so cancelling one caller does not cancel the
    /// underlying request - other callers awaiting the same result still receive it. The in-flight entry is
    /// removed once the originating call finishes.
    ///
    /// - Parameters:
    ///   - requestable: The request to execute.
    ///
    /// - Returns: The raw `AtomResponse`.
    /// - Throws: `AtomError` on failure, propagated to every caller awaiting the same in-flight request.
    func deduplicatedResponse(for requestable: any Requestable) async throws(AtomError) -> AtomResponse {
        // Only GETs are combined. A request may also opt out explicitly via `allowsDeduplication`.
        guard requestable.method == .get, requestable.allowsDeduplication else {
            return try await transportResponse(for: requestable)
        }

        let key = try requestKey(for: requestable)

        // An identical request is already running - join it.
        if let inFlight = inFlightRequests[key] {
            return try await inFlight.typedValue()
        }

        // Create, store, and ensure removal once we finish.
        let task = Task<AtomResponse, Error> {
            try await self.transportResponse(for: requestable)
        }

        inFlightRequests[key] = task

        defer { inFlightRequests[key] = nil }

        return try await task.typedValue()
    }

    /// Downloads the resource over the session and moves the file into the directory Atom owns.
    ///
    /// - Parameters:
    ///   - requestable: The authorized resource to download.
    ///   - userSession: The user session the download belongs to, if any.
    ///
    /// - Returns: The `AtomDownload` instance.
    ///
    /// - Throws: `AtomError` on failure.
    func retainedDownload(for requestable: any Requestable, userSession: UserSession?) async throws(AtomError) -> AtomDownload {
        let download = try await session.download(for: requestable)

        // The store removes the file when the user session ends.
        guard let fileCacheStore, let userSession else {
            return try ServiceActor.retained(download)
        }

        return try await fileCacheStore.retained(download, for: userSession)
    }

    /// Runs the download through the existing authorize-then-execute pipeline, coalescing once it is authorized.
    ///
    /// - Parameters:
    ///   - requestable: The resource to download.
    ///   - userSession: The user session the download belongs to, if any.
    ///
    /// - Returns: The `AtomDownload` instance.
    ///
    /// - Throws: `AtomError` on failure.
    func transportDownload(for requestable: any Requestable, userSession: UserSession?) async throws(AtomError) -> AtomDownload {
        try await performRequest(for: requestable) { @Sendable (authorized: any Requestable) async throws(AtomError) -> AtomDownload in
            try await self.deduplicatedDownload(for: authorized, userSession: userSession)
        }
    }

    /// Runs the request through the existing authorize-then-execute pipeline and returns the raw response.
    ///
    /// - Parameters:
    ///   - requestable: The request to execute.
    ///
    /// - Returns: The raw `AtomResponse`.
    ///
    /// - Throws: `AtomError` on failure.
    func transportResponse(for requestable: any Requestable) async throws(AtomError) -> AtomResponse {
        try await performRequest(for: requestable) { @Sendable (authorized: any Requestable) async throws(AtomError) -> AtomResponse in
            try await self.session.data(for: authorized)
        }
    }

    /// Derives the download coalescing key from an authorized request.
    ///
    /// The method, the URL resolved exactly as it will be on the wire, every header the request will send, including the
    /// `Authorization` header Atom applied, the cookies the session will attach, whether the request handles cookies, and
    /// the user session the download belongs to.
    ///
    /// - Parameters:
    ///   - requestable: The authorized request to key.
    ///   - userSession: The user session the download belongs to, if any.
    ///
    /// - Returns: A `RequestKey` uniquely identifying the download for coalescing.
    ///
    /// - Throws: `AtomError` if the URL fails to resolve.
    func downloadKey(for requestable: any Requestable, userSession: UserSession?) throws(AtomError) -> RequestKey {
        let request = try URLRequest(downloading: requestable)
        let configuration: URLSessionConfiguration = session.configuration
        var cookies: String = .empty

        // `URLSession` adds the session's cookies as the request goes out, so the request built here never shows them,
        // yet they decide what comes back. A shared file that does not require authorization is requested without them.
        if request.httpShouldHandleCookies, configuration.httpShouldSetCookies, let url = request.url, let stored = configuration.httpCookieStorage?.cookies(for: url) {
            cookies = HTTPCookie.requestHeaderFields(with: stored)["Cookie"] ?? .empty
        }

        return RequestKey(
            cookies: cookies,
            handlesCookies: request.httpShouldHandleCookies,
            headerFields: request.allHTTPHeaderFields ?? .init(),
            method: request.httpMethod ?? requestable.method.stringValue,
            url: request.url?.absoluteString ?? .empty,
            userSession: userSession
        )
    }

    /// Derives the de-duplication key from the pre-authorization request.
    ///
    /// Reuses `URLRequest(requestable:)` so the URL is resolved exactly as it will be on the wire (scheme, host,
    /// path, and query items). Header items — including any `Authorization` header applied later by `executeAuthorized` -
    /// are deliberately not part of the key.
    ///
    /// - Parameters:
    ///   - requestable: The pre-auth request to key.
    ///
    /// - Returns: A `RequestKey` uniquely identifying the request for coalescing.
    ///
    /// - Throws: `AtomError` if the URL fails to resolve.
    func requestKey(for requestable: any Requestable) throws(AtomError) -> RequestKey {
        let request = try URLRequest(requestable: requestable)

        return RequestKey(
            cookies: .empty,
            handlesCookies: request.httpShouldHandleCookies,
            headerFields: .init(),
            method: request.httpMethod ?? requestable.method.stringValue,
            url: request.url?.absoluteString ?? .empty,
            userSession: nil
        )
    }
}
