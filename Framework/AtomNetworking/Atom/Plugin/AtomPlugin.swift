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

// MARK: - AtomPlugin

/// A protocol that allows plugins to intercept requests and downloads.
///
/// Plugins are executed in the order they are provided to `ServiceConfiguration`,
/// before authorization and request deduplication.
///
/// A plugin can inspect or modify a request, return a response without making
/// a network request, or throw an error to prevent further processing.
///
/// ## Usage
/// ```swift
/// struct LoggingPlugin: AtomPlugin {
///     func send(_ requestable: any Requestable, next: NextHandler) async throws(AtomError) -> AtomResponse {
///         try await next(requestable)
///     }
/// }
/// ```
public protocol AtomPlugin: Sendable {
    /// Handles a request and optionally forwards it to the next handler.
    ///
    /// - Parameters:
    ///   - requestable: The request to handle.
    ///   - next: The handler used to continue processing the request.
    ///
    /// - Returns: An `AtomResponse` instance.
    /// - Throws: An `AtomError` if the request fails.
    func send(_ requestable: any Requestable, next: NextHandler) async throws(AtomError) -> AtomResponse

    /// Handles a file download and optionally forwards it to the next handler.
    ///
    /// The default implementation forwards the request unchanged.
    /// Implement this method if your plugin needs to handle file downloads.
    ///
    /// - Parameters:
    ///   - requestable: The download request to handle.
    ///   - next: The handler used to continue processing the download.
    ///
    /// - Returns: An `AtomDownload` instance.
    /// - Throws: An `AtomError` if the download fails.
    func download(_ requestable: any Requestable, next: DownloadNextHandler) async throws(AtomError) -> AtomDownload
}

// MARK: - NextHandler

/// A handler used by a plugin to continue processing a request.
///
/// Calling the handler passes the request to the next plugin or, if there
/// are no remaining plugins, to Atom for execution.
public struct NextHandler: Sendable {
    // MARK: - Properties

    /// The closure used to continue processing the request.
    private let handler: @Sendable (any Requestable) async throws -> AtomResponse

    // MARK: - Lifecycle

    /// Creates a `NextHandler` given the provided parameter(s).
    ///
    /// - Parameters:
    ///   - handler: The closure used to continue processing the request.
    public init(_ handler: @escaping @Sendable (any Requestable) async throws -> AtomResponse) {
        self.handler = handler
    }

    // MARK: - Functions

    /// Continues processing the request.
    ///
    /// - Parameters:
    ///   - requestable: The request to process.
    ///
    /// - Returns: An `AtomResponse` instance.
    /// - Throws: An `AtomError` if the request fails.
    public func callAsFunction(_ requestable: any Requestable) async throws(AtomError) -> AtomResponse {
        do {
            return try await handler(requestable)
        } catch {
            throw (error as? AtomError) ?? .unexpected
        }
    }
}

// MARK: - Default Implementation

/// Default implementation for the `AtomPlugin` protocol.
extension AtomPlugin {
    /// Forwards the download request to the next handler.
    ///
    /// - Parameters:
    ///   - requestable: The download request to handle.
    ///   - next: The handler used to continue processing the download.
    ///
    /// - Returns: An `AtomDownload` instance.
    /// - Throws: An `AtomError` if the download fails.
    public func download(_ requestable: any Requestable, next: DownloadNextHandler) async throws(AtomError) -> AtomDownload {
        try await next(requestable)
    }
}

// MARK: - DownloadNextHandler

/// A handler used by a plugin to continue processing a file download.
///
/// Calling the handler passes the request to the next plugin or, if there
/// are no remaining plugins, to Atom for execution.
public struct DownloadNextHandler: Sendable {
    // MARK: - Properties

    /// The user session the download belongs to, if any.
    let userSession: UserSession?

    /// The closure used to continue processing the download.
    private let handler: @Sendable (any Requestable) async throws -> AtomDownload

    // MARK: - Lifecycle

    /// Creates a `DownloadNextHandler` given the provided parameter(s).
    ///
    /// - Parameters:
    ///   - handler: The closure used to continue processing the download.
    public init(_ handler: @escaping @Sendable (any Requestable) async throws -> AtomDownload) {
        self.init(userSession: nil, handler)
    }

    /// Creates a `DownloadNextHandler` given the provided parameter(s).
    ///
    /// - Parameters:
    ///   - userSession: The user session the download belongs to, if any.
    ///   - handler:     The closure used to continue processing the download.
    init(userSession: UserSession?, _ handler: @escaping @Sendable (any Requestable) async throws -> AtomDownload) {
        self.handler = handler
        self.userSession = userSession
    }

    // MARK: - Functions

    /// Continues processing the download.
    ///
    /// - Parameters:
    ///   - requestable: The download request to process.
    ///
    /// - Returns: An `AtomDownload` instance.
    /// - Throws: An `AtomError` if the download fails.
    public func callAsFunction(_ requestable: any Requestable) async throws(AtomError) -> AtomDownload {
        do {
            return try await handler(requestable)
        } catch {
            throw (error as? AtomError) ?? .unexpected
        }
    }
}
