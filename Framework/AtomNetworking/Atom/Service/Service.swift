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

// MARK: - Service

/// Represents a single network request bound to the shared internal actor.
///
/// `Service` captures a `Requestable` and delegates execution to the shared `ServiceActor`, which is responsible for:
/// - Executing the request
/// - Coordinating token refresh
/// - Ensuring only one refresh occurs when multiple requests detect expiration
///
/// A `Service` instance is lightweight and immutable. It does not execute
/// anything until one of the `resume(...)` methods is called.
///
/// ## Concurrency Behavior
/// - All `Service` instances share the same internal actor.
/// - If the token is expired, concurrent callers automatically wait for the same refresh instead of triggering multiple refresh calls.
/// - Both async/await and completion-based APIs route through the same actor, ensuring consistent behavior.
///
/// ## Usage
/// ```swift
/// let result = try await atom.enqueue(MyEndpoint()).resume(expecting: MyModel.self)
/// ```
///
/// Or using completion:
///
/// ```swift
/// atom.enqueue(MyEndpoint()).resume(expecting: MyModel.self) { result in
///     ...
/// }
/// ```
public final class Service: Sendable {
    // MARK: - Properties

    /// Shared internal actor that executes the request and handles token refresh coordination.
    private let serviceActor: ServiceActor

    /// The captured request to execute.
    private let requestable: any Requestable

    // MARK: - Lifecycle

    /// Creates a `Service` bound to the shared actor and a specific request.
    ///
    /// - Parameters:
    ///   - serviceActor: The shared actor responsible for execution.
    ///   - requestable:  The request to execute.
    init(serviceActor: ServiceActor, requestable: any Requestable) {
        self.serviceActor = serviceActor
        self.requestable = requestable
    }

    // MARK: - Functions

    /// Downloads a file using async/await.
    ///
    /// The file is downloaded directly to disk without loading its entire contents into memory.
    /// See `AtomDownload.fileURL` for details on file ownership.
    ///
    /// - Returns: An `AtomDownload` instance containing the file URL and response.
    /// - Throws:  An `AtomError` if the download fails.
    public func download() async throws(AtomError) -> AtomDownload {
        try await serviceActor.download(for: requestable, userSession: serviceActor.userSession(for: requestable))
    }

    /// Downloads a file using a completion handler.
    ///
    /// The completion handler is called on the dispatch queue specified in `ServiceConfiguration`.
    /// See `AtomDownload.fileURL` for details on file ownership.
    ///
    /// - Parameters:
    ///   - completion: The closure called when the download completes or fails.
    public func download(_ completion: @Sendable @escaping (Result<AtomDownload, AtomError>) -> Void) {
        // The user session may change before the task starts.
        let userSession: UserSession? = serviceActor.userSession(for: requestable)

        Task { await serviceActor.download(for: requestable, userSession: userSession, completion: completion) }
    }

    /// Executes the request using async/await and decodes the result.
    ///
    /// If the token is expired, the shared actor ensures only one refresh
    /// occurs and all concurrent callers wait for it.
    ///
    /// - Parameters:
    ///   - type:    The expected response model type.
    ///   - decoder: An optional decoder to use for this call only. Omit (or pass `nil`) to use the service-configured decoder.
    ///
    /// - Returns: The decoded response.
    public func resume<T>(expecting type: T.Type, decoder: JSONDecoder? = nil) async throws(AtomError) -> T where T: Model {
        try await serviceActor.resume(for: requestable, expecting: type, decoder: decoder)
    }

    /// Executes the request using async/await, decodes the result, and returns it with the response metadata.
    ///
    /// Use this rather than `resume(expecting:)` when the caller needs response headers,
    /// for example a `Date` or `ETag`, alongside the decoded model.
    ///
    /// - Parameters:
    ///   - type:    The expected response model type.
    ///   - decoder: An optional decoder to use for this call only. Omit (or pass `nil`) to use the service-configured decoder.
    ///
    /// - Returns: The decoded response and the response it was decoded from.
    public func resume<T>(decoding type: T.Type, decoder: JSONDecoder? = nil) async throws(AtomError) -> DecodedResponse<T> where T: Model {
        try await serviceActor.resume(for: requestable, decoding: type, decoder: decoder)
    }

    /// Executes the request using async/await and returns the raw response.
    ///
    /// - Returns: The raw `AtomResponse`.
    public func resume() async throws(AtomError) -> AtomResponse {
        try await serviceActor.resume(for: requestable)
    }

    /// Executes the request using a completion handler.
    ///
    /// The call is routed through the shared actor to ensure consistent
    /// behavior with async/await usage.
    ///
    /// - Parameters:
    ///   - type:       The expected response model type.
    ///   - decoder:    An optional decoder to use for this call only. Omit (or pass `nil`) to use the service-configured decoder.
    ///   - completion: Called with the result.
    public func resume<T>(expecting type: T.Type, decoder: JSONDecoder? = nil, completion: @Sendable @escaping (Result<T, AtomError>) -> Void) where T: Model {
        Task { await serviceActor.resume(for: requestable, expecting: type, decoder: decoder, completion: completion) }
    }

    /// Executes the request using a completion handler, decoding the result and returning it with the response metadata.
    ///
    /// Use this rather than `resume(expecting:completion:)` when the caller needs response headers,
    /// for example a `Date` or `ETag`, alongside the decoded model.
    ///
    /// - Parameters:
    ///   - type:       The expected response model type.
    ///   - decoder:    An optional decoder to use for this call only. Omit (or pass `nil`) to use the service-configured decoder.
    ///   - completion: Called with the result.
    public func resume<T>(
        decoding type: T.Type,
        decoder: JSONDecoder? = nil,
        completion: @Sendable @escaping (Result<DecodedResponse<T>, AtomError>) -> Void
    ) where T: Model {
        Task { await serviceActor.resume(for: requestable, decoding: type, decoder: decoder, completion: completion) }
    }

    /// Executes the request using a completion handler and returns the raw response.
    ///
    /// - Parameters:
    ///   - completion: Called with the result.
    public func resume(_ completion: @Sendable @escaping (Result<AtomResponse, AtomError>) -> Void) {
        Task { await serviceActor.resume(for: requestable, completion: completion) }
    }
}
