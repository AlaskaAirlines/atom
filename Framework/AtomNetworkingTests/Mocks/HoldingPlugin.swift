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

// MARK: - HoldingPlugin

/// A plugin that holds a download until a test releases it.
///
/// Registered after the file cache, it stops a download before it is sent, or between its transfer and being cached.
/// Registered before the file cache, it stops a download, or a file read from the cache, just before it is returned to
/// the caller.
final class HoldingPlugin: AtomPlugin {
    // MARK: - Properties

    /// The stream that finishes when a download is held, and its continuation.
    private let held: (stream: AsyncStream<Never>, continuation: AsyncStream<Never>.Continuation) = AsyncStream.makeStream()

    /// A flag indicating whether the download is held before it is sent rather than after it completes.
    private let holdsRequest: Bool

    /// The stream that finishes when the test releases the download, and its continuation.
    private let released: (stream: AsyncStream<Never>, continuation: AsyncStream<Never>.Continuation) = AsyncStream.makeStream()

    // MARK: - Lifecycle

    /// Creates a `HoldingPlugin` instance given the provided parameter(s).
    ///
    /// - Parameters:
    ///   - holdsRequest: A flag indicating whether the download is held before it is sent. Defaults to `false`.
    init(holdsRequest: Bool = false) {
        self.holdsRequest = holdsRequest
    }

    // MARK: - Functions

    func download(_ requestable: any Requestable, next: DownloadNextHandler) async throws(AtomError) -> AtomDownload {
        if holdsRequest {
            await hold()
        }

        let download: AtomDownload = try await next(requestable)

        if !holdsRequest {
            await hold()
        }

        return download
    }

    /// Lets the held download continue, and every download after it.
    func release() {
        released.continuation.finish()
    }

    func send(_ requestable: any Requestable, next: NextHandler) async throws(AtomError) -> AtomResponse {
        try await next(requestable)
    }

    /// Waits until a download is held.
    func waitUntilHeld() async {
        for await _ in held.stream {}
    }

    /// Holds a download until the test releases it.
    private func hold() async {
        held.continuation.finish()

        for await _ in released.stream {}
    }
}
