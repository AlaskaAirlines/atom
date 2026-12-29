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

// MARK: - GuestURLProtocol

/// A transport that answers each request with content for the guest named by its `Authorization` header, the way a
/// service returning a profile image would.
///
/// A test can hold the requests of one guest while another guest's requests are answered, which is what lets a download
/// from an earlier user session finish after a later one.
final class GuestURLProtocol: URLProtocol {
    // MARK: - Static Properties

    /// The lock guarding the held requests and the log, since `URLSession` loads on its own queue.
    private static let lock: NSLock = .init()

    /// The guests whose requests are held rather than answered.
    private nonisolated(unsafe) static var heldGuests: Set<String> = .init()

    /// The requests waiting to be answered.
    private nonisolated(unsafe) static var parked: [GuestURLProtocol] = .init()

    /// Every request that reached the transport since it was armed, in arrival order.
    private nonisolated(unsafe) static var received: [URLRequest] = .init()

    // MARK: - Static Computed Properties

    /// Returns the guest each request was sent for, in arrival order.
    static var guests: [String] {
        lock.withLock { received.map { guest(for: $0) } }
    }

    /// Returns a session that routes every request to this transport.
    static var session: URLSession {
        let configuration: URLSessionConfiguration = .ephemeral

        configuration.protocolClasses = [GuestURLProtocol.self]

        return URLSession(configuration: configuration)
    }

    // MARK: - Overridden Functions

    override class func canInit(with _: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let isHeld: Bool = GuestURLProtocol.lock.withLock {
            GuestURLProtocol.received.append(request)

            guard GuestURLProtocol.heldGuests.contains(GuestURLProtocol.guest(for: request)) else {
                return false
            }

            GuestURLProtocol.parked.append(self)

            return true
        }

        if !isHeld {
            answer()
        }
    }

    override func stopLoading() {}

    // MARK: - Static Functions

    /// Clears the log and any held requests.
    ///
    /// - Parameters:
    ///   - guests: The guests whose requests are held until they are released. Defaults to none.
    static func arm(holding guests: Set<String> = .init()) {
        lock.withLock {
            heldGuests = guests
            parked = .init()
            received = .init()
        }
    }

    /// Returns the content a guest's file holds.
    ///
    /// - Parameters:
    ///   - guest: The guest the file belongs to.
    static func content(for guest: String) -> Data {
        .init("private to \(guest)".utf8)
    }

    /// Answers the requests held for a guest. Requests arriving afterwards are answered immediately.
    ///
    /// - Parameters:
    ///   - guest: The guest whose requests are answered.
    static func release(_ guest: String) {
        let waiting: [GuestURLProtocol] = lock.withLock {
            heldGuests.remove(guest)

            let waiting: [GuestURLProtocol] = parked.filter { self.guest(for: $0.request) == guest }

            parked.removeAll { self.guest(for: $0.request) == guest }

            return waiting
        }

        waiting.forEach { $0.answer() }
    }

    /// Returns the guest a request was sent for. A token refresh is sent for `"refresh"`.
    ///
    /// - Parameters:
    ///   - request: The request to inspect.
    private static func guest(for request: URLRequest) -> String {
        guard request.url?.path != "/token" else {
            return "refresh"
        }

        return request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "") ?? "nobody"
    }

    // MARK: - Functions

    /// Answers this request with the guest's file, or with a new credential if it is a token refresh.
    private func answer() {
        let guest: String = GuestURLProtocol.guest(for: request)
        let token: Data = .init("{\"access_token\":\"refreshed\",\"expires_in\":3600,\"refresh_token\":\"refreshed-refresh\"}".utf8)

        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))

            return
        }

        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: guest == "refresh" ? token : GuestURLProtocol.content(for: guest))
        client?.urlProtocolDidFinishLoading(self)
    }
}
